#!/usr/bin/env bash
# בונה את שתי פרוסות המאמת (tool/verify/otzaria_verify.dart) שנארזות ב-.app של מסייע ההורדה ל-macOS:
#   <out>/otzaria_verify-arm64 ו-<out>/otzaria_verify-x86_64
#
#   build_verifier.sh <out-dir> <dart-arm64> <dart-x64>
#
# <dart-arm64> ו-<dart-x64> הם נתיבים לקובצי ההרצה dart של שני ה-SDK (dart-lang/setup-dart עם
# architecture: arm64 וגם x64). `dart compile exe` מפיק רק את הארכיטקטורה של ה-SDK שהריץ אותו, ו-SDK של x64
# רץ על runner של arm64 דרך Rosetta. אין lipo: הקובץ שנוצר אינו שורד איחוד (הוא מחפש את ה-snapshot בקובץ עצמו).
# bash 3.2 (macOS runners).
set -euo pipefail

[ "$#" -eq 3 ] || { echo "usage: $0 <out-dir> <dart-arm64> <dart-x64>" >&2; exit 2; }
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERIFY_DIR="$(cd "$HERE/../../verify" && pwd)"
mkdir -p "$1"
OUT="$(cd "$1" && pwd)"
DART_ARM64="$2"
DART_X64="$3"
for dart in "$DART_ARM64" "$DART_X64"; do
  [ -x "$dart" ] || { echo "::error::$dart is not an executable dart" >&2; exit 1; }
done

host="$(uname -m)"
cd "$VERIFY_DIR"
# --enforce-lockfile: אותן גרסאות של crypto ו-meta כמו ב-pubspec.lock שבמאגר.
if [ "$host" = arm64 ]; then
  "$DART_ARM64" pub get --enforce-lockfile
  "$DART_ARM64" compile exe otzaria_verify.dart -o "$OUT/otzaria_verify-arm64"
  arch -x86_64 "$DART_X64" compile exe otzaria_verify.dart -o "$OUT/otzaria_verify-x86_64"
else
  echo "::error::the arm64 slice can only be built on an Apple silicon runner (host: $host)" >&2
  exit 1
fi
for arch in arm64 x86_64; do
  [ "$(lipo -archs "$OUT/otzaria_verify-$arch")" = "$arch" ] \
    || { echo "::error::otzaria_verify-$arch has the wrong architecture" >&2; exit 1; }
done
ls -l "$OUT"
