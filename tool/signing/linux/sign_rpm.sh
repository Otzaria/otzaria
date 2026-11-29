#!/usr/bin/env bash
# Signs RPM packages with the Otzaria Linux package-signing key and verifies them.
#
# usage: sign_rpm.sh --authorized <primary-fingerprint> [--authorized ...] <package.rpm> [...]
# env (never arguments, never printed):
#   LINUX_RPM_SIGNING_KEY         ASCII-armored secret SUBKEY export (primary key stays offline)
#   LINUX_RPM_SIGNING_PASSPHRASE  its passphrase (may be empty for TEST keys)
#
# Run AFTER every change to the package: rpmsign rewrites the package, so a later
# modification would invalidate the signature. The temporary GNUPGHOME is
# removed on exit, including on failure. Needs: gpg, rpm (rpmsign, rpmkeys).
set -euo pipefail

authorized=()
packages=()
while [ $# -gt 0 ]; do
  case "$1" in
    --authorized) authorized+=("$(printf '%s' "${2:?}" | tr -d ' :' | tr 'a-f' 'A-F')"); shift 2 ;;
    *) packages+=("$1"); shift ;;
  esac
done
[ ${#authorized[@]} -gt 0 ] || { echo "::error::no authorized RPM signing fingerprint: refusing an unspecified key" >&2; exit 1; }
[ ${#packages[@]} -gt 0 ] || { echo "::error::no RPM package given" >&2; exit 1; }
: "${LINUX_RPM_SIGNING_KEY:?LINUX_RPM_SIGNING_KEY is not set}"
command -v rpmsign >/dev/null || { echo "::error::rpmsign is not installed (package rpm)" >&2; exit 1; }
command -v gpg >/dev/null || { echo "::error::gpg is not installed" >&2; exit 1; }
for p in "${packages[@]}"; do [ -f "$p" ] || { echo "::error::package not found: $p" >&2; exit 1; }; done

umask 077
home=$(mktemp -d)
rpmdb=
cleanup() {
  gpgconf --homedir "$home" --kill all >/dev/null 2>&1 || true
  [ -f "$home/pass" ] && shred -u "$home/pass" 2>/dev/null || true
  rm -rf "$home"
  [ -z "$rpmdb" ] || rm -rf "$rpmdb"
}
trap cleanup EXIT
rpmdb=$(mktemp -d)
printf '%s' "${LINUX_RPM_SIGNING_PASSPHRASE:-}" >"$home/pass"

printf '%s\n' "$LINUX_RPM_SIGNING_KEY" | gpg --homedir "$home" --batch --quiet --import 2>/dev/null \
  || { echo "::error::could not import LINUX_RPM_SIGNING_KEY" >&2; exit 1; }

# The primary key's fingerprint is what the keyring lists; the signing subkey is what signs.
secret_keys=$(gpg --homedir "$home" --list-secret-keys --with-colons)
primary=$(awk -F: '$1=="sec"{s=($15=="#")} s&&$1=="fpr"{print $10; s=0}' <<<"$secret_keys")
subkey=$(awk -F: '$1=="ssb"{s=($12~/s/ && $15=="+")} s&&$1=="fpr"{print $10; s=0}' <<<"$secret_keys")
[[ $(grep -c '^sec:' <<<"$secret_keys") = 1 && $primary =~ ^[A-F0-9]{40}$ && $subkey =~ ^[A-F0-9]{40}$ ]] \
  || { echo "::error::expected one signing subkey without its primary secret key" >&2; exit 1; }
ok=0
for a in "${authorized[@]}"; do [ "$a" = "$primary" ] && ok=1; done
[ "$ok" = 1 ] || { echo "::error::the imported key (primary $primary) is not an authorized RPM signing identity" >&2; exit 1; }

gpg --homedir "$home" --batch --armor --export "$primary" >"$home/public.asc"
rpmkeys --dbpath "$rpmdb" --import "$home/public.asc"

# The default __gpg_sign_cmd is kept (it differs between rpm versions); only gpg's options are added.
extra="--homedir $home --batch --pinentry-mode loopback --passphrase-file $home/pass"
for pkg in "${packages[@]}"; do
  rpmsign --define "__gpg $(command -v gpg)" --define "_gpg_path $home" --define "_gpg_name $subkey!" \
          --define "_gpg_sign_cmd_extra_args $extra" --addsign "$pkg" >/dev/null
  # Verify against a throwaway rpm database that holds only our public key.
  bad=0
  out=$(LC_ALL=C rpmkeys --dbpath "$rpmdb" --checksig --verbose "$pkg" 2>&1) || bad=1
  # Failure markers are words; BAD can also occur inside a valid key fingerprint.
  grep -Eqi '(^|[^[:alnum:]_])(NOT OK|NOKEY|BAD|MISSING)([^[:alnum:]_]|$)' <<<"$out" && bad=1
  # rpm 4.18: 'Signature, key ID abcd: OK'; rpm 4.19+: 'signature, key fingerprint: abcd...: OK'
  grep -Eqi 'signature, key (ID|fingerprint:?) [0-9a-f]+: OK' <<<"$out" || bad=1
  if [ "$bad" = 1 ]; then echo "::error::signature check failed for $pkg:"; echo "$out"; exit 1; fi
  echo "Signed and verified $(basename "$pkg") with key $primary (signing subkey ${subkey: -16})"
done
