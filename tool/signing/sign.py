#!/usr/bin/env python3
"""The one entry point the release workflows use to sign and verify: it asks tool/signing/policy.json
WHICH provider signs a platform, creates it through the provider registry, and runs the requested action.

    python tool/signing/sign.py --platform windows sign  build/windows/x64/runner/Release
    python tool/signing/sign.py --platform macos   verify Otzaria.app
    python tool/signing/sign.py --platform windows identity
    python tool/signing/sign.py --platform linux   validate

Swapping a provider (a commercial certificate for the self-signed one) is a policy edit plus a provider
module; this script, and the workflow steps that call it, do not change. Rules that cannot be configured away:

  * the provider named by the policy is the only one tried -- no fallback to a weaker one, ever;
  * a provider the policy names but nobody implemented is an error, not a skipped step;
  * `sign` and `verify` always run the provider's cleanup (temporary key stores), also after a failure,
    unless `--keep-session` says a later step (the installer compiler) still needs the session.

`--policy` selects another policy file (tests use it to prove a provider swap).
"""
from __future__ import annotations

import argparse
import os
import sys
from datetime import date
from pathlib import Path
from typing import Callable

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from signing.common.policy import PLATFORMS, POLICY_PATH, load_policy  # noqa: E402
from signing.common.provider import SigningError, create_provider  # noqa: E402

# which keyring purpose authorises the signers of each platform
PURPOSE = {"windows": "windows", "macos": "macos", "linux": "linux-rpm", "android": "android", "release_manifest": "release-manifest"}
ACTIONS = ("validate", "sign", "verify", "identity", "cleanup")


def authorized_for(platform: str, env: dict) -> set[str]:
    from signing import cli as root_cli

    return root_cli.authorized(PURPOSE[platform], date.today(), env)


def build_provider(platform: str, policy: dict, env: dict, authorized: set[str] | None = None):
    entry = policy["signing"][platform]
    config = dict(entry)
    config["platform"] = platform
    config["authorizedFingerprints"] = sorted(authorized if authorized is not None else authorized_for(platform, env))
    return create_provider(entry["provider"], config, platform)


def run(
    platform: str,
    action: str,
    paths: list[str],
    *,
    policy_path: Path = POLICY_PATH,
    env: dict | None = None,
    keep_session: bool = False,
    out: Callable[[str], None] = print,
    authorized: set[str] | None = None,
) -> int:
    env = dict(os.environ) if env is None else env
    if platform not in PLATFORMS:
        raise SigningError(f"unknown platform {platform!r}; one of {PLATFORMS}")
    policy = load_policy(policy_path)
    provider = build_provider(platform, policy, env, authorized)
    name = policy["signing"][platform]["provider"]
    try:
        if action == "validate":
            provider.validate_configuration()
            out(f"{platform}: provider {name} is configured")
            return 0
        if action == "cleanup":
            return 0  # the finally below
        if action == "identity":
            identity = provider.get_signer_identity()
            out(f"{identity.fingerprint}  {identity.name}")
            return 0
        provider.validate_configuration()
        provider.initialize()
        if not paths:
            raise SigningError(f"{action} needs at least one path")
        for path in paths:
            target = Path(path)
            if not target.exists():
                raise SigningError(f"{path} does not exist")
            if action == "sign":
                provider.sign(target)
                out(f"signed {path} with {name}")
            else:
                identity = provider.verify(target)
                out(f"verified {path}: signer {identity.fingerprint} ({name})")
        return 0
    finally:
        if action == "cleanup" or not keep_session:
            provider.cleanup()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--platform", required=True, choices=PLATFORMS)
    parser.add_argument("--policy", default=str(POLICY_PATH))
    parser.add_argument("--keep-session", action="store_true", help="do not run the provider's cleanup (a later step still needs the session)")
    parser.add_argument("action", choices=ACTIONS)
    parser.add_argument("paths", nargs="*")
    args = parser.parse_args(argv)
    try:
        return run(args.platform, args.action, args.paths, policy_path=Path(args.policy), keep_session=args.keep_session)
    except SigningError as error:
        print(f"::error::{error}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
