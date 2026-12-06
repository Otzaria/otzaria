#!/usr/bin/env bash
# The dependency filters on the SAME toolchain the release uses (debian:bookworm, rpm 4.18): repackages the
# payload of the published RPM with patch_rpm_spec.sh and asserts the result (CI only, root in a container).
#
# usage: check_rpm_filters_bookworm.sh <published.rpm> <repo-root>
set -uo pipefail
rpm_file=${1:?published.rpm}; repo=${2:?repo root}
export DEBIAN_FRONTEND=noninteractive
work=$(mktemp -d)
failures=0
ok() { printf 'PASS  %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*"; failures=$((failures + 1)); }

apt-get update -qq >/dev/null 2>&1
apt-get install -y -qq --no-install-recommends rpm cpio >/dev/null 2>&1 || { echo "cannot install rpm"; exit 2; }
rpm --version

echo "--- the published package (expected to violate the filters)"
if bash "$repo/tool/signing/linux/assert_rpm_private_libs.sh" "$rpm_file" >"$work/published.txt" 2>&1; then
  bad "the published package unexpectedly passes the private-library assertion"
else
  head -4 "$work/published.txt" | cut -c1-300; ok "assert_rpm_private_libs.sh flags the published package (it provides and requires its private libraries)"
fi

if bash "$repo/tool/signing/linux/repack_rpm_with_filters.sh" "$rpm_file" "$work/fixed.rpm" "$work/repack" >"$work/repack.log" 2>&1; then
  tail -2 "$work/repack.log"; ok "rpmbuild 4.18 builds the repackaged RPM with the filters"
else
  bad "repackaging failed"; tail -40 "$work/repack.log"; exit 1
fi
if bash "$repo/tool/signing/linux/assert_rpm_private_libs.sh" "$work/fixed.rpm"; then ok "no private library in Provides or Requires, no CURL_OPENSSL requirement"; else bad "the filters did not take effect on rpm 4.18"; fi
echo "--- Provides / Requires of the repackaged package (counts)"
echo "provides: $(rpm -qp --provides "$work/fixed.rpm" | wc -l)   requires: $(rpm -qp --requires "$work/fixed.rpm" | wc -l)"
rpm -qp --requires "$work/fixed.rpm" | sed -n 1,40p
rpm -qp --qf '[%{FILENAMES} %{FILEMODES:octal} %{FILEDIGESTS}\n]' "$rpm_file" | sort >"$work/a.txt"
rpm -qp --qf '[%{FILENAMES} %{FILEMODES:octal} %{FILEDIGESTS}\n]' "$work/fixed.rpm" | sort >"$work/b.txt"
diff "$work/a.txt" "$work/b.txt" >/dev/null && ok "every file, mode and digest is identical to the published package" || bad "the payload differs"
mkdir -p /report && cp "$work/fixed.rpm" /report/ 2>/dev/null || true
[ "$failures" = 0 ] && { echo "ALL CHECKS PASSED"; exit 0; }
echo "$failures check(s) failed"; exit 1
