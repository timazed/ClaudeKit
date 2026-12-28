#!/bin/bash
set -euo pipefail

version=$(python3 -c 'import json; print(json.load(open("HarnessDemo/ThirdParty/claude-code.json"))["version"])')
digest=$(python3 -c 'import hashlib; print(hashlib.sha256(open("HarnessDemo/ThirdParty/claude-code.json", "rb").read()).hexdigest()[:10])')
branch="chore/update-harness-$digest"
count=$(gh pr list --state all --head "$branch" --json number --jq 'length')
if [[ "$count" != 0 ]]; then
  echo "An update PR already exists for $version."
  exit 0
fi
python3 - "$version" <<'PYTHON'
import re, sys
from pathlib import Path
readme = Path("README.md")
updated, count = re.subn(r"^## Claude Code [0-9.]+$", "## Claude Code " + sys.argv[1], readme.read_text(), flags=re.M)
if count != 1:
    raise SystemExit("Expected one Claude Code version heading")
readme.write_text(updated)
PYTHON
git add README.md HarnessDemo/ThirdParty/claude-code.json
git diff --cached --quiet && exit 0
# A previous run may have pushed the candidate before PR creation failed.
# Reuse only an identical tree. Never overwrite edits on an existing branch.
remote=$(git ls-remote --heads origin "refs/heads/$branch")
if [[ -n "$remote" ]]; then
  git fetch --no-tags --depth=1 origin "refs/heads/$branch"
  if [[ "$(git rev-parse 'FETCH_HEAD^{tree}')" != "$(git write-tree)" ]]; then
    echo "::error::Existing $branch differs from the qualified candidate."
    exit 1
  fi
else
  git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' commit -m "Update official harness to $version"
  git push origin "HEAD:refs/heads/$branch"
fi
cat > "$RUNNER_TEMP/harness-pr.md" <<EOF_BODY
Updates the pinned official Claude Code harness and its verified platform checksums.

Automated qualification passed: Swift tests with harness fixtures, JavaScript tests, worker/session resume checks, and unsigned iOS device and arm64 simulator builds.

Evidence: $RUN_URL

Before merging, run simulator UI acceptance and physical-device/live-account qualification described in docs/verification.md. These are not established by CI builds. No automatic merge is enabled.
EOF_BODY
if gh pr create --draft --base "$BASE_BRANCH" --head "$branch" --title "Update official Claude Code harness to $version" --body-file "$RUNNER_TEMP/harness-pr.md" 2>"$RUNNER_TEMP/pr-error"; then
  exit 0
fi
if ! grep -Fq 'GitHub Actions is not permitted to create or approve pull requests' "$RUNNER_TEMP/pr-error"; then
  cat "$RUNNER_TEMP/pr-error" >&2
  exit 1
fi
url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/compare/$BASE_BRANCH...$branch?expand=1"
echo "::warning::GitHub Actions cannot create PRs here. Open the qualified update at $url"
echo "Claude Code $version passed qualification. [Open the update PR]($url)." >> "$GITHUB_STEP_SUMMARY"
