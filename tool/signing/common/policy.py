"""Loads and validates tool/signing/policy.json.

Validation is strict on purpose: a typo in the policy must fail the build, not
quietly weaken it. stdlib only, so it runs on every runner without setup.
"""
from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from .provider import SigningError

POLICY_PATH = Path(__file__).resolve().parent.parent / "policy.json"

PLATFORMS = ("windows", "macos", "linux", "android", "release_manifest")
# Providers the pipeline knows today, per platform. A future provider is added
# here together with its implementation (docs/security/certificate-migration.md).
KNOWN_PROVIDERS = {
<<<<<<< upstream/dev
    "windows": {"self_signed"},
    "macos": {"self_signed"},
=======
    "windows": {"self_signed", "trusted_cloud", "trusted_local"},
    "macos": {"self_signed", "ad_hoc", "apple_developer_id"},
>>>>>>> f259ec1fc
    "linux": {"openpgp"},
    "android": {"existing_keystore"},
    "release_manifest": {"openpgp"},
}
ENFORCEMENT_MODES = ("report", "enforce")


def load_policy(path: Path = POLICY_PATH, require_implemented: bool = True) -> dict[str, Any]:
    """Read and validate the policy. With `require_implemented` (the default) every provider it selects
    must also EXIST in this checkout: a name from the planned list (a commercial provider, Apple Developer ID
    before it is built) is refused with a clear message instead of failing in the middle of a release."""
    try:
        with open(path, "r", encoding="utf-8") as handle:
            policy = json.load(handle)
    except (OSError, ValueError) as error:
        raise SigningError(f"cannot read signing policy {path}: {error}") from error
    validate_policy(policy)
    if require_implemented:
        validate_implemented(policy)
    return policy


def validate_implemented(policy: dict[str, Any]) -> None:
    from .. import providers  # importing registers every provider module

    providers.load_all()
    from .provider import registered_providers

    problems = []
    for platform in PLATFORMS:
        name = policy["signing"][platform]["provider"]
        if name not in registered_providers(platform):
            problems.append(
                f"signing.{platform}.provider {name!r} is planned but not implemented here "
                f"(implemented for {platform}: {', '.join(registered_providers(platform)) or 'none'}); "
                "refusing to fall back to another provider"
            )
    if problems:
        raise SigningError("signing policy selects a provider that does not exist:\n  - " + "\n  - ".join(problems))


def _section(policy: dict[str, Any], name: str, problems: list[str]) -> dict[str, Any]:
    value = policy.get(name)
    if isinstance(value, dict):
        return value
    problems.append(f"{name} must be an object")
    return {}


def validate_policy(policy: dict[str, Any]) -> None:
    if not isinstance(policy, dict):
        raise SigningError("invalid signing policy: the document must be an object")
    problems: list[str] = []
    if type(policy.get("schemaVersion")) is not int or policy["schemaVersion"] != 1:
        problems.append("schemaVersion must be 1")

    publisher = _section(policy, "publisher", problems)
    for field in ("commonName", "organization", "country", "website", "contact"):
        value = publisher.get(field)
        if not isinstance(value, str) or not value.strip():
            problems.append(f"publisher.{field} is missing")

    signing = _section(policy, "signing", problems)
    for platform in PLATFORMS:
        entry = signing.get(platform)
        if not isinstance(entry, dict):
            problems.append(f"signing.{platform} is missing")
            continue
        provider = entry.get("provider")
        if not isinstance(provider, str) or provider not in KNOWN_PROVIDERS[platform]:
            problems.append(
                f"signing.{platform}.provider {provider!r} is not one of {sorted(KNOWN_PROVIDERS[platform])}"
            )
        # Windows and macOS identities are named; Android keeps its existing key.
        identity = entry.get("identity")
        if platform in ("windows", "macos") and (not isinstance(identity, str) or not identity.strip()):
            problems.append(f"signing.{platform}.identity is missing")
    extra = set(signing) - set(PLATFORMS)
    if extra:
        problems.append(f"signing has unknown entries: {sorted(extra)}")

    enforcement = _section(policy, "enforcement", problems)
    if enforcement.get("mode") not in ENFORCEMENT_MODES:
        problems.append(f"enforcement.mode must be one of {ENFORCEMENT_MODES}")
    if enforcement.get("allowFallbackToWeakerProvider") is not False:
        problems.append("enforcement.allowFallbackToWeakerProvider must be false")

    attestations = _section(policy, "attestations", problems)
    if attestations.get("enabled") is not True:
        problems.append("attestations.enabled must be true")
    days = policy.get("expiryWarningDays")
    if not (
        isinstance(days, list)
        and days
        and all(isinstance(d, int) and not isinstance(d, bool) and d > 0 for d in days)
    ):
        problems.append("expiryWarningDays must be a non-empty list of positive integers")

    if problems:
        raise SigningError("invalid signing policy:\n  - " + "\n  - ".join(problems))
