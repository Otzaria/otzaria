#!/bin/sh
# Writes the header that embeds the release tag and the pinned signing keys.
#
# The tag comes only from the environment and is checked against ^[0-9A-Za-z.+_-]*$,
# so it can hold no quote or backslash and is safe inside a C string literal.
#
# The pinned fingerprints are the output of tool/verify/pinned_fingerprints.sh (the
# list in lib/update/signature/trusted_release_keys.dart), never an environment
# variable: an empty list leaves signature verification
# off, and nothing outside the repository may switch it off once a key is pinned.
# The optional second argument names another script with the same contract; it is
# for the tests of this file only (the Makefile passes it through PINNED_SCRIPT).
set -eu
# Byte ranges in the patterns below; other locales may collate A-Z differently.
export LC_ALL=C
out="$1"
here=$(cd "$(dirname "$0")" && pwd)
pinned_script="${2:-$here/../../verify/pinned_fingerprints.sh}"
tag="${OTZARIA_ASSISTANT_RELEASE_TAG:-}"

case "$tag" in
  *[!0-9A-Za-z.+_-]*)
    echo "gen_build_info.sh: invalid OTZARIA_ASSISTANT_RELEASE_TAG: '$tag'" >&2
    exit 1
    ;;
esac

[ -f "$pinned_script" ] || { echo "gen_build_info.sh: missing $pinned_script" >&2; exit 1; }
pins=$(bash "$pinned_script")
# Space separated, each exactly 40 hex digits (upper-case, as the script prints them).
for fingerprint in $pins; do
  case "$fingerprint" in
    *[!0-9A-F]* | "")
      echo "gen_build_info.sh: invalid pinned fingerprint: '$fingerprint'" >&2
      exit 1
      ;;
  esac
  if [ "${#fingerprint}" -ne 40 ]; then
    echo "gen_build_info.sh: pinned fingerprint is not 40 hex digits: '$fingerprint'" >&2
    exit 1
  fi
done
# Normalised to single spaces.
pins=$(echo $pins)

minimum=0
if [ "${OTZARIA_ASSISTANT_LEDGER_MINIMUM_SEQUENCE+x}" = x ]; then
  minimum="$OTZARIA_ASSISTANT_LEDGER_MINIMUM_SEQUENCE"
  case "$minimum" in
    "" | *[!0-9]* | 0*)
      echo "gen_build_info.sh: ledger minimum sequence must be a positive integer" >&2
      exit 1 ;;
  esac
  if [ "${#minimum}" -gt 16 ] || [ "$minimum" -gt 9007199254740991 ] || [ -z "$pins" ]; then
    echo "gen_build_info.sh: ledger metadata requires a safe positive sequence and pinned keys" >&2
    exit 1
  fi
fi

mkdir -p "$(dirname "$out")"
tmp="$out.tmp"
printf '#pragma once\n#define OTZ_EMBEDDED_RELEASE_TAG "%s"\n#define OTZ_PINNED_FINGERPRINTS "%s"\n#define OTZ_LIBRARY_METADATA_MINIMUM_SEQUENCE %sLL\n' \
  "$tag" "$pins" "$minimum" > "$tmp"
# Rewritten only on change, so an unchanged tag does not force a rebuild.
if [ -f "$out" ] && cmp -s "$tmp" "$out"; then
  rm -f "$tmp"
else
  mv -f "$tmp" "$out"
fi
