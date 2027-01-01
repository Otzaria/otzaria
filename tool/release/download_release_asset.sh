#!/bin/sh
# Download a GitHub release asset:
#   sh download_release_asset.sh <url> <output> [extra curl options]
set -eu

url=$1
output=$2
shift 2

retry_after() {
  case "$1" in
    '') return 1 ;;
    *[!0-9]*)
      retry_at=$(LC_ALL=C date -j -u -f '%a, %d %b %Y %H:%M:%S GMT' "$1" +%s 2>/dev/null ||
        LC_ALL=C date -u -d "$1" +%s 2>/dev/null) || return 1
      printf '%s\n' "$((retry_at - $2))"
      ;;
    *)
      # Delay-seconds is decimal, including when it has leading zeroes.
      seconds=$(printf '%s\n' "$1" | sed 's/^0*//')
      case "$seconds" in
        ????*) printf '%s\n' 180 ;; # Any larger value is outside the retry window.
        *) printf '%s\n' "${seconds:-0}" ;;
      esac
      ;;
  esac
}

# Never curl's own --retry: some versions (8.14.1 on macOS 27, and the one on
# ubuntu-26.04) then exit 0 on a failure they give up on.
transfer() {
  started=$(date +%s)
  delay=1
  while :; do
    result=0
    response=$(curl -fsSL --connect-timeout 30 --max-time 300 \
      --write-out '%{http_code}\n%header{retry-after}' "$@") || result=$?
    status=$(printf '%s\n' "$response" | sed -n '1p')
    if [ "$result" = 0 ]; then
      printf '%s' "$status"
      return 0
    fi
    case "$result:$status" in
      5:* | 6:* | 28:* | 22:408 | 22:429 | 22:500 | 22:502 | 22:503 | 22:504 | 22:522 | 22:524) ;;
      *) break ;;
    esac
    [ "$delay" -le 32 ] || break
    now=$(date +%s)
    wait=$delay
    header=$(printf '%s\n' "$response" | sed -n '2p')
    if seconds=$(retry_after "$header" "$now"); then
      [ "$seconds" -lt 180 ] || break
      if [ "$seconds" -gt "$wait" ]; then
        wait=$seconds
      fi
    fi
    [ "$((now - started + wait))" -lt 180 ] || break
    sleep "$wait"
    [ "$(($(date +%s) - started))" -lt 180 ] || break
    delay=$((delay * 2))
  done
  printf '%s' "$status"
  return "$result"
}

# Schannel can fail on an offline revocation check. Retry only that TLS error,
# keeping certificate verification enabled on every attempt.
download() {
  attempt=1
  while :; do
    if status=$(transfer "$@" 2>"$curl_errors"); then
      printf '%s' "$status"
      return 0
    else
      result=$?
    fi
    cat "$curl_errors" >&2
    if [ "$result" != 35 ] || [ "$attempt" = 3 ] \
        || ! grep -q 'CRYPT_E_REVOCATION_OFFLINE' "$curl_errors"; then
      printf '%s' "$status"
      return "$result"
    fi
    sleep "$((5 * attempt))"
    attempt=$((attempt + 1))
  done
}

curl_errors=$(mktemp)
trap 'rm -f "$curl_errors"' EXIT
if status=$(download "$@" -o "$output" "$url"); then
  exit 0
else
  result=$?
fi
[ "$status" = 618 ] || exit "$result"

# A cached GitHub redirect can outlive its signed URL (HTTP 618).
download "$@" -o "$output" --get --data-urlencode "otzaria_retry=$(date +%s)-$$" "$url"
