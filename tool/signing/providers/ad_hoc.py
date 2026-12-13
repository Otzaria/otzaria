"""macOS: the ad-hoc provider.

An ad-hoc signature (`codesign --sign -`) proves INTEGRITY of the bundle (any change after signing
is detected by the OS) but no IDENTITY: nothing says who signed it. That is exactly what Xcode
leaves on the released app today. Choosing this provider in tool/signing/policy.json means: keep
signing the app ad-hoc, and rely on the signed external manifest (SHA256SUMS + OpenPGP,
otzaria-release-assets.json) and the build attestation for authenticity.

It exists so that the choice between a self-signed identity and ad-hoc is configuration, with no
change to the packaging steps: the same sign_app.sh / verify_app.sh run, with the identity "-".
The measured reasons for the choice are in docs/security/signing-coverage.md.
"""
from __future__ import annotations

import subprocess
from pathlib import Path
from typing import Callable, Mapping, Sequence

from ..common.provider import SignerIdentity, SigningError, SigningProvider, register_provider

MACOS_DIR = Path(__file__).resolve().parent.parent / "macos"
REPO_ROOT = Path(__file__).resolve().parents[3]
AD_HOC_IDENTITY = "-"

Runner = Callable[[Sequence[str]], "subprocess.CompletedProcess[str]"]


def _run(command: Sequence[str]) -> "subprocess.CompletedProcess[str]":
    return subprocess.run(list(command), capture_output=True, text=True, check=False)


class AdHocProvider(SigningProvider):
    def __init__(self, config: Mapping[str, object], runner: Runner = _run):
        super().__init__(config)
        self._run = runner

    def initialize(self) -> None:
        return None  # no key material at all

    def validate_configuration(self) -> None:
        identity = self.config.get("identity", AD_HOC_IDENTITY)
        if identity != AD_HOC_IDENTITY:
            raise SigningError(
                f"the ad_hoc provider signs with the identity {AD_HOC_IDENTITY!r}, not {identity!r}: "
                "an identity belongs to the self_signed or apple_developer_id provider"
            )

    def sign(self, path: Path) -> None:
        self.validate_configuration()
        entitlements = str(self.config.get("entitlements") or REPO_ROOT / "macos" / "Runner" / "Release.entitlements")
        result = self._run(["bash", str(MACOS_DIR / "sign_app.sh"), str(path), AD_HOC_IDENTITY, entitlements])
        if result.returncode != 0:
            raise SigningError(f"ad-hoc signing of {Path(path).name} failed: {(result.stderr or result.stdout).strip()[-600:]}")

    def verify(self, path: Path) -> SignerIdentity:
        self.validate_configuration()
        # No fingerprint is passed: verify_app.sh then accepts exactly the ad-hoc fallback.
        result = self._run(["bash", str(MACOS_DIR / "verify_app.sh"), str(path)])
        if result.returncode != 0:
            raise SigningError(f"{Path(path).name} does not verify: {(result.stderr or result.stdout).strip()[-600:]}")
        return self.get_signer_identity()

    def get_signer_identity(self) -> SignerIdentity:
        # No certificate, so no fingerprint: authenticity comes from the signed manifest, not from this signature.
        return SignerIdentity(name="ad-hoc (integrity only, no identity)", fingerprint="")

    def cleanup(self) -> None:
        return None


register_provider("ad_hoc", AdHocProvider, ["macos"])
