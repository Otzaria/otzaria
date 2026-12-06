#!/usr/bin/env bash
# Update compatibility on a REAL Android emulator (CI: .github/workflows/signing_android_verify.yml).
#
# usage: emulator_update_scenario.sh <dir>      (the emulator is already booted; adb is on PATH)
#   <dir>/a_v1.apk  versionCode 1, TEST key A      <dir>/a_v2.apk  versionCode 2, TEST key A
#   <dir>/b_v3.apk  versionCode 3, TEST key B      <dir>/real/*.apk  the published Otzaria APK (optional)
#
# Proves, with the sample app and TEST keys only:
#   a) installing v2 over v1 with the SAME key (adb install -r, no uninstall) succeeds and the app's
#      private data survives;
#   b) installing v3 signed with ANOTHER key is rejected by Android (INSTALL_FAILED_UPDATE_INCOMPATIBLE),
#      the installed app and its data stay untouched: this is why the production key must never change;
#   c) the signature, not the version, is what blocks it: after an uninstall (data wiped) key B installs.
# And with the real published Otzaria APK: it installs, launches, and the installed copy carries the
# signer certificate that keys/keyring.json lists.
set -uo pipefail
dir=${1:?directory with the APKs}
PKG=org.otzaria.signingtest
REAL=org.otzaria.otzaria
failures=0
pass() { printf 'PASS  %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; failures=$((failures + 1)); }
version_code() { adb shell dumpsys package "$1" | tr -d '\r' | awk -F'[= ]+' '/versionCode=/{for(i=1;i<=NF;i++) if($i=="versionCode"){print $(i+1); exit}}'; }
marker() { adb shell "run-as $PKG cat files/marker.txt" 2>&1 | tr -d '\r'; }

adb wait-for-device
until [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do sleep 2; done
echo "emulator: $(adb shell getprop ro.product.model | tr -d '\r'), Android $(adb shell getprop ro.build.version.release | tr -d '\r') (API $(adb shell getprop ro.build.version.sdk | tr -d '\r')), ABI $(adb shell getprop ro.product.cpu.abi | tr -d '\r')"
adb uninstall "$PKG" >/dev/null 2>&1 || true

echo "===== a) same key: v1 -> v2 with adb install -r"
out=$(adb install "$dir/a_v1.apk" 2>&1); echo "$out"
echo "$out" | grep -q Success && pass "v1 (key A) installed" || fail "v1 did not install"
adb shell "run-as $PKG sh -c 'mkdir -p files && echo survives-the-update > files/marker.txt'" 2>&1
[ "$(marker)" = survives-the-update ] && pass "app data written (files/marker.txt)" || fail "could not write app data: $(marker)"
[ "$(version_code $PKG)" = 1 ] && pass "installed versionCode is 1" || fail "versionCode is $(version_code $PKG), expected 1"
out=$(adb install -r "$dir/a_v2.apk" 2>&1); echo "$out"
echo "$out" | grep -q Success && pass "v2 signed with the same key installed over v1 (no uninstall)" || fail "update with the same key was refused"
[ "$(version_code $PKG)" = 2 ] && pass "installed versionCode is now 2" || fail "versionCode is $(version_code $PKG), expected 2"
[ "$(marker)" = survives-the-update ] && pass "the app's data survived the update" || fail "app data was lost or unreadable: $(marker)"

echo "===== b) another key: v3 signed with key B"
out=$(adb install -r "$dir/b_v3.apk" 2>&1); echo "$out"
echo "$out" | grep -q 'INSTALL_FAILED_UPDATE_INCOMPATIBLE' && pass "Android rejected the update signed with another key: INSTALL_FAILED_UPDATE_INCOMPATIBLE" \
  || fail "the update with another key was not rejected as INSTALL_FAILED_UPDATE_INCOMPATIBLE"
[ "$(version_code $PKG)" = 2 ] && pass "the installed app is still v2" || fail "the installed app changed to $(version_code $PKG)"
[ "$(marker)" = survives-the-update ] && pass "the data is still intact after the rejected update" || fail "data changed after the rejected update"

echo "===== c) it is the signature that blocks it"
adb uninstall "$PKG" >/dev/null 2>&1
out=$(adb install "$dir/b_v3.apk" 2>&1); echo "$out"
echo "$out" | grep -q Success && pass "after an uninstall (all data gone) the key-B build installs: only a clean install can change the key" || fail "key B did not install after the uninstall"
adb uninstall "$PKG" >/dev/null 2>&1

if ls "$dir"/real/*.apk >/dev/null 2>&1; then
  real=$(ls "$dir"/real/*.apk | head -1)
  echo "===== the published Otzaria APK: $(basename "$real") ($(stat -c %s "$real") bytes)"
  adb uninstall "$REAL" >/dev/null 2>&1 || true
  out=$(timeout 600 adb install -g "$real" 2>&1); echo "$out"
  echo "$out" | grep -q Success && pass "the published APK installs on the emulator" || fail "the published APK did not install"
  echo "installed: $(adb shell dumpsys package $REAL | tr -d '\r' | grep -E 'versionName|versionCode' | head -2 | tr '\n' ' ')"
  installed_path=$(adb shell pm path "$REAL" | tr -d '\r' | head -1 | cut -d: -f2)
  adb pull "$installed_path" "$dir/installed-base.apk" >/dev/null 2>&1
  [ "$(sha256sum "$dir/installed-base.apk" | cut -d' ' -f1)" = "$(sha256sum "$real" | cut -d' ' -f1)" ] \
    && pass "the installed base.apk is byte-identical to the downloaded file" || fail "the installed base.apk differs from the downloaded file"
  python3 "$(dirname "$0")/../cli.py" verify-android --apk "$dir/installed-base.apk" \
    && pass "the installed copy is signed with the keyring's production fingerprint (production mode)" \
    || fail "the installed copy does not carry the keyring's production fingerprint"
  adb logcat -c
  adb shell monkey -p "$REAL" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  sleep 25
  pid=$(adb shell pidof "$REAL" | tr -d '\r')
  if [ -n "$pid" ]; then pass "Otzaria is running 25 s after launch (pid $pid)"; else fail "Otzaria is not running after launch"; fi
  adb logcat -d | grep -E "FATAL EXCEPTION|AndroidRuntime|Fatal signal" | head -10 || true
  adb shell dumpsys activity activities | tr -d '\r' | grep -E "mResumedActivity|topResumedActivity" | head -2
  adb exec-out screencap -p >"$dir/otzaria-launch.png" 2>/dev/null || true
  adb shell am force-stop "$REAL"
  adb uninstall "$REAL" >/dev/null 2>&1 || true
fi

[ "$failures" = 0 ] && { echo "ALL EMULATOR CHECKS PASSED"; exit 0; }
echo "$failures emulator check(s) failed"; exit 1
