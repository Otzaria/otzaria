#!/usr/bin/env bash
# Fetch the prebuilt library search index that Otzaria/SeforimLibrary publishes
# next to every database release, and verify it belongs to THIS build.
#
#   fetch_prebuilt_library_index.sh <index-dir> <seforim.db.zst> <pubspec.lock>
#
# Exit 3 = a compatible index is missing or must be built for this schema.
# $PREBUILT_INDEX_REBUILD_TAG_FILE receives the database release tag when set.
# SEFORIM_LIBRARY_TAG pins the database release even when no provenance exists.
#
# Two slots can sit on one database release (see build-library-index.yml there):
#   otzaria-library-index-s<schema>.*  candidate: built for an unreleased commit
#                                      (dev, a release run before it publishes)
#   otzaria-library-index.*            released: built for the app that is Latest
# The candidate of THIS engine's schema is taken first, then the released slot.
# Both go through the same checks below; only the asset names differ.
#
# רקע: בעבר כל בנייה הריצה `otzaria build-release-index` על כל הספרייה —
# 118 דקות מול 12 דקות לאותה חבילה בלי האינדקס (ריצה 34779834547), ושני jobs
# נוספים המתינו לה. האינדקס תלוי רק ב-seforim.db ובמנוע החיפוש, ולכן הוא נבנה
# פעם אחת אחרי שחרור הספרייה (ראה build-library-index.yml שם) ונשמר על אותו
# release. כאן רק מורידים אותו ומאמתים שהוא שייך בדיוק לבנייה הזאת.
set -euo pipefail

usage='usage: fetch_prebuilt_library_index.sh <index-dir> <seforim.db.zst> <pubspec.lock>'
index_dir=${1:?$usage}
database_archive=${2:?$usage}
pubspec_lock=${3:?$usage}

# The same release the database itself is taken from. Overridable so the
# packaging test can serve a fixture instead of the network.
base_url=${PREBUILT_LIBRARY_INDEX_BASE_URL:-https://github.com/Otzaria/SeforimLibrary/releases/latest/download}
pinned_library_tag=${SEFORIM_LIBRARY_TAG:-}
legacy_prefix=otzaria-library-index

fail() { echo "::error::$*" >&2; exit 1; }

rebuild() {
  local tag=$1
  shift
  [[ "$tag" =~ ^v[0-9]+-[0-9]{14}$ ]] || fail "$* — no database release tag for rebuilding"
  [ -z "${PREBUILT_INDEX_REBUILD_TAG_FILE:-}" ] || printf '%s\n' "$tag" > "$PREBUILT_INDEX_REBUILD_TAG_FILE"
  echo "::notice::$* — the optional index will be built from a published application release (release_tag=$tag)" >&2
  exit 3
}

[ -f "$database_archive" ] || fail "database archive not found: $database_archive"
[ -f "$pubspec_lock" ] || fail "pubspec.lock not found: $pubspec_lock"
[ ! -e "$index_dir" ] || fail "index directory must not exist yet: $index_dir"

# Beside the target, never in /tmp: the parts, the reassembled archive and the
# expanded index are several GiB each, and a `mv` out of /tmp onto the workspace
# volume would copy the whole tree a second time.
mkdir -p "$(dirname "$index_dir")"
work=$(mktemp -d "$(dirname "$index_dir")/.prebuilt-index.XXXXXX")
trap 'rm -rf "$work"' EXIT

# --retry-all-errors: without it curl 8.14.1 (macOS 27) exits 0 on a dropped
# connection. A file:// base (the packaging test) has nothing to retry.
curl_options=(-sL)
case "$base_url" in
  file://*) ;;
  *) curl_options+=(--retry 3 --retry-delay "${PREBUILT_INDEX_RETRY_DELAY:-5}" --retry-all-errors) ;;
esac

# probe <name>: 0 = downloaded, 1 = the release has no such asset. Any other
# failure stops here: a network error must not silently pick the other slot.
probe() {
  local code status=0
  code=$(curl "${curl_options[@]}" -o "$work/$1" -w '%{http_code}' "$base_url/$1") || status=$?
  case "$status:$code" in
    0:200 | 0:000) return 0 ;; # 000: file:// (the packaging test) has no HTTP status
    0:404 | 37:000) rm -f "$work/$1"; return 1 ;; # 37: file:// with no such file
  esac
  fail "cannot download $1 from $base_url (curl exit $status, HTTP $code)"
}

hash_file() { sha256sum "$1" | awk '{print $1}'; }
hash_stdin() { sha256sum | awk '{print $1}'; }

# סכמת האינדקס של המנוע שנפתר כאן. נקראת ראשונה, כי היא בוחרת את המשבצת
# (-s<schema>), ונבדקת מול האינדקס בהמשך (2). זו אותה השוואה שהאפליקציה עושה אצל
# המשתמש — גרסת חבילה שונה בלי שינוי סכמה אינה פוסלת. הסכמה היא מחרוזת.
package_config="$(dirname "$pubspec_lock")/.dart_tool/package_config.json"
[ -f "$package_config" ] || fail "package_config.json not found next to $pubspec_lock — run flutter pub get first"
engine_root=$(jq -er '.packages[] | select(.name == "otzaria_search") | .rootUri' "$package_config") \
  || fail "package_config.json resolves no otzaria_search"
engine_root=${engine_root#file://}
engine_source="$engine_root/lib/index_format.dart"
[ -f "$engine_source" ] || fail "search engine source not found: $engine_source"
engine_const() { # engine_const <name>: const String <name> = '<value>';
  sed -nE "s/^const String $1 = '([^']+)';.*/\1/p" "$engine_source" | head -n1
}
required_format=$(engine_const indexFormat)
required_schema=$(engine_const indexSchemaVersion)
[ -n "$required_format" ] && [ -n "$required_schema" ] \
  || fail "cannot read indexFormat / indexSchemaVersion from $engine_source"

candidate_prefix="$legacy_prefix-s$required_schema"
if probe "$candidate_prefix.provenance.json"; then
  prefix=$candidate_prefix
elif probe "$legacy_prefix.provenance.json"; then
  prefix=$legacy_prefix
else
  rebuild "$pinned_library_tag" "neither $candidate_prefix.provenance.json nor $legacy_prefix.provenance.json is on $base_url"
fi
provenance_name="$prefix.provenance.json"
archive_name="$prefix.tar.zst"
manifest_name="$archive_name.manifest.json"
echo "Prebuilt index slot: $prefix ($([ "$prefix" = "$legacy_prefix" ] && echo released || echo "candidate for schema $required_schema"))"
read_provenance() { # read_provenance <jq-path>
  jq -er "$1" "$work/$provenance_name" \
    || fail "$provenance_name has no $1 — it was written by an older build-library-index.yml"
}

schema=$(read_provenance '.schemaVersion')
[ "$schema" = 1 ] || fail "$provenance_name is schemaVersion $schema; this build reads 1"

library_tag=$(read_provenance '.libraryReleaseTag')
[ -z "$pinned_library_tag" ] || [ "$library_tag" = "$pinned_library_tag" ] || fail \
  "$provenance_name names release $library_tag but this build packages $pinned_library_tag"

# 1. האינדקס נבנה בדיוק מה-DB שנארז כאן. seforim.db.zst מגיע מ-
# releases/latest/download, ו-"latest" עלול להתחלף בין שתי ההורדות — ההשוואה
# הזו היא מה שהופך את הזוג לאטומי.
expected_database=$(read_provenance '.seforimDbZstSha256')
actual_database=$(hash_file "$database_archive")
[ "$expected_database" = "$actual_database" ] || fail \
  "the stored index was built from seforim.db.zst $expected_database (release $library_tag) but this build packages $actual_database — rerun build-library-index.yml in Otzaria/SeforimLibrary for the current database release"

expected_engine=$(read_provenance '.searchEngineVersion')

# 2. סכמת המנוע. provenance חדש מצהיר לאיזו סכמה נבנה, ואז אי-התאמה ידועה לפני
# הורדה של כמה GiB. המטא-דאטה שבתוך הארכיון עדיין נבדקת בסוף, כמו קודם.
declared_format=$(jq -r '.indexFormat // empty' "$work/$provenance_name")
declared_schema=$(jq -r '.indexSchemaVersion // empty' "$work/$provenance_name")
if { [ -n "$declared_format" ] && [ "$declared_format" != "$required_format" ]; } \
    || { [ -n "$declared_schema" ] && [ "$declared_schema" != "$required_schema" ]; }; then
  rebuild "$library_tag" "$provenance_name declares ${declared_format:-an unnamed format} schema ${declared_schema:-unknown} (engine $expected_engine) but this build's otzaria_search requires $required_format schema $required_schema"
fi

echo "Prebuilt index: release $library_tag, engine $expected_engine, $(jq -r '.catalogueBooks // "an unreported number of"' "$work/$provenance_name") books in the catalogue"

fetch_archive_asset() {
  if ! probe "$1"; then
    # קידום יכול להזיז את הארכיון או חלק ממנו לפני הסרת ה-provenance.
    if [ "$prefix" = "$candidate_prefix" ]; then
      rebuild "$library_tag" "$1 is missing from the candidate slot"
    fi
    fail "$1 is missing from $base_url"
  fi
}

# שלם כשהוא נכנס בנכס אחד; חלקים ומניפסט רק מעל המגבלה של GitHub.
if ! probe "$archive_name"; then
  fetch_archive_asset "$manifest_name"
  parts=$(jq -er '.parts[].name' "$work/$manifest_name") \
    || fail "$manifest_name lists no parts"
  [ -n "$parts" ] || fail "$manifest_name lists no parts"
  while IFS= read -r part; do
    [ "$part" = "$(basename "$part")" ] || fail "unsafe part name in manifest: $part"
    fetch_archive_asset "$part"
  done <<< "$parts"

  # assemble_split_asset.sh verifies every part and the reassembled archive
  # against the manifest; the check below compares the archive with provenance.
  # The output is named here: the manifest's own .archive may still carry the
  # other slot's name.
  bash "$(dirname "$0")/assemble_split_asset.sh" "$work/$manifest_name" "$work/$archive_name"
  # The parts are no longer needed and are the same size again as the archive.
  while IFS= read -r part; do rm -f "$work/$part"; done <<< "$parts"
fi
expected_archive=$(read_provenance '.indexArchiveSha256')
actual_archive=$(hash_file "$work/$archive_name")
[ "$expected_archive" = "$actual_archive" ] || fail \
  "$archive_name hashes $actual_archive but $provenance_name records $expected_archive"

mkdir -p "$work/extract"
zstd -d -c "$work/$archive_name" | tar -C "$work/extract" -xf -
rm -f "$work/$archive_name"
[ -d "$work/extract/index" ] || fail "$archive_name does not contain an index/ directory"
index_meta="$work/extract/index/otzaria_index_meta.json"
[ -f "$index_meta" ] || fail "$archive_name has no index/otzaria_index_meta.json"
found_format=$(jq -er '.format' "$index_meta") || fail "otzaria_index_meta.json has no format"
found_schema=$(jq -er '.schema_version' "$index_meta") || fail "otzaria_index_meta.json has no schema_version"
if [ "$found_format" != "$required_format" ] || [ "$found_schema" != "$required_schema" ]; then
  rebuild "$library_tag" "the stored index is $found_format schema $found_schema (engine $expected_engine) but this build's otzaria_search requires $required_format schema $required_schema"
fi
mv "$work/extract/index" "$index_dir"
[ -n "$(find "$index_dir" -mindepth 1 -maxdepth 1 -print -quit)" ] \
  || fail "the extracted index is empty"
echo "Prebuilt index installed at $index_dir ($(du -sh "$index_dir" | cut -f1))"
