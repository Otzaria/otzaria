#!/usr/bin/env bash
# Imports the macOS code-signing identity into a TEMPORARY keychain for this job.
#
# env (never arguments, never printed):
#   MACOS_SIGNING_P12_BASE64, MACOS_SIGNING_P12_PASSWORD
# usage: import_identity.sh <authorized-sha256> [<authorized-sha256> ...]
#
# Refuses any certificate whose SHA-256 is not listed (keys/keyring.json via
# tool/signing/cli.py authorized --purpose macos). On success exports
# MACOS_SIGNING_IDENTITY (SHA-1 of the certificate, what codesign selects) and
# MACOS_SIGNING_KEYCHAIN to $GITHUB_ENV. Always pair with remove_identity.sh in an
# `if: always()` step.
set -euo pipefail

[ $# -ge 1 ] || { echo "::error::no authorized macOS signing fingerprint: refusing to import an unspecified key" >&2; exit 1; }
: "${MACOS_SIGNING_P12_BASE64:?MACOS_SIGNING_P12_BASE64 is not set}"
: "${MACOS_SIGNING_P12_PASSWORD:?MACOS_SIGNING_P12_PASSWORD is not set}"

tmp_root=${RUNNER_TEMP:-$(mktemp -d)}
work=$(mktemp -d "$tmp_root/otzaria-sign.XXXXXX")
chmod 700 "$work"
keychain="$work/otzaria-signing.keychain-db"
cleanup_files() { rm -f "$work/identity.p12"; }
trap cleanup_files EXIT

umask 077
printf '%s' "$MACOS_SIGNING_P12_BASE64" | base64 --decode >"$work/identity.p12" \
  || { echo "::error::MACOS_SIGNING_P12_BASE64 is not valid base64" >&2; exit 1; }

# Check the certificate BEFORE it goes anywhere near the keychain.
cert_pem=$(openssl pkcs12 -in "$work/identity.p12" -passin env:MACOS_SIGNING_P12_PASSWORD -nokeys -clcerts 2>/dev/null) \
  || { echo "::error::cannot read the P12 (wrong password or corrupt file)" >&2; exit 1; }
sha256=$(printf '%s\n' "$cert_pem" | openssl x509 -noout -fingerprint -sha256 | cut -d= -f2 | tr -d ':' | tr 'a-f' 'A-F')
sha1=$(printf '%s\n' "$cert_pem" | openssl x509 -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':' | tr 'a-f' 'A-F')
ok=0
for allowed in "$@"; do
  [ "$(printf '%s' "$allowed" | tr 'a-f' 'A-F')" = "$sha256" ] && ok=1
done
[ "$ok" = 1 ] || { echo "::error::the certificate (SHA-256 $sha256) is not an authorized signing identity" >&2; exit 1; }
printf '%s\n' "$cert_pem" | openssl x509 -noout -text | grep -q "Code Signing" \
  || { echo "::error::the certificate does not have the Code Signing extended key usage" >&2; exit 1; }
printf '%s\n' "$cert_pem" >"$work/identity.crt.pem"

keychain_password=$(openssl rand -hex 24)
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$work/identity.p12" -k "$keychain" -P "$MACOS_SIGNING_P12_PASSWORD" \
  -T /usr/bin/codesign -T /usr/bin/security >/dev/null
# Let codesign use the key without a UI prompt.
security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" >/dev/null
# codesign finds identities through the search list; keep the existing entries.
existing=$(security list-keychains -d user | tr -d '"' | xargs)
# shellcheck disable=SC2086
security list-keychains -d user -s "$keychain" $existing

# A self-signed certificate is not trusted by the system, so `find-identity -v` lists it as
# invalid. First check whether codesign accepts it as it is (selecting by hash); only when it
# does not, trust it for code signing. Trust is changed on a CI runner ONLY (GITHUB_ACTIONS),
# in the admin domain through passwordless sudo: the per-user variant opens a GUI
# authorization dialog that hangs a headless runner forever. cleanup removes it again.
probe="$work/probe"
cp /bin/echo "$probe"
if ! codesign --force --sign "$sha1" --keychain "$keychain" --timestamp=none "$probe" >/dev/null 2>&1; then
  if [ "${GITHUB_ACTIONS:-}" = "true" ] && sudo -n true 2>/dev/null; then
    sudo -n security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$work/identity.crt.pem"
    cp "$work/identity.crt.pem" "$tmp_root/otzaria-signing-trusted.pem"
    echo "MACOS_SIGNING_TRUSTED_CERT=$tmp_root/otzaria-signing-trusted.pem" >>"${GITHUB_ENV:-/dev/null}"
    codesign --force --sign "$sha1" --keychain "$keychain" --timestamp=none "$probe" >/dev/null \
      || { echo "::error::codesign still cannot use the imported identity" >&2; exit 1; }
  else
    echo "::error::codesign cannot use the self-signed identity and trust can only be added on a CI runner" >&2
    exit 1
  fi
fi
rm -f "$probe"

echo "Imported macOS signing identity SHA-256 $sha256 (SHA-1 $sha1) into a temporary keychain."
if [ -n "${GITHUB_ENV:-}" ]; then
  {
    echo "MACOS_SIGNING_IDENTITY=$sha1"
    echo "MACOS_SIGNING_SHA256=$sha256"
    echo "MACOS_SIGNING_KEYCHAIN=$keychain"
  } >>"$GITHUB_ENV"
fi
