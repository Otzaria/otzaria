#!/usr/bin/env bash
# Signs a macOS .app bundle from the inside out, replacing the old ad-hoc step.
#
# usage: sign_app.sh <App.app> <identity> <entitlements.plist>
#   identity  = the certificate SHA-1 (MACOS_SIGNING_IDENTITY) or "-" for ad-hoc.
#
# Developer ID mode (IMPLEMENTED, NOT EXERCISED against Apple: no Apple developer account exists):
#   MACOS_HARDENED_RUNTIME=1  adds --options runtime (hardened runtime, required for notarization) and
#                             a secure timestamp from Apple's server (--timestamp) instead of --timestamp=none.
#   Hardened runtime and "-" (ad-hoc) are refused together: notarization rejects ad-hoc code.
#   Notarization itself is tool/signing/macos/notarize.sh.
#
# Order: every nested Mach-O file (deepest first), then every nested bundle
# (.framework/.xpc/.appex/.bundle/.app, deepest first), and the app last with its
# entitlements. `--deep` is only used by verify_app.sh.
set -euo pipefail

app=${1:?usage: sign_app.sh <App.app> <identity> <entitlements>}
identity=${2:?identity (certificate SHA-1, or -) is required}
entitlements=${3:?entitlements plist is required}
[ -d "$app" ] || { echo "::error::not a directory: $app" >&2; exit 1; }
[ -f "$entitlements" ] || { echo "::error::entitlements file not found: $entitlements" >&2; exit 1; }

if [ "${MACOS_HARDENED_RUNTIME:-0}" = 1 ]; then
  [ "$identity" != "-" ] || { echo "::error::the hardened runtime (Developer ID) needs a real identity, not ad-hoc" >&2; exit 1; }
  sign_args=(--force --sign "$identity" --timestamp --options runtime)
else
  sign_args=(--force --sign "$identity" --timestamp=none)
fi
if [ -n "${MACOS_SIGNING_KEYCHAIN:-}" ] && [ "$identity" != "-" ]; then
  sign_args+=(--keychain "$MACOS_SIGNING_KEYCHAIN")
fi
# Keep what Xcode put on a nested binary (entitlements, flags). The designated requirement is NOT kept:
# an old one names the previous certificate and would make the new signature invalid.
preserve=( '--preserve-metadata=entitlements,flags' )

signed=0

# 1. Loose Mach-O files, deepest first. Symlinks are skipped (find -type f).
files=$(find "$app/Contents" -type f -print | awk -F/ '{print NF "\t" $0}' | sort -rn | cut -f2-)
while IFS= read -r file; do
  [ -n "$file" ] || continue
  description=$(file -b "$file")
  if [[ $description == *Mach-O* ]]; then
    codesign "${sign_args[@]}" "${preserve[@]}" "$file"
    signed=$((signed + 1))
  fi
done <<< "$files"

# 2. Nested bundles, deepest first (the app itself is signed last, below).
bundles=$(find "$app/Contents" \( -name '*.framework' -o -name '*.xpc' -o -name '*.appex' -o -name '*.bundle' -o -name '*.app' \) -type d -print \
          | awk -F/ '{print NF "\t" $0}' | sort -rn | cut -f2-)
while IFS= read -r bundle; do
  [ -n "$bundle" ] || continue
  codesign "${sign_args[@]}" "${preserve[@]}" "$bundle"
  signed=$((signed + 1))
done <<< "$bundles"

# 3. The app, with its entitlements (re-signing without them would strip them).
codesign "${sign_args[@]}" --entitlements "$entitlements" "$app"
signed=$((signed + 1))
echo "Signed $signed code objects in $(basename "$app") with identity $identity"
