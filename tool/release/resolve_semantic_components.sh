#!/usr/bin/env bash
# Write the smart search components of a release manifest, as a JSON list.
#
#   resolve_semantic_components.sh <pubspec.lock of the app> <output> [options of semantic_release_components.dart]
#
# The components are the OXV vectors and their model. Only otzaria_search_engine opens them, so an app whose
# lock pins otzaria_search gets an empty list and not gigabytes it cannot use.
set -euo pipefail

lock=${1:?usage: resolve_semantic_components.sh <pubspec.lock> <output> [options]}
out=${2:?usage: resolve_semantic_components.sh <pubspec.lock> <output> [options]}
shift 2
[ -f "$lock" ] || { echo "::error::pubspec.lock not found: $lock" >&2; exit 1; }

if grep -Eq '^  otzaria_search:[[:space:]]*$' "$lock"; then
  echo "::notice::Smart search data omitted from the release manifest: otzaria_search opens no OXV vectors"
  echo '[]' > "$out"
  exit 0
fi
# "dart run" would also run the build hooks of the app, which compile the search engine.
exec dart tool/release/semantic_release_components.dart --out "$out" "$@"
