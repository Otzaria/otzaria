#!/usr/bin/env bash
# CI scenario for the Android FULL bundle with REAL tools (apksigner, zip, pack_android_full.sh) and
# TEST keys. The library payload is a small stand-in; the packing logic (volumes, APK first, stored zip) and
# the verifier are the real ones, with SPLIT_THRESHOLD lowered so that the bundle really is multi-volume.
#
# usage: ci_full_bundle_scenario.sh <repo-root> <work-dir>      env: ANDROID_SDK_ROOT
set -uo pipefail

repo=${1:?repo root}; work=${2:?work dir}
: "${ANDROID_SDK_ROOT:?}"
mkdir -p "$work"; work=$(cd "$work" && pwd)
failures=0
pass() { printf 'PASS  %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; failures=$((failures + 1)); }
expect() { # expect <0|1> <description> <command...>
  local want=$1 description=$2; shift 2
  "$@" >"$work/last.log" 2>&1; local rc=$?
  if [ "$rc" = "$want" ]; then pass "$description (exit $rc)"; else fail "$description: expected exit $want, got $rc"; sed 's/^/      /' "$work/last.log" | tail -12; fi
}
cli() { python3 "$repo/tool/signing/cli.py" "$@"; }

head -c 18 /dev/urandom | base64 | tr -d '/+=' >"$work/pass.txt"; echo "::add-mask::$(cat "$work/pass.txt")"
for k in A B; do
  keytool -genkeypair -keystore "$work/$k.jks" -storepass:file "$work/pass.txt" -keypass:file "$work/pass.txt" \
    -alias "key$k" -keyalg RSA -keysize 2048 -validity 3650 -dname "CN=Otzaria TEST apk $k, O=Otzaria TEST" >/dev/null 2>&1
  keytool -exportcert -keystore "$work/$k.jks" -storepass:file "$work/pass.txt" -alias "key$k" -file "$work/$k.cer" >/dev/null 2>&1
  eval "fp$k=$(openssl x509 -inform der -in "$work/$k.cer" -noout -fingerprint -sha256 | cut -d= -f2 | tr -d ':')"
done
apk() { bash "$repo/tool/signing/android/sample_app.sh" apk --out "$1" --version-code "$2" "${@:3}" >/dev/null; }
apk "$work/apk-A1.apk" 1 --keystore "$work/A.jks" --alias keyA --pass-file "$work/pass.txt"
apk "$work/apk-A2.apk" 2 --keystore "$work/A.jks" --alias keyA --pass-file "$work/pass.txt"
apk "$work/apk-B1.apk" 1 --keystore "$work/B.jks" --alias keyB --pass-file "$work/pass.txt"
apk "$work/apk-unsigned.apk" 1 --sign none
export SIGNING_ENVIRONMENT=test SIGNING_TEST_FINGERPRINTS_ANDROID="$fpA"
sha() { sha256sum "$1" | cut -d' ' -f1; }

stage() { # stage <name> <apk>: a bundle directory shaped like build_android_full's
  local parent="$work/stage-$1"; rm -rf "$parent"; mkdir -p "$parent/otzaria-android-full"
  cp "$2" "$parent/otzaria-android-full/otzaria-android.apk"
  echo '{"versionName":"0.0.1"}' >"$parent/otzaria-android-full/otzaria-android.json"
  printf 'README for the FULL bundle\n' >"$parent/otzaria-android-full/README.txt"
  for part in 000 001 002; do head -c 3000000 /dev/urandom >"$parent/otzaria-android-full/otzaria-1.0-library.tar.zst.part-$part"; done
  echo '{"parts":3}' >"$parent/otzaria-android-full/otzaria-1.0-library.tar.zst.manifest.json"
  echo "$parent"
}
pack() { # pack <parent> <out>
  rm -rf "$2"
  SPLIT_THRESHOLD=7000000 ZIP_OVERHEAD_MARGIN=100000 bash "$repo/tool/release/pack_android_full.sh" "$1" otzaria-android-full "$2"
}

parent=$(stage good "$work/apk-A1.apk"); pack "$parent" "$work/out-good"
ls -l "$work/out-good"
volumes=("$work"/out-good/*.zip)
[ "${#volumes[@]}" -ge 2 ] && pass "the bundle really is multi-volume (${#volumes[@]} volumes)" || fail "expected several volumes, got ${#volumes[@]}"
unzip -l "${volumes[0]}" | grep -q 'otzaria-android.apk' && pass "the APK sits in volume 1" || fail "the APK is not in volume 1"
for v in "${volumes[@]}"; do unzip -tq "$v" >/dev/null && pass "$(basename "$v") is a valid zip" || fail "$(basename "$v") is damaged"; done
good_sha=$(sha "$work/apk-A1.apk")
expect 0 "FULL bundle: the APK inside equals the verified APK by sha256 and is signed by the authorized key" \
  cli verify-android-zip --zip "${volumes[@]}" --apk-sha256 "$good_sha" --apk-name otzaria-android.apk --workdir "$work/tmp"
expect 1 "FULL bundle: refused when the verified APK was a different build (sha256 mismatch)" \
  cli verify-android-zip --zip "${volumes[@]}" --apk-sha256 "$(sha "$work/apk-A2.apk")" --apk-name otzaria-android.apk --workdir "$work/tmp"

# the APK inside the zip replaced by a build signed with another key
parent=$(stage keyB "$work/apk-B1.apk"); pack "$parent" "$work/out-keyB"
expect 1 "FULL bundle with an APK signed by another key is refused" \
  cli verify-android-zip --zip "$work"/out-keyB/*.zip --apk-sha256 "$(sha "$work/apk-B1.apk")" --apk-name otzaria-android.apk --workdir "$work/tmp"
# an unsigned APK whose sha was (wrongly) approved: apksigner must still refuse it
parent=$(stage unsigned "$work/apk-unsigned.apk"); pack "$parent" "$work/out-unsigned"
expect 1 "FULL bundle with an unsigned APK is refused" \
  cli verify-android-zip --zip "$work"/out-unsigned/*.zip --apk-sha256 "$(sha "$work/apk-unsigned.apk")" --apk-name otzaria-android.apk --workdir "$work/tmp"

# one byte of the APK changed inside an otherwise good volume
python3 - "$work" <<'PYEOF'
import hashlib, sys, zipfile, glob, os
work = sys.argv[1]
os.makedirs(work + "/out-tampered", exist_ok=True)
for path in sorted(glob.glob(work + "/out-good/*.zip")):
    target = work + "/out-tampered/" + os.path.basename(path)
    with zipfile.ZipFile(path) as a, zipfile.ZipFile(target, "w", zipfile.ZIP_STORED) as b:
        for info in a.infolist():
            data = a.read(info.filename)
            if info.filename.endswith("otzaria-android.apk"):
                at = len(data) // 4
                data = data[:at] + bytes([data[at] ^ 0x01]) + data[at + 1:]
                open(work + "/tampered.sha", "w").write(hashlib.sha256(data).hexdigest())
            b.writestr(info, data)
PYEOF
expect 1 "FULL bundle whose APK has one changed byte is refused" \
  cli verify-android-zip --zip "$work"/out-tampered/*.zip --apk-sha256 "$good_sha" --apk-name otzaria-android.apk --workdir "$work/tmp"
expect 1 "FULL bundle whose changed APK was (wrongly) approved by its own sha256 is still refused by apksigner"   cli verify-android-zip --zip "$work"/out-tampered/*.zip --apk-sha256 "$(cat "$work/tampered.sha")" --apk-name otzaria-android.apk --workdir "$work/tmp"
expect 1 "a missing volume file is a clean failure" \
  cli verify-android-zip --zip "$work/out-good/does-not-exist.zip" --apk-sha256 "$good_sha" --workdir "$work/tmp"

echo "===== the distributed APK is the verified one (upload record)"
mkdir -p "$work/release-record"
printf '[{"name":"otzaria-android.apk","size":%s,"sha256":"%s"}]\n' "$(stat -c %s "$work/apk-A1.apk")" "$good_sha" >"$work/release-record/uploaded-assets.json"
cp "$work/apk-A1.apk" "$work/otzaria-android.apk"
expect 0 "verified file == recorded upload" cli verify-android --apk "$work/otzaria-android.apk" --uploaded-record "$work/release-record"
cp "$work/apk-A2.apk" "$work/otzaria-android.apk"
expect 1 "a different (even validly signed) file than the recorded upload is refused" cli verify-android --apk "$work/otzaria-android.apk" --uploaded-record "$work/release-record"
cp "$work/apk-B1.apk" "$work/otzaria-android.apk"
expect 1 "a file signed by another key is refused before the record is even consulted" cli verify-android --apk "$work/otzaria-android.apk" --uploaded-record "$work/release-record"
expect 1 "a test key is refused in a production run" env -u SIGNING_ENVIRONMENT -u SIGNING_TEST_FINGERPRINTS_ANDROID \
  python3 "$repo/tool/signing/cli.py" verify-android --apk "$work/apk-A1.apk"

[ "$failures" = 0 ] && { echo "ALL FULL-BUNDLE CHECKS PASSED"; exit 0; }
echo "$failures check(s) failed"; exit 1
