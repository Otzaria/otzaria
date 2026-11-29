"""Which Android signing identity belongs to which kind of artifact.

Android has two different keys behind one app:

  * the APK signing key: signs the APK Otzaria publishes itself (GitHub Releases, the FULL
    bundle). Devices verify THIS key when the APK is installed or updated;
  * the Play upload key: signs the AAB uploaded to Google Play. Google verifies it at upload
    and then re-signs what it delivers with the Play App Signing key, which devices see for
    Play installs. That key is held by Google and never reaches this repository.

In Otzaria both flavors (`direct` and `play`) use the same Gradle `signingConfigs.release`, fed
by the same ANDROID_KEYSTORE_* secrets, so the APK key and the upload key are the same key
(proof: android/app/build.gradle and the identical secrets in build_android and
deploy-google-play.yml). What the Play App Signing key is can only be read in the Play Console.

keyring.json stays backwards compatible: an entry may carry the OPTIONAL list `artifacts`,
any of `apk`, `aab-upload`, `play-app-signing`. When it is absent, an `android` entry means
`apk` and `aab-upload` (exactly how the existing production entry behaves). An entry
restricted to `play-app-signing` is never accepted for a GitHub APK or an uploaded AAB.
"""
from __future__ import annotations

from datetime import date
from typing import Any, Mapping

from ..common.keyring import authorized_fingerprints, load_keyring
from ..common.provider import SigningError, normalize_fingerprint

ARTIFACTS = ("apk", "aab-upload", "play-app-signing")
DEFAULT_ARTIFACTS = ("apk", "aab-upload")


def entry_artifacts(key: Mapping[str, Any]) -> tuple[str, ...]:
    """The artifact kinds a keyring entry is meant for (validated; default for old entries)."""
    declared = key.get("artifacts")
    if declared is None:
        return DEFAULT_ARTIFACTS
    if not isinstance(declared, list) or not declared or any(a not in ARTIFACTS for a in declared):
        raise SigningError(
            f"{key.get('id')}: artifacts must be a non-empty list of {ARTIFACTS}, got {declared!r}"
        )
    return tuple(declared)


def keyring_for_artifact(keyring: Mapping[str, Any], artifact: str) -> dict[str, Any]:
    """A copy of the keyring that holds only the android entries meant for `artifact`."""
    if artifact not in ARTIFACTS:
        raise SigningError(f"unknown Android artifact kind {artifact!r}; expected one of {ARTIFACTS}")
    keys = [k for k in keyring.get("keys", []) if k.get("purpose") == "android" and artifact in entry_artifacts(k)]
    return {**keyring, "keys": keys}


def authorized_android(
    artifact: str,
    today: date | None = None,
    env: Mapping[str, str] | None = None,
    keyring: Mapping[str, Any] | None = None,
) -> set[str]:
    """Fingerprints accepted for `artifact` ("apk", "aab-upload", "play-app-signing").

    Same environment rules as signing.cli.authorized: production only by default; in a `test`
    run (SIGNING_ENVIRONMENT=test) the test-environment entries and the throw-away fingerprints
    of SIGNING_TEST_FINGERPRINTS_ANDROID (and ..._ANDROID_AAB for an AAB) are added, so a test
    key can never authorize a production build."""
    import os

    env = os.environ if env is None else env
    selected = (env.get("SIGNING_ENVIRONMENT", "production").strip() or "production")
    if selected not in ("production", "test"):
        raise SigningError(f"SIGNING_ENVIRONMENT must be production or test, got {selected!r}")
    scoped = keyring_for_artifact(keyring if keyring is not None else load_keyring(), artifact)
    environments = ("production",) if selected == "production" else ("production", "test")
    result = authorized_fingerprints(scoped, "android", today or date.today(), environments)
    if selected == "test":
        names = ["SIGNING_TEST_FINGERPRINTS_ANDROID"]
        if artifact == "aab-upload":
            names.append("SIGNING_TEST_FINGERPRINTS_ANDROID_AAB")
        for name in names:
            result |= {normalize_fingerprint(p) for p in env.get(name, "").split(",") if p.strip()}
    return result
