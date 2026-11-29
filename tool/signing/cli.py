#!/usr/bin/env python3
"""Command line entry point of the signing tooling, used by the release workflows.

  authorized         print the fingerprints a verifier may accept for a purpose
  verify-android     apksigner + independent cross-check of one or more APKs
  verify-android-zip find the APK inside Android FULL bundle volume(s) and check
                     it is the very APK that was verified

Run from the repository root:  python3 tool/signing/cli.py <command> ...

Which keys are accepted is decided by keys/keyring.json. SIGNING_ENVIRONMENT
selects the environment (default "production"). In "test" runs on forks, extra
throw-away fingerprints can be given with SIGNING_TEST_FINGERPRINTS_<PURPOSE>
(comma separated, PURPOSE upper-case with '-' as '_'); they are ignored in
production, so a test key can never authorize a production build.
"""
from __future__ import annotations

import argparse
import glob
import hashlib
import os
import shutil
import sys
import tempfile
import zipfile
from datetime import date
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from signing.android.apk_signer_certs import ApkFormatError, signer_fingerprints  # noqa: E402
from signing.common.keyring import authorized_fingerprints, load_keyring  # noqa: E402
from signing.common.provider import SigningError, normalize_fingerprint  # noqa: E402
from signing.providers.existing_keystore import ExistingKeystoreProvider  # noqa: E402


def environment() -> str:
    value = os.environ.get("SIGNING_ENVIRONMENT", "production").strip() or "production"
    if value not in ("production", "test"):
        raise SigningError(f"SIGNING_ENVIRONMENT must be production or test, got {value!r}")
    return value


def authorized(purpose: str, today: date | None = None, env: dict | None = None) -> set[str]:
    env = os.environ if env is None else env
    selected = (env.get("SIGNING_ENVIRONMENT", "production").strip() or "production")
    if selected not in ("production", "test"):
        raise SigningError(f"SIGNING_ENVIRONMENT must be production or test, got {selected!r}")
    keyring = load_keyring()
    environments = ("production",) if selected == "production" else ("production", "test")
    result = authorized_fingerprints(keyring, purpose, today or date.today(), environments)
    if selected == "test":
        extra = env.get("SIGNING_TEST_FINGERPRINTS_" + purpose.upper().replace("-", "_"), "")
        result |= {normalize_fingerprint(p) for p in extra.split(",") if p.strip()}
    return result


def find_apksigner(explicit: str | None = None) -> str:
    candidates = [explicit, os.environ.get("APKSIGNER")]
    root = os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME")
    if root:
        names = ("apksigner.bat", "apksigner") if os.name == "nt" else ("apksigner",)
        for tools in sorted(glob.glob(os.path.join(root, "build-tools", "*")), reverse=True):
            candidates += [os.path.join(tools, n) for n in names]
    for candidate in candidates:
        if candidate and os.path.exists(candidate):
            return candidate
    raise SigningError("apksigner not found: set ANDROID_SDK_ROOT, APKSIGNER or --apksigner")


def sha256_file(path: str | Path) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def verify_apk(path: Path, accepted: set[str], apksigner: str) -> str:
    """apksigner (full verification) AND the independent certificate read must agree
    on an authorized signer. Returns the signer's SHA-256."""
    provider = ExistingKeystoreProvider(
        {"authorizedFingerprints": sorted(accepted), "apksigner": apksigner}
    )
    identity = provider.verify(path)
    try:
        independent = set(signer_fingerprints(path))
    except ApkFormatError as error:
        raise SigningError(f"{path.name}: {error}") from error
    if independent != {identity.fingerprint}:
        raise SigningError(
            f"{path.name}: apksigner and the signing block disagree "
            f"({identity.fingerprint} vs {sorted(independent)})"
        )
    return identity.fingerprint


def cmd_authorized(args: argparse.Namespace) -> int:
    fingerprints = authorized(args.purpose)
    if args.require and not fingerprints:
        print(
            f"::error::no authorized {args.purpose} signing key in the {environment()} keyring",
            file=sys.stderr,
        )
        return 1
    for fingerprint in sorted(fingerprints):
        print(fingerprint)
    return 0


def cmd_verify_android(args: argparse.Namespace) -> int:
    accepted = authorized("android")
    apksigner = find_apksigner(args.apksigner)
    failed = False
    for path in args.apk:
        try:
            fingerprint = verify_apk(Path(path), accepted, apksigner)
            print(f"OK   {path}  signer SHA-256 {fingerprint}")
        except SigningError as error:
            failed = True
            print(f"::error::{error}")
    return 1 if failed else 0


def cmd_verify_android_zip(args: argparse.Namespace) -> int:
    accepted = authorized("android")
    apksigner = find_apksigner(args.apksigner)
    expected = args.apk_sha256.lower()
    found = 0
    for volume in args.zip:
        with zipfile.ZipFile(volume) as archive:
            for info in archive.infolist():
                if not info.filename.lower().endswith(".apk"):
                    continue
                found += 1
                scratch = Path(args.workdir)
                scratch.mkdir(parents=True, exist_ok=True)
                with tempfile.TemporaryDirectory(dir=scratch) as temporary:
                    target = Path(temporary) / Path(info.filename).name
                    with archive.open(info) as source, target.open("wb") as sink:
                        shutil.copyfileobj(source, sink)
                    actual = sha256_file(target)
                    if actual != expected:
                        print(f"::error::{volume}: {info.filename} is not the verified APK ({actual} != {expected})")
                        return 1
                    try:
                        verify_apk(target, accepted, apksigner)
                    except SigningError as error:
                        print(f"::error::{error}")
                        return 1
                print(f"OK   {volume}: {info.filename} is the verified, authorized-signer APK")
    if found == 0:
        print("::error::no APK found in the Android bundle")
        return 1
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("authorized", help="print accepted fingerprints for a purpose")
    p.add_argument("--purpose", required=True)
    p.add_argument("--require", action="store_true", help="fail when there is none")
    p.set_defaults(func=cmd_authorized)

    p = sub.add_parser("verify-android")
    p.add_argument("--apk", nargs="+", required=True)
    p.add_argument("--apksigner")
    p.set_defaults(func=cmd_verify_android)

    p = sub.add_parser("verify-android-zip")
    p.add_argument("--zip", nargs="+", required=True)
    p.add_argument("--apk-sha256", required=True)
    p.add_argument("--apksigner")
    p.add_argument("--workdir", default=".signing-verify-tmp")
    p.set_defaults(func=cmd_verify_android_zip)

    args = parser.parse_args(argv)
    try:
        return args.func(args)
    except SigningError as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
