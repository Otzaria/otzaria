#!/usr/bin/env bash
# Verifies a signed macOS .app (or any signed Mach-O / DMG).
#
# usage: verify_app.sh <path> [<expected-leaf-sha256> ...]
#   With fingerprints: every signed object's leaf certificate must be one of them
#   (self-signed run). Without: ad-hoc signatures are accepted (fallback mode).
# Checks: codesign --verify --deep --strict, per-object signature and leaf certificate,
# and that the main executable's entitlements are intact.
set -euo pipefail

target=${1:?usage: verify_app.sh <path> [<expected-leaf-sha256> ...]}
shift
expected=("$@")

echo "== codesign --verify --deep --strict $target"
codesign --verify --deep --strict --verbose=2 "$target"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

leaf_sha256() { # <path> -> prints the SHA-256 of the leaf certificate, or "adhoc"
  local path=$1
  if codesign -dvv "$path" 2>&1 | grep 'Signature=adhoc' >/dev/null; then echo adhoc; return; fi
  rm -f "$work"/cert*
  codesign -d --extract-certificates="$work/cert" "$path" 2>/dev/null || { echo none; return; }
  [ -f "$work/cert0" ] || { echo none; return; }
  shasum -a 256 "$work/cert0" | awk '{print toupper($1)}'
}

check_one() {
  local path=$1 got ok=0 want
  got=$(leaf_sha256 "$path")
  if [ "$got" = none ]; then echo "::error::$path carries no signature"; return 1; fi
  [ ${#expected[@]} -gt 0 ] || return 0   # fallback mode: any signature, ad-hoc included
  for want in "${expected[@]}"; do [ "$got" = "$(printf '%s' "$want" | tr 'a-f' 'A-F')" ] && ok=1; done
  if [ "$ok" != 1 ]; then echo "::error::$path is signed by an unexpected identity ($got)"; return 1; fi
}

problems=0; checked=0
if [ -d "$target" ]; then
  files=$(find "$target/Contents" \( -type f -o -type d \
    \( -name '*.framework' -o -name '*.xpc' -o -name '*.appex' -o -name '*.bundle' -o -name '*.app' \) \) -print)
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    if [ -f "$file" ]; then
      description=$(file -b "$file")
      [[ $description == *Mach-O* ]] || continue
    fi
    checked=$((checked + 1))
    if ! codesign --verify --strict "$file" || ! check_one "$file"; then
      problems=$((problems + 1))
    fi
  done <<< "$files"
fi
checked=$((checked + 1))
check_one "$target" || problems=$((problems + 1))

if [ -n "${VERIFY_ENTITLEMENTS_FILE:-}" ]; then
  codesign -d --entitlements :- "$target" >"$work/entitlements.plist"
  if ! python3 - "$VERIFY_ENTITLEMENTS_FILE" "$work/entitlements.plist" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as source, open(sys.argv[2], "rb") as signed:
    sys.exit(plistlib.load(source) != plistlib.load(signed))
PY
  then
    echo "::error::entitlements of $target differ from $VERIFY_ENTITLEMENTS_FILE"; problems=$((problems + 1))
  fi
fi

echo "macOS verification: $checked objects checked, $problems problems"
[ "$problems" -eq 0 ]
