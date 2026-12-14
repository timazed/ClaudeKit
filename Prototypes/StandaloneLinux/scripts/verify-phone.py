#!/usr/bin/env python3
"""Install Linux Lab, verify the guest binary, run an SDK turn and check sign-in setup."""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile
import time
import runpy

ROOT = Path(__file__).resolve().parents[1]
PIN = runpy.run_path(str(ROOT / 'scripts/prepare-guest.py'))
BUNDLE = 'ai.claudekit.linuxlab'


def device_command(device, command, *args, check=True):
    return subprocess.run(['xcrun', 'devicectl', 'device', *command, '--device', device, *args],
                          check=check, timeout=180, stdout=subprocess.DEVNULL)


def check_launch(device, temp, flag, stage):
    launch = temp / f'{stage}-launch.json'
    device_command(device, ['process', 'launch'], '--terminate-existing', '--json-output', str(launch), BUNDLE, flag)
    pid = json.loads(launch.read_text())['result']['process']['processIdentifier']
    deadline = time.monotonic() + 90
    while time.monotonic() < deadline:
        time.sleep(3)
        path = temp / f'{stage}-{time.monotonic_ns()}.json'
        copy = device_command(device, ['copy', 'from'], '--domain-type', 'appDataContainer',
                              '--domain-identifier', BUNDLE, '--source', 'Documents/proof.json',
                              '--destination', str(path), check=False)
        if copy.returncode:
            continue
        result = json.loads(path.read_text())
        if result['pid'] != pid or result['stage'] in ['starting', 'initialized']:
            continue
        if (result['version'] != PIN['VERSION'] or result['sha256'] != PIN['CLAUDE']
                or not result['verified'] or result['stage'] != stage
                or result['fixture'] != (flag == '--fixture')
                or result['driver'] != (flag != '--version')
                or (flag == '--fixture' and (not result['textEvents'] or result['toolCalls'] != 1))):
            raise RuntimeError(f'Unexpected {flag} report: {result}')
        print(f"{flag} passed with Claude Code {result['version']} in iPhone process {pid}", flush=True)
        return
    raise TimeoutError(f'Missing fresh report for {flag}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('device', help='Physical iPhone identifier')
    args = parser.parse_args()
    subprocess.run(['xcodebuild', '-quiet', '-project', 'LinuxLab.xcodeproj', '-scheme', 'LinuxLab',
                    '-destination', f'id={args.device}', '-derivedDataPath', 'build', 'build'], cwd=ROOT, check=True)
    app = ROOT / 'build/Build/Products/Debug-iphoneos/LinuxLab.app'
    device_command(args.device, ['install', 'app'], str(app))
    with tempfile.TemporaryDirectory() as directory:
        for flag, stage in [('--version', 'version'), ('--fixture', 'passed'), ('--check-login', 'login')]:
            check_launch(args.device, Path(directory), flag, stage)
    device_command(args.device, ['process', 'launch'], '--terminate-existing', BUNDLE)


if __name__ == '__main__':
    main()
