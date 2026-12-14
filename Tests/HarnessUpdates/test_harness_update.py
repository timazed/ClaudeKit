import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('updater', Path(__file__).resolve().parents[2] / 'Scripts/harness-update.py')
updater = importlib.util.module_from_spec(spec)
spec.loader.exec_module(updater)


class UpdateTests(unittest.TestCase):
    def metadata(self, version='2.1.113', entry='bin/claude.exe'):
        return {'name': updater.PACKAGE, 'version': version, 'bin': {'claude': entry}}

    def test_current_does_not_download_archive(self):
        with patch.object(updater, 'download', return_value=json.dumps(self.metadata('2.1.112')).encode()) as fetch:
            report, pin = updater.candidate({'version': '2.1.112'})
        self.assertEqual(report['status'], 'current')
        self.assertIsNone(pin)
        self.assertEqual(fetch.call_count, 1)

    def manifest(self):
        return {'version': self.metadata()['version'], 'platforms': {
            platform: {'binary': 'claude', 'checksum': str(index) * 64}
            for index, platform in enumerate(updater.PLATFORMS)}}

    def responses(self, manifest):
        return [json.dumps(self.metadata()).encode(), json.dumps(manifest).encode()]

    def test_missing_platform_is_blocked(self):
        for platform in updater.PLATFORMS:
            manifest = self.manifest()
            del manifest['platforms'][platform]
            with patch.object(updater, 'download', side_effect=self.responses(manifest)):
                report, pin = updater.candidate({'version': '2.1.112'})
            self.assertEqual(report['status'], 'blocked')
            self.assertIn(platform, report['reason'])
            self.assertIsNone(pin)

    def test_blocked_cli_preserves_pin_and_reports_status(self):
        for flags, expected in [([], 2), (['--allow-blocked'], 0)]:
            with self.subTest(flags=flags), tempfile.TemporaryDirectory() as directory:
                pin = Path(directory) / 'pin.json'
                report = Path(directory) / 'report.json'
                original = '{"version": "2.1.112"}\n'
                pin.write_text(original)
                args = ['harness-update.py', 'check', '--write-candidate', '--report', str(report), *flags]
                with patch.object(updater, 'PIN', pin), patch('sys.argv', args), \
                     patch.object(updater, 'download', side_effect=self.responses(dict(self.manifest(), platforms={}))), \
                     patch('sys.stdout', new_callable=io.StringIO):
                    self.assertEqual(updater.main(), expected)
                self.assertEqual(pin.read_text(), original)
                self.assertEqual(json.loads(report.read_text())['status'], 'blocked')

    def test_allow_blocked_does_not_hide_errors(self):
        malformed = self.metadata()
        del malformed['bin']
        for response in [OSError('Registry unavailable'), b'not json', json.dumps(malformed).encode()]:
            with self.subTest(response=response), tempfile.TemporaryDirectory() as directory:
                pin = Path(directory) / 'pin.json'
                report = Path(directory) / 'report.json'
                original = '{"version": "2.1.112"}\n'
                pin.write_text(original)
                args = ['harness-update.py', 'check', '--allow-blocked', '--write-candidate', '--report', str(report)]
                with patch.object(updater, 'PIN', pin), patch('sys.argv', args), \
                     patch.object(updater, 'download', side_effect=[response]):
                    with self.assertRaises((OSError, ValueError)):
                        updater.main()
                self.assertFalse(report.exists())
                self.assertEqual(pin.read_text(), original)

    def test_candidate_pins_both_executables(self):
        manifest = self.manifest()
        with patch.object(updater, 'download', side_effect=self.responses(manifest)):
            report, pin = updater.candidate({'version': '2.1.112'})
        self.assertEqual(report['status'], 'candidate')
        self.assertEqual(pin['version'], manifest['version'])
        self.assertEqual(pin['platforms'], {k: v['checksum'] for k, v in manifest['platforms'].items()})

    def test_manifest_must_match_release_and_have_valid_digests(self):
        malformed = self.manifest()
        malformed['platforms']['darwin-arm64']['checksum'] = 'invalid'
        for manifest in [malformed, dict(self.manifest(), version='1.0.0')]:
            with patch.object(updater, 'download', side_effect=self.responses(manifest)):
                with self.assertRaises(ValueError):
                    updater.candidate({'version': '2.1.112'})

    def test_stage_replaces_previous_parts_and_omits_guest_executable(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            guest = root / 'guest'
            guest.mkdir()
            binary = guest / 'claude'
            binary.write_bytes(b'abcdefg')
            (guest / 'support').write_bytes(b'helper')
            dest = root / 'vendor'
            dest.mkdir()
            (dest / 'part-999').touch()
            with patch.object(updater, 'PART_SIZE', 3):
                updater.stage(binary, dest, guest)
            self.assertEqual((dest / 'harness-pin.json').read_bytes(), updater.PIN.read_bytes())
            self.assertEqual([p.read_bytes() for p in sorted(dest.glob('part-*'))], [b'abc', b'def', b'g'])
            self.assertFalse((dest / 'guest/claude').exists())
            self.assertEqual((dest / 'guest/support').read_bytes(), b'helper')

    def test_downgrade_rejected(self):
        with patch.object(updater, 'download', return_value=json.dumps(self.metadata('2.1.100')).encode()):
            with self.assertRaisesRegex(ValueError, 'downgrade'):
                updater.candidate({'version': '2.1.112'})

    def test_non_registry_download_rejected(self):
        with self.assertRaises(ValueError):
            updater.download('https://example.com/package.tgz')


if __name__ == '__main__':
    unittest.main()
