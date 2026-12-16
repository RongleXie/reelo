"""Sign an already built unsigned Reelo HAP without invoking Hvigor."""

import argparse
from base64 import b64decode
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

if __package__:
    from . import reelo_hap
    from .prepare_signing import restore_signing
else:
    import reelo_hap
    from prepare_signing import restore_signing

COMPONENT = bytes((49, 243, 9, 115, 214, 175, 91, 184, 211, 190, 177, 88, 101, 131, 192, 119))
MATERIAL_DIRS = ('fd', 'ac', 'ce')


def _xor(left, right):
    if len(left) != 16 or len(right) != 16:
        raise ValueError('DevEco signing material components must be 16 bytes')
    return bytes(a ^ b for a, b in zip(left, right))


def _node_decrypt_bytes(node, work_key, encoded):
    if len(encoded) < 32:
        raise ValueError('DevEco password material is invalid')
    script = r'''
const crypto = require('crypto');
const workKey = Buffer.from(process.argv[1], 'hex');
const data = Buffer.from(process.argv[2], 'hex');
const size = (255 & data[0]) << 24 | (255 & data[1]) << 16 | (255 & data[2]) << 8 | 255 & data[3];
const ivLength = data.length - 4 - size;
const iv = data.subarray(4, 4 + ivLength);
const decipher = crypto.createDecipheriv('aes-128-gcm', workKey, iv);
decipher.setAuthTag(data.subarray(data.length - 16));
const plain = Buffer.concat([
  decipher.update(data.subarray(4 + ivLength, data.length - 16)),
  decipher.final(),
]);
process.stdout.write(plain.toString('base64'));
'''
    result = subprocess.run(
        [str(node), '-e', script, work_key.hex(), encoded.hex()],
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode:
        raise ValueError('DevEco password decryption failed')
    return b64decode(result.stdout.strip(), validate=True)


def _sole_file(directory):
    directory = Path(directory)
    entries = sorted(entry for entry in directory.iterdir() if entry.name != '.DS_Store')
    if len(entries) != 1 or not entries[0].is_file():
        raise ValueError(f'DevEco material directory must contain one file: {directory}')
    return entries[0].read_bytes()


def decrypt_work_key(material_root):
    material = Path(material_root) / 'material'
    fd_dir = material / MATERIAL_DIRS[0]
    fd_entries = sorted(entry for entry in fd_dir.iterdir() if entry.name != '.DS_Store')
    if len(fd_entries) != 3:
        raise ValueError('DevEco fd material must contain three components')
    parts = [_sole_file(entry) for entry in fd_entries] + [COMPONENT]
    mixed = parts[0]
    for part in parts[1:]:
        mixed = _xor(mixed, part)
    salt = _sole_file(material / MATERIAL_DIRS[1])
    work_material = _sole_file(material / MATERIAL_DIRS[2])
    root_key = hashlib.pbkdf2_hmac(
        'sha256', mixed.decode('utf-8', errors='replace').encode('utf-8'), salt, 10000, 16,
    )
    node = shutil.which('node')
    if node is None:
        raise ValueError('Node.js is required to decrypt DevEco signing passwords')
    return _node_decrypt_bytes(node, root_key, work_material), node


def load_passwords(signing_dir, material):
    work_key, node = decrypt_work_key(signing_dir)
    store_password = _node_decrypt_bytes(
        node, work_key, bytes.fromhex(material['storePassword'])
    ).decode('utf-8')
    key_password = _node_decrypt_bytes(
        node, work_key, bytes.fromhex(material['keyPassword'])
    ).decode('utf-8')
    return store_password, key_password


def build_sign_command(studio, material, store_password, key_password, source_hap, destination):
    compatible_sdk = reelo_hap.read_json(reelo_hap.ROOT / 'toolchain.json')['ohos'][
        'compatibleSdkVersion'
    ]
    match = re.search(r'\((\d+)\)$', compatible_sdk)
    if not match:
        raise ValueError('Cannot derive compatible API version from toolchain.json')
    java, jar = reelo_hap.signing_tool(studio)
    return [
        str(java), '-jar', str(jar),
        'sign-app', '-mode', 'localSign',
        '-keyAlias', material['keyAlias'],
        '-keyPwd', key_password,
        '-appCertFile', str(Path(material['certpath'])),
        '-profileFile', str(Path(material['profile'])),
        '-inFile', str(source_hap),
        '-signAlg', material['signAlg'],
        '-keystoreFile', str(Path(material['storeFile'])),
        '-keystorePwd', store_password,
        '-outFile', str(destination),
        '-signCode', '1',
        '-compatibleVersion', match.group(1),
    ]


def diagnostic(output):
    text = output or ''
    codes = re.findall(r'(?i)error(?: code)?[:\s]+(\d{5,10})\b', text)
    categories = (
        'keystore', 'profile', 'certificate', 'decrypt', 'signing',
        'password', 'material', 'compatible', 'java',
    )
    matches = [item for item in categories if item in text.lower()]
    return ', '.join(dict.fromkeys(codes + matches)) or 'unknown error'


def sign_unsigned_hap(studio, payload, source_hap, destination, expected_sha256=None):
    source_hap = Path(source_hap)
    destination = Path(destination)
    before = reelo_hap.check_artifact(source_hap)
    if expected_sha256 and before['sha256'] != expected_sha256.lower():
        raise ValueError('Unsigned HAP digest does not match provenance')
    reelo_hap.CACHE.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=reelo_hap.CACHE) as directory:
        signing_dir = Path(directory) / '.sign'
        restore_signing(payload, signing_dir)
        config = reelo_hap.read_json(signing_dir / 'sign-config.json5')
        profile, = config['signingConfigs']
        material = profile['material']
        store_password, key_password = load_passwords(signing_dir, material)
        destination.parent.mkdir(parents=True, exist_ok=True)
        command = build_sign_command(
            studio, material, store_password, key_password,
            source_hap.resolve(), destination.resolve(),
        )
        result = subprocess.run(command, cwd=directory, capture_output=True)
        output = (result.stdout + result.stderr).decode('utf-8', errors='replace')
        if result.returncode or not destination.is_file() or not destination.stat().st_size:
            raise ValueError(
                'Unable to sign the unsigned HAP. Check the development profile and toolchain. '
                + diagnostic(output)
            )
        signed = reelo_hap.check_artifact(destination)
        if signed['sha256'] == before['sha256']:
            raise ValueError('Signed HAP is identical to the unsigned HAP')
        for key in reelo_hap.CODE_ENTRIES:
            if signed[key] != before[key]:
                raise ValueError(f'Signing changed packaged code: {key}')
        profile_type = reelo_hap.verify_signature(studio, destination)
        if profile_type != 'debug':
            raise ValueError('Expected a development signing profile')
        return {
            'source': before,
            'signed': signed,
            'profile': profile_type,
            'file': destination.name,
        }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--studio', type=Path, default=os.environ.get('DEVECO_STUDIO_HOME'))
    parser.add_argument('--input', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--expected-sha256')
    args = parser.parse_args()
    if not args.studio:
        parser.error('Specify --studio')
    if os.environ.get('GITHUB_ACTIONS') != 'true':
        parser.error('Sign via the private Reelo signing workflow')
    payload = os.environ.get('REELO_DEVELOPMENT_SIGNING')
    if not payload:
        sys.exit('REELO_DEVELOPMENT_SIGNING is not configured')
    try:
        report = sign_unsigned_hap(
            args.studio.resolve(), payload, args.input.resolve(), args.output.resolve(),
            args.expected_sha256,
        )
    except (KeyError, TypeError, ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f'Reelo HAP signing: {error}')
    print(json.dumps(report, indent=2))


if __name__ == '__main__':
    main()
