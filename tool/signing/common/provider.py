"""The one interface every signing back end implements.

Release manifest signing uses this interface. The native signing steps call
platform scripts directly. See docs/security/certificate-migration.md.
"""
from __future__ import annotations

import abc
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Dict, Iterable, Mapping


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


Factory = Callable[[Mapping[str, object]], SigningProvider]
# A provider is registered by name for all platforms (`openpgp` signs for several) or for named platforms
# only (`self_signed` is one thing on Windows and another on macOS).
_REGISTRY: Dict[str, Factory] = {}
_BY_PLATFORM: Dict[tuple[str, str], Factory] = {}


def register_provider(name: str, factory: Factory, platforms: Iterable[str] = ()) -> None:
    targets = [(p, name) for p in platforms]
    if not targets:
        if name in _REGISTRY and _REGISTRY[name] is not factory:
            raise SigningError(f"provider {name!r} is already registered")
        _REGISTRY[name] = factory
        return
    for key in targets:
        if key in _BY_PLATFORM and _BY_PLATFORM[key] is not factory:
            raise SigningError(f"provider {name!r} is already registered for {key[0]}")
        _BY_PLATFORM[key] = factory


def registered_providers(platform: str | None = None) -> list[str]:
    """Names that can be created (for `platform`: the ones usable there)."""
    names = set(_REGISTRY)
    names |= {n for (p, n) in _BY_PLATFORM if platform is None or p == platform}
    return sorted(names)


def create_provider(name: str, config: Mapping[str, object], platform: str | None = None) -> SigningProvider:
    factory = _BY_PLATFORM.get((platform, name)) if platform else None
    factory = factory or _REGISTRY.get(name)
    if factory is None and platform is None:
        # no platform given: a name registered for exactly one platform is unambiguous
        only = {f for (p, n), f in _BY_PLATFORM.items() if n == name}
        factory = next(iter(only)) if len(only) == 1 else None
    if factory is None:
        raise SigningError(
            f"signing provider {name!r} is not implemented"
            + (f" for {platform}" if platform else "")
            + f"; implemented: {', '.join(registered_providers(platform)) or 'none'}"
        )
    return factory(config)
