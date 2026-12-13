#!/usr/bin/env bash
# Proof of the dependency fix on REAL data: repackages the payload of a published Otzaria RPM into a new RPM
# whose spec gets the same filters the release build applies (patch_rpm_spec.sh). Only metadata may differ:
# the file list, modes and digests are compared by the caller. CI only (signing_install_linux.yml).
#
# usage: repack_rpm_with_filters.sh <published.rpm> <out.rpm> <work-dir>     needs rpm, rpmbuild, cpio
set -euo pipefail
src=${1:?published.rpm}; out=${2:?out.rpm}; work=${3:?work dir}
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$work/payload" "$work/rpmbuild"
(cd "$work/payload" && rpm2cpio "$src" | cpio -idm --quiet)
root=$(dirname "$(find "$work/payload" -name otzaria.bin -print -quit)")
[ -d "$root" ] || { echo "no otzaria.bin in the payload" >&2; exit 1; }
prefix=${root#"$work/payload"}

cat >"$work/repack.spec" <<'SPECEOF'
%global debug_package %{nil}
%global __os_install_post %{nil}
%global _build_id_links none
Name: otzaria
Version: @VERSION@
Release: @RELEASE@
Summary: @SUMMARY@
License: UNLICENSE
AutoReqProv: yes
%description
Otzaria repackaged from the published payload to prove the dependency filters.
%install
mkdir -p %{buildroot}
cp -a @PAYLOAD@/. %{buildroot}/
%files
%defattr(-,root,root,-)
SPECEOF
sed -i -e "s|@VERSION@|$(rpm -qp --qf '%{VERSION}' "$src")|" -e "s|@RELEASE@|$(rpm -qp --qf '%{RELEASE}' "$src")|" \
  -e "s|@SUMMARY@|$(rpm -qp --qf '%{SUMMARY}' "$src")|" -e "s|@PAYLOAD@|$work/payload|" "$work/repack.spec"
rpm -qp --qf '[%{FILENAMES}\t%{FILEMODES}\n]' "$src" | while IFS=$'\t' read -r path mode; do
  if [ $((mode & 61440)) = 16384 ]; then echo "%dir \"$path\""; else echo "\"$path\""; fi
done >>"$work/repack.spec"

bash "$here/patch_rpm_spec.sh" "$work/repack.spec" "$root" "$prefix"
# a quick payload compression: only the metadata matters here
rpmbuild -bb --define "_topdir $work/rpmbuild" --define "_binary_payload w2.gzdio" "$work/repack.spec" >"$work/rpmbuild.log" 2>&1 \
  || { tail -40 "$work/rpmbuild.log"; exit 1; }
cp "$work"/rpmbuild/RPMS/*/otzaria-*.rpm "$out"
echo "repackaged $(basename "$src") -> $out"
