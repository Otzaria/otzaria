#!/bin/sh
# Tests how gen_build_info.sh embeds the pinned signing-key fingerprints.
# Run from tool/download_assistant/linux:  sh tests/test_build_info_pins.sh <work dir>
set -eu
work="${1:?work dir}"
rm -rf "$work"
mkdir -p "$work"
fail() { echo "test_build_info_pins: FAIL: $*" >&2; exit 1; }

fp1=8CD32ACD090888A803301F6239B67ADB368D2C4C
fp2=0123456789ABCDEF0123456789ABCDEF01234567

# The real script is the only source: the header holds exactly what it prints.
expected=$(bash ../../verify/pinned_fingerprints.sh)
sh gen_build_info.sh "$work/real.h"
grep -q "^#define OTZ_PINNED_FINGERPRINTS \"$expected\"\$" "$work/real.h" \
  || fail "header differs from pinned_fingerprints.sh output '$expected'"

# An environment variable must not be able to add, replace or empty the pins.
OTZARIA_ASSISTANT_PINNED_FINGERPRINTS="$fp1" OTZARIA_PINNED_FINGERPRINTS="$fp1" \
  sh gen_build_info.sh "$work/env.h"
cmp -s "$work/real.h" "$work/env.h" || fail "an environment variable changed the pins"

emit() { printf "#!/bin/sh\necho '%s'\n" "$1" > "$work/pins.sh"; }

emit "$fp1 $fp2"
sh gen_build_info.sh "$work/two.h" "$work/pins.sh"
grep -q "^#define OTZ_PINNED_FINGERPRINTS \"$fp1 $fp2\"\$" "$work/two.h" \
  || fail "two fingerprints were not embedded as given"

emit ""
sh gen_build_info.sh "$work/empty.h" "$work/pins.sh"
grep -q '^#define OTZ_PINNED_FINGERPRINTS ""$' "$work/empty.h" \
  || fail "an empty list must embed an empty string"

for bad in "ABCDEF" "${fp1}00" "${fp1%C}G" "$fp1\"" "$fp1;touch $work/injected"; do
  emit "$bad"
  if sh gen_build_info.sh "$work/bad.h" "$work/pins.sh" 2>/dev/null; then
    fail "accepted the pinned value '$bad'"
  fi
done
[ ! -e "$work/injected" ] || fail "a pinned value was executed"
[ ! -e "$work/bad.h" ] || fail "a rejected value still wrote a header"
emit "$fp1"
OTZARIA_ASSISTANT_LEDGER_MINIMUM_SEQUENCE=5 sh gen_build_info.sh "$work/ledger.h" "$work/pins.sh"
grep -q '^#define OTZ_LIBRARY_METADATA_MINIMUM_SEQUENCE 5LL$' "$work/ledger.h" || fail "missing ledger floor"
for bad in "" 0 -1 wrong 9007199254740992; do
  if OTZARIA_ASSISTANT_LEDGER_MINIMUM_SEQUENCE="$bad" sh gen_build_info.sh "$work/bad-floor.h" "$work/pins.sh" 2>/dev/null; then
    fail "accepted invalid ledger floor '$bad'"
  fi
done
emit ""
if OTZARIA_ASSISTANT_LEDGER_MINIMUM_SEQUENCE=5 sh gen_build_info.sh "$work/no-pins.h" "$work/pins.sh" 2>/dev/null; then
  fail "accepted ledger metadata without pinned keys"
fi
echo "build info pins: ok"
