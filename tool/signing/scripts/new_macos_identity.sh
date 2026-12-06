#!/usr/bin/env bash
# One-off creation of a local (self-signed) macOS code-signing identity for Otzaria,
# as a PKCS#12 file for MACOS_SIGNING_P12_BASE64 / MACOS_SIGNING_P12_PASSWORD.
# Works on any machine with OpenSSL; the Keychain import happens in CI on the
# macOS runner (temporary keychain, see docs/security/key-management.md).
#
# usage: new_macos_identity.sh --out DIR (--test | --production --password-file FILE) [--years 3]
#
# DIR must be new and OUTSIDE any git checkout. This is NOT an Apple Developer ID:
# Gatekeeper does not trust it and it cannot be notarized.
set -euo pipefail

mode=""; out=""; passfile=""; years=3
while [ $# -gt 0 ]; do
  case "$1" in
    --out) out=${2:?}; shift 2 ;;
    --test|--production) [ -z "$mode" ] || { echo "choose exactly one mode" >&2; exit 2; }; mode=${1#--}; shift ;;
    --password-file) passfile=${2:?}; shift 2 ;;
    --years) years=${2:?}; shift 2 ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$mode" ] || { echo "choose --test or --production" >&2; exit 2; }
[ -n "$out" ] || { echo "--out DIR is required" >&2; exit 2; }
if [ "$mode" = production ]; then
  if [ ! -f "$passfile" ] || ! password=$(head -n 1 <"$passfile" | tr -d '\r\n') || [ -z "$password" ]; then
    echo "--production needs --password-file with a non-empty first line" >&2; exit 2
  fi
fi
case "$years" in ''|0*|*[!0-9]*) echo "--years must be a positive integer" >&2; exit 2 ;; esac
command -v openssl >/dev/null || { echo "openssl is not installed" >&2; exit 2; }
command -v git >/dev/null || { echo "git is not installed" >&2; exit 2; }

# Check the nearest existing ancestor first: never create a key directory inside a repo.
probe=$out
while [ ! -d "$probe" ]; do probe=$(dirname -- "$probe"); done
if git -C "$probe" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "refusing: $out is inside a git work tree. Choose a directory outside any repository." >&2
  exit 2
fi
umask 077
mkdir -p -- "$(dirname -- "$out")"
mkdir -- "$out" || { echo "--out must be a new directory" >&2; exit 2; }
out=$(cd "$out" && pwd -P)

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

if [ "$mode" = test ]; then
  openssl rand -base64 24 | tr -d '\r\n' >"$work/pass"  # Windows openssl ends lines with CR LF
  cp "$work/pass" "$out/test.password"
  cn="otzaria.org (TEST)"
else
  printf '%s' "$password" >"$work/pass"
  unset password
  cn="otzaria.org"
fi

cat >"$work/openssl.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $cn
O = Otzaria Project
C = IL
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

openssl req -x509 -newkey rsa:3072 -sha256 -days $((years * 365)) -nodes \
  -config "$work/openssl.cnf" -keyout "$work/key.pem" -out "$out/otzaria-macos-signing.crt.pem" 2>/dev/null
# SHA-1 3DES PBE: the PKCS#12 flavour every macOS `security import` can read
# (OpenSSL 3 defaults to AES-256, which older macOS versions reject).
# stdin also works with native Windows OpenSSL: Git Bash does not translate a
# POSIX path embedded in a file: passphrase argument.
openssl pkcs12 -export \
  -inkey "$work/key.pem" -in "$out/otzaria-macos-signing.crt.pem" \
  -name "Otzaria Code Signing" \
  -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
  -passout stdin -out "$out/otzaria-macos-signing.p12" <"$work/pass"

sha256=$(openssl x509 -in "$out/otzaria-macos-signing.crt.pem" -noout -fingerprint -sha256 | cut -d= -f2 | tr -d ':')
sha1=$(openssl x509 -in "$out/otzaria-macos-signing.crt.pem" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':')
notafter=$(openssl x509 -in "$out/otzaria-macos-signing.crt.pem" -noout -enddate | cut -d= -f2)
notafter_iso=$(date -u -d "$notafter" +%F 2>/dev/null || date -j -u -f "%b %e %T %Y %Z" "$notafter" +%F 2>/dev/null || echo "")
base64 <"$out/otzaria-macos-signing.p12" | tr -d '\r\n' >"$out/MACOS_SIGNING_P12_BASE64.txt"
printf 'sha256       %s\nsha1 (codesign id) %s\nnot after    %s\nmode         %s\n' \
  "$sha256" "$sha1" "$notafter_iso" "$mode" >"$out/fingerprints.txt"
cat >"$out/keyring-entry.json" <<EOF
{
  "id": "macos-signing-$(date -u +%Y)-$mode",
  "purpose": "macos",
  "fingerprint": "$sha256",
  "sha1Thumbprint": "$sha1",
  "notAfter": "$notafter_iso",
  "status": "active",
  "environment": "$mode",
  "file": "otzaria-macos-signing.crt.pem"
}
EOF
echo "Identity written to $out"
echo "  SHA-256 $sha256"
echo "  SHA-1   $sha1 (the identity codesign selects)"
if [ "$mode" = production ]; then
  echo "Next: back up the .p12 and its password offline, set the GitHub secrets, publish only the certificate."
fi
