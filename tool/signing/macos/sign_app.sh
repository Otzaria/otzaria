#!/usr/bin/env bash
# Signs a macOS .app bundle from the inside out, replacing the old ad-hoc step.
#
# usage: sign_app.sh <App.app> <identity> <entitlements.plist>
#   identity  = the certificate SHA-1 (MACOS_SIGNING_IDENTITY) or "-" for ad-hoc.
#
# Order: every nested Mach-O file (deepest first), then every nested bundle
# (.framework/.xpc/.appex/.bundle/.app, deepest first), and the app last with its
# entitlements. `--deep` is not used for signing: each piece is signed explicitly,
# so nothing is skipped or signed twice with different metadata. `--deep` is only
# used by verify_app.sh as an additional check.
set -euo pipefail

app=${1:?usage: sign_app.sh <App.app> <identity> <entitlements>}
identity=${2:?identity (certificate SHA-1, or -) is required}
entitlements=${3:?entitlements plist is required}
[ -d "$app" ] || { echo "::error::not a directory: $app" >&2; exit 1; }
[ -f "$entitlements" ] || { echo "::error::entitlements file not found: $entitlements" >&2; exit 1; }

sign_args=(--force --sign "$identity" --timestamp=none)
if [ -n "${MACOS_SIGNING_KEYCHAIN:-}" ] && [ "$identity" != "-" ]; then
  sign_args+=(--keychain "$MACOS_SIGNING_KEYCHAIN")
fi
# Keep what Xcode put on a nested binary (entitlements, flags). The designated requirement is NOT kept:
# an old one names the previous certificate and would make the new signature invalid.
preserve=(--preserve-metadata=entitlements,flags)

depth() { awk -F/ '{print NF}' <<<"$1"; }
signed=0

# 1. Loose Mach-O files, deepest first. Symlinks are skipped (find -type f).
while IFS= read -r file; do
  if file -b "$file" | grep -q 'Mach-O'; then
    codesign "${sign_args[@]}" "${preserve[@]}" "$file"
    signed=$((signed + 1))
  fi
done < <(find "$app/Contents" -type f -print | awk -F/ '{print NF "\t" $0}' | sort -rn | cut -f2-)

# 2. Nested bundles, deepest first (the app itself is signed last, below).
while IFS= read -r bundle; do
  codesign "${sign_args[@]}" "${preserve[@]}" "$bundle"
  signed=$((signed + 1))
done < <(find "$app/Contents" \( -name '*.framework' -o -name '*.xpc' -o -name '*.appex' -o -name '*.bundle' -o -name '*.app' \) -type d -print \
          | awk -F/ '{print NF "\t" $0}' | sort -rn | cut -f2-)

# 3. The app, with its entitlements (re-signing without them would strip them).
codesign "${sign_args[@]}" --entitlements "$entitlements" "$app"
signed=$((signed + 1))
echo "Signed $signed code objects in $(basename "$app") with identity $identity"
