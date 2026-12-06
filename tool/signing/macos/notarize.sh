#!/usr/bin/env bash
# Notarizes a signed macOS artifact with Apple and staples the ticket.
#
#   *** IMPLEMENTED, NOT EXERCISED AGAINST APPLE: the project has no Apple Developer account. ***
#   It is covered by unit tests with fake xcrun/spctl tools only (tool/signing/tests/test_apple_developer_id.py).
#
# usage: notarize.sh <artifact> [<staple-target>]
#   artifact       what is submitted: a .zip (of the .app, made with ditto), a .dmg or a .pkg
#   staple-target  what the ticket is stapled to (default: the artifact when it is a .dmg/.pkg;
#                  for a .zip pass the .app that was zipped)
#
# Credentials come from the ENVIRONMENT only and are never printed (nothing is echoed with `set -x`):
#   App Store Connect API key (preferred):
#     APPLE_API_KEY_P8_BASE64  base64 of the AuthKey_XXXX.p8 file
#     APPLE_API_KEY_ID         key id
#     APPLE_API_ISSUER_ID      issuer id
#   or Apple ID:
#     APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD, APPLE_TEAM_ID
# Either complete set is accepted. If neither is complete the script FAILS: it never falls back to
# an unnotarized artifact, to ad-hoc or to a self-signed identity.
#
# NOTARIZE_DRY_RUN=1 validates the configuration and prints the commands (secrets redacted)
# without calling Apple.
set -euo pipefail
set +x

artifact=${1:?usage: notarize.sh <artifact> [<staple-target>]}
[ -e "$artifact" ] || { echo "::error::not found: $artifact" >&2; exit 1; }
case "$artifact" in
  *.zip | *.dmg | *.pkg) ;;
  *) echo "::error::only a .zip, .dmg or .pkg can be submitted for notarization: $artifact" >&2; exit 1 ;;
esac
staple_target=${2:-}
if [ -z "$staple_target" ]; then
  case "$artifact" in
    *.dmg | *.pkg) staple_target=$artifact ;;
    *) echo "::error::a .zip is submitted, but the ticket must be stapled to the .app: pass it as the second argument" >&2; exit 1 ;;
  esac
fi
dry=${NOTARIZE_DRY_RUN:-0}

missing=()
have_api=1
for name in APPLE_API_KEY_P8_BASE64 APPLE_API_KEY_ID APPLE_API_ISSUER_ID; do
  [ -n "${!name:-}" ] || { have_api=0; missing+=("$name"); }
done
have_id=1
id_missing=()
for name in APPLE_ID APPLE_APP_SPECIFIC_PASSWORD APPLE_TEAM_ID; do
  [ -n "${!name:-}" ] || { have_id=0; id_missing+=("$name"); }
done
if [ "$have_api" != 1 ] && [ "$have_id" != 1 ]; then
  {
    echo "::error::notarization credentials are incomplete; refusing to continue without notarization."
    echo "::error::App Store Connect API key needs: ${missing[*]}"
    echo "::error::or Apple ID needs: ${id_missing[*]}"
  } >&2
  exit 1
fi

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/otzaria-notary.XXXXXX")
chmod 700 "$work"
cleanup() { [ -z "${key_file:-}" ] || { rm -f "$key_file"; }; rm -rf "$work"; }
trap cleanup EXIT

auth=()
redacted=()
if [ "$have_api" = 1 ]; then
  key_file="$work/AuthKey.p8"
  umask 077
  printf '%s' "$APPLE_API_KEY_P8_BASE64" | base64 --decode >"$key_file" \
    || { echo "::error::APPLE_API_KEY_P8_BASE64 is not valid base64" >&2; exit 1; }
  auth=(--key "$key_file" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID")
  redacted=(--key "<AuthKey.p8>" --key-id "<key id>" --issuer "<issuer id>")
else
  auth=(--apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --team-id "$APPLE_TEAM_ID")
  redacted=(--apple-id "<apple id>" --password "<app-specific password>" --team-id "<team id>")
fi

submit_out="$work/submit.json"
echo "== submit $(basename "$artifact") to the Apple notary service"
if [ "$dry" = 1 ]; then
  echo "+ xcrun notarytool submit $artifact ${redacted[*]} --wait --timeout 30m --output-format json"
  echo "+ xcrun stapler staple $staple_target"
  echo "+ xcrun stapler validate $staple_target"
  echo "+ spctl --assess --type execute -vv $staple_target   (for an .app; --type open --context context:primary-signature for a .dmg)"
  echo "notarize.sh dry run: configuration is complete, nothing was sent to Apple."
  exit 0
fi

xcrun notarytool submit "$artifact" "${auth[@]}" --wait --timeout 30m --output-format json >"$submit_out" \
  || { echo "::error::notarytool submit failed" >&2; cat "$submit_out" >&2 || true; exit 1; }
status=$(plutil -extract status raw -o - "$submit_out" 2>/dev/null || true)
submission_id=$(plutil -extract id raw -o - "$submit_out" 2>/dev/null || true)
echo "notarization status: ${status:-unknown} (submission ${submission_id:-unknown})"
if [ "$status" != "Accepted" ]; then
  [ -z "$submission_id" ] || xcrun notarytool log "$submission_id" "${auth[@]}" >&2 || true
  echo "::error::Apple did not accept $(basename "$artifact"): status ${status:-unknown}" >&2
  exit 1
fi

echo "== staple"
xcrun stapler staple "$staple_target"
xcrun stapler validate "$staple_target"

echo "== Gatekeeper assessment"
case "$staple_target" in
  *.app) spctl --assess --type execute -vv "$staple_target" ;;
  *.dmg) spctl --assess --type open --context context:primary-signature -vv "$staple_target" ;;
  *.pkg) spctl --assess --type install -vv "$staple_target" ;;
esac
echo "notarized and stapled: $staple_target"
