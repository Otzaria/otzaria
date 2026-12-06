#!/usr/bin/env python3
"""Warns about signing keys that are close to expiry.

usage (from tool/): python -m signing.common.key_expiry [--keyring FILE] [--today YYYY-MM-DD]
                                                        [--fail-within DAYS]
Thresholds come from policy.json (expiryWarningDays). Prints a GitHub Actions
annotation per key: warning inside the widest window, error inside the
narrowest window or once expired. Exit 1 when an active production key reaches
its expiry date or is within --fail-within days of it (default 0).
"""
from __future__ import annotations

import argparse
import sys
from datetime import date
from pathlib import Path

from .keyring import load_keyring
from .policy import load_policy

DEFAULT_KEYRING = Path(__file__).resolve().parent.parent / "keys" / "keyring.json"


def evaluate(keys: list[dict], today: date, windows: list[int], fail_within: int = 0):
    """Returns (messages, failed). messages: (level, text)."""
    messages: list[tuple[str, str]] = []
    failed = False
    widest, narrowest = max(windows), min(windows)
    for key in keys:
        if key.get("status") != "active" or not key.get("notAfter"):
            continue
        left = (date.fromisoformat(key["notAfter"]) - today).days
        label = f"{key.get('id', '?')} ({key.get('purpose', '?')}, {key.get('environment', '?')})"
        production = key.get("environment") == "production"
        fails_threshold = production and left <= max(0, fail_within)
        failed = failed or fails_threshold
        if left < 0:
            messages.append(("error", f"{label} expired {-left} days ago"))
        elif left <= narrowest or fails_threshold:
            messages.append(("error", f"{label} expires in {left} days"))
        elif left <= widest:
            messages.append(("warning", f"{label} expires in {left} days"))
    return messages, failed


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--keyring", default=str(DEFAULT_KEYRING))
    parser.add_argument("--today", default=date.today().isoformat())
    parser.add_argument("--fail-within", type=int, default=0)
    args = parser.parse_args(argv)
    keyring = load_keyring(Path(args.keyring))  # a malformed keyring fails the run
    windows = load_policy(require_implemented=False)["expiryWarningDays"]
    messages, failed = evaluate(
        keyring.get("keys", []), date.fromisoformat(args.today), windows, args.fail_within
    )
    for level, text in messages:
        escaped = text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
        print(f"::{level}::{escaped}")
    if not messages:
        print("key expiry: no key inside a warning window")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
