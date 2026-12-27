"""Build Reelo on GitHub Actions, verify downloads or stage an App Pack for DevEco."""

import argparse
from base64 import b64encode
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from zipfile import BadZipFile, ZipFile

if __package__:
    from .verify_demo_media import verified_digests
else:
    from verify_demo_media import verified_digests


ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / '.tmp'
BUNDLE = 'io.github.ronglexie.reelo'
SIGNED_APP = 'reelo-default-signed.app'
SIGNED_HAP = 'entry-default-signed.hap'
TRACE_DEFINE = 'REELO_PLAYBACK_TRACE=true'
# The pinned Dart AOT compiler drops PlaybackRequest.record's log prefix
# when tracing is disabled. Check the compiled Dart code, not ArkTS logs.
TRACE_PREFIX = b'ReeloPlayer traceId='
CODE_ENTRIES = {
    'libappSha256': 'libs/arm64-v8a/libapp.so',
    'arkTsSha256': 'ets/modules.abc',
    'libflutterSha256': 'libs/arm64-v8a/libflutter.so',
}


def read_json(path):
    return json.loads(path.read_text(encoding='utf-8'))


def check_assets(archive):
    digests = verified_digests()
    for name in ('NotoSansSC-Regular.ttf', 'NotoSansSC-Bold.ttf', 'OFL.txt'):
        path = f'assets/fonts/{name}'
        digests[path] = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
    for path, expected in digests.items():
        try:
            data = archive.read('resources/rawfile/flutter_assets/' + path)
        except KeyError as error:
            raise ValueError(f'Missing packaged asset: {path}') from error
        if not data or hashlib.sha256(data).hexdigest() != expected:
            raise ValueError(f'Packaged asset differs from {path}')


def device_types(value):
    if (not isinstance(value, list) or not value or
            not all(isinstance(item, str) and item.strip() for item in value) or
            len(set(value)) != len(value)):
        raise ValueError('Invalid device types')
    return sorted(value)


def check_artifact(hap):
    app = read_json(ROOT / 'ohos/AppScope/app.json5')['app']
    version = f"{app['versionName']}+{app['versionCode']}"
    pubspec = (ROOT / 'pubspec.yaml').read_text(encoding='utf-8')
    if app['bundleName'] != BUNDLE or f'version: {version}' not in pubspec.splitlines():
        raise ValueError('Check bundleName and synchronize pubspec.yaml and AppScope/app.json5')
    with ZipFile(hap) as archive:
        if archive.testzip() or len(set(archive.namelist())) != len(archive.namelist()):
            raise ValueError('Corrupt HAP or duplicate entries')
        manifest = json.loads(archive.read('module.json'))
        for field in ('versionName', 'versionCode', 'bundleName'):
            if manifest['app'][field] != app[field]:
                raise ValueError(f'Unexpected {field} in HAP')
        module = manifest['module']
        project = read_json(ROOT / 'ohos/entry/src/main/module.json5')['module']
        if (manifest['app']['debug'] or module.get('name') != 'entry' or
                module.get('type') != 'entry'):
            raise ValueError('Expected a release build of the entry module')
        devices = device_types(module.get('deviceTypes'))
        if (any(module.get(key) != project[key] for key in ('name', 'type', 'mainElement')) or
                devices != device_types(project['deviceTypes'])):
            raise ValueError('HAP entry or device types differ from the project')
        code = {}
        for key, entry in CODE_ENTRIES.items():
            data = archive.read(entry)
            if not data:
                raise ValueError(f'Empty package entry: {entry}')
            code[key] = hashlib.sha256(data).hexdigest()
            if key == 'libappSha256':
                code['traceEnabled'] = TRACE_PREFIX in data
        check_assets(archive)
    return {'bundle': BUNDLE, 'version': version, 'abi': 'arm64-v8a', **code,
            'mainAbility': module['mainElement'], 'deviceTypes': devices,
            'bytes': hap.stat().st_size, 'sha256': hashlib.sha256(hap.read_bytes()).hexdigest()}


def verify_signature(studio, hap):
    java = studio / 'jbr/bin/java.exe'
    if not java.is_file():
        java = studio / 'tool/jre/bin/java.exe'
    if not java.is_file():
        java = studio / 'jre/bin/java.exe'
    jar = studio / 'sdk/default/openharmony/toolchains/lib/hap-sign-tool.jar'
    with tempfile.TemporaryDirectory(dir=CACHE) as directory:
        work = Path(directory)
        profile = work / 'profile.p7b'
        result = work / 'result.json'
        for args in (
            ['verify-app', '-inFile', hap, '-outCertChain', work / 'chain.cer', '-outProfile', profile],
            ['verify-profile', '-inFile', profile, '-outFile', result],
        ):
            process = subprocess.run([java, '-jar', jar, *args], cwd=work, capture_output=True)
            if process.returncode:
                detail = (process.stdout + process.stderr).decode('utf-8', errors='replace').strip()
                raise ValueError(f'SDK {args[0]} failed: {detail[-1200:]}')
        data = read_json(result)
        content = data['content']
        if not data['verifiedPassed'] or content['bundle-info']['bundle-name'] != BUNDLE:
            raise ValueError('Invalid profile or bundle name')
        return content['type']


def verify_app_pack(studio, app_pack):
    with ZipFile(app_pack) as archive:
        if archive.testzip() or len(set(archive.namelist())) != len(archive.namelist()):
            raise ValueError('Corrupt App Pack or duplicate entries')
        modules = [name for name in archive.namelist() if name.lower().endswith('.hap')]
        if len(modules) != 1:
            raise ValueError('Expected exactly one module HAP in the App Pack')
        if 'pack.info' not in archive.namelist():
            raise ValueError('App Pack is missing pack.info')
        try:
            pack_info = json.loads(archive.read('pack.info'))
            summary_app = pack_info['summary']['app']
            pack_modules = pack_info['summary']['modules']
            packages = pack_info['packages']
        except (KeyError, TypeError, json.JSONDecodeError) as error:
            raise ValueError('Invalid App Pack metadata in pack.info') from error
        if (not isinstance(summary_app, dict) or not isinstance(pack_modules, list) or
                not isinstance(packages, list)):
            raise ValueError('Invalid App Pack metadata in pack.info')
        with tempfile.TemporaryDirectory(dir=CACHE) as directory:
            module_hap = Path(directory) / 'entry.hap'
            module_hap.write_bytes(archive.read(modules[0]))
            module = check_artifact(module_hap)
    app = read_json(ROOT / 'ohos/AppScope/app.json5')['app']
    if (summary_app.get('bundleName') != module['bundle'] or
            summary_app.get('bundleName') != app['bundleName'] or
            summary_app.get('version') != {'code': app['versionCode'], 'name': app['versionName']}):
        raise ValueError('App Pack summary does not match the project bundle and version')
    if (len(pack_modules) != 1 or not isinstance(pack_modules[0], dict) or
            not isinstance(pack_modules[0].get('distro'), dict) or
            pack_modules[0]['distro'].get('moduleType') != 'entry' or
            pack_modules[0]['distro'].get('moduleName') != 'entry' or
            pack_modules[0].get('mainAbility') != module['mainAbility'] or
            len(packages) != 1 or not isinstance(packages[0], dict) or
            packages[0].get('moduleType') != 'entry' or
            packages[0].get('name') != Path(modules[0]).stem):
        raise ValueError('App Pack module metadata does not match its entry HAP')
    for item in (pack_modules[0], packages[0]):
        if device_types(item.get('deviceType')) != module['deviceTypes']:
            raise ValueError('App Pack device types do not match its entry HAP')
    return {'bundle': module['bundle'], 'version': module['version'],
            **{key: module[key] for key in CODE_ENTRIES},
            'mainAbility': module['mainAbility'], 'deviceTypes': module['deviceTypes'],
            'abi': module['abi'], 'module': modules[0],
            'moduleBytes': module['bytes'], 'moduleSha256': module['sha256'],
            'bytes': app_pack.stat().st_size,
            'sha256': hashlib.sha256(app_pack.read_bytes()).hexdigest(),
            'moduleSignature': 'DevEco Testing Only cloud signing pending'}


def compare_code(standalone, app_pack):
    for key, entry in CODE_ENTRIES.items():
        if standalone[key] != app_pack[key]:
            raise ValueError(f'{entry} differs between HAP and App Pack')


def copy_verified(source, destination, expected):
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as directory:
        stage = Path(directory) / destination.name
        shutil.copyfile(source, stage)
        if hashlib.sha256(stage.read_bytes()).hexdigest() != expected:
            raise ValueError('Artifact changed while copying')
        stage.replace(destination)


def signing_tool(studio):
    java = studio / 'jbr/bin/java.exe'
    if not java.is_file():
        java = studio / 'tool/jre/bin/java.exe'
    if not java.is_file():
        java = studio / 'jre/bin/java.exe'
    jar = studio / 'sdk/default/openharmony/toolchains/lib/hap-sign-tool.jar'
    if not java.is_file() or not jar.is_file():
        raise ValueError('HarmonyOS signing tool is unavailable')
    return java, jar


def write_provenance(hap, report, run_id, commit, toolchain, destination):
    def digest(value, length=64):
        value = str(value or '').strip().lower()
        if len(value) != length or any(char not in '0123456789abcdef' for char in value):
            raise ValueError('Provenance digest is invalid')
        return value

    manifest = {
        'schema': 1,
        'source': {
            'repository': 'RongleXie/reelo',
            'runId': str(run_id),
            'commit': digest(commit, 40),
        },
        'toolchain': toolchain,
        'artifact': {
            'file': Path(hap).name,
            'sha256': digest(report['sha256']),
            'bundle': report['bundle'],
            'version': report['version'],
            'traceEnabled': report['traceEnabled'],
            **{key: digest(report[key]) for key in CODE_ENTRIES},
        },
    }
    destination = Path(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    return manifest


def stage_testing_only(studio, directory):
    hap = directory / 'hap' / SIGNED_HAP
    app = directory / 'app' / SIGNED_APP
    standalone = check_artifact(hap)
    report = verify_app_pack(studio, app)
    expected = [
        f"{standalone['sha256']}  hap/{SIGNED_HAP}",
        f"{report['sha256']}  app/{SIGNED_APP}",
    ]
    checksums = (directory / 'SHA256SUMS').read_text(encoding='ascii').splitlines()
    if sorted(checksums) != sorted(expected):
        raise ValueError('SHA256SUMS does not match the signed HAP and App Pack')
    compare_code(standalone, report)
    if verify_signature(studio, hap) != 'debug':
        raise ValueError('Expected a development signing profile')

    destination = ROOT / 'ohos/build/outputs/default' / SIGNED_APP
    report['devEcoUploadFile'] = destination.relative_to(ROOT).as_posix()
    report['hapSha256'] = standalone['sha256']
    report['profile'] = 'debug'
    if destination.exists():
        previous = hashlib.sha256(destination.read_bytes()).hexdigest()
        if previous == report['sha256']:
            return report
        backup = ROOT / 'build/ohos/previous' / previous / SIGNED_APP
        copy_verified(destination, backup, previous)
        report['previousFile'] = backup.relative_to(ROOT).as_posix()
    copy_verified(app, destination, report['sha256'])
    return report


def build_environment(studio):
    env = os.environ.copy()
    tools = ['bin', 'tool/node']
    env['PATH'] = os.pathsep.join([str(studio / path) for path in tools] + [env['PATH']])
    env['DEVECO_SDK_HOME'] = env['HOS_SDK_HOME'] = str(studio / 'sdk')
    for key, name in [('PUB_CACHE', 'pub-cache'), ('HVIGOR_USER_HOME', 'hvigor-home'),
                      ('npm_config_cache', 'npm-cache'), ('USERPROFILE', 'ohpm-home'),
                      ('TMP', 'temp'), ('TEMP', 'temp')]:
        path = CACHE / name
        path.mkdir(parents=True, exist_ok=True)
        env[key] = str(path)
    return env


@contextmanager
def build_lock():
    import msvcrt

    # Closing the handle releases the Windows byte-range lock, also on failure.
    with (CACHE / 'reelo-hap.lock').open('a+b') as lock:
        lock.seek(0)
        try:
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        except OSError as error:
            raise ValueError('Another Reelo HAP build is running in this checkout') from error
        yield


@contextmanager
def build_workspace():
    # ArkTS cache filenames can exceed MAX_PATH. Use the extended Windows
    # path for Python cleanup and a normal path for Flutter and Hvigor.
    parent = str(CACHE.resolve())
    if os.name == 'nt':
        if parent.startswith('\\\\'):
            parent = '\\\\?\\UNC\\' + parent[2:]
        else:
            parent = '\\\\?\\' + parent
    with tempfile.TemporaryDirectory(dir=parent, prefix='hap-') as directory:
        yield CACHE / Path(directory).name


def stage_sources(work):
    # The pinned Flutter fork rewrites host configuration during pub get.
    # Keep every Flutter and Hvigor invocation inside the same private copy.
    for name in ('pubspec.yaml', 'pubspec.lock', '.metadata', 'analysis_options.yaml'):
        if (ROOT / name).is_file():
            shutil.copyfile(ROOT / name, work / name)
    for name in ('lib', 'assets'):
        shutil.copytree(ROOT / name, work / name)
    ignore = shutil.ignore_patterns(
        '.sign', '.idea', '.hvigor', '.omx', '.preview', '.cxx', '.test', 'build',
        'node_modules', 'oh_modules', 'local.properties', 'package.json', 'package-lock.json',
        'oh-package-lock.json5', 'GeneratedPluginRegistrant.ets', 'flutter_assets',
        'libapp.so', 'libflutter.so', 'libvmservice_snapshot.so', '*.p12', '*.p7b', '*.cer',
    )
    shutil.copytree(ROOT / 'ohos', work / 'ohos', ignore=ignore)


def build_hap(studio, sdk, signed, offline, work, app_pack=False, playback_trace=False):
    pinned = read_json(ROOT / 'toolchain.json')
    version = read_json(sdk / 'bin/cache/flutter.version.json')
    if (version['frameworkRevision'] != pinned['flutter']['revision'] or
            version['flutterVersion'] != pinned['flutter']['version'] or
            version['dartSdkVersion'] != pinned['dart']['version']):
        raise ValueError('Run flutter --version using the pinned SDK in toolchain.json')
    signing = ROOT / 'ohos/.sign'
    if signed and not (signing / 'sign-config.json5').is_file():
        raise ValueError('Configure default signing in DevEco under ohos/.sign first')
    stage_sources(work)
    host = work / 'ohos'
    if not signed:
        profile = host / 'build-profile.json5'
        config = read_json(profile)
        for product in config['app']['products']:
            product.pop('signingConfig', None)
        profile.write_text(json.dumps(config), encoding='utf-8')
    env = build_environment(studio)
    pub = [sdk / 'bin/flutter.bat', 'pub', 'get', '--enforce-lockfile']
    if offline:
        pub.append('--offline')
    subprocess.run(pub, cwd=work, env=env, check=True)

    # Match the pinned fork's installHvigorPlugin and updateLocalProperties.
    # Invoking Hvigor directly permits the SDK signing service in --daemon mode.
    app = read_json(host / 'AppScope/app.json5')['app']
    local = host / 'local.properties'
    settings = {
        'hwsdk.dir': (studio / 'sdk').as_posix(),
        'flutter.sdk': sdk.as_posix(),
        'flutter.versionName': app['versionName'],
        'flutter.versionCode': app['versionCode'],
    }
    lines = local.read_text(encoding='utf-8').splitlines() if local.exists() else []
    lines = [line for line in lines if line.partition('=')[0].strip() not in settings]
    lines.extend(f'{key}={value}' for key, value in settings.items())
    local.write_text('\n'.join(lines) + '\n', encoding='utf-8')
    plugin = sdk / 'packages/flutter_tools/hvigor'
    manifest = host / 'package.json'
    source = ROOT / 'ohos/package.json'
    package = read_json(source) if source.exists() else {}
    package.setdefault('dependencies', {})['flutter-hvigor-plugin'] = f'file:{plugin}'
    manifest.write_text(json.dumps(package), encoding='utf-8')
    subprocess.run([studio / 'tool/node/npm.cmd', 'install', '--no-audit', '--no-fund'],
                   cwd=host, env=env, check=True)
    if not signed:
        return assemble_artifact(studio, host, env, False, app_pack, playback_trace)
    # Reference DevEco's private config without duplicating signing material.
    link = host / '.sign'
    junction(studio, signing, link)
    try:
        return assemble_artifact(studio, host, env, True, app_pack)
    finally:
        link.rmdir()


def junction(studio, source, destination):
    subprocess.run([studio / 'tool/node/node.exe', '-e',
                    "require('node:fs').symlinkSync(process.argv[1], process.argv[2], 'junction')",
                    source, destination], check=True)


def assemble_artifact(studio, host, env, signed, app_pack, playback_trace=False):
    wrapper = studio / 'bin/hvigorw.bat'
    try:
        return run_assembly(wrapper, studio, host, env, signed, app_pack, playback_trace)
    finally:
        # The daemon holds its current directory open on Windows. Stop only
        # this temporary project's daemon before removing the workspace.
        subprocess.run([wrapper, '--stop-daemon'], cwd=host, env=env,
                       capture_output=True, check=True)


def run_assembly(wrapper, studio, host, env, signed, app_pack, playback_trace=False):
    task = 'assembleApp' if app_pack else 'assembleHap'
    command = [wrapper, task, '--daemon',
               '-p', 'product=default', '-p', 'buildMode=release',
               '-p', r'FLUTTER_TARGET=lib\main.dart', '-p', 'TARGET_PLATFORM=ohos-arm64']
    if playback_trace:
        # flutter-hvigor-plugin forwards the encoded value to --DartDefines.
        encoded = b64encode(TRACE_DEFINE.encode('utf-8')).decode('ascii')
        command.extend(['-p', f'DART_DEFINES={encoded}'])
    artifact_name = 'App Pack' if app_pack else 'ARM64 release HAP'
    print(f'Building {artifact_name}...', flush=True)
    result = subprocess.run(command, cwd=host, env=env, capture_output=True)
    output = (result.stdout + result.stderr).decode('utf-8', errors='replace')
    if result.returncode and 'EPERM' in output and 'symlink' in output:
        # Windows users without the symlink privilege can link SDK directories
        # with junctions in this project's private Hvigor workspace.
        projects = CACHE / 'hvigor-home/project_caches'
        matches = [path for path in projects.glob('*/workspace/node_modules/@ohos')
                   if str(path) in output and re.fullmatch('[0-9a-f]{32}', path.parents[2].name)]
        if len(matches) != 1:
            raise ValueError('Cannot identify the local Hvigor workspace')
        for name in ('hvigor', 'hvigor-ohos-plugin'):
            destination = matches[0] / name
            if not destination.exists():
                junction(studio, studio / 'tool/hvigor' / name, destination)
        result = subprocess.run(command, cwd=host, env=env, capture_output=True)
        output = (result.stdout + result.stderr).decode('utf-8', errors='replace')
    if result.returncode:
        if signed and os.environ.get('GITHUB_ACTIONS') == 'true':
            codes = re.findall(r'(?i)error(?: code)?[: ]+(\d{5,10})\b', output)
            categories = ('keystore', 'profile', 'certificate', 'decrypt', 'signing',
                          'password', 'material', 'daemon', 'connection', 'timeout', 'java')
            matches = [category for category in categories if category in output.lower()]
            diagnostic = ', '.join(dict.fromkeys(codes + matches)) or 'unknown error'
            raise ValueError(f'{task} failed. Check the development profile and toolchain. {diagnostic}')
        detail = output.strip()[-2400:]
        raise ValueError(f'{task} failed. Check the Flutter SDK, local dependencies and signing configuration. {detail}')
    if app_pack:
        output_dir = host / 'build/outputs/default'
        suffix = 'signed' if signed else 'unsigned'
        packages = list(output_dir.glob(f'*-{suffix}.app'))
        if len(packages) != 1:
            names = ', '.join(package.name for package in packages) or 'none'
            raise ValueError(f'Expected one {suffix} App Pack output, found {names}')
        return packages[0]
    name = 'entry-default-signed.hap' if signed else 'entry-default-unsigned.hap'
    return host / 'entry/build/default/outputs/default' / name


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--studio', type=Path, default=os.environ.get('DEVECO_STUDIO_HOME'))
    parser.add_argument('--flutter', type=Path, default=os.environ.get('FLUTTER_ROOT'))
    parser.add_argument('--offline', action='store_true', help='Restore from the local Pub cache')
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--verify', type=Path, metavar='SIGNED_HAP')
    mode.add_argument('--verify-app-pack', type=Path, metavar='SIGNED_APP')
    mode.add_argument('--stage-testing-only', type=Path, metavar='SIGNED_ARTIFACT_DIR',
                      help='Verify a downloaded signed pair and place the App Pack in DevEco outputs.')
    mode.add_argument('--unsigned', action='store_true',
                      help='Build without the local DevEco signing directory.')
    parser.add_argument('--playback-trace', action='store_true',
                        help='Enable playback diagnostics in an unsigned HAP.')
    parser.add_argument('--app-pack', action='store_true',
                        help='Build a HarmonyOS App Pack.')
    parser.add_argument('--compare-hap', type=Path,
                        help='Require the App Pack to contain the same ARM64 app as this HAP.')
    parser.add_argument('--verify-report', type=Path, metavar='HAP',
                        help='Print the artifact report for an existing HAP without rebuilding or DevEco.')
    args = parser.parse_args()
    if args.playback_trace and (not args.unsigned or args.app_pack):
        parser.error('--playback-trace requires an unsigned HAP build')
    if args.compare_hap and not (args.app_pack or args.verify_app_pack):
        parser.error('--compare-hap requires an App Pack')
    if args.verify_report and (args.app_pack or args.compare_hap or args.offline or args.unsigned):
        parser.error('--verify-report only inspects an existing HAP')
    verifying = args.verify or args.verify_app_pack or args.stage_testing_only
    if args.stage_testing_only and (args.app_pack or args.offline):
        parser.error('--app-pack and --offline are build options')
    if args.verify_report:
        hap = args.verify_report.resolve()
        CACHE.mkdir(exist_ok=True)
        report = check_artifact(hap)
        print(json.dumps(report, indent=2))
        return
    if not args.studio or (not verifying and not args.flutter):
        parser.error('Specify --studio and, for a build, --flutter')
    if not verifying and os.environ.get('GITHUB_ACTIONS') != 'true':
        parser.error('Build via GitHub Actions > Reelo build > Run workflow')
    CACHE.mkdir(exist_ok=True)
    studio = args.studio.resolve()
    if args.stage_testing_only:
        with build_lock():
            report = stage_testing_only(studio, args.stage_testing_only.resolve())
        print(json.dumps(report, indent=2))
        return
    if verifying:
        verify_and_export(studio, args, verifying.resolve())
        return
    with build_lock(), build_workspace() as work:
        artifact = build_hap(studio, args.flutter.resolve(), not args.unsigned,
                             args.offline, work, args.app_pack, args.playback_trace)
        verify_and_export(studio, args, artifact)


def verify_and_export(studio, args, hap):
    app_pack = args.app_pack or bool(args.verify_app_pack)
    is_verification = bool(args.verify or args.verify_app_pack)
    report = verify_app_pack(studio, hap) if app_pack else check_artifact(hap)
    if not app_pack and args.unsigned and report['traceEnabled'] != args.playback_trace:
        raise ValueError('Compiled playback trace mode differs from the requested HAP build')
    if app_pack and args.compare_hap:
        compare_code(check_artifact(args.compare_hap), report)
    if not app_pack and not args.unsigned:
        report['profile'] = verify_signature(studio, hap)
        if not is_verification and report['profile'] != 'debug':
            raise ValueError('Expected a development signing profile')
    if not is_verification:
        suffix = 'unsigned' if args.unsigned else 'signed'
        artifact_name = f'reelo-default-{suffix}.app' if app_pack else hap.name
        if app_pack:
            destinations = [
                ROOT / 'build/ohos/app' / artifact_name,
                ROOT / 'ohos/build/outputs/default' / artifact_name,
            ]
        else:
            destinations = [ROOT / 'build/ohos/hap' / artifact_name]
        for destination in destinations:
            copy_verified(hap, destination, report['sha256'])
        report['file'] = destinations[0].relative_to(ROOT).as_posix()
        if app_pack:
            report['devEcoUploadFile'] = destinations[1].relative_to(ROOT).as_posix()
        toolchain = read_json(ROOT / 'toolchain.json')
        if args.unsigned and not app_pack:
            write_provenance(destinations[0], report, os.environ['GITHUB_RUN_ID'],
                             os.environ['GITHUB_SHA'], toolchain,
                             destinations[0].with_name('provenance.json'))
        report['flutter'] = toolchain['flutter']['revision']
        report['signing'] = suffix
    print(json.dumps(report, indent=2))


if __name__ == '__main__':
    try:
        main()
    except (BadZipFile, KeyError, OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f'Reelo HAP: {error}')
