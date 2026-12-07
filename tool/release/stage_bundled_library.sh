#!/usr/bin/env bash
# Expand the downloaded library assets into the library folder that both the Linux FULL
# bundle and the regular installers' library asset ship, so the two cannot drift apart.
#
#   stage_bundled_library.sh <library_db-dir> <library-dir>
set -euo pipefail

usage='usage: stage_bundled_library.sh <library_db-dir> <library-dir>'
src=${1:?$usage}
dest=${2:?$usage}

mkdir -p "$dest"
zstd -d -c --long=31 --memory=2048MB "$src/seforim.db.zst" > "$dest/seforim.db"
here=$(cd "$(dirname "$0")" && pwd)
bavli_policy=$(python3 "$here/bavli_library_schema.py" "$dest/seforim.db")
if command -v sha256sum >/dev/null; then
  sha256() { sha256sum "$1"; }
else
  sha256() { shasum -a 256 "$1"; }
fi

if [ "$bavli_policy" = legacy ]; then
  archive="$src/talmud_bavli_latest.tar.zst"
  if [ ! -e "$archive" ] && [ ! -L "$archive" ]; then
    archive=$(mktemp)
    trap 'rm -f "$archive"' EXIT
    curl --fail --location --retry 3 --silent --show-error \
      "${OTZARIA_BAVLI_ARCHIVE_URL:-https://github.com/Otzaria/otzaria-library/releases/latest/download/talmud_bavli_latest.tar.zst}" \
      -o "$archive"
  elif [ ! -f "$archive" ]; then
    echo "Bavli archive is not a regular file: $archive" >&2
    exit 1
  fi
  zstd -d -c --long=31 --memory=2048MB "$archive" | tar -xf - -C "$dest"
  sha256 "$archive" | cut -d' ' -f1 > "$dest/תלמוד בבלי/.version"
fi

zstd -d -c --long=31 --memory=2048MB "$src/otzar-HB_catalog.db.zst" > "$dest/otzar-HB_catalog.db"
# מילון החיפוש המקורב (lexical.db) — אינו דחוס, מועתק כמות שהוא ליד seforim.db.
cp "$src/lexical.db" "$dest/lexical.db"
# אותו כלל כמו בתלמוד: בלי סימון גרסה המילון (~57MB) יורד מחדש בבדיקה הראשונה.
sha256 "$src/lexical.db" \
  | cut -d' ' -f1 > "$dest/lexical.db.version"
