#!/usr/bin/env bash
# apt-get update that restores Ubuntu's own sources when the runner image has none
# (an empty ubuntu.sources leaves only packages.microsoft.com: actions/runner-images#15501).
set -euo pipefail

os_release=${APT_UPDATE_OS_RELEASE:-/etc/os-release}
mirrors=${APT_UPDATE_MIRRORS:-/etc/apt/apt-mirrors.txt}
sources=${APT_UPDATE_SOURCES:-/etc/apt/sources.list.d/ubuntu.sources}

apt-get update "$@"

ID='' VERSION_CODENAME=''
# shellcheck disable=SC1090
. "$os_release"
policy=$(apt-cache policy)
if [ "$ID" != ubuntu ] || [[ $policy == *o=Ubuntu,* ]]; then
  exit 0
fi

# The runner's mirror list names archive.ubuntu.com, which has no arm64 packages.
case "$(dpkg --print-architecture)" in
  amd64 | i386) uri=http://archive.ubuntu.com/ubuntu/ ;;
  *) uri=http://ports.ubuntu.com/ubuntu-ports/ ;;
esac
if [ "$uri" = http://archive.ubuntu.com/ubuntu/ ] && [ -s "$mirrors" ]; then
  uri="mirror+file:$mirrors"
fi
keyring=
for candidate in /usr/share/keyrings/ubuntu-archive-keyring.gpg /usr/share/keyrings/ubuntu-archive-keyring.pgp; do
  if [ -f "$candidate" ]; then
    keyring=$candidate
    break
  fi
done

echo "::warning::No Ubuntu package index after apt-get update; writing $sources for $VERSION_CODENAME from $uri"
{
  echo "Types: deb"
  echo "URIs: $uri"
  echo "Suites: $VERSION_CODENAME $VERSION_CODENAME-updates $VERSION_CODENAME-backports $VERSION_CODENAME-security"
  echo "Components: main universe restricted multiverse"
  if [ -n "$keyring" ]; then
    echo "Signed-By: $keyring"
  fi
} >"$sources"
apt-get update "$@"
