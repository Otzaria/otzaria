#!/usr/bin/env bash
# Prints the primary-key fingerprints pinned in the app (lib/update/signature/trusted_release_keys.dart),
# space separated and upper-case; prints an empty line while the list is empty (the current production
# state). The download assistants embed this value at build time: empty = they behave as before,
# non-empty = they verify every release with tool/verify/otzaria_verify.dart before trusting it.
# bash 3.2 compatible (macOS runners).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src="$here/../../lib/update/signature/trusted_release_keys.dart"
[ -f "$src" ] || { echo "missing $src" >&2; exit 1; }
list=$(awk '/kTrustedReleaseKeyFingerprints[[:space:]]*=/{on=1} on{print} on&&/\];/{exit}' "$src" \
  | grep -oE "'[0-9A-Fa-f]{40}'" | tr -d "'" | tr 'a-f' 'A-F' | tr '\n' ' ' || true)
echo "${list% }"
