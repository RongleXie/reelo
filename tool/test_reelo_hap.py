import json
from base64 import b64encode
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from zipfile import ZipFile

from tool import reelo_hap
from tool.prepare_signing import restore_signing
from tool import sign_hap


class SigningConfigTests(unittest.TestCase):
    def test_restores_files_in_the_runner_directory(self):
        files = {'certpath': b'cert', 'profile': b'profile', 'storeFile': b'keystore'}
        material = {field: b64encode(data).decode() for field, data in files.items()}
        config = {'signingConfigs': [
            {'name': 'default', 'type': 'HarmonyOS', 'material': material}
        ]}
        config['devEcoMaterial'] = {'fd/0/sample': b64encode(b'sample').decode()}
        with tempfile.TemporaryDirectory() as directory:
            signing = Path(directory) / '.sign'
            restore_signing(b64encode(json.dumps(config).encode()), signing)
            result = reelo_hap.read_json(signing / 'sign-config.json5')
            self.assertNotIn('devEcoMaterial', result)
            self.assertEqual((signing / 'material/fd/0/sample').read_bytes(), b'sample')
            for field, expected in files.items():
                path = Path(result['signingConfigs'][0]['material'][field])
                self.assertEqual(path.parent, signing.resolve())
                self.assertEqual(path.read_bytes(), expected)

    def test_rejects_material_path_outside_signing_directory(self):
        config = {'devEcoMaterial': {'../../escape': 'YQ=='}, 'signingConfigs': [
            {'name': 'default', 'type': 'HarmonyOS', 'material': {}}
        ]}
        with tempfile.TemporaryDirectory() as directory:
            with self.assertRaisesRegex(ValueError, 'Invalid DevEco material path'):
                restore_signing(b64encode(json.dumps(config).encode()), Path(directory) / '.sign')
            self.assertFalse((Path(directory) / 'escape').exists())

    def test_rejects_missing_signing_profile(self):
        with tempfile.TemporaryDirectory() as directory:
            signing = Path(directory) / '.sign'
            with self.assertRaises(ValueError):
                restore_signing(b64encode(b'{"signingConfigs": []}'), signing)
            self.assertFalse(signing.exists())


class VerifyAppPackTests(unittest.TestCase):
    def setUp(self):
        reelo_hap.CACHE.mkdir(exist_ok=True)
        self.temporary_directory = tempfile.TemporaryDirectory(dir=reelo_hap.CACHE)
        self.addCleanup(self.temporary_directory.cleanup)
        self.app = reelo_hap.read_json(reelo_hap.ROOT / 'ohos/AppScope/app.json5')['app']
        self.entry = reelo_hap.read_json(
            reelo_hap.ROOT / 'ohos/entry/src/main/module.json5'
        )['module']
        self.module = {
            'mainAbility': self.entry['mainElement'],
            'deviceTypes': sorted(self.entry['deviceTypes']),
            'bundle': self.app['bundleName'],
            'version': f"{self.app['versionName']}+{self.app['versionCode']}",
            'abi': 'arm64-v8a',
            'bytes': 12,
            'sha256': 'module-digest',
            'libappSha256': 'app-digest',
            'arkTsSha256': 'arkts-digest',
            'libflutterSha256': 'flutter-digest',
        }

    def make_pack_info(self):
        return {
            'summary': {
                'app': {
                    'bundleName': self.app['bundleName'],
                    'version': {
                        'code': self.app['versionCode'],
                        'name': self.app['versionName'],
                    },
                },
                'modules': [{
                    'distro': {'moduleType': 'entry', 'moduleName': 'entry'},
                    'mainAbility': self.entry['mainElement'],
                    'deviceType': self.entry['deviceTypes'][::-1],
                }],
            },
            'packages': [{
                'moduleType': 'entry', 'name': 'entry-default',
                'deviceType': self.entry['deviceTypes'].copy(),
            }],
        }

    def verify(self, pack_info):
        app_pack = Path(self.temporary_directory.name) / 'test.app'
        with ZipFile(app_pack, 'w') as archive:
            archive.writestr('pack.info', json.dumps(pack_info))
            archive.writestr('entry-default.hap', b'module')
        with patch.object(reelo_hap, 'check_artifact', return_value=self.module):
            return reelo_hap.verify_app_pack(Path('unused'), app_pack)

    def test_pack_metadata_matches_project_and_module(self):
        report = self.verify(self.make_pack_info())

        self.assertEqual(report['bundle'], self.app['bundleName'])
        self.assertEqual(report['version'], self.module['version'])
        self.assertEqual(report['module'], 'entry-default.hap')
        self.assertEqual(report['libappSha256'], 'app-digest')
        self.assertEqual(
            report['moduleSignature'],
            'DevEco Testing Only cloud signing pending',
        )

    def test_pack_rejects_mismatched_bundle_version_and_module(self):
        pack_info = self.make_pack_info()
        pack_info['summary']['app']['bundleName'] = 'io.example.other'

        with self.assertRaisesRegex(ValueError, 'bundle and version'):
            self.verify(pack_info)

        pack_info = self.make_pack_info()
        pack_info['summary']['app']['version']['code'] += 1

        with self.assertRaisesRegex(ValueError, 'bundle and version'):
            self.verify(pack_info)

        pack_info = self.make_pack_info()
        pack_info['packages'][0]['name'] = 'another-module'

        with self.assertRaisesRegex(ValueError, 'module metadata'):
            self.verify(pack_info)

    def test_pack_rejects_wrong_entry(self):
        info = self.make_pack_info()
        info['summary']['modules'][0]['mainAbility'] = 'OtherAbility'
        with self.assertRaisesRegex(ValueError, 'module metadata'):
            self.verify(info)
        info = self.make_pack_info()
        info['summary']['modules'][0]['distro']['moduleName'] = 'other'
        with self.assertRaisesRegex(ValueError, 'module metadata'):
            self.verify(info)

    def test_pack_validates_both_device_lists(self):
        info = self.make_pack_info()
        for item in (info['summary']['modules'][0], info['packages'][0]):
            devices = item['deviceType']
            for invalid in (None, ['phone'], devices + ['phone'], [1], 'tv'):
                with self.subTest(invalid=invalid):
                    item['deviceType'] = invalid
                    with self.assertRaisesRegex(ValueError, 'device types'):
                        self.verify(info)
            item['deviceType'] = devices

    def check_hap(self, *, missing=None, altered=None, dart_code=b'test', **module_fields):
        path = Path(self.temporary_directory.name) / 'test.hap'
        manifest = {
            'app': {**self.app, 'debug': False},
            'module': {**self.entry, **module_fields},
        }
        assets = list(reelo_hap.verified_digests())
        assets.extend(['assets/fonts/NotoSansSC-Regular.ttf',
                       'assets/fonts/NotoSansSC-Bold.ttf', 'assets/fonts/OFL.txt'])
        with ZipFile(path, 'w') as archive:
            archive.writestr('module.json', json.dumps(manifest))
            archive.writestr('libs/arm64-v8a/libapp.so', dart_code)
            for name in ('ets/modules.abc', 'libs/arm64-v8a/libflutter.so'):
                archive.writestr(name, b'test')
            for name in assets:
                if name == missing:
                    continue
                data = b'changed' if name == altered else (reelo_hap.ROOT / name).read_bytes()
                archive.writestr('resources/rawfile/flutter_assets/' + name, data)
        return reelo_hap.check_artifact(path)

    def test_verify_report_does_not_require_deveco(self):
        expected = self.check_hap()
        hap = Path(self.temporary_directory.name) / 'test.hap'
        output = StringIO()
        with (
            patch.object(
                reelo_hap.sys,
                'argv',
                ['reelo_hap.py', '--verify-report', str(hap)],
            ),
            patch.dict(reelo_hap.os.environ),
            redirect_stdout(output),
        ):
            reelo_hap.os.environ.pop('DEVECO_STUDIO_HOME', None)
            reelo_hap.main()

        self.assertEqual(json.loads(output.getvalue())['sha256'], expected['sha256'])

    def test_hap_accepts_reordered_devices_and_shared_demo_clip(self):
        report = self.check_hap(deviceTypes=self.entry['deviceTypes'][::-1])
        self.assertIs(report['traceEnabled'], False)
        self.assertEqual(report['deviceTypes'], self.module['deviceTypes'])
        for key in ('libappSha256', 'arkTsSha256', 'libflutterSha256'):
            self.assertEqual(report[key], reelo_hap.hashlib.sha256(b'test').hexdigest())

    def test_playback_trace_is_opt_in_and_encoded_for_hvigor(self):
        success = reelo_hap.subprocess.CompletedProcess([], 0, stdout=b'', stderr=b'')
        with patch.object(reelo_hap.subprocess, 'run', return_value=success) as run:
            args = (Path('hvigorw'), Path('studio'), Path('host'), {}, False, False)
            reelo_hap.run_assembly(*args)
            self.assertFalse(any(str(arg).startswith('DART_DEFINES=') for arg in run.call_args.args[0]))
            reelo_hap.run_assembly(*args, playback_trace=True)
            encoded = b64encode(b'REELO_PLAYBACK_TRACE=true').decode('ascii')
            self.assertEqual(run.call_args.args[0][-2:], ['-p', f'DART_DEFINES={encoded}'])

    def test_mismatched_trace_mode_stops_export_in_either_direction(self):
        args = SimpleNamespace(app_pack=False, verify=None, verify_app_pack=None, unsigned=True)
        for enabled in (True, False):
            with self.subTest(enabled=enabled):
                code = b'prefix ReeloPlayer traceId= suffix' if enabled else b'normal'
                report = self.check_hap(dart_code=code)
                self.assertIs(report['traceEnabled'], enabled)
                args.playback_trace = not enabled
                with (
                    patch.object(reelo_hap, 'check_artifact', return_value=report),
                    patch.object(reelo_hap, 'copy_verified') as copy,
                    self.assertRaisesRegex(ValueError, 'Compiled playback trace mode'),
                ):
                    reelo_hap.verify_and_export(Path('studio'), args, Path('incoming.hap'))
                copy.assert_not_called()

    def test_hap_rejects_wrong_main_ability_or_devices(self):
        for change in ({'mainElement': 'Other'}, {'deviceTypes': ['phone']}):
            with self.assertRaisesRegex(ValueError, 'differ from the project'):
                self.check_hap(**change)

    def test_hap_rejects_missing_media_and_license(self):
        for name in ('assets/demo/reelo-synthetic.mp4', 'assets/fonts/OFL.txt'):
            with self.assertRaisesRegex(ValueError, 'Missing packaged asset: ' + name):
                self.check_hap(missing=name)

    def test_hap_rejects_changed_images_and_manifests(self):
        image = next(path for path in reelo_hap.verified_digests() if path.endswith('.webp'))
        for name in (image, 'assets/artwork/sources.json', 'assets/demo/MEDIA-LICENSE.json'):
            with self.assertRaisesRegex(ValueError, 'Packaged asset differs from ' + name):
                self.check_hap(altered=name)

    def test_pack_rejects_malformed_pack_info(self):
        with self.assertRaisesRegex(ValueError, 'Invalid App Pack metadata'):
            self.verify({})

    def test_app_pack_build_failure_includes_task_and_diagnostic(self):
        failure = reelo_hap.subprocess.CompletedProcess(
            args=['hvigorw', 'assembleApp'],
            returncode=1,
            stdout=b'App Pack build error',
            stderr=b'',
        )
        with patch.object(reelo_hap.subprocess, 'run', return_value=failure):
            with self.assertRaisesRegex(ValueError, 'assembleApp failed.*App Pack build error'):
                reelo_hap.run_assembly(Path('hvigorw'), Path('studio'), Path('host'), {}, False, True)

    def test_signed_job_hides_subprocess_output_on_failure(self):
        failure = reelo_hap.subprocess.CompletedProcess(
            ['hvigorw', 'assembleApp'], 1, stdout=b'private input', stderr=b'private error'
        )
        with (
            patch.dict(reelo_hap.os.environ, GITHUB_ACTIONS='true'),
            patch.object(reelo_hap.subprocess, 'run', return_value=failure),
            self.assertRaisesRegex(ValueError, 'assembleApp failed') as error,
        ):
            reelo_hap.run_assembly(Path('hvigorw'), Path('studio'), Path('host'), {}, True, True)
        self.assertNotIn('private', str(error.exception))

    def test_pack_rejects_different_app_binary_before_export(self):
        args = SimpleNamespace(app_pack=True, verify=None, verify_app_pack=None,
                               compare_hap=Path('other.hap'), unsigned=True)
        with (
            patch.object(reelo_hap, 'verify_app_pack', return_value=self.module),
            patch.object(reelo_hap, 'check_artifact', return_value={'libappSha256': 'different'}),
            self.assertRaisesRegex(ValueError, 'libapp.so differs'),
        ):
            reelo_hap.verify_and_export(Path('studio'), args, Path('incoming.app'))

    def test_app_pack_is_exported_to_project_upload_location(self):
        with tempfile.TemporaryDirectory(dir=reelo_hap.CACHE) as directory:
            root = Path(directory)
            studio = root / 'studio'
            (root / 'toolchain.json').write_text(
                json.dumps({'flutter': {'revision': 'test-revision'}}),
                encoding='utf-8',
            )
            source = root / 'incoming.app'
            source.write_bytes(b'verified app pack')
            digest = reelo_hap.hashlib.sha256(source.read_bytes()).hexdigest()
            args = SimpleNamespace(
                app_pack=True, verify=None, verify_app_pack=None, unsigned=False, compare_hap=None
            )
            with (
                patch.object(reelo_hap, 'ROOT', root),
                patch.object(reelo_hap, 'verify_app_pack', return_value={'sha256': digest}),
                redirect_stdout(StringIO()) as output,
            ):
                reelo_hap.verify_and_export(studio, args, source)

            report = json.loads(output.getvalue())

            build_copy = root / 'build/ohos/app/reelo-default-signed.app'
            upload_copy = root / 'ohos/build/outputs/default/reelo-default-signed.app'
            self.assertEqual(build_copy.read_bytes(), source.read_bytes())
            self.assertEqual(upload_copy.read_bytes(), source.read_bytes())
            self.assertEqual(
                report['devEcoUploadFile'],
                'ohos/build/outputs/default/reelo-default-signed.app',
            )


class StageTestingOnlyTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.download = self.root / 'download'
        self.output = self.root / 'ohos/build/outputs/default' / reelo_hap.SIGNED_APP
        self.output.parent.mkdir(parents=True)
        self.output.write_bytes(b'old')
        self.app = self.download / 'app' / reelo_hap.SIGNED_APP
        self.app.parent.mkdir(parents=True)
        self.app.write_bytes(b'new')
        self.hap = self.download / 'hap' / reelo_hap.SIGNED_HAP
        self.hap.parent.mkdir()
        self.hap.write_bytes(b'development hap')
        code = {'libappSha256': 'dart', 'arkTsSha256': 'arkts', 'libflutterSha256': 'engine'}
        self.pack = dict(code, sha256=reelo_hap.hashlib.sha256(self.app.read_bytes()).hexdigest())
        self.standalone = dict(code, sha256=reelo_hap.hashlib.sha256(self.hap.read_bytes()).hexdigest())
        self.checksums = self.download / 'SHA256SUMS'
        self.checksums.write_text(
            f"{self.pack['sha256']}  app/{self.app.name}\n"
            f"{self.standalone['sha256']}  hap/{self.hap.name}\n", encoding='ascii')

    def stage(self, profile='debug'):
        with (
            patch.object(reelo_hap, 'ROOT', self.root),
            patch.object(reelo_hap, 'check_artifact', return_value=self.standalone),
            patch.object(reelo_hap, 'verify_app_pack', return_value=self.pack.copy()),
            patch.object(reelo_hap, 'verify_signature', return_value=profile),
        ):
            return reelo_hap.stage_testing_only(Path('studio'), self.download)

    def test_replaces_only_after_backup_and_skips_identical_delivery(self):
        report = self.stage()
        self.assertEqual(self.root / report['devEcoUploadFile'], self.output)
        self.assertEqual(self.output.read_bytes(), b'new')
        self.assertEqual((self.root / report['previousFile']).read_bytes(), b'old')
        with patch.object(reelo_hap, 'copy_verified') as copy:
            self.assertNotIn('previousFile', self.stage())
            copy.assert_not_called()

    def test_first_delivery(self):
        self.output.unlink()
        self.assertNotIn('previousFile', self.stage())
        self.assertEqual(self.output.read_bytes(), b'new')

    def test_wrong_checksum_or_duplicate_entry_keeps_previous_delivery(self):
        correct = self.checksums.read_text(encoding='ascii')
        for bad in (correct.replace(self.standalone['sha256'], '0' * 64),
                    correct.replace(self.pack['sha256'], '0' * 64), correct + correct):
            self.checksums.write_text(bad, encoding='ascii')
            with self.assertRaisesRegex(ValueError, 'SHA256SUMS'):
                self.stage()
            self.assertEqual(self.output.read_bytes(), b'old')

    def test_rejects_mixed_code_and_non_development_profile(self):
        for key in reelo_hap.CODE_ENTRIES:
            with patch.dict(self.standalone, {key: 'other'}):
                with self.assertRaisesRegex(ValueError, 'differs between HAP and App Pack'):
                    self.stage()
        with self.assertRaisesRegex(ValueError, 'development signing profile'):
            self.stage(profile='release')
        self.assertEqual(self.output.read_bytes(), b'old')

    def test_changed_download_during_copy_keeps_previous_delivery(self):
        self.app.write_bytes(b'changed after verification')
        with self.assertRaisesRegex(ValueError, 'changed while copying'):
            self.stage()
        self.assertEqual(self.output.read_bytes(), b'old')



class SignHapTests(unittest.TestCase):
    def test_build_sign_command_uses_local_sign_mode(self):
        material = {
            'keyAlias': 'alias',
            'keyPassword': 'encrypted-key',
            'storePassword': 'encrypted-store',
            'certpath': 'C:/sign/development.cer',
            'profile': 'C:/sign/development.p7b',
            'storeFile': 'C:/sign/development.p12',
            'signAlg': 'SHA256withECDSA',
        }
        with tempfile.TemporaryDirectory() as directory:
            studio = Path(directory) / 'studio'
            (studio / 'jbr/bin').mkdir(parents=True)
            (studio / 'sdk/default/openharmony/toolchains/lib').mkdir(parents=True)
            (studio / 'jbr/bin/java.exe').write_bytes(b'java')
            (studio / 'sdk/default/openharmony/toolchains/lib/hap-sign-tool.jar').write_bytes(b'jar')
            command = sign_hap.build_sign_command(
                studio, material, 'store-secret', 'key-secret',
                Path('entry-default-unsigned.hap'), Path('entry-default-signed.hap'),
            )
        self.assertEqual(command[3], 'sign-app')
        pairs = dict(zip(command[4::2], command[5::2]))
        self.assertEqual(pairs['-mode'], 'localSign')
        self.assertEqual(pairs['-keyPwd'], 'key-secret')
        self.assertEqual(pairs['-keystorePwd'], 'store-secret')
        self.assertEqual(pairs['-signAlg'], 'SHA256withECDSA')
        self.assertEqual(pairs['-signCode'], '1')
        self.assertEqual(
            pairs['-compatibleVersion'],
            reelo_hap.read_json(reelo_hap.ROOT / 'toolchain.json')['ohos'][
                'compatibleSdkVersion'
            ].rsplit('(', 1)[1].rstrip(')'),
        )

    def test_diagnostic_hides_passwords(self):
        message = sign_hap.diagnostic('ERROR: 11011005 password failed for a-secret-value')
        self.assertIn('11011005', message)
        self.assertIn('password', message)
        self.assertNotIn('a-secret-value', message)

    def test_write_provenance_validates_digests(self):
        report = {
            'bundle': reelo_hap.BUNDLE,
            'version': '0.1.1+2',
            'traceEnabled': False,
            'sha256': 'a' * 64,
            'libappSha256': 'b' * 64,
            'arkTsSha256': 'c' * 64,
            'libflutterSha256': 'd' * 64,
        }
        with tempfile.TemporaryDirectory() as directory:
            destination = Path(directory) / 'nested/provenance.json'
            manifest = reelo_hap.write_provenance(
                Path('entry-default-unsigned.hap'), report, '123', 'e' * 40,
                {'flutter': {'version': '3.35.7'}}, destination,
            )
            self.assertEqual(manifest['source']['runId'], '123')
            self.assertEqual(manifest['artifact']['sha256'], 'a' * 64)
            self.assertIs(manifest['artifact']['traceEnabled'], False)
            reelo_hap.write_provenance(
                Path('entry-default-unsigned.hap'), dict(report, traceEnabled=True),
                '124', 'e' * 40, {}, destination,
            )
            traced = reelo_hap.read_json(destination)
            self.assertEqual(traced['source']['runId'], '124')
            self.assertIs(traced['artifact']['traceEnabled'], True)
            self.assertEqual(traced['artifact']['file'], 'entry-default-unsigned.hap')
            self.assertTrue(destination.is_file())
            with self.assertRaisesRegex(ValueError, 'digest'):
                reelo_hap.write_provenance(
                    Path('entry-default-unsigned.hap'),
                    dict(report, sha256='bad'), '123', 'e' * 40, {}, destination,
                )

if __name__ == '__main__':
    unittest.main()
