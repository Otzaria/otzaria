"""`self_signed`: the Windows and macOS providers backed by the platform scripts in tool/signing/{windows,macos}.

The scripts do the OS-specific work (SignTool and a temporary certificate store; `codesign` and a temporary
keychain). These classes give them the SigningProvider shape, so the release workflows call
`tool/signing/sign.py` and the POLICY decides which provider that is. A commercial certificate replaces them by
registering another provider for the platform (docs/security/certificate-migration.md): the workflow steps stay.

The session (the imported certificate / keychain) outlives one process on purpose: the installer compiler runs in
a later step and signs through the same store. `initialize` imports, `cleanup` removes, and sign.py calls cleanup
unless `--keep-session` says another step still needs it (the workflow then calls `cleanup` itself, in an
`if: always()` step).

Scripts run through `self.runner`, a seam the tests replace (no real signing happens in unit tests; the real
scripts are exercised by signing_native_smoke.yml and signing_install_*.yml).
"""
from __future__ import annotations

import os
import shutil
import subprocess
from pathlib import Path
from typing import Callable, Mapping, Sequence

from ..common.provider import SignerIdentity, SigningError, SigningProvider, register_provider

SCRIPTS = Path(__file__).resolve().parent.parent


def _default_runner(command: Sequence[str], env: Mapping[str, str]) -> int:
    return subprocess.run(list(command), env=dict(env)).returncode


class _ScriptProvider(SigningProvider):
    platform = ""
    runner: Callable[[Sequence[str], Mapping[str, str]], int] = staticmethod(_default_runner)

    def __init__(self, config: Mapping[str, object]):
        super().__init__(config)
        self.environment: Mapping[str, str] = dict(config.get("environment") or os.environ)  # type: ignore[arg-type]

    def _authorized(self) -> list[str]:
        return [str(f) for f in (self.config.get("authorizedFingerprints") or [])]  # type: ignore[union-attr]

    def _run(self, command: Sequence[str], what: str) -> None:
        if self.runner(command, self.environment) != 0:
            raise SigningError(f"{self.platform}: {what} failed")

    def validate_configuration(self) -> None:
        if not self._authorized():
            raise SigningError(f"{self.platform} signing: no authorized fingerprint in the keyring: refusing an unspecified key")


class WindowsSelfSignedProvider(_ScriptProvider):
    platform = "windows"

    def _pwsh(self) -> str:
        return shutil.which("pwsh") or shutil.which("powershell") or "pwsh"

    def _script(self, name: str, *args: str) -> list[str]:
        return [self._pwsh(), "-NoProfile", "-NonInteractive", "-File", str(SCRIPTS / "windows" / name), *args]

    def initialize(self) -> None:
        if self.environment.get("WINDOWS_SIGNING_THUMBPRINT"):
            return  # the certificate is already imported (a later step of the same job)
        self._run(self._script("import_certificate.ps1", "-ExpectedSha256", ",".join(self._authorized())), "importing the signing certificate")

    def sign(self, path: Path) -> None:
        if path.is_dir():
            self._run(self._script("sign_tree.ps1", "-Root", str(path)), f"signing {path}")
        else:
            self._run(self._script("sign_file.ps1", str(path)), f"signing {path}")

    def verify(self, path: Path) -> SignerIdentity:
        args = ["-ExpectedSha256", ",".join(self._authorized())]
        args = (["-Root", str(path)] if path.is_dir() else ["-Path", str(path)]) + args
        self._run(self._script("verify_signatures.ps1", *args), f"verifying {path}")
        return self.get_signer_identity()

    def get_signer_identity(self) -> SignerIdentity:
        return SignerIdentity(name=str(self.config.get("identity", "")), fingerprint=str(self.environment.get("WINDOWS_SIGNING_SHA256", "")).upper(), algorithm="RSA")

    def cleanup(self) -> None:
        self.runner(self._script("remove_certificate.ps1"), self.environment)  # best effort and safe twice


class MacosSelfSignedProvider(_ScriptProvider):
    platform = "macos"

    def _bash(self, name: str, *args: str) -> list[str]:
        return ["bash", str(SCRIPTS / "macos" / name), *args]

    def initialize(self) -> None:
        if self.environment.get("MACOS_SIGNING_IDENTITY"):
            return
        self._run(self._bash("import_identity.sh", *self._authorized()), "importing the signing identity")

    def sign(self, path: Path) -> None:
        entitlements = str(self.config.get("entitlements") or "macos/Runner/Release.entitlements")
        identity = str(self.environment.get("MACOS_SIGNING_IDENTITY", ""))
        if not identity:
            raise SigningError("macos: no imported identity (MACOS_SIGNING_IDENTITY)")
        self._run(self._bash("sign_app.sh", str(path), identity, entitlements), f"signing {path}")

    def verify(self, path: Path) -> SignerIdentity:
        self._run(self._bash("verify_app.sh", str(path), *self._authorized()), f"verifying {path}")
        return self.get_signer_identity()

    def get_signer_identity(self) -> SignerIdentity:
        return SignerIdentity(name=str(self.config.get("identity", "")), fingerprint=str(self.environment.get("MACOS_SIGNING_SHA256", "")).upper(), algorithm="RSA")

    def cleanup(self) -> None:
        self.runner(self._bash("remove_identity.sh"), self.environment)


register_provider("self_signed", WindowsSelfSignedProvider, ["windows"])
register_provider("self_signed", MacosSelfSignedProvider, ["macos"])
