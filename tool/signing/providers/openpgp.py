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
import sys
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


def _gpg_path(path: str | Path, executable: str) -> str:
    absolute = Path(path).absolute()
    if sys.platform != "win32":
        return absolute.as_posix()
    # Native Python does not translate Windows arguments for MSYS/Cygwin GnuPG.
    # Use the converter belonging to that installation, never one from PATH for
    # a native Windows GnuPG binary.
    bindir = Path(executable).parent
    if not any((bindir / name).is_file() for name in ("msys-2.0.dll", "cygwin1.dll")):
        return absolute.as_posix()
    cygpath = bindir / "cygpath.exe"
    if not cygpath.is_file():
        raise SigningError("MSYS/Cygwin GnuPG requires cygpath beside its executable")
    converted = subprocess.run(
        [str(cygpath), "--unix", "--", str(absolute)],
        capture_output=True, text=True, encoding="utf-8", check=False,
    )
    unix_path = converted.stdout.rstrip("\r\n")
    if converted.returncode != 0 or not unix_path.startswith("/"):
        raise SigningError("could not convert a path for MSYS/Cygwin GnuPG")
    return unix_path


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
        self._gpg_executable: str | None = None
        self._primary = ""
        self._signing_subkey = ""

    # --- helpers -------------------------------------------------------------
    def _gpg(self) -> str:
        if self._gpg_executable is None:
            found = shutil.which(str(self.config.get("gpg") or "gpg"))
            if not found:
                raise SigningError("gpg is not installed")
            self._gpg_executable = str(Path(found).absolute())
        return self._gpg_executable

    def _path(self, path: str | Path) -> str:
        return _gpg_path(path, self._gpg())

    def _authorized(self) -> set[str]:
        return {normalize_fingerprint(str(f)) for f in (self.config.get("authorizedFingerprints") or [])}  # type: ignore[union-attr]

    def _run(self, args: list[str], stdin: bytes | None = None, check: bool = True):
        assert self._home, "initialize() was not called"
        result = subprocess.run(
            [self._gpg(), "--no-options", "--homedir", self._path(self._home), "--batch", "--no-tty", *args],
            input=stdin, capture_output=True, check=False, timeout=120,
        )
        if check and result.returncode != 0:
            raise SigningError(result.stderr.decode("utf-8", "replace").strip() or "gpg failed")
        return result

    # --- SigningProvider -----------------------------------------------------
    def initialize(self) -> None:
        if self._home:
            return
        self._home = tempfile.mkdtemp(prefix="otzaria-gpg-")
        try:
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
                self._run(["--quiet", "--import", self._path(str(public))])
                if not self._primary:
                    listing = self._run(["--list-keys", "--with-colons"]).stdout.decode()
                    self._primary = self._first_fpr(listing, "pub")
        except BaseException:
            self.cleanup()
            raise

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
                 "--output", self._path(signature), self._path(path)],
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
            ["--status-fd", "1", "--verify", self._path(signature), self._path(path)], check=False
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
        original_error = sys.exc_info()[1]
        try:
            try:
                companion = Path(self._gpg()).with_name(
                    "gpgconf.exe" if sys.platform == "win32" else "gpgconf"
                )
                if companion.is_file() and os.access(companion, os.X_OK):
                    gpgconf = str(companion)
                else:
                    gpgconf = shutil.which("gpgconf")
                if gpgconf:
                    gpgconf = str(Path(gpgconf).absolute())
                    subprocess.run(
                        [gpgconf, "--homedir", _gpg_path(home, gpgconf), "--kill", "all"],
                        capture_output=True, check=False,
                    )
            finally:
                shutil.rmtree(home)
        except (SigningError, OSError) as error:
            if original_error is not None:
                raise original_error from error
            raise



register_provider("openpgp", OpenPgpProvider)
