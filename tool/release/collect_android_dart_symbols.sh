#!/usr/bin/env bash
# Copies each ABI's Dart snapshot (<intermediates-dir>/<abi>/app.so) as <out-dir>/<prefix>-<arch>.debug
# when its ELF build-id equals that of libapp.so in the APK/AAB. Exit 1 if an ABI was skipped.
#
# usage: collect_android_dart_symbols.sh <intermediates-dir> <apk|aab> <out-dir> <prefix>
set -euo pipefail

usage='usage: collect_android_dart_symbols.sh <intermediates-dir> <apk|aab> <out-dir> <prefix>'
intermediates=${1:?$usage}
package=${2:?$usage}
out=${3:?$usage}
prefix=${4:?$usage}
case "$package" in
  *.aab) lib_dir=base/lib ;;
  *) lib_dir=lib ;;
esac

readelf=readelf
ndk_readelf="${ANDROID_NDK_ROOT:-${ANDROID_NDK_HOME:-}}/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf"
command -v readelf >/dev/null || [ ! -x "$ndk_readelf" ] || readelf=$ndk_readelf
build_id() { "$readelf" -n "$1" | awk '/Build ID:/ { print $3; exit }'; }

mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
status=0
collected=0
for pair in armeabi-v7a:arm arm64-v8a:arm64 x86_64:x64; do
  abi=${pair%%:*}
  arch=${pair#*:}
  if ! unzip -p "$package" "$lib_dir/$abi/libapp.so" >"$work/libapp.so" 2>/dev/null; then
    echo "$abi: no libapp.so in $package"
    status=1
    continue
  fi
  # gen_snapshot leaves app.so unstripped on Android and AGP strips only the packaged copy,
  # so app.so still has the symbol table and DWARF.
  snapshot="$intermediates/$abi/app.so"
  shipped=$(build_id "$work/libapp.so" || true)
  symbols=$(build_id "$snapshot" 2>/dev/null || true)
  if [ -z "$shipped" ] || [ "$shipped" != "$symbols" ]; then
    echo "::warning::$abi: no Dart symbols (packaged build-id '$shipped', $snapshot build-id '$symbols')"
    status=1
    continue
  fi
  cp "$snapshot" "$out/$prefix-$arch.debug"
  collected=$((collected + 1))
  echo "$abi: build-id $shipped -> $out/$prefix-$arch.debug"
done
if [ "$collected" -eq 0 ]; then
  echo "::warning::no libapp.so with matching Dart symbols in $package"
  status=1
fi
exit "$status"
