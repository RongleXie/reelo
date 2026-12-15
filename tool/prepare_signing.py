"""Restore a portable DevEco development profile in the temporary Actions checkout."""

from base64 import b64decode
import json
import os
from pathlib import Path
import sys


def restore_signing(payload, destination):
    config = json.loads(b64decode(payload, validate=True))
    profile, = config['signingConfigs']
    if profile['name'] != 'default' or profile['type'] != 'HarmonyOS':
        raise ValueError('Expected a default HarmonyOS signing profile')
    material = profile['material']
    destination.mkdir()
    for field, filename in [('certpath', 'development.cer'), ('profile', 'development.p7b'),
                            ('storeFile', 'development.p12')]:
        binary = b64decode(material[field], validate=True)
        if not binary:
            raise ValueError('Empty signing file')
        path = destination / filename
        path.write_bytes(binary)
        material[field] = path.resolve().as_posix()
    (destination / 'sign-config.json5').write_text(json.dumps(config), encoding='utf-8')


if __name__ == '__main__':
    if (os.environ.get('GITHUB_ACTIONS') != 'true' or
            os.environ.get('GITHUB_EVENT_NAME') != 'workflow_dispatch' or
            os.environ.get('GITHUB_REF') != 'refs/heads/main'):
        sys.exit('Use the manual development signing workflow on main')
    try:
        restore_signing(os.environ['REELO_DEVELOPMENT_SIGNING'], Path('ohos/.sign'))
    except (KeyError, TypeError, ValueError, OSError):
        sys.exit('Unable to restore the Reelo development profile')
