#!/usr/bin/env python3
"""Command line entry point of the signing tooling, used by the release workflows.

  authorized         print the fingerprints a verifier may accept for a purpose
  provider           print the provider tool/signing/policy.json configures for a platform
  verify-android     apksigner + independent cross-check of one or more APKs
  verify-android-zip find the APK inside Android FULL bundle volume(s) and check
                     it is the very APK that was verified
  verify-android-aab jarsigner + independent cross-check of the Google Play upload
                     bundle (AAB: v1/JAR signature only)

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
import os
import shutil
import sys
import tempfile
import zipfile
from datetime import date
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from signing.android.aab_verify import verify_aab  # noqa: E402
from signing.android.apk_signer_certs import ApkFormatError, signer_fingerprints  # noqa: E402
from signing.android.artifacts import authorized_android  # noqa: E402
from signing.android.bundle_tools import extract_member, find_jdk_tool, uploaded_sha256  # noqa: E402
from signing.common.keyring import authorized_fingerprints, load_keyring  # noqa: E402
from signing.common.policy import load_policy  # noqa: E402
from signing.common.provider import SigningError, normalize_fingerprint, registered_providers  # noqa: E402
from signing.providers import ad_hoc, apple_developer_id  # noqa: E402,F401  (register the macOS providers)
from signing.providers.existing_keystore import ExistingKeystoreProvider  # noqa: E402
from signing.release.sums import sha256_file  # noqa: E402


def environment() -> str:
    value = os.environ.get("SIGNING_ENVIRONMENT", "production").strip() or "production"
    if value not in ("production", "test"):
        raise SigningError(f"SIGNING_ENVIRONMENT must be production or test, got {value!r}")
    return value


def authorized(
    purpose: str, today: date | None = None, env: dict | None = None, artifact: str | None = None
) -> set[str]:
    """Accepted fingerprints. `artifact` (purpose "android" only: "apk", "aab-upload",
    "play-app-signing") narrows the keyring to the entries meant for that kind of file."""
    env = os.environ if env is None else env
    if artifact is not None:
        if purpose != "android":
            raise SigningError("artifact kinds exist only for the android purpose")
        return authorized_android(artifact, today, env)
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


def cmd_provider(args: argparse.Namespace) -> int:
    """Print the provider configured for a platform in tool/signing/policy.json (the workflow reads this)."""
    entry = load_policy()["signing"].get(args.purpose.replace("-", "_"))
    if not entry:
        print(f"::error::no signing entry for {args.purpose!r} in tool/signing/policy.json", file=sys.stderr)
        return 1
    provider = entry["provider"]
    if args.require_registered and provider not in registered_providers() and provider != "self_signed":
        print(f"::error::provider {provider!r} has no implementation; registered: {registered_providers()}", file=sys.stderr)
        return 1
    print(provider)
    return 0


def cmd_verify_android(args: argparse.Namespace) -> int:
    accepted = authorized("android", artifact="apk")
    apksigner = find_apksigner(args.apksigner)
    failed = False
    for path in args.apk:
        try:
            fingerprint = verify_apk(Path(path), accepted, apksigner)
            print(f"OK   {path}  signer SHA-256 {fingerprint}")
            if args.uploaded_record:
                # The file that was verified must be byte for byte the file that went into the release.
                digest = sha256_file(path)
                recorded = uploaded_sha256(args.uploaded_record, Path(path).name)
                if not recorded:
                    raise SigningError(f"{Path(path).name} is not in the upload record: the verified file was not uploaded")
                if any(r != digest for r in recorded):
                    raise SigningError(
                        f"{Path(path).name}: the uploaded file ({recorded[0]}) is not the verified file ({digest})"
                    )
                print(f"OK   {path}  the upload record lists this exact file (sha256 {digest})")
        except SigningError as error:
            failed = True
            print(f"::error::{error}")
    return 1 if failed else 0


def cmd_verify_android_zip(args: argparse.Namespace) -> int:
    accepted = authorized("android", artifact="apk")
    apksigner = find_apksigner(args.apksigner)
    expected = args.apk_sha256.lower()
    found = 0
    scratch = Path(args.workdir)
    scratch.mkdir(parents=True, exist_ok=True)
    for volume in args.zip:
        try:
            archive = zipfile.ZipFile(volume)
        except (OSError, zipfile.BadZipFile) as error:
            print(f"::error::{volume}: not a readable zip volume ({error})")
            return 1
        with archive:
            for info in archive.infolist():
                if not info.filename.lower().endswith(".apk"):
                    continue
                found += 1
<<<<<<< upstream/dev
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
=======
                name = Path(info.filename).name
                if args.apk_name and name != args.apk_name:
                    print(f"::error::{volume}: unexpected APK {info.filename} (only {args.apk_name} belongs in the bundle)")
                    return 1
                target = scratch / name
                try:
                    actual = extract_member(archive, info, target)
                    if actual != expected:
                        print(f"::error::{volume}: {info.filename} is not the verified APK ({actual} != {expected})")
                        return 1
                    verify_apk(target, accepted, apksigner)
                except SigningError as error:
                    print(f"::error::{error}")
                    return 1
                except (OSError, zipfile.BadZipFile) as error:
                    print(f"::error::{volume}: cannot read {info.filename} ({error})")
                    return 1
                finally:
                    target.unlink(missing_ok=True)
>>>>>>> f259ec1fc
                print(f"OK   {volume}: {info.filename} is the verified, authorized-signer APK")
    if found == 0:
        print("::error::no APK found in the Android bundle")
        return 1
    return 0


def cmd_verify_android_aab(args: argparse.Namespace) -> int:
    accepted = authorized("android", artifact="aab-upload")
    jarsigner = find_jdk_tool("jarsigner", args.jarsigner)
    keytool = find_jdk_tool("keytool", args.keytool)
    bundletool = args.bundletool or os.environ.get("BUNDLETOOL_JAR")
    failed = False
    for path in args.aab:
        try:
            fingerprint = verify_aab(Path(path), accepted, jarsigner, keytool, bundletool)
            print(f"OK   {path}  upload-key SHA-256 {fingerprint}")
        except SigningError as error:
            failed = True
            print(f"::error::{error}")
    return 1 if failed else 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("authorized", help="print accepted fingerprints for a purpose")
    p.add_argument("--purpose", required=True)
    p.add_argument("--require", action="store_true", help="fail when there is none")
    p.set_defaults(func=cmd_authorized)

    p = sub.add_parser("provider", help="print the signing provider configured for a platform")
    p.add_argument("--purpose", required=True)
    p.add_argument("--require-registered", action="store_true", help="fail for a provider that has no implementation")
    p.set_defaults(func=cmd_provider)

    p = sub.add_parser("verify-android")
    p.add_argument("--apk", nargs="+", required=True)
    p.add_argument("--apksigner")
    p.add_argument("--uploaded-record", nargs="+", help="directories with uploaded-assets.json: the verified APK must be the recorded upload")
    p.set_defaults(func=cmd_verify_android)

    p = sub.add_parser("verify-android-zip")
    p.add_argument("--zip", nargs="+", required=True)
    p.add_argument("--apk-sha256", required=True)
    p.add_argument("--apksigner")
    p.add_argument("--workdir", default=".signing-verify-tmp")
    p.add_argument("--apk-name", help="the only APK file name allowed in the bundle (e.g. otzaria-android.apk)")
    p.set_defaults(func=cmd_verify_android_zip)

    p = sub.add_parser("verify-android-aab", help="verify the signature of a Google Play upload bundle")
    p.add_argument("--aab", nargs="+", required=True)
    p.add_argument("--jarsigner")
    p.add_argument("--keytool")
    p.add_argument("--bundletool", help="bundletool-all.jar: also run `bundletool validate` (or $BUNDLETOOL_JAR)")
    p.set_defaults(func=cmd_verify_android_aab)

    args = parser.parse_args(argv)
    try:
        return args.func(args)
    except SigningError as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
