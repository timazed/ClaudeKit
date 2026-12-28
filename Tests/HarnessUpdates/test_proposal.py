import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / 'Scripts/propose-harness-update.sh'


class ProposalTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.remote = self.root / 'origin.git'
        self.summary = self.root / 'summary'
        self.run_git('init', '--bare', str(self.remote))
        gh = self.root / 'gh'
        gh.write_text('''#!/bin/bash
if [[ "$2" == list ]]; then echo 0; exit 0; fi
[[ "$2" == create && "$3" == --draft ]] || exit 2
if [[ -n "$ERROR" ]]; then echo "$ERROR" >&2; exit 1; fi
echo "draft created"
''')
        gh.chmod(0o755)

    def run_git(self, *args):
        return subprocess.check_output(['git', *args], cwd=self.root, text=True, stderr=subprocess.PIPE)

    def propose(self, name, error='', extra=''):
        checkout = self.root / name
        self.run_git('init', '-b', 'main', str(checkout))
        pin = checkout / 'HarnessDemo/ThirdParty/claude-code.json'
        pin.parent.mkdir(parents=True)
        pin.write_text('{"version":"1.0.0"}')
        (checkout / 'README.md').write_text('## Claude Code 1.0.0\n' + extra)
        self.run_git('-C', name, 'remote', 'add', 'origin', str(self.remote))
        self.run_git('-C', name, 'add', '.')
        self.run_git('-C', name, '-c', 'user.name=test', '-c', 'user.email=test@example.org',
                     'commit', '-m', 'test')
        pin.write_text('{"version":"1.0.1"}')
        env = dict(os.environ, PATH=str(self.root) + ':' + os.environ['PATH'], ERROR=error,
                   GITHUB_SERVER_URL='https://github.com', GITHUB_REPOSITORY='owner/repo',
                   GITHUB_STEP_SUMMARY=str(self.summary), BASE_BRANCH='main',
                   RUNNER_TEMP=str(self.root), RUN_URL='https://example.org/run')
        return subprocess.run(['bash', str(SCRIPT)], cwd=checkout, env=env, text=True, capture_output=True)

    def test_denied_creation_and_retry(self):
        denied = 'GitHub Actions is not permitted to create or approve pull requests'
        first = self.propose('first', denied)
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertIn('owner/repo/compare/main...chore/update-harness-', self.summary.read_text())
        retry = self.propose('second')
        self.assertEqual(retry.returncode, 0, retry.stderr)
        self.assertIn('draft created', retry.stdout)
        changed = self.propose('third', extra='Unrelated edits')
        self.assertNotEqual(changed.returncode, 0)
        self.assertIn('differs', changed.stdout)

    def test_other_errors_fail(self):
        result = self.propose('first', 'Network unavailable')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Network unavailable', result.stderr)
        self.assertFalse(self.summary.exists())
