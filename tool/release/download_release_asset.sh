#!/bin/sh
# Download a GitHub release asset: sh download_release_asset.sh <url> <output>
set -eu

# Without a fixed delay curl backs off exponentially, outlasting a short 5xx outage.
# --ssl-revoke-best-effort: on Windows an offline revocation server is exit 35, which --retry skips.
download() {
  curl -fsSL --retry 6 --ssl-revoke-best-effort \
    --connect-timeout 30 --max-time 300 "$@"
}

if status=$(download -o "$2" --write-out '%{http_code}' "$1"); then
  exit 0
else
  result=$?
fi
[ "$status" = 618 ] || exit "$result"

# A cached GitHub redirect can outlive its signed URL (HTTP 618).
download -o "$2" --get --data-urlencode "otzaria_retry=$(date +%s)-$$" "$1"
