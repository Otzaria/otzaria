#!/usr/bin/env bash
# Deletes the temporary signing keychain (and the trust entry added for it).
# Safe when nothing was imported and after a failed job: use `if: always()`.
set -uo pipefail
keychain=${MACOS_SIGNING_KEYCHAIN:-${1:-}}
if [ -z "$keychain" ]; then echo "No signing keychain was imported."; exit 0; fi
if [ -n "${MACOS_SIGNING_IDENTITY:-}" ]; then
  security delete-certificate -Z "$MACOS_SIGNING_IDENTITY" -t "$keychain" >/dev/null 2>&1 || true
fi
# Drop it from the search list, then delete.
remaining=$(security list-keychains -d user | tr -d '"' | grep -vF "$keychain" | xargs)
# shellcheck disable=SC2086
[ -z "$remaining" ] || security list-keychains -d user -s $remaining
security delete-keychain "$keychain" >/dev/null 2>&1 || true
rm -rf "$(dirname "$keychain")" 2>/dev/null || true
echo "Removed the temporary signing keychain."
exit 0
