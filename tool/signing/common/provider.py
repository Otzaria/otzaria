"""The one interface every signing back end implements.

The release pipeline talks only to SigningProvider. Which provider runs for a
platform is configuration (tool/signing/policy.json), so a commercial
certificate or a cloud signing service is a new provider, not a pipeline
rewrite. See docs/security/certificate-migration.md.
"""
from __future__ import annotations

import abc
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Dict, Mapping


class SigningError(Exception):
    """Signing or verification failed. Never downgraded to a weaker signature."""


@dataclass(frozen=True)
class SignerIdentity:
    """Public facts about a signer. Never contains key material."""

    name: str
    fingerprint: str  # uppercase hex, no separators or colons
    algorithm: str = ""
    not_after: str = ""  # ISO 8601 date (YYYY-MM-DD) or empty when unknown


def normalize_fingerprint(value: str) -> str:
    """Uppercase hex without spaces, colons or a 0x prefix."""
    cleaned = value.strip().replace(":", "").replace(" ", "")
    if cleaned.lower().startswith("0x"):
        cleaned = cleaned[2:]
    cleaned = cleaned.upper()
    if not cleaned or any(c not in "0123456789ABCDEF" for c in cleaned):
        raise SigningError(f"not a hex fingerprint: {value!r}")
    return cleaned


class SigningProvider(abc.ABC):
    """initialize -> validate_configuration -> sign/verify -> cleanup."""

    def __init__(self, config: Mapping[str, object]):
        self.config = dict(config)

    @abc.abstractmethod
    def initialize(self) -> None:
        """Prepare temporary key stores. Imported keys live only in temp dirs."""

    @abc.abstractmethod
    def validate_configuration(self) -> None:
        """Raise SigningError when required settings or secrets are missing."""

    @abc.abstractmethod
    def sign(self, path: Path) -> None:
        """Sign path in place (or write a detached signature). Raise on failure."""

    @abc.abstractmethod
    def verify(self, path: Path) -> SignerIdentity:
        """Verify path and return the signer. Raise unless the signer is authorized."""

    @abc.abstractmethod
    def get_signer_identity(self) -> SignerIdentity:
        """Public identity of the configured signing key."""

    @abc.abstractmethod
    def cleanup(self) -> None:
        """Delete every temporary key store. Must be safe to call twice and after a failure."""


_REGISTRY: Dict[str, Callable[[Mapping[str, object]], SigningProvider]] = {}


def register_provider(name: str, factory: Callable[[Mapping[str, object]], SigningProvider]) -> None:
    if name in _REGISTRY and _REGISTRY[name] is not factory:
        raise SigningError(f"provider {name!r} is already registered")
    _REGISTRY[name] = factory


def registered_providers() -> list[str]:
    return sorted(_REGISTRY)


def create_provider(name: str, config: Mapping[str, object]) -> SigningProvider:
    try:
        factory = _REGISTRY[name]
    except KeyError:
        raise SigningError(
            f"unknown signing provider {name!r}; registered: {', '.join(registered_providers()) or 'none'}"
        ) from None
    return factory(config)
