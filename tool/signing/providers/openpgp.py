"""OpenPGP provider: detached signatures with the Otzaria release-signing key.

Signs SHA256SUMS, the signed assets manifest and the existing release manifest, and
verifies them against the pinned primary-key fingerprint. The secret SUBKEY is imported
into a temporary GNUPGHOME that is removed on cleanup.
Needs the `gpg` binary.
"""
from __future__ import annotations

import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Mapping

from ..common.provider import (
    SignerIdentity,
    SigningError,
    SigningProvider,
    normalize_fingerprint,
    register_provider,
)


def _gpg_path(path: str | Path) -> str:
    """A path gpg understands. The MSYS build of gpg that ships with Git for Windows takes `C:/x` for a
    RELATIVE path (it only knows `/c/x`); Gpg4win and every Unix gpg take the plain absolute path."""
    posix = Path(path).absolute().as_posix()
    if os.name == "nt":
        found = shutil.which("gpg") or ""
        drive = re.match(r"^([A-Za-z]):/(.*)$", posix)
        if drive and "\\usr\\bin\\" in found.lower():
            return f"/{drive.group(1).lower()}/{drive.group(2)}"
    return posix


class OpenPgpProvider(SigningProvider):
    """config keys:
        gpg                      path to gpg (default: "gpg")
        authorizedFingerprints   primary-key fingerprints a verifier accepts
        secretKey / passphrase   armored secret subkey and its passphrase (sign only)
        publicKeyFile            armored public key used by verify() (default: the
                                 key imported by initialize())
        revokedSubkeys           signing-subkey fingerprints that are never accepted, even when the
                                 public key in front of the verifier predates their revocation
    """

    def __init__(self, config: Mapping[str, object]):
        super().__init__(config)
        self._home: str | None = None
        self._primary = ""
        self._signing_subkey = ""

    # --- helpers -------------------------------------------------------------
    def _gpg(self) -> str:
        found = shutil.which(str(self.config.get("gpg") or "gpg"))
        if not found:
            raise SigningError("gpg is not installed")
        return found

    def _authorized(self) -> set[str]:
        return {normalize_fingerprint(str(f)) for f in (self.config.get("authorizedFingerprints") or [])}  # type: ignore[union-attr]

    def _run(self, args: list[str], stdin: bytes | None = None, check: bool = True):
        assert self._home, "initialize() was not called"
        result = subprocess.run(
            [self._gpg(), "--no-options", "--homedir", _gpg_path(self._home), "--batch", "--no-tty", *args],
            input=stdin, capture_output=True, check=False,
        )
        if check and result.returncode != 0:
            raise SigningError(result.stderr.decode("utf-8", "replace").strip() or "gpg failed")
        return result

    # --- SigningProvider -----------------------------------------------------
    def initialize(self) -> None:
        if self._home:
            return
        self._home = tempfile.mkdtemp(prefix="otzaria-gpg-")
        os.chmod(self._home, 0o700)
        secret = self.config.get("secretKey")
        if secret:
            self._run(["--quiet", "--import"], stdin=str(secret).encode())
            listing = self._run(["--list-secret-keys", "--with-colons", "--with-secret"]).stdout.decode()
            primary_keys = [line.split(":") for line in listing.splitlines() if line.startswith("sec:")]
            if len(primary_keys) != 1 or primary_keys[0][14] != "#":
                raise SigningError("import one signing subkey with a primary-key stub only")
            self._primary = self._first_fpr(listing, "sec")
            self._signing_subkey = self._first_fpr(listing, "ssb")
        public = self.config.get("publicKeyFile")
        if public:
            self._run(["--quiet", "--import", _gpg_path(str(public))])
            if not self._primary:
                listing = self._run(["--list-keys", "--with-colons"]).stdout.decode()
                self._primary = self._first_fpr(listing, "pub")

    @staticmethod
    def _first_fpr(listing: str, kind: str) -> str:
        take = False
        for line in listing.splitlines():
            fields = line.split(":")
            if fields[0] == kind:
                take = kind != "ssb" or ("s" in fields[11] and fields[14] == "+")
            elif take and fields[0] == "fpr":
                return fields[9].upper()
        return ""

    def validate_configuration(self) -> None:
        if not self._authorized():
            raise SigningError("openpgp.authorizedFingerprints is empty: refusing an unspecified key")
        self._gpg()

    def sign(self, path: Path) -> None:
        self.validate_configuration()
        self.initialize()
        if not self._signing_subkey:
            raise SigningError("no secret signing subkey was imported")
        if self._primary not in self._authorized():
            raise SigningError(f"the imported key (primary {self._primary}) is not an authorized signing identity")
        passphrase = str(self.config.get("passphrase") or "")
        signature = Path(str(path) + ".asc")
        signature.unlink(missing_ok=True)
        try:
            self._run(
                ["--pinentry-mode", "loopback", "--passphrase-fd", "0", "--armor", "--detach-sign",
                 "--digest-algo", "SHA256", "-u", self._signing_subkey + "!",
                 "--output", _gpg_path(signature), _gpg_path(path)],
                stdin=(passphrase + "\n").encode(),
            )
            self.verify(path)
        except SigningError:
            signature.unlink(missing_ok=True)
            raise

    def verify(self, path: Path) -> SignerIdentity:
        self.validate_configuration()
        self.initialize()
        signature = Path(str(path) + ".asc")
        if not signature.is_file():
            raise SigningError(f"signature file missing: {signature.name}")
        result = self._run(
            ["--status-fd", "1", "--verify", _gpg_path(signature), _gpg_path(path)], check=False
        )
        status = result.stdout.decode("utf-8", "replace")
        if result.returncode != 0 or "[GNUPG:] GOODSIG" not in status or "[GNUPG:] VALIDSIG" not in status:
            raise SigningError(f"{path.name}: signature does not verify")
        for bad in ("[GNUPG:] REVKEYSIG", "[GNUPG:] EXPKEYSIG", "[GNUPG:] EXPSIG", "[GNUPG:] BADSIG", "[GNUPG:] ERRSIG"):
            if bad in status:
                raise SigningError(f"{path.name}: signature is not acceptable ({bad.split()[1]})")
        validsig = next(l for l in status.splitlines() if l.startswith("[GNUPG:] VALIDSIG"))
        fields = validsig.split()
        if fields[9] not in {"8", "9", "10"}:  # SHA-256, SHA-384, SHA-512
            raise SigningError(f"{path.name}: signature uses an unsupported digest")
        revoked = {normalize_fingerprint(str(f)) for f in (self.config.get("revokedSubkeys") or [])}  # type: ignore[union-attr]
        if normalize_fingerprint(fields[2]) in revoked:
            raise SigningError(f"{path.name}: signed by a revoked signing subkey ({fields[2]})")
        primary = normalize_fingerprint(fields[11] if len(fields) > 11 else fields[2])
        if primary not in self._authorized():
            raise SigningError(f"{path.name} is signed by an unauthorized key: {primary}")
        return SignerIdentity(name="Otzaria release signing", fingerprint=primary, algorithm="OpenPGP")

    def get_signer_identity(self) -> SignerIdentity:
        self.initialize()
        if not self._primary:
            raise SigningError("no key was imported")
        return SignerIdentity(name="Otzaria release signing", fingerprint=self._primary, algorithm="OpenPGP")

    def cleanup(self) -> None:
        home, self._home = self._home, None
        if not home:
            return
        self._primary = self._signing_subkey = ""
        try:
            gpgconf = shutil.which("gpgconf")
            if gpgconf:
                subprocess.run([gpgconf, "--homedir", _gpg_path(home), "--kill", "all"], capture_output=True, check=False)
        finally:
            shutil.rmtree(home)


register_provider("openpgp", OpenPgpProvider)
