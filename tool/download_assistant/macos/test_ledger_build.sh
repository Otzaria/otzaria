#!/usr/bin/env bash
set -euo pipefail
work="${1:?temporary work directory}"
mkdir -p "$work"
pin=8CD32ACD090888A803301F6239B67ADB368D2C4C
for floor in '' 0 -1 wrong 9007199254740992; do
  if OTZARIA_ASSISTANT_PINNED_FINGERPRINTS="$pin" OTZARIA_ASSISTANT_LEDGER_MINIMUM_SEQUENCE="$floor" \
     bash build_app.sh "$work/app" >"$work/build.log" 2>&1; then
    echo "invalid ledger floor was accepted: '$floor'" >&2
    exit 1
  fi
  grep -q 'ledger metadata requires a positive safe minimum sequence and pinned keys' "$work/build.log"
done
if OTZARIA_ASSISTANT_PINNED_FINGERPRINTS='' OTZARIA_ASSISTANT_LEDGER_MINIMUM_SEQUENCE=5 \
   bash build_app.sh "$work/app" >"$work/build.log" 2>&1; then
  echo 'ledger metadata was enabled without pinned keys' >&2
  exit 1
fi
grep -q 'ledger metadata requires a positive safe minimum sequence and pinned keys' "$work/build.log"
if env -u OTZARIA_VERIFY_SLICES_DIR OTZARIA_ASSISTANT_PINNED_FINGERPRINTS="$pin" \
   OTZARIA_ASSISTANT_LEDGER_MINIMUM_SEQUENCE=5 bash build_app.sh "$work/app" >"$work/build.log" 2>&1; then
  echo 'ledger metadata was built without the verifier' >&2
  exit 1
fi
grep -q 'must ship the verifier' "$work/build.log"
echo 'ledger build configuration: passed'
