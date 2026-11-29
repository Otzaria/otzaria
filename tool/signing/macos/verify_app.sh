#!/usr/bin/env bash
# Verifies a signed macOS .app (or any signed Mach-O / DMG).
#
# usage: verify_app.sh <path> [<expected-leaf-sha256> ...]
#   With fingerprints: every signed object's leaf certificate must be one of them
#   (self-signed run). Without: ad-hoc signatures are accepted (fallback mode).
# Checks: codesign --verify --deep --strict, per-object signature and leaf certificate,
# and that the entitlements are intact (VERIFY_ENTITLEMENTS_FILE: the WHOLE plist, key by key
# and value by value, not only the key names).
# Optional (env): VERIFY_UNIVERSAL=1 requires an arm64 and an x86_64 slice in the main executable;
#                 VERIFY_HARDENED_RUNTIME=1 requires the runtime flag and a secure timestamp
#                 (Developer ID; NOT exercised against Apple).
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

<<<<<<< upstream/dev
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
=======
# Entitlements must survive signing: compare the signed object's plist with the source plist, as
# canonical JSON (sorted keys), so a changed VALUE is caught as well as a missing or extra key.
if [ -n "${VERIFY_ENTITLEMENTS_FILE:-}" ]; then
  want=$(plutil -convert json -r -o - "$VERIFY_ENTITLEMENTS_FILE" 2>/dev/null || true)
  codesign -d --entitlements :- "$target" >"$work/ents.plist" 2>/dev/null || true
  got=$(plutil -convert json -r -o - "$work/ents.plist" 2>/dev/null || true)
  if [ -z "$want" ] || [ "$want" != "$got" ]; then
    echo "::error::entitlements of $target differ from $VERIFY_ENTITLEMENTS_FILE"
    diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") || true
    problems=$((problems + 1))
>>>>>>> f259ec1fc
  fi
fi

if [ "${VERIFY_UNIVERSAL:-0}" = 1 ] && [ -d "$target" ]; then
  main_exec=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$target/Contents/Info.plist" 2>/dev/null || true)
  archs=$(lipo -archs "$target/Contents/MacOS/$main_exec" 2>/dev/null || true)
  case " $archs " in *" arm64 "*) ;; *) echo "::error::main executable has no arm64 slice ($archs)"; problems=$((problems + 1)) ;; esac
  case " $archs " in *" x86_64 "*) ;; *) echo "::error::main executable has no x86_64 slice ($archs)"; problems=$((problems + 1)) ;; esac
  # Nested code that is not universal is reported, not failed: libonnxruntime.dylib of 0.9.98.3 is arm64-only,
  # so an Intel Mac cannot load it (the app keeps running, without ONNX Runtime).
  while IFS= read -r nested; do
    if file -b "$nested" | grep -q 'Mach-O'; then
      nested_archs=$(lipo -archs "$nested" 2>/dev/null || echo unknown)
      has_arm64=0; has_x86_64=0
      case " $nested_archs " in *" arm64 "*) has_arm64=1 ;; esac
      case " $nested_archs " in *" x86_64 "*) has_x86_64=1 ;; esac
      if [ "$has_arm64$has_x86_64" != 11 ]; then
        echo "::warning::${nested#"$target"/} is not universal ($nested_archs)"
      fi
    fi
  done < <(find "$target/Contents" -type f)
fi

if [ "${VERIFY_HARDENED_RUNTIME:-0}" = 1 ]; then
  details=$(codesign -dvv "$target" 2>&1 || true)
  printf '%s\n' "$details" | grep -Eq 'flags=0x[0-9a-f]+\(.*runtime.*\)' || { echo "::error::$target is not signed with the hardened runtime"; problems=$((problems + 1)); }
  printf '%s\n' "$details" | grep -q '^Timestamp=' || { echo "::error::$target carries no secure timestamp"; problems=$((problems + 1)); }
fi

echo "macOS verification: $checked objects checked, $problems problems"
[ "$problems" -eq 0 ]
