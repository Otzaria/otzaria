#!/bin/sh
# Download a GitHub release asset: sh download_release_asset.sh <url> <output>
set -eu

# Curl retries transient HTTP failures with exponential backoff. Schannel's
# offline revocation check is also transient, but curl does not retry exit 35.
# Retry that specific error with the same TLS verification on every attempt.
download() {
  attempt=1
  while :; do
    if output=$(curl -fsSL --retry 6 --retry-max-time 180 \
        --connect-timeout 30 --max-time 300 "$@" 2>"$curl_errors"); then
      printf '%s' "$output"
      return 0
    else
      code=$?
    fi
    cat "$curl_errors" >&2
    if [ "$code" != 35 ] || [ "$attempt" = 3 ] \
        || ! grep -q 'CRYPT_E_REVOCATION_OFFLINE' "$curl_errors"; then
      printf '%s' "$output"
      return "$code"
    fi
    sleep "$((5 * attempt))"
    attempt=$((attempt + 1))
  done
}

curl_errors=$(mktemp)
trap 'rm -f "$curl_errors"' EXIT
if status=$(download -o "$2" --write-out '%{http_code}' "$1"); then
  exit 0
else
  result=$?
fi
[ "$status" = 618 ] || exit "$result"

# A cached GitHub redirect can outlive its signed URL (HTTP 618).
download -o "$2" --get --data-urlencode "otzaria_retry=$(date +%s)-$$" "$1"
