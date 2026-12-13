#!/usr/bin/env bash
# Builds a tiny, code-less Android sample app and signs it with a TEST keystore, for the signing
# tests (CI only: .github/workflows/signing_android_verify.yml). It is NOT Otzaria and it never
# touches the real Android key: the keystore passed in is a throw-away one made by the caller.
#
# usage: sample_app.sh apk|aab --out FILE --version-code N --keystore KS --alias ALIAS --pass-file FILE
#          [--package org.otzaria.signingtest] [--sign v1v2|v1|none]
#
#   apk  aapt2 + zipalign + apksigner (v1+v2+v3). The app is debuggable (adb run-as can write and read
#        its private data to prove an update keeps it) and has no code, so it installs but has nothing to run.
#   aab  aapt2 --proto-format + bundletool build-bundle + jarsigner (an AAB carries the v1 JAR signature only).
#   --sign none leaves the file unsigned.
# env: ANDROID_SDK_ROOT (build-tools, platforms), BUNDLETOOL_JAR (aab), JAVA_HOME/PATH (keytool, jarsigner).
set -euo pipefail

kind=${1:?usage: sample_app.sh apk|aab --out FILE ...}; shift
out=""; code=1; ks=""; alias=""; passfile=""; package="org.otzaria.signingtest"; sign="v1v2"
while [ $# -gt 0 ]; do
  case "$1" in
    --out) out=${2:?}; shift 2 ;;
    --version-code) code=${2:?}; shift 2 ;;
    --keystore) ks=${2:?}; shift 2 ;;
    --alias) alias=${2:?}; shift 2 ;;
    --pass-file) passfile=${2:?}; shift 2 ;;
    --package) package=${2:?}; shift 2 ;;
    --sign) sign=${2:?}; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$out" ] || { echo "--out is required" >&2; exit 2; }
if [ "$sign" != none ]; then
  [ -f "$ks" ] && [ -n "$alias" ] && [ -s "$passfile" ] || { echo "--keystore, --alias and --pass-file are required" >&2; exit 2; }
fi
: "${ANDROID_SDK_ROOT:?ANDROID_SDK_ROOT is not set}"

tools=$(ls -d "$ANDROID_SDK_ROOT"/build-tools/*/ | sort -V | tail -1)
platform=$(ls -d "$ANDROID_SDK_ROOT"/platforms/android-*/ | sort -V | tail -1)
aapt2="${tools}aapt2"; zipalign="${tools}zipalign"; apksigner="${tools}apksigner"; jar="${platform}android.jar"
[ -x "$aapt2" ] && [ -f "$jar" ] || { echo "aapt2 or android.jar not found under $ANDROID_SDK_ROOT" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat >"$work/AndroidManifest.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="$package">
  <application android:label="Otzaria signing test" android:debuggable="true" android:hasCode="false" />
</manifest>
EOF
common=(-I "$jar" --manifest "$work/AndroidManifest.xml" --min-sdk-version 24 --target-sdk-version 34
        --version-code "$code" --version-name "0.0.$code")
mkdir -p "$(dirname "$out")"
out=$(cd "$(dirname "$out")" && pwd)/$(basename "$out")

if [ "$kind" = apk ]; then
  "$aapt2" link "${common[@]}" -o "$work/unsigned.apk"
  "$zipalign" -p -f 4 "$work/unsigned.apk" "$work/aligned.apk"
  if [ "$sign" = none ]; then
    cp "$work/aligned.apk" "$out"
  else
    v2=true
    if [ "$sign" = v1 ]; then v2=false; fi
    # apksigner reads the store and key passwords sequentially from a shared file: give each its own copy
    head -n 1 "$passfile" >"$work/ks.pass"; cp "$work/ks.pass" "$work/key.pass"
    "$apksigner" sign --ks "$ks" --ks-key-alias "$alias" --ks-pass "file:$work/ks.pass" --key-pass "file:$work/key.pass" \
      --v1-signing-enabled true --v2-signing-enabled "$v2" --v3-signing-enabled "$v2" --out "$out" "$work/aligned.apk"
  fi
elif [ "$kind" = aab ]; then
  : "${BUNDLETOOL_JAR:?BUNDLETOOL_JAR is not set}"
  "$aapt2" link --proto-format "${common[@]}" -o "$work/base.apk"
  mkdir "$work/module" && (cd "$work/module" && unzip -q ../base.apk && mkdir manifest && mv AndroidManifest.xml manifest/ && zip -qr ../base.zip .)
  rm -f "$work/unsigned.aab"
  java -jar "$BUNDLETOOL_JAR" build-bundle --modules="$work/base.zip" --output="$work/unsigned.aab"
  cp "$work/unsigned.aab" "$out"
  if [ "$sign" != none ]; then
    jarsigner -keystore "$ks" -storepass:file "$passfile" -keypass:file "$passfile" -digestalg SHA-256 -sigalg SHA256withRSA "$out" "$alias" >/dev/null
  fi
else
  echo "kind must be apk or aab" >&2; exit 2
fi
echo "built $kind $out (versionCode $code, package $package, sign $sign)"
