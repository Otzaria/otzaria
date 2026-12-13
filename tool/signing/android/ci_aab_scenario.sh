#!/usr/bin/env bash
# CI scenario for the AAB (Google Play upload bundle) verification, with REAL tools and TEST keys:
# builds a sample AAB with aapt2 + bundletool, signs it with throw-away upload key A and checks that
# `signing/cli.py verify-android-aab` (jarsigner + keytool + the Python certificate reader + bundletool
# validate) accepts it, and refuses: another key, an unsigned bundle, a changed byte, an entry added after
# signing, two signers, a signed bundle that bundletool rejects, and a test key in a production run.
#
# usage: ci_aab_scenario.sh <repo-root> <work-dir>      env: ANDROID_SDK_ROOT, BUNDLETOOL_JAR
set -uo pipefail

repo=${1:?repo root}; work=${2:?work dir}
: "${BUNDLETOOL_JAR:?}"; : "${ANDROID_SDK_ROOT:?}"
mkdir -p "$work"; work=$(cd "$work" && pwd)
failures=0
pass() { printf 'PASS  %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; failures=$((failures + 1)); }

cli() { python3 "$repo/tool/signing/cli.py" verify-android-aab --bundletool "$BUNDLETOOL_JAR" --aab "$@"; }
expect() { # expect <0|1> <description> <command...>
  local want=$1 description=$2; shift 2
  "$@" >"$work/last.log" 2>&1; local rc=$?
  if [ "$rc" = "$want" ]; then pass "$description (exit $rc)"; else fail "$description: expected exit $want, got $rc"; sed 's/^/      /' "$work/last.log" | tail -15; fi
}

head -c 18 /dev/urandom | base64 | tr -d '/+=' >"$work/pass.txt"; echo "::add-mask::$(cat "$work/pass.txt")"
for k in A B; do
  keytool -genkeypair -keystore "$work/$k.jks" -storepass:file "$work/pass.txt" -keypass:file "$work/pass.txt" \
    -alias "upload$k" -keyalg RSA -keysize 2048 -validity 3650 -dname "CN=Otzaria TEST upload $k, O=Otzaria TEST" >/dev/null 2>&1
  keytool -exportcert -keystore "$work/$k.jks" -storepass:file "$work/pass.txt" -alias "upload$k" -file "$work/$k.cer" >/dev/null 2>&1
  eval "fp$k=$(openssl x509 -inform der -in "$work/$k.cer" -noout -fingerprint -sha256 | cut -d= -f2 | tr -d ':')"
done
echo "test upload key A sha256 $fpA"; echo "test upload key B sha256 $fpB"

build() { bash "$repo/tool/signing/android/sample_app.sh" aab --out "$1" --version-code 1 "${@:2}"; }
build "$work/a.aab" --keystore "$work/A.jks" --alias uploadA --pass-file "$work/pass.txt" || exit 1
build "$work/b.aab" --keystore "$work/B.jks" --alias uploadB --pass-file "$work/pass.txt" || exit 1
build "$work/unsigned.aab" --sign none || exit 1
unzip -l "$work/a.aab" | tail -12

export SIGNING_ENVIRONMENT=test SIGNING_TEST_FINGERPRINTS_ANDROID_AAB="$fpA"
expect 0 "AAB signed with the authorized upload key is accepted" cli "$work/a.aab"
grep -q "upload-key SHA-256 $fpA" "$work/last.log" && pass "the printed signer fingerprint is key A's" || fail "wrong fingerprint printed"
expect 1 "AAB signed with a different key is refused" cli "$work/b.aab"
expect 1 "unsigned AAB is refused" cli "$work/unsigned.aab"

python3 - "$work" <<'PYEOF'
import shutil, sys, zipfile
work = sys.argv[1]
src = work + "/a.aab"
# one byte of one entry changed, the signature files untouched
with zipfile.ZipFile(src) as a, zipfile.ZipFile(work + "/tampered.aab", "w", zipfile.ZIP_DEFLATED) as b:
    for info in a.infolist():
        data = a.read(info.filename)
        if info.filename == "base/manifest/AndroidManifest.xml":
            data = data[:-1] + bytes([data[-1] ^ 0xFF])
        b.writestr(info, data)
# an entry appended after signing
shutil.copy(src, work + "/added.aab")
with zipfile.ZipFile(work + "/added.aab", "a") as z:
    z.writestr("base/assets/injected.bin", b"not signed")
# a zip that is not an app bundle at all, but signed below
with zipfile.ZipFile(work + "/junk.aab", "w") as z:
    z.writestr("hello.txt", "not an app bundle")
PYEOF
expect 1 "AAB with one changed byte is refused" cli "$work/tampered.aab"
expect 1 "AAB with an entry added after signing is refused" cli "$work/added.aab"
cp "$work/a.aab" "$work/two.aab"
jarsigner -keystore "$work/B.jks" -storepass:file "$work/pass.txt" -keypass:file "$work/pass.txt" -digestalg SHA-256 -sigalg SHA256withRSA "$work/two.aab" uploadB >/dev/null 2>&1
export SIGNING_TEST_FINGERPRINTS_ANDROID_AAB="$fpA,$fpB"
expect 1 "AAB with two signers is refused although both keys are authorized" cli "$work/two.aab"
jarsigner -keystore "$work/A.jks" -storepass:file "$work/pass.txt" -keypass:file "$work/pass.txt" -digestalg SHA-256 -sigalg SHA256withRSA "$work/junk.aab" uploadA >/dev/null 2>&1
export SIGNING_TEST_FINGERPRINTS_ANDROID_AAB="$fpA"
expect 1 "signed zip that is not a valid app bundle is refused by bundletool validate" cli "$work/junk.aab"
expect 1 "a test-key AAB is refused in a production run (keyring only)" \
  env -u SIGNING_ENVIRONMENT -u SIGNING_TEST_FINGERPRINTS_ANDROID_AAB \
  python3 "$repo/tool/signing/cli.py" verify-android-aab --bundletool "$BUNDLETOOL_JAR" --aab "$work/a.aab"
expect 0 "the same AAB still verifies in the test run (control)" cli "$work/a.aab"

echo "--- what jarsigner and keytool say about the good bundle (informational)"
jarsigner -verify -certs "$work/a.aab" | tail -8 || true
keytool -printcert -jarfile "$work/a.aab" | head -12 || true
[ "$failures" = 0 ] && { echo "ALL AAB CHECKS PASSED"; exit 0; }
echo "$failures AAB check(s) failed"; exit 1
