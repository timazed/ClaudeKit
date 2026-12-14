#!/usr/bin/env python3
"""Check official releases without executing downloaded code; install only pinned executables."""
import argparse
import runpy
import json
from pathlib import Path
import re
import shutil
import tempfile
import urllib.request
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parents[1]
PIN = ROOT / 'HarnessDemo/ThirdParty/claude-code.json'
PACKAGE = '@anthropic-ai/claude-code'


def download(url):
    parsed = urlparse(url)
    if parsed.scheme != 'https' or parsed.netloc not in ('registry.npmjs.org', 'downloads.claude.ai'):
        raise ValueError('Only official registry and release URLs are allowed')
    with urllib.request.urlopen(url, timeout=60) as response:
        if urlparse(response.url).netloc != parsed.netloc:
            raise ValueError('Unexpected registry redirect')
        data = response.read(128 * 1024 * 1024 + 1)
    if len(data) > 128 * 1024 * 1024:
        raise ValueError('Archive exceeds download limit')
    return data


PART_SIZE = 64 * 1024 * 1024
PLATFORMS = ('darwin-arm64', 'linux-arm64-musl')
RELEASES = 'https://downloads.claude.ai/claude-code-releases'


def candidate(current):
    metadata = json.loads(download('https://registry.npmjs.org/@anthropic-ai%2fclaude-code/latest'))
    version = metadata['version']
    if metadata.get('name') != PACKAGE or not re.fullmatch(r'\d+\.\d+\.\d+', version):
        raise ValueError('Unexpected package identity or non-stable version')
    report = {'current': current['version'], 'latest': version, 'status': 'current'}
    if version == current['version']:
        return report, None
    if tuple(map(int, version.split('.'))) < tuple(map(int, current['version'].split('.'))):
        raise ValueError('Latest tag is older than the pin; refusing a downgrade')
    if not metadata.get('bin', {}).get('claude'):
        raise ValueError('Missing executable')
    manifest = json.loads(download(f'{RELEASES}/{version}/manifest.json'))
    if manifest.get('version') != version:
        raise ValueError('Release manifest version mismatch')
    platforms = {}
    for platform in PLATFORMS:
        info = manifest['platforms'].get(platform)
        if not info or info.get('binary') != 'claude':
            report.update(status='blocked', reason=f'Missing native executable for {platform}')
            return report, None
        digest = info['checksum']
        if not re.fullmatch('[0-9a-f]{64}', digest):
            raise ValueError('Invalid executable SHA-256')
        platforms[platform] = digest
    report['status'] = 'candidate'
    return report, {'version': version, 'platforms': platforms}


def stage(binary, destination, guest=None):
    # Keep individual Git blobs below GitHub's 100 MiB limit.
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as directory:
        stage = Path(directory) / 'vendor'
        stage.mkdir()
        shutil.copyfile(PIN, stage / 'harness-pin.json')
        if guest:
            shutil.copytree(guest, stage / 'guest', ignore=shutil.ignore_patterns('claude'))
        with binary.open('rb') as stream:
            index = 0
            while block := stream.read(PART_SIZE):
                (stage / f'part-{index:03d}').write_bytes(block)
                index += 1
        if destination.exists():
            destination.rename(Path(directory) / 'previous')
        stage.rename(destination)


def install(pin):
    script = ROOT / 'Prototypes/StandaloneLinux/scripts/prepare-guest.py'
    helpers = runpy.run_path(str(script))
    helpers['main']()
    guest = helpers['BASE'] / 'guest'
    mac = ROOT / 'Prototypes/LatestHarness/Artifacts/macos/claude'
    helpers['download'](f"{RELEASES}/{pin['version']}/darwin-arm64/claude", mac, pin['platforms']['darwin-arm64'])
    mac.chmod(0o755)
    stage(mac, ROOT / 'Sources/ClaudeKitMacRuntime/Native/vendor')
    stage(guest / 'bin/claude', ROOT / 'Sources/ClaudeKitHarness/Resources/Runtime/vendor', guest)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=['check', 'install'])
    parser.add_argument('--write-candidate', action='store_true', help='Update the pin only for a structurally compatible candidate; tests must still pass.')
    parser.add_argument('--report', type=Path)
    parser.add_argument('--allow-blocked', action='store_true', help='Report known incompatibilities without a failing exit code; unexpected errors still fail.')
    args = parser.parse_args()
    pin = json.loads(PIN.read_text())
    if args.command == 'install':
        install(pin)
        return 0
    report, update = candidate(pin)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps(report, indent=2))
    if update and args.write_candidate:
        PIN.write_text(json.dumps(update, indent=2) + '\n')
    return 2 if report['status'] == 'blocked' and not args.allow_blocked else 0


if __name__ == '__main__':
    raise SystemExit(main())
