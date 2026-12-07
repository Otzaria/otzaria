"""A signing provider whose private key never leaves a remote service.

Commercial code-signing services (SignPath, DigiCert KeyLocker, SSL.com eSigner, Azure Trusted Signing...)
hold the key in an HSM and sign what you send them. Everything the release pipeline needs from such a
service fits one small interface, `RemoteSigningClient`; a concrete service is a client plus one line of
registration, and nothing that packages or publishes a release changes:

    class SignPathClient(RemoteSigningClient): ...
    register_provider("trusted_cloud", lambda cfg: RemoteSigningProvider(cfg, SignPathClient(cfg)), ["windows"])

This module is the reusable part and is itself NOT registered under a product name: a policy cannot select
"remote" by accident. The tests register a stand-in service to prove the swap (test_provider_swap.py).

What it signs: the SHA-256 of the file, detached, written next to the file as `<name>.remote-sig.json` with
the signer's certificate. Embedding the signature into a PE/Mach-O file (Authenticode, codesign) is the job
of the platform integration of a concrete provider; the contract the pipeline relies on -- authorise the
signer by fingerprint, never fall back, always clean up -- is the same.
"""
from __future__ import annotations

import abc
import base64
import hashlib
import json
from pathlib import Path
from typing import Mapping

from ..common.provider import SignerIdentity, SigningError, SigningProvider, normalize_fingerprint


class RemoteSigningClient(abc.ABC):
    """What a signing service must offer. Credentials come from the environment, never from the repository."""

    @abc.abstractmethod
    def connect(self) -> None:
        """Authenticate. Raise on a missing or rejected credential."""

    @abc.abstractmethod
    def certificate_der(self) -> bytes:
        """The signing certificate (public part) the service signs with."""

    @abc.abstractmethod
    def sign_digest(self, digest: bytes, algorithm: str) -> bytes:
        """Sign a digest with the remote key (PKCS#1 v1.5 for RSA). Only the digest leaves this machine."""

    def close(self) -> None:
        """Release the session. Must be safe to call twice."""


def _sha256(path: Path) -> bytes:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.digest()


def certificate_fingerprint(der: bytes) -> str:
    return hashlib.sha256(der).hexdigest().upper()


class RemoteSigningProvider(SigningProvider):
    """config: authorizedFingerprints (SHA-256 of the signer certificate); the client is passed in."""

    SIDECAR = ".remote-sig.json"

    def __init__(self, config: Mapping[str, object], client: RemoteSigningClient):
        super().__init__(config)
        self._client = client
        self._connected = False

    def _authorized(self) -> set[str]:
        return {normalize_fingerprint(str(f)) for f in (self.config.get("authorizedFingerprints") or [])}  # type: ignore[union-attr]

    def initialize(self) -> None:
        if not self._connected:
            self._client.connect()
            self._connected = True

    def validate_configuration(self) -> None:
        if not self._authorized():
            raise SigningError("remote signing: authorizedFingerprints is empty: refusing an unspecified signer")

    def get_signer_identity(self) -> SignerIdentity:
        self.initialize()
        der = self._client.certificate_der()
        return SignerIdentity(name=str(self.config.get("identity", "remote signer")), fingerprint=certificate_fingerprint(der), algorithm="RSA")

    def sign(self, path: Path) -> None:
        self.validate_configuration()
        self.initialize()
        identity = self.get_signer_identity()
        if identity.fingerprint not in self._authorized():
            raise SigningError(f"the remote key ({identity.fingerprint}) is not an authorized signing identity")
        digest = _sha256(path)
        signature = self._client.sign_digest(digest, "sha256")
        document = {
            "algorithm": "sha256",
            "digest": digest.hex(),
            "signature": base64.b64encode(signature).decode(),
            "certificate": base64.b64encode(self._client.certificate_der()).decode(),
        }
        Path(str(path) + self.SIDECAR).write_text(json.dumps(document, indent=2) + "\n", encoding="utf-8", newline="\n")
        self.verify(path)  # never trust our own output

    def verify(self, path: Path) -> SignerIdentity:
        self.validate_configuration()
        sidecar = Path(str(path) + self.SIDECAR)
        if not sidecar.is_file():
            raise SigningError(f"signature file missing: {sidecar.name}")
        try:
            document = json.loads(sidecar.read_text(encoding="utf-8"))
            signature = base64.b64decode(document["signature"])
            der = base64.b64decode(document["certificate"])
        except (ValueError, KeyError) as error:
            raise SigningError(f"{sidecar.name} is malformed") from error
        digest = _sha256(path)
        if document.get("digest") != digest.hex():
            raise SigningError(f"{path.name}: the file changed after it was signed")
        fingerprint = certificate_fingerprint(der)
        if fingerprint not in self._authorized():
            raise SigningError(f"{path.name} is signed by an unauthorized key: {fingerprint}")
        try:
            from cryptography.exceptions import InvalidSignature
            from cryptography.hazmat.primitives import hashes
            from cryptography.hazmat.primitives.asymmetric import padding
            from cryptography.hazmat.primitives.asymmetric.utils import Prehashed
            from cryptography.x509 import load_der_x509_certificate

            load_der_x509_certificate(der).public_key().verify(signature, digest, padding.PKCS1v15(), Prehashed(hashes.SHA256()))  # type: ignore[call-arg]
        except ImportError as error:
            raise SigningError("verifying a remote signature needs the 'cryptography' package") from error
        except (InvalidSignature, ValueError, TypeError) as error:
            raise SigningError(f"{path.name}: the remote signature does not verify") from error
        return SignerIdentity(name=str(self.config.get("identity", "remote signer")), fingerprint=fingerprint, algorithm="RSA")

    def cleanup(self) -> None:
        try:
            self._client.close()
        finally:
            self._connected = False
