#!/usr/bin/env bash
# One-off generation of the Otzaria release-signing OpenPGP key pair:
# a certify-only primary key (keep OFFLINE) and a signing subkey (the only part
# that goes into GitHub as RELEASE_GPG_PRIVATE_SUBKEY).
#
# usage: new_openpgp_keys.sh --out DIR (--test | --production --passphrase-file FILE)
#                            [--purpose release-manifest|linux-rpm]
#                            [--primary-expiry 5y] [--subkey-expiry 1y]
#
#   --test         throw-away key, empty passphrase unless --passphrase-file is given (a
#                  signing-validation run gives a random one), uid marked "(TEST)". Never
#                  put a test key into the production environment.
#   --purpose      release-manifest (default) or linux-rpm: a SEPARATE key for RPM packages.
#   --production   requires a passphrase file. Run on an offline, trusted
#                  machine, by the key owner, never inside CI or an AI session.
#
# DIR must be new and OUTSIDE any git checkout.
# Nothing secret is printed. Written to DIR:
#   <public key file>                 otzaria-release-signing-key.asc, or
#                                     otzaria-linux-rpm-signing-key.asc with --purpose linux-rpm
#   release-signing-subkey.secret.asc secret SUBKEY only  -> GitHub secret
#   primary-key.secret.asc            primary secret key  -> encrypted offline backup
#   revocation-certificate.asc        keep separately from the primary key
#   fingerprints.txt, keyring-entry.json
set -euo pipefail

mode=""; out=""; passfile=""; primary_expiry="5y"; subkey_expiry="1y"; purpose="release-manifest"
while [ $# -gt 0 ]; do
  case "$1" in
    --out) out=${2:?}; shift 2 ;;
    --test|--production) [ -z "$mode" ] || { echo "choose exactly one mode" >&2; exit 2; }; mode=${1#--}; shift ;;
    --passphrase-file) passfile=${2:?}; shift 2 ;;
    --purpose) purpose=${2:?}; shift 2 ;;
    --primary-expiry) primary_expiry=${2:?}; shift 2 ;;
    --subkey-expiry) subkey_expiry=${2:?}; shift 2 ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$mode" ] || { echo "choose --test or --production" >&2; exit 2; }
case "$purpose" in
  release-manifest) pubname="otzaria-release-signing-key.asc"; title="Release Signing" ;;
  linux-rpm) pubname="otzaria-linux-rpm-signing-key.asc"; title="Linux Package Signing" ;;
  *) echo "--purpose must be release-manifest or linux-rpm" >&2; exit 2 ;;
esac
[ -n "$out" ] || { echo "--out DIR is required" >&2; exit 2; }
if [ "$mode" = production ] || [ -n "$passfile" ]; then
  if [ ! -f "$passfile" ] || ! password=$(head -n 1 <"$passfile" | tr -d '\r\n') || [ -z "$password" ]; then
    echo "--production (or a given --passphrase-file) needs a file with a non-empty first line" >&2; exit 2
  fi
fi
command -v gpg >/dev/null || { echo "gpg is not installed" >&2; exit 2; }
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

home=$(mktemp -d)
chmod 700 "$home"
cleanup() { gpgconf --homedir "$home" --kill all >/dev/null 2>&1 || true; rm -rf "$home"; }
trap cleanup EXIT

if [ -n "${password:-}" ]; then
  printf '%s' "$password" >"$home/pass"
  unset password
else
  : >"$home/pass"  # test key without a passphrase
fi
if [ "$mode" = test ]; then label="Otzaria $title (TEST)"; else label="Otzaria $title"; fi
chmod 600 "$home/pass"
G=(gpg --homedir "$home" --batch --yes --pinentry-mode loopback --passphrase-file "$home/pass")
uid="$label <otzaria.1@gmail.com>"

"${G[@]}" --quick-generate-key "$uid" rsa4096 cert "$primary_expiry" 2>"$home/gen.log" \
  || { cat "$home/gen.log" >&2; exit 1; }
primary=$("${G[@]}" --list-keys --with-colons | awk -F: '$1=="fpr"{print $10; exit}')
"${G[@]}" --quick-add-key "$primary" rsa4096 sign "$subkey_expiry" 2>>"$home/gen.log"
subkey=$("${G[@]}" --list-keys --with-colons | awk -F: '$1=="sub"{s=1} s&&$1=="fpr"{print $10; exit}')
[ -n "$primary" ] && [ -n "$subkey" ] || { echo "could not read the generated fingerprints" >&2; exit 1; }

"${G[@]}" --armor --export "$primary" >"$out/$pubname"
"${G[@]}" --armor --export-secret-subkeys "$subkey!" >"$out/release-signing-subkey.secret.asc"
"${G[@]}" --armor --export-secret-keys "$primary" >"$out/primary-key.secret.asc"
printf 'y\n0\nRevocation certificate created at key generation\n\ny\n' |
  gpg --homedir "$home" --no-tty --pinentry-mode loopback --passphrase-file "$home/pass" \
      --command-fd 0 --output "$out/revocation-certificate.asc" --armor --gen-revoke "$primary" \
      >/dev/null 2>"$home/rev.log" || { cat "$home/rev.log" >&2; exit 1; }

# Expiry date of the signing subkey, read back from gpg itself (portable: no GNU/BSD date flags).
exp_epoch=$("${G[@]}" --list-keys --with-colons "$primary" | awk -F: '$1=="sub"{print $7; exit}')
notafter=$(python3 -c 'import sys,datetime; print(datetime.datetime.fromtimestamp(int(sys.argv[1]), datetime.timezone.utc).date().isoformat())' "$exp_epoch" 2>/dev/null   || date -u -d "@$exp_epoch" +%F 2>/dev/null || date -u -r "$exp_epoch" +%F 2>/dev/null || echo "")
{
  echo "primary key  $primary"
  echo "signing key  $subkey"
  echo "uid          $uid"
  echo "mode         $mode"
} >"$out/fingerprints.txt"
cat >"$out/keyring-entry.json" <<EOF
{
  "id": "$purpose-$(date -u +%Y)${mode:+-$mode}",
  "purpose": "$purpose",
  "fingerprint": "$primary",
  "signingSubkeyFingerprint": "$subkey",
  "notAfter": "$notafter",
  "status": "active",
  "environment": "$mode",
  "file": "$pubname"
}
EOF
echo "Key set written to $out"
echo "  primary key  $primary"
echo "  signing key  $subkey"
if [ "$mode" = production ]; then
  echo "Next: move primary-key.secret.asc and revocation-certificate.asc to separate offline encrypted media,"
  echo "then delete them from this machine. Only release-signing-subkey.secret.asc goes to GitHub."
fi
