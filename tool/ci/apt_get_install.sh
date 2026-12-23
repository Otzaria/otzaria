#!/usr/bin/env bash
# apt-get update + install that leaves a crawling mirror for the next one in the runner's list.
# apt's own timeout sees only a stalled connection: 17 MB at 23 kB/s took 12 of the 30 minutes
# of a test shard, and the shard was cancelled in the middle of passing tests.
set -euo pipefail

mirrors=${APT_INSTALL_MIRRORS:-/etc/apt/apt-mirrors.txt}
limit=${APT_INSTALL_LIMIT:-60}
update=${APT_INSTALL_UPDATE:-$(dirname "$0")/apt_get_update.sh}

next_mirror() {
  local rest
  rest=$(tail -n +2 "$mirrors" 2>/dev/null) || return 0
  [ -n "$rest" ] || return 0
  echo "::warning::$1 took over $limit seconds or failed; going on without $(head -n 1 "$mirrors")"
  printf '%s\n' "$rest" >"$mirrors"
}

if ! timeout "$limit" bash "$update"; then
  next_mirror 'apt-get update'
  bash "$update"
fi
# Only the download is limited: stopping dpkg in the middle breaks the system.
if ! timeout "$limit" apt-get install -y --download-only "$@"; then
  next_mirror 'The package download'
fi
apt-get install -y "$@"
