#!/usr/bin/env bash
# Adds the dependency filters an RPM with PRIVATE bundled libraries needs to its spec file.
#
# usage: patch_rpm_spec.sh <spec> <app-root> [<installed-prefix>]
#   <app-root>          the directory that holds the bundled libraries (the build tree of the package)
#   <installed-prefix>  where the package installs them (default /usr/share/otzaria)
#
# Found by installing the published 0.9.98.3 RPMs in clean Fedora containers (signing_install_linux.yml):
#  1. The package was built on Debian, whose libcurl exports the symbol-version set CURL_OPENSSL_4, so rpm
#     recorded "Requires: libcurl.so.4(CURL_OPENSSL_4)". Fedora's libcurl has no symbol versions, nothing
#     provides that name and dnf refuses to install the package at all.
#  2. rpm's automatic generator published every bundled library (libxml2.so.2, libunwind.so.8, libsqlite3.so.0,
#     ...) as a system-wide "Provides" although they sit in a private directory the loader does not search.
#     dnf then treats those capabilities as available and does not install the real libraries for other
#     packages (Xvfb failed with "libunwind.so.8: cannot open shared object file" after installing Otzaria).
#  3. Libraries the app loads with dlopen() (libGLESv2.so.2) are invisible to rpm's generator: on a minimal Fedora
#     the app aborted with "Couldn't open libGLESv2.so.2". The explicit `requires:` list of
#     linux/packaging/rpm/make_config.yaml is therefore written into the spec here too (idempotent), so the
#     release does not depend on how flutter_app_packager renders that list.
# Fix: no Provides from files under the private prefix, and no Requires for the private libraries (the
# launcher puts them on LD_LIBRARY_PATH) or for the Debian-only libcurl symbol version. Requirements on the
# host's own libraries (gtk, glibc, libcurl.so.4, ...) stay as generated. The patterns avoid backslashes:
# rpm macros consume one level of them, which silently turned an earlier "\." / "\(" version into a no-op.
set -euo pipefail

spec=${1:?usage: patch_rpm_spec.sh <spec> <app-root> [<installed-prefix>]}
root=${2:?app root}
prefix=${3:-/usr/share/otzaria}
[ -f "$spec" ] || { echo "::error::spec file not found: $spec" >&2; exit 1; }
[ -d "$root" ] || { echo "::error::app root not found: $root" >&2; exit 1; }

names=$(find "$root" -type f -name '*.so*' -printf '%f\n' | LC_ALL=C sort -u)
[ -n "$names" ] || { echo "::error::no bundled shared library under $root: refusing to write an empty filter" >&2; exit 1; }
alternatives=$(printf '%s\n' "$names" | sed -e 's/[.]/[.]/g' -e 's/[+]/[+]/g' | paste -sd'|' -)

# explicit Requires of the packaging config that the spec does not carry yet
here=$(cd "$(dirname "$0")" && pwd)
make_config=${RPM_MAKE_CONFIG:-$here/../../../linux/packaging/rpm/make_config.yaml}
explicit_file=$(mktemp)
trap 'rm -f "$explicit_file"' EXIT
if [ -f "$make_config" ]; then
  while read -r req; do
    [ -n "$req" ] || continue
    grep -qF -- "$req" "$spec" || printf 'Requires: %s\n' "$req" >>"$explicit_file"
  done < <(awk '/^requires:/{r=1; next} r && /^  - /{print $2; next} r && NF && !/^#/ && !/^  - /{r=0}' "$make_config")
fi
if [ -s "$explicit_file" ] && ! grep -q '^%description' "$spec"; then
  echo "::error::the spec has no %description section to put the explicit Requires before" >&2; exit 1
fi

{
  printf '%s\n' "%global __provides_exclude_from ^${prefix}/"
  printf '%s\n' "%global __requires_exclude ^(libcurl[.]so[.]4[(]CURL_OPENSSL_4[)]|(${alternatives})[(])"
  # a Requires line belongs in the preamble, before the %description section
  awk -v f="$explicit_file" 'BEGIN { while ((getline l < f) > 0) reqs = reqs l "\n" }
       /^%description/ && !done { printf "%s", reqs; done = 1 } { print }' "$spec"
} >"$spec.filters"
mv "$spec.filters" "$spec"
echo "RPM spec: private libraries ($(printf '%s\n' "$names" | wc -l) sonames under $prefix) are neither provided nor required system-wide; explicit Requires added: $(wc -l <"$explicit_file")"
