"""Match measured SDK identity to the reviewed application manifest."""

import hashlib
import json
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[2]
SDK_INPUTS = (".github/otzaria-sdk.json", "tool/ci/flutter_sdk_identity.py")
SDK_FIELDS = ("frameworkVersion", "frameworkRevision", "engineRevision", "dartSdkVersion")


def load_pin(repo=ROOT):
    path = Path(repo) / SDK_INPUTS[0]
    if path.is_symlink() or not path.is_file():
        raise ValueError("The SDK manifest must be a regular repository file")
    pin = json.loads(path.read_text(encoding="utf-8-sig"))
    if (not isinstance(pin, dict) or type(pin.get("schemaVersion")) is not int
            or pin["schemaVersion"] != 1 or pin.get("status") != "verified"
            or pin.get("repository") != "https://github.com/palmoni5/flutter.git"):
        raise ValueError("A verified palmoni5 Flutter SDK manifest is required")
    for key in ("baseRevision", "revision", "engineRevision"):
        if not isinstance(pin.get(key), str) or not re.fullmatch(r"[0-9a-f]{40}", pin[key]):
            raise ValueError(f"The SDK manifest has no exact {key}")
    for key in ("baseVersion", "dartSdkVersion"):
        if not isinstance(pin.get(key), str) or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", pin[key]):
            raise ValueError(f"The SDK manifest has no exact {key}")
    return pin


def verify_sdk(metadata, repo=ROOT):
    pin = load_pin(repo)
    if not isinstance(metadata, dict):
        raise ValueError("Missing measured Flutter SDK metadata")
    for key, expected in (("frameworkRevision", pin["revision"]),
                          ("engineRevision", pin["engineRevision"]),
                          ("dartSdkVersion", pin["dartSdkVersion"])):
        if metadata.get(key) != expected:
            raise ValueError(f"Measured SDK {key} differs from the verified manifest")
    # Flutter derives this label from Git history. The immutable revisions above
    # are authoritative; the actual label must be retained and matched by reports.
    version = metadata.get("frameworkVersion")
    if not isinstance(version, str) or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(?:[-+][0-9A-Za-z.+-]+)?", version):
        raise ValueError("Missing or invalid measured Flutter version label")
    return {key: metadata[key] for key in SDK_FIELDS}


def read_sdk(path, repo=ROOT):
    return verify_sdk(json.loads(Path(path).read_text(encoding="utf-8-sig")), repo)


def verify_dart_version(output, repo=ROOT):
    expected = load_pin(repo)["dartSdkVersion"]
    if not re.search(rf"Dart SDK version: {re.escape(expected)}(?=\s|$)", output):
        raise ValueError("Measured Dart SDK differs from the verified manifest")


def input_hashes(repo=ROOT):
    result = {}
    for name in SDK_INPUTS:
        path = Path(repo) / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Missing regular SDK identity input: {name}")
        result[name] = hashlib.sha256(path.read_bytes()).hexdigest()
    return result
