#!/usr/bin/env bash
# Fails when a built RPM publishes its private bundled libraries as system-wide Provides, requires them
# (or the Debian-only libcurl symbol version) from the system, i.e. when patch_rpm_spec.sh did not work.
# Runs in the release build container (rpm, cpio, awk) and in the CI scenarios.
#
# usage: assert_rpm_private_libs.sh <package.rpm> [...]      prints the offending capabilities
set -euo pipefail
[ $# -gt 0 ] || { echo "usage: assert_rpm_private_libs.sh <package.rpm> [...]" >&2; exit 2; }

status=0
for rpm_file in "$@"; do
  tmp=$(mktemp -d)
  (cd "$tmp" && rpm2cpio "$rpm_file" | cpio -idm --quiet)
  find "$tmp" -type f -name '*.so*' -printf '%f\n' | LC_ALL=C sort -u >"$tmp.names"
  for kind in provides requires; do
    rpm -qp "--$kind" "$rpm_file" | awk '{print $1}' >"$tmp.deps"
    awk 'NR==FNR{n[$0]=1;next}{s=$1; sub(/[(].*/,"",s); if (s in n) print $1}' "$tmp.names" "$tmp.deps" >"$tmp.bad"
    if [ -s "$tmp.bad" ]; then
      echo "::error::$(basename "$rpm_file") $kind its own private libraries ($(wc -l <"$tmp.bad") capabilities), e.g. $(head -3 "$tmp.bad" | paste -sd' ')"
      status=1
    fi
  done
  if rpm -qp --requires "$rpm_file" | grep -q 'CURL_OPENSSL'; then
    echo "::error::$(basename "$rpm_file") still requires a versioned libcurl symbol set that Fedora does not provide"
    status=1
  fi
  # the explicit Requires of the packaging config (dlopen-ed libraries) must be in the package
  here=$(cd "$(dirname "$0")" && pwd)
  make_config=${RPM_MAKE_CONFIG:-$here/../../../linux/packaging/rpm/make_config.yaml}
  if [ -f "$make_config" ]; then
    rpm -qp --requires "$rpm_file" | awk '{print $1}' >"$tmp.deps"
    while read -r req; do
      [ -n "$req" ] || continue
      grep -qxF -- "$req" "$tmp.deps" || { echo "::error::$(basename "$rpm_file") lacks the explicit Requires $req from the packaging config"; status=1; }
    done < <(awk '/^requires:/{r=1; next} r && /^  - /{print $2; next} r && NF && !/^#/ && !/^  - /{r=0}' "$make_config")
  fi
  [ "$status" = 0 ] && echo "$(basename "$rpm_file"): no private library in Provides or Requires, no libcurl symbol-version requirement, explicit Requires present"
  rm -rf "$tmp" "$tmp.names" "$tmp.deps" "$tmp.bad"
done
exit "$status"
