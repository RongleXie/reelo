import hashlib
import json
import sys
from pathlib import Path


PROJECT_ROOT = Path(__file__).resolve().parents[1]
MANIFEST_PATH = PROJECT_ROOT / "assets" / "demo" / "MEDIA-LICENSE.json"
ARTWORK_MANIFEST_PATH = PROJECT_ROOT / "assets" / "artwork" / "sources.json"


def verified_digests(*, verbose: bool = False) -> dict[str, str]:
    digests = {}

    manifest_bytes = MANIFEST_PATH.read_bytes()
    manifest = json.loads(manifest_bytes)
    if manifest.get("schemaVersion") != 1:
        raise ValueError("unsupported media license manifest version")
    if not manifest.get("rightsStatement", "").strip():
        raise ValueError("media rights statement is missing")

    assets = manifest.get("assets")
    if not isinstance(assets, list) or not assets:
        raise ValueError("media license manifest has no assets")

    asset_ids = set()
    for asset in assets:
        asset_id = asset.get("assetId")
        relative_path = asset.get("path")
        expected_digest = asset.get("sha256")
        if not isinstance(asset_id, str) or not asset_id.strip():
            raise ValueError("an asset is missing its stable ID")
        if asset_id in asset_ids:
            raise ValueError(f"duplicate asset ID: {asset_id}")
        asset_ids.add(asset_id)
        if asset.get("redistributable") is not True:
            raise ValueError(f"asset is not approved for redistribution: {asset_id}")
        if not isinstance(relative_path, str) or not relative_path.strip():
            raise ValueError(f"asset path is missing: {asset_id}")
        if Path(relative_path).is_absolute() or ".." in Path(relative_path).parts:
            raise ValueError(f"asset path escapes the project: {asset_id}")
        if not isinstance(expected_digest, str) or len(expected_digest) != 64:
            raise ValueError(f"asset SHA-256 is invalid: {asset_id}")

        asset_path = (PROJECT_ROOT / relative_path).resolve()
        try:
            asset_path.relative_to(PROJECT_ROOT)
        except ValueError as error:
            raise ValueError(f"asset path escapes the project: {asset_id}") from error
        if not asset_path.is_file():
            raise ValueError(f"asset file is missing: {asset_id}")
        # Several episode records can reference the same synthetic clip.
        if relative_path not in digests:
            digests[relative_path] = hashlib.sha256(asset_path.read_bytes()).hexdigest()
        if digests[relative_path] != expected_digest.lower():
            raise ValueError(f"asset SHA-256 mismatch: {asset_id}")

    artwork_bytes = ARTWORK_MANIFEST_PATH.read_bytes()
    artwork_manifest = json.loads(artwork_bytes)
    if artwork_manifest.get("license") != "Pexels License":
        raise ValueError("artwork license is missing")
    if not artwork_manifest.get("license_evidence") or not artwork_manifest.get("usage_notes"):
        raise ValueError("artwork license evidence or usage notes are missing")

    artwork = artwork_manifest.get("images")
    if not isinstance(artwork, list) or not artwork:
        raise ValueError("artwork source manifest has no images")

    artwork_paths = set()
    for image in artwork:
        relative_path = image.get("file")
        if not isinstance(relative_path, str) or not relative_path.strip():
            raise ValueError("artwork path is missing")
        relative = Path(relative_path)
        if relative.is_absolute() or ".." in relative.parts:
            raise ValueError(f"artwork path escapes the project: {relative_path}")
        if relative_path in artwork_paths:
            raise ValueError(f"duplicate artwork path: {relative_path}")
        artwork_paths.add(relative_path)
        if not image.get("source") or image.get("provider") != "Pexels":
            raise ValueError(f"artwork source is missing: {relative_path}")
        expected_digest = image.get("sha256")
        if not isinstance(expected_digest, str) or len(expected_digest) != 64:
            raise ValueError(f"artwork SHA-256 is invalid: {relative_path}")

        image_path = (PROJECT_ROOT / relative).resolve()
        try:
            image_path.relative_to(PROJECT_ROOT)
        except ValueError as error:
            raise ValueError(f"artwork path escapes the project: {relative_path}") from error
        if not image_path.is_file():
            raise ValueError(f"artwork file is missing: {relative_path}")
        actual_digest = hashlib.sha256(image_path.read_bytes()).hexdigest()
        if actual_digest != expected_digest.lower():
            raise ValueError(f"artwork SHA-256 mismatch: {relative_path}")

        digests[relative_path] = actual_digest

    digests[MANIFEST_PATH.relative_to(PROJECT_ROOT).as_posix()] = hashlib.sha256(manifest_bytes).hexdigest()
    digests[ARTWORK_MANIFEST_PATH.relative_to(PROJECT_ROOT).as_posix()] = hashlib.sha256(artwork_bytes).hexdigest()
    if verbose:
        print(f"Verified {len(assets)} offline demo media records and file digests.")
        print(f"Verified {len(artwork)} artwork source records and file digests.")
    return digests


if __name__ == "__main__":
    try:
        verified_digests(verbose=True)
    except (OSError, ValueError, json.JSONDecodeError) as error:
        print(f"Offline media verification failed: {error}", file=sys.stderr)
        sys.exit(1)
