#!/usr/bin/env bash
# Optional (fork owner): lets the release workflow SIGN and ATTEST in YOUR FORK with throw-away
# TEST keys, so a full build can be tried without any production secret.
#
# usage: setup_fork_test_secrets.sh --repo OWNER/FORK --public-key-out FILE [--dry-run]
#
# Needs: Actions enabled on the fork, `gh` logged in with admin rights on it, bash, openssl, gpg and
# (for the Windows part) PowerShell on Windows. Creates test keys in a temp folder OUTSIDE any
# repository, uploads them as repository secrets, sets SIGNING_ENVIRONMENT=test and the matching
# SIGNING_TEST_FINGERPRINTS_* variables (test fingerprints are honoured only while
# SIGNING_ENVIRONMENT=test and never authorize anything in the official repository), then
# deletes the key folder. Attestations made in a fork prove the mechanism only.
set -euo pipefail

repo=""; public_key_out=""; dry=0
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) repo=${2:?}; shift 2 ;;
    --public-key-out) public_key_out=${2:?}; shift 2 ;;
    --dry-run) dry=1; shift ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$repo" ] || { echo "--repo OWNER/FORK is required" >&2; exit 2; }
[ "$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')" != "otzaria/otzaria" ] || { echo "refusing: test keys must never be set on the official repository" >&2; exit 2; }
[ "$dry" = 1 ] || [ -n "$public_key_out" ] || { echo "--public-key-out FILE is required" >&2; exit 2; }

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
secret() { if [ "$dry" = 1 ]; then echo "+ would set secret $1"; else gh secret set "$1" --repo "$repo" <"$2" >/dev/null && echo "set $1"; fi; }
variable() { if [ "$dry" = 1 ]; then echo "+ would set variable $1=$2"; else gh variable set "$1" --repo "$repo" --body "$2" >/dev/null && echo "set $1"; fi; }

bash "$here/new_openpgp_keys.sh" --test --out "$work/release" >/dev/null
bash "$here/new_openpgp_keys.sh" --test --purpose linux-rpm --out "$work/rpm" >/dev/null
bash "$here/new_macos_identity.sh" --test --out "$work/macos" >/dev/null
if [ "$dry" = 0 ]; then
  (set -o noclobber; cat "$work/release/otzaria-release-signing-key.asc" >"$public_key_out")
fi
secret RELEASE_GPG_PRIVATE_SUBKEY "$work/release/release-signing-subkey.secret.asc"
secret LINUX_RPM_SIGNING_KEY "$work/rpm/release-signing-subkey.secret.asc"
secret MACOS_SIGNING_P12_BASE64 "$work/macos/MACOS_SIGNING_P12_BASE64.txt"
tr -d '\r\n' <"$work/macos/test.password" >"$work/macos.pw"; secret MACOS_SIGNING_P12_PASSWORD "$work/macos.pw"
variable SIGNING_ENVIRONMENT test
variable SIGNING_TEST_FINGERPRINTS_RELEASE_MANIFEST "$(awk '/^primary key/{print $3}' "$work/release/fingerprints.txt")"
variable SIGNING_TEST_FINGERPRINTS_LINUX_RPM "$(awk '/^primary key/{print $3}' "$work/rpm/fingerprints.txt")"
variable SIGNING_TEST_FINGERPRINTS_MACOS "$(awk '/^sha256/{print $2}' "$work/macos/fingerprints.txt")"

case $(uname -s) in MINGW*|MSYS*|CYGWIN*) windows=true ;; *) windows=false ;; esac
if [ "$windows" = true ] && command -v pwsh >/dev/null 2>&1; then
  pwsh -NoProfile -File "$here/new_windows_certificate.ps1" -OutDir "$work/windows" -Test >/dev/null
  secret WINDOWS_SIGNING_PFX_BASE64 "$work/windows/WINDOWS_SIGNING_PFX_BASE64.txt"
  tr -d '\r\n' <"$work/windows/test.password" >"$work/win.pw"; secret WINDOWS_SIGNING_PFX_PASSWORD "$work/win.pw"
  variable SIGNING_TEST_FINGERPRINTS_WINDOWS "$(awk '/^sha256/{print $2}' "$work/windows/fingerprints.txt")"
else
  echo "(no Windows PowerShell here: Windows signing is skipped in the fork unless you add those two secrets yourself)"
fi
echo "Android: the existing ANDROID_KEYSTORE_* secrets of the fork are used; add SIGNING_TEST_FINGERPRINTS_ANDROID = the SHA-256 of that keystore's certificate."
echo "Commit the test public key as tool/signing/keys/otzaria-release-signing-key.asc in the fork before dispatching a draft_only run."
