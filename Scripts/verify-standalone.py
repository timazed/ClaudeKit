"""Build, install and verify LibraryDemo on a paired development iPhone."""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'LibraryDemo/build-device'
BUNDLE = 'ai.claudekit.demo'


def device_command(device, operation, *args):
    return subprocess.run(
        ['xcrun', 'devicectl', 'device', *operation, '--device', device, *args],
        capture_output=True, text=True, timeout=150,
    )


def verify(device, directory, pin, resume):
    name = 'library-resume' if resume else 'library-proof'
    launch = directory / f'{name}-launch.json'
    result = device_command(device, ['process', 'launch'], '--terminate-existing',
                            '--json-output', str(launch), BUNDLE, '--fixture',
                            '--verify-resume' if resume else '--verify')
    if result.returncode:
        raise RuntimeError(result.stderr)
    pid = json.loads(launch.read_text())['result']['process']['processIdentifier']
    deadline = time.monotonic() + 100
    while time.monotonic() < deadline:
        time.sleep(4)
        report = directory / f'{name}-{time.monotonic_ns()}.json'
        result = device_command(device, ['copy', 'from'], '--domain-type', 'appDataContainer',
                                '--domain-identifier', BUNDLE, '--source', f'Documents/{name}.json',
                                '--destination', str(report))
        if result.returncode:
            continue
        data = json.loads(report.read_text())
        runtime = data['runtime']
        if runtime['pid'] != pid:
            continue  # Ignore evidence left by an earlier launch.
        expected = {'platform': 'ios', 'jitless': True, 'harnessVersion': pin['version'],
                    'harnessSHA256': pin['platforms']['linux-arm64-musl']}
        if any(runtime.get(key) != value for key, value in expected.items()):
            raise RuntimeError('Expected the pinned embedded harness running inside the iPhone app')
        calls = 0 if resume else 4
        if not data['passed'] or not data['fixture'] or data['nativeToolCalls'] != calls or not data['threadID']:
            raise RuntimeError(f'Unexpected fixture result for {name}')
        print(f"{name} passed with Claude Code {pin['version']} in iOS process {pid} and {calls} Swift tool calls")
        return pid, data['threadID']
    raise RuntimeError(f'No fresh {name} report. Check the phone and Documents/library-failure.json.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('device', help='Paired iPhone UDID')
    args = parser.parse_args()
    pin = json.loads((ROOT / 'HarnessDemo/ThirdParty/claude-code.json').read_text())
    subprocess.run(['xcodebuild', '-quiet', '-project', 'LibraryDemo/LibraryDemo.xcodeproj',
                    '-scheme', 'LibraryDemo', '-destination', f'id={args.device}', '-derivedDataPath', str(BUILD),
                    'CODE_SIGN_STYLE=Automatic', 'build'], cwd=ROOT, check=True)
    app = BUILD / 'Build/Products/Debug-iphoneos/LibraryDemo.app'
    result = device_command(args.device, ['install', 'app'], str(app))
    if result.returncode:
        raise RuntimeError(result.stderr)
    with tempfile.TemporaryDirectory() as temp:
        first, thread = verify(args.device, Path(temp), pin, False)
        second, restored = verify(args.device, Path(temp), pin, True)
        if first == second or thread != restored:
            raise RuntimeError('Expected a new iPhone process restoring the original thread')
    result = device_command(args.device, ['process', 'launch'], '--terminate-existing', BUNDLE)
    if result.returncode:
        raise RuntimeError(result.stderr)
    print('LibraryDemo launched in normal mode.')


if __name__ == '__main__':
    main()
