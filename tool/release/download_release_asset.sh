#!/bin/sh
# Download a GitHub release asset:
#   sh download_release_asset.sh <url> <output> [extra curl options]
set -eu

url=$1
output=$2
shift 2

# What curl's --retry calls transient, and Schannel's offline revocation check.
transient() {
  case "$result:$status" in
    5:* | 6:* | 28:*) return 0 ;; # DNS (proxy, host), timeout
    22:408 | 22:429 | 22:500 | 22:502 | 22:503 | 22:504 | 22:522 | 22:524) return 0 ;;
    35:*) grep -q 'CRYPT_E_REVOCATION_OFFLINE' "$curl_errors" ;;
    *) return 1 ;;
  esac
}

# Never curl's own --retry: curl 8.14.1 (macOS 27) then exits 0 on every failure
# it does not retry, such as a 404, a 618 or a truncated body.
download() {
  started=$(date +%s)
  delay=1
  while :; do
    result=0
    status=$(curl -fsSL --connect-timeout 30 --max-time 300 \
      --write-out '%{http_code}' "$@" 2>"$curl_errors") || result=$?
    [ "$result" != 0 ] || return 0
    cat "$curl_errors" >&2
    # Six retries over about a minute, none of them later than 180 seconds in.
    if [ "$delay" -gt 32 ] || [ "$(($(date +%s) - started))" -ge 180 ] || ! transient; then
      return "$result"
    fi
    sleep "$delay"
    delay=$((delay * 2))
  done
}

curl_errors=$(mktemp)
trap 'rm -f "$curl_errors"' EXIT
if download "$@" -o "$output" "$url"; then
  exit 0
fi
[ "$status" = 618 ] || exit "$result"

# A cached GitHub redirect can outlive its signed URL (HTTP 618).
download "$@" -o "$output" --get --data-urlencode "otzaria_retry=$(date +%s)-$$" "$url"
