"""macOS: Apple Developer ID signing plus notarization.

    *** IMPLEMENTED, NOT EXERCISED AGAINST APPLE: the project has no Apple Developer account. ***
    Everything here is covered by unit tests with fake commands (no Apple call, no real secret).

What it does, when an account exists:
  sign    tool/signing/macos/sign_app.sh with the hardened runtime and Apple's secure timestamp
  verify  tool/signing/macos/verify_app.sh (authorized leaf certificate, runtime flag, timestamp),
          then the Gatekeeper assessment and the stapled ticket
  notarize tool/signing/macos/notarize.sh (notarytool submit --wait, stapler staple)

Rules that make this provider safe to switch on:
  * validate_configuration() names every missing setting or secret and FAILS. There is no
    fallback: a missing Developer ID or notary credential never degrades to a self-signed or an
    ad-hoc signature (policy: enforcement.allowFallbackToWeakerProvider is false).
  * secrets are read from the environment by the scripts; they never appear in a command line,
    a log line or an error message of this module.
"""
from __future__ import annotations

import os
import subprocess
from pathlib import Path
from typing import Callable, Mapping, Optional, Sequence

from ..common.provider import (
    SignerIdentity,
    SigningError,
    SigningProvider,
    normalize_fingerprint,
    register_provider,
)

MACOS_DIR = Path(__file__).resolve().parent.parent / "macos"
REPO_ROOT = Path(__file__).resolve().parents[3]

SIGNING_SECRETS = ("MACOS_SIGNING_P12_BASE64", "MACOS_SIGNING_P12_PASSWORD")
NOTARY_API_KEY = ("APPLE_API_KEY_P8_BASE64", "APPLE_API_KEY_ID", "APPLE_API_ISSUER_ID")
NOTARY_APPLE_ID = ("APPLE_ID", "APPLE_APP_SPECIFIC_PASSWORD", "APPLE_TEAM_ID")

Runner = Callable[[Sequence[str], Mapping[str, str]], "subprocess.CompletedProcess[str]"]


def _run(command: Sequence[str], env: Mapping[str, str]) -> "subprocess.CompletedProcess[str]":
    return subprocess.run(list(command), capture_output=True, text=True, check=False, env=dict(env))


class AppleDeveloperIdProvider(SigningProvider):
    def __init__(
        self,
        config: Mapping[str, object],
        runner: Runner = _run,
        environ: Optional[Mapping[str, str]] = None,
    ):
        super().__init__(config)
        self._run = runner
        self._environ = dict(os.environ if environ is None else environ)
        self._initialized = False

    # --- configuration ----------------------------------------------------------------
    def _authorized(self) -> list[str]:
        raw = self.config.get("authorizedFingerprints") or []
        return [normalize_fingerprint(str(fp)) for fp in raw]  # type: ignore[union-attr]

    def _missing_settings(self) -> list[str]:
        missing: list[str] = []
        identity = str(self.config.get("identity") or "")
        if not identity.startswith("Developer ID Application:"):
            missing.append("macos.identity ('Developer ID Application: <name> (<TEAMID>)')")
        if not self.config.get("teamId"):
            missing.append("macos.teamId")
        if not self._authorized():
            missing.append("macos.authorizedFingerprints")
        missing += [name for name in SIGNING_SECRETS if not self._environ.get(name)]
        api_missing = [name for name in NOTARY_API_KEY if not self._environ.get(name)]
        id_missing = [name for name in NOTARY_APPLE_ID if not self._environ.get(name)]
        if api_missing and id_missing:
            missing.append(
                "notary credentials: either " + ", ".join(NOTARY_API_KEY) + " or " + ", ".join(NOTARY_APPLE_ID)
            )
        return missing

    def validate_configuration(self) -> None:
        missing = self._missing_settings()
        if missing:
            raise SigningError(
                "apple_developer_id is selected but not configured (missing: "
                + "; ".join(missing)
                + "). Refusing to fall back to a self-signed or ad-hoc signature: "
                "fix the configuration or change signing.macos.provider in tool/signing/policy.json explicitly."
            )

    # --- the operations -----------------------------------------------------------------
    def _env(self, **extra: str) -> dict[str, str]:
        env = dict(self._environ)
        env.update(extra)
        return env

    def _checked(self, command: Sequence[str], env: Mapping[str, str], what: str) -> "subprocess.CompletedProcess[str]":
        result = self._run(command, env)
        if result.returncode != 0:
            detail = (result.stderr or result.stdout or "").strip()[-600:]
            raise SigningError(f"{what} failed (exit {result.returncode}): {detail}")
        return result

    def initialize(self) -> None:
        self.validate_configuration()
        command = ["bash", str(MACOS_DIR / "import_identity.sh"), *self._authorized()]
        self._checked(command, self._env(), "importing the Developer ID identity")
        self._initialized = True

    def sign(self, path: Path) -> None:
        self.validate_configuration()
        entitlements = str(self.config.get("entitlements") or REPO_ROOT / "macos" / "Runner" / "Release.entitlements")
        identity = self._environ.get("MACOS_SIGNING_IDENTITY") or str(self.config["identity"])
        command = ["bash", str(MACOS_DIR / "sign_app.sh"), str(path), identity, entitlements]
        self._checked(command, self._env(MACOS_HARDENED_RUNTIME="1"), f"signing {Path(path).name}")

    def verify(self, path: Path) -> SignerIdentity:
        self.validate_configuration()
        fingerprints = self._authorized()
        command = ["bash", str(MACOS_DIR / "verify_app.sh"), str(path), *fingerprints]
        env = self._env(VERIFY_HARDENED_RUNTIME="1", VERIFY_UNIVERSAL="1")
        self._checked(command, env, f"verifying {Path(path).name}")
        if str(path).endswith(".app"):
            self._checked(["spctl", "--assess", "--type", "execute", "-vv", str(path)], env, "the Gatekeeper assessment")
        if str(path).endswith((".app", ".dmg", ".pkg")):
            self._checked(["xcrun", "stapler", "validate", str(path)], env, "the stapled notarization ticket")
        return self.get_signer_identity()

    def notarize(self, artifact: Path, staple_target: Optional[Path] = None) -> None:
        self.validate_configuration()
        command = ["bash", str(MACOS_DIR / "notarize.sh"), str(artifact)]
        if staple_target is not None:
            command.append(str(staple_target))
        self._checked(command, self._env(), f"notarizing {Path(artifact).name}")

    def get_signer_identity(self) -> SignerIdentity:
        fingerprints = self._authorized()
        if not fingerprints:
            raise SigningError("no authorized Developer ID certificate fingerprint is configured")
        return SignerIdentity(
            name=str(self.config.get("identity") or ""),
            fingerprint=fingerprints[0],
            algorithm="SHA-256",
        )

    def cleanup(self) -> None:
        # remove_identity.sh is safe when nothing was imported and when run twice.
        self._run(["bash", str(MACOS_DIR / "remove_identity.sh")], self._env())
        self._initialized = False


register_provider("apple_developer_id", AppleDeveloperIdProvider, ["macos"])
