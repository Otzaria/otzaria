#!/usr/bin/env bash
# Regenerates the OpenPGP fixtures used by the Dart tests of the in-app release verifier
# (test/update/signature/). Fixtures hold PUBLIC keys, signatures and sample data only;
# every secret key is thrown away with the temporary GNUPGHOME.
#
# usage: bash tool/signing/tests/make_dart_fixtures.sh [<out-dir>]
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
out=${1:-$repo/test/update/signature/fixtures}
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

sample_sums() {
  printf '%s  otzaria-1.0.0-windows.exe\n' "$(printf 'otzaria installer bytes' | sha256sum | cut -d' ' -f1)"
  printf '%s  otzaria-update-windows-x64-1_1-to-2_2.zip\n' "$(printf 'delta package bytes' | sha256sum | cut -d' ' -f1)"
}
sample_sums >"$out/SHA256SUMS"
printf 'otzaria installer bytes' >"$out/otzaria-1.0.0-windows.exe"
printf 'delta package bytes' >"$out/otzaria-update-windows-x64-1_1-to-2_2.zip"

gpg_in() { # <home> <args...>
  local h=$1; shift
  gpg --homedir "$h" --batch --yes --pinentry-mode loopback --passphrase '' "$@"
}
new_keys() { # <dir> : release key pair through the real key script
  bash "$repo/tool/signing/scripts/new_openpgp_keys.sh" --test --out "$1" >/dev/null
}
import_secret() { # <home> <keydir>
  mkdir -p "$1"; chmod 700 "$1"
  gpg --homedir "$1" --batch --quiet --import "$2/release-signing-subkey.secret.asc" 2>/dev/null
}
fpr_of() { awk '/^primary key/{print $3}' "$1/fingerprints.txt"; }

# 1. the real release key pair (as the key script makes it): good signature
new_keys "$work/main"
import_secret "$work/h-main" "$work/main"
cp "$work/main/otzaria-release-signing-key.asc" "$out/release-key.asc"
gpg_in "$work/h-main" --armor --detach-sign --output "$out/SHA256SUMS.asc" "$out/SHA256SUMS"
gpg_in "$work/h-main" --detach-sign --output "$out/SHA256SUMS.sig" "$out/SHA256SUMS"
fpr_of "$work/main" >"$out/release-key.fingerprint"

# 2. an attacker's own key pair signing the very same bytes
new_keys "$work/attacker"
import_secret "$work/h-att" "$work/attacker"
cp "$work/attacker/otzaria-release-signing-key.asc" "$out/attacker-key.asc"
gpg_in "$work/h-att" --armor --detach-sign --output "$out/SHA256SUMS.attacker.asc" "$out/SHA256SUMS"
fpr_of "$work/attacker" >"$out/attacker-key.fingerprint"

# 3. a SHA-1 signature made with the real key (weak digest: must be refused)
gpg_in "$work/h-main" --digest-algo SHA1 --armor --detach-sign --output "$out/SHA256SUMS.sha1.asc" "$out/SHA256SUMS" 2>/dev/null || \
  gpg_in "$work/h-main" --weak-digest SHA1 --digest-algo SHA1 --armor --detach-sign --output "$out/SHA256SUMS.sha1.asc" "$out/SHA256SUMS"

# 4. a key whose signing subkey was revoked AFTER signing: public key with the revocation
h="$work/h-rev"; mkdir -p "$h"; chmod 700 "$h"
gpg_in "$h" --quick-generate-key "Otzaria Revoked Test <t@example.invalid>" rsa3072 cert 5y 2>/dev/null
rev_primary=$(gpg --homedir "$h" --list-keys --with-colons | awk -F: '$1=="fpr"{print $10; exit}')
gpg_in "$h" --quick-add-key "$rev_primary" rsa3072 sign 1y 2>/dev/null
gpg_in "$h" --armor --detach-sign --output "$out/SHA256SUMS.revoked.asc" "$out/SHA256SUMS"
printf 'key 1\nrevkey\ny\n0\nlost\n\ny\nsave\n' | gpg --homedir "$h" --batch --yes --pinentry-mode loopback --passphrase '' \
  --command-fd 0 --status-fd 2 --edit-key "$rev_primary" 2>/dev/null || true
gpg --homedir "$h" --armor --export "$rev_primary" >"$out/revoked-subkey-key.asc"
echo "$rev_primary" >"$out/revoked-subkey-key.fingerprint"

# 5. rotation: a key with two signing subkeys; the new one signs
h="$work/h-rot"; mkdir -p "$h"; chmod 700 "$h"
gpg_in "$h" --quick-generate-key "Otzaria Rotation Test <t@example.invalid>" rsa3072 cert 5y 2>/dev/null
rot_primary=$(gpg --homedir "$h" --list-keys --with-colons | awk -F: '$1=="fpr"{print $10; exit}')
gpg_in "$h" --quick-add-key "$rot_primary" rsa3072 sign 1y 2>/dev/null
sleep 1
gpg_in "$h" --quick-add-key "$rot_primary" rsa3072 sign 1y 2>/dev/null
newest=$(gpg --homedir "$h" --list-keys --with-colons | awk -F: '$1=="sub"{s=1} s&&$1=="fpr"{last=$10} END{print last}')
gpg_in "$h" --armor --detach-sign -u "$newest!" --output "$out/SHA256SUMS.rotated.asc" "$out/SHA256SUMS"
gpg --homedir "$h" --armor --export "$rot_primary" >"$out/rotation-key.asc"
echo "$rot_primary" >"$out/rotation-key.fingerprint"

# 6. signed assets manifests as the create_release job produces them (current tag and an old tag)
h_installer=$(sha256sum "$out/otzaria-1.0.0-windows.exe" | cut -d' ' -f1)
h_delta=$(sha256sum "$out/otzaria-update-windows-x64-1_1-to-2_2.zip" | cut -d' ' -f1)
manifest() { # <tag>
  printf '{
  "assets": [
    {"name": "otzaria-1.0.0-windows.exe", "sha256": "%s", "size": %s},
    {"name": "otzaria-update-windows-x64-1_1-to-2_2.zip", "sha256": "%s", "size": %s}
  ],
  "releaseTag": "%s",
  "schemaVersion": 1
}
'     "$h_installer" "$(stat -c %s "$out/otzaria-1.0.0-windows.exe")" "$h_delta" "$(stat -c %s "$out/otzaria-update-windows-x64-1_1-to-2_2.zip")" "$1"
}
manifest "1.0.0+5" >"$out/otzaria-release-assets.json"
gpg_in "$work/h-main" --armor --detach-sign --output "$out/otzaria-release-assets.json.asc" "$out/otzaria-release-assets.json"
manifest "0.9.0+1" >"$out/otzaria-release-assets.old.json"
gpg_in "$work/h-main" --armor --detach-sign --output "$out/otzaria-release-assets.old.json.asc" "$out/otzaria-release-assets.old.json"

ls -1 "$out"
