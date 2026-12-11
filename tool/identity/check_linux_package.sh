#!/usr/bin/env bash
# Checks the identity metadata of a REAL .deb or .rpm against tool/identity/product_identity.json.
#   check_linux_package.sh <package.deb|package.rpm>
# Uses dpkg-deb / rpm; prints the metadata it read so the log is the evidence.
set -euo pipefail

if [[ $# -ne 1 || ! -f "$1" ]]; then
  echo "Usage: check_linux_package.sh <package.deb|package.rpm>" >&2
  exit 2
fi
PACKAGE=$1
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

read_identity() {
  python3 - "$ROOT/tool/identity/product_identity.json" "$1" <<'PY'
import json, sys
print(json.load(open(sys.argv[1], encoding="utf-8"))[sys.argv[2]])
PY
}
COMPANY=$(read_identity company)
WEBSITE=$(read_identity website)
EMAIL=$(read_identity contactEmail)
LICENSE_ID=$(read_identity licenseSpdx)

fail=0
expect_contains() { # label actual needle
  if [[ "$2" != *"$3"* ]]; then
    echo "::error::$1 is '$2', expected it to contain '$3'"
    fail=1
  else
    echo "ok  $1 = $2"
  fi
}
expect_not_stale() { # label actual
  if [[ "$2" =~ [Ss]ivan|com\.example ]]; then
    echo "::error::$1 carries a stale value: '$2'"
    fail=1
  fi
}

case "$PACKAGE" in
  *.deb)
    maintainer=$(dpkg-deb -f "$PACKAGE" Maintainer)
    homepage=$(dpkg-deb -f "$PACKAGE" Homepage)
    name=$(dpkg-deb -f "$PACKAGE" Package)
    dpkg-deb -I "$PACKAGE" | sed -n '1,40p'
    expect_contains "deb Package" "$name" "otzaria"
    expect_contains "deb Maintainer" "$maintainer" "$COMPANY"
    expect_contains "deb Maintainer" "$maintainer" "$EMAIL"
    expect_contains "deb Homepage" "$homepage" "$WEBSITE"
    expect_not_stale "deb Maintainer" "$maintainer"
    desktop=$(dpkg-deb --fsys-tarfile "$PACKAGE" | tar -xO ./usr/share/applications/otzaria.desktop)
    ;;
  *.rpm)
    vendor=$(rpm -qp --qf '%{VENDOR}' "$PACKAGE")
    packager=$(rpm -qp --qf '%{PACKAGER}' "$PACKAGE")
    license=$(rpm -qp --qf '%{LICENSE}' "$PACKAGE")
    url=$(rpm -qp --qf '%{URL}' "$PACKAGE")
    name=$(rpm -qp --qf '%{NAME}' "$PACKAGE")
    rpm -qip "$PACKAGE" | sed -n '1,40p'
    expect_contains "rpm Name" "$name" "otzaria"
    expect_contains "rpm Vendor" "$vendor" "$COMPANY"
    expect_contains "rpm Packager" "$packager" "$COMPANY"
    expect_contains "rpm Packager" "$packager" "$EMAIL"
    expect_contains "rpm License" "$license" "$LICENSE_ID"
    expect_contains "rpm URL" "$url" "$WEBSITE"
    expect_not_stale "rpm Vendor" "$vendor"
    expect_not_stale "rpm Packager" "$packager"
    desktop=$(rpm2cpio "$PACKAGE" | cpio -i --to-stdout --quiet './usr/share/applications/otzaria.desktop')
    ;;
  *)
    echo "Unsupported package type: $PACKAGE" >&2
    exit 2
    ;;
esac

echo "--- otzaria.desktop"
printf '%s\n' "$desktop"
expect_contains "desktop Comment" "$desktop" "Comment=A Jewish books library"
expect_contains "desktop Comment[he]" "$desktop" "Comment[he]=ספריית ספרי קודש"
if grep -q '^StartupWMClass=' <<< "$desktop"; then
  echo "::error::StartupWMClass must not be set until the real WM_CLASS is verified"
  fail=1
fi

exit "$fail"
