#!/usr/bin/env bash
# Verify that the search engine library loads on Debian Bookworm, the oldest
# distribution the Linux packages support. Runs inside the Bookworm container.
#
#   check_linux_search_library.sh <libseforim_search_native.so>
set -euo pipefail

library=${1:?usage: check_linux_search_library.sh <libseforim_search_native.so>}
name=$(basename "$library")
[ -f "$library" ] || { echo "::error::$name is not in the bundle: $library"; exit 1; }

# The floor is written out, so that a build in a newer container still fails.
versions=$(strings "$library" | grep -Eo 'GLIBC_[0-9]+\.[0-9]+' | sort -Vu || true)
incompatible=$(grep -E '^GLIBC_2\.(3[7-9]|[4-9][0-9])$' <<<"$versions" || true)
if [ -n "$incompatible" ]; then
  echo "::error::$name requires a glibc newer than Bookworm: $(xargs <<<"$incompatible")"
  exit 1
fi
echo "$name needs at most $(tail -n 1 <<<"$versions")"

# -r resolves every symbol, so a missing library, symbol version (libstdc++,
# libgomp) or function is reported here and not when the user first searches.
linked=$(ldd -r "$library" 2>&1) || { printf '%s\n::error::ldd cannot read %s\n' "$linked" "$name"; exit 1; }
printf '%s\n' "$linked"
unresolved=$(grep -E 'not found|undefined symbol|not a dynamic executable' <<<"$linked" || true)
if [ -n "$unresolved" ]; then
  echo "::error::$name does not load on Bookworm: $(head -n 3 <<<"$unresolved" | xargs -0 printf '%s' | tr '\n\t' ' ')"
  exit 1
fi
