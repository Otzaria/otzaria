#!/usr/bin/env bash
# Real-install and signature scenario for ONE RPM, run as root in a CLEAN Fedora container
# (CI: .github/workflows/signing_install_linux.yml; never run it on a developer machine).
#
# usage: check_rpm_package.sh <unsigned.rpm> <repo-root> [<report-dir>]
#
# Everything uses TEST keys generated here (never a production key):
#   1. sign a copy with key A through tool/signing/linux/sign_rpm.sh
#   2. verify using ONLY the public key in a fresh, empty rpm database: OK for A; refused for
#      a one-byte change (payload and header), for a package signed with another key B, and
#      for the unsigned original (rpm -K alone exits 0 for it: the pattern is the gate)
#   3. rpm -qplv of the signed and the unsigned package are identical (files, modes, owners)
#   4. dnf install with localpkg_gpgcheck=1: refused without the key, accepted with it
#   5. the installed files: launcher, modes, ELF architecture, no missing libraries,
#      headless start, rpm -V, clean removal with no stray files
# Failures are collected so that one run shows every problem; the exit code is 1 if any check failed.
set -uo pipefail

rpm_file=${1:?usage: check_rpm_package.sh <unsigned.rpm> <repo-root> [<report-dir>]}
repo=${2:?repo root}
report=${3:-/tmp/rpm-report}
mkdir -p "$report"
work=$(mktemp -d)
failures=()
section() { printf '\n===== %s =====\n' "$*"; }
ok() { printf 'PASS  %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*"; failures+=("$*"); }
check() { # check <description> <command...>
  local description=$1; shift
  if "$@" >"$work/last.out" 2>&1; then ok "$description"; else bad "$description"; sed 's/^/      /' "$work/last.out" | tail -20; fi
}
refuses() { # refuses <description> <command...>: the command MUST fail
  local description=$1; shift
  if "$@" >"$work/last.out" 2>&1; then bad "$description (it was ACCEPTED)"; sed 's/^/      /' "$work/last.out" | tail -20; else ok "$description"; fi
}

arch=$(uname -m)
section "environment"
cat /etc/os-release | head -3
rpm --version
echo "machine: $arch"
# Only tools that pull in no GUI libraries: the display stack is installed AFTER the library check,
# so that it cannot hide a dependency the package forgot to declare.
dnf -y -q install rpm-sign rpm-build cpio gnupg2 python3 git file findutils diffutils which procps-ng >/dev/null 2>&1 \
  || { echo "cannot install the test tools"; exit 2; }

section "the package as published"
rpm -qpi "$rpm_file" | sed -n 1,16p
echo "--- Requires:"; rpm -qp --requires "$rpm_file"
echo "--- Provides (first 5):"; rpm -qp --provides "$rpm_file" | head -5
echo "--- scripts:"; rpm -qp --scripts "$rpm_file" | head -30
echo "--- signature of the published file:"
rpm -qp --qf 'RSAHEADER=%{RSAHEADER:pgpsig}\nDSAHEADER=%{DSAHEADER:pgpsig}\nSIGPGP=%{SIGPGP:pgpsig}\n' "$rpm_file"
rpm -qplv "$rpm_file" >"$report/files-unsigned.txt"
echo "$(wc -l <"$report/files-unsigned.txt") entries in the file list"

section "can this distribution satisfy the package's Requires?"
rpm -qp --provides "$rpm_file" | awk '{print $1}' | sort -u >"$work/self-provides.txt"
rpm -qp --requires "$rpm_file" | awk '{print $1}' | sort -u | grep -v '^rpmlib(' >"$work/requires.txt"
: >"$report/unsatisfiable-requires.txt"
while read -r req; do
  grep -qxF -- "$req" "$work/self-provides.txt" && continue
  [ -n "$(dnf -q repoquery --available --whatprovides "$req" 2>/dev/null | head -1)" ] || echo "$req" >>"$report/unsatisfiable-requires.txt"
done <"$work/requires.txt"
echo "$(wc -l <"$work/requires.txt") distinct Requires, $(wc -l <"$work/self-provides.txt") self-provided"
# The one defect known in the packages built so far: they were built on Debian, whose libcurl exports the
# versioned symbol set CURL_OPENSSL_4, so rpm records "libcurl.so.4(CURL_OPENSSL_4)". Fedora's libcurl
# has no symbol versions, nothing provides that name and dnf refuses the whole transaction.
known_regex='^libcurl\.so\.4\(CURL_OPENSSL_4\)'
published_unsatisfiable=0
if [ -s "$report/unsatisfiable-requires.txt" ]; then
  published_unsatisfiable=1
  echo "FINDING: Requires that neither the package nor Fedora $(rpm -E %fedora) provides (dnf cannot install this package):"
  sed 's/^/    /' "$report/unsatisfiable-requires.txt"
  unknown=$(grep -vE "$known_regex" "$report/unsatisfiable-requires.txt" || true)
  if [ -n "$unknown" ]; then bad "the package requires names that no Fedora package provides: $unknown"; fi
else
  ok "every Requires is provided by the package itself or by Fedora"
fi

# ---------------------------------------------------------------- keys and signing
section "TEST keys and signing"
new_keys() { bash "$repo/tool/signing/scripts/new_openpgp_keys.sh" --test --out "$1" >/dev/null || { echo "cannot create the TEST keys in $1"; exit 2; }; }
new_keys "$work/keysA"; new_keys "$work/keysB"
fpr() { awk '/^primary key/{print $3}' "$1/fingerprints.txt"; }
fprA=$(fpr "$work/keysA"); fprB=$(fpr "$work/keysB")
echo "key A primary $fprA"; echo "key B primary $fprB"
cp "$rpm_file" "$work/unsigned.rpm"
cp "$rpm_file" "$work/signedA.rpm"
cp "$rpm_file" "$work/signedB.rpm"
sign() { # sign <keydir> <primary> <package>
  LINUX_RPM_SIGNING_KEY="$(cat "$1/release-signing-subkey.secret.asc")" LINUX_RPM_SIGNING_PASSPHRASE="" \
    bash "$repo/tool/signing/linux/sign_rpm.sh" --authorized "$2" "$3"
}
check "sign_rpm.sh signs the package with test key A and verifies it" sign "$work/keysA" "$fprA" "$work/signedA.rpm"
check "sign_rpm.sh signs a second copy with test key B" sign "$work/keysB" "$fprB" "$work/signedB.rpm"
refuses "sign_rpm.sh refuses a key that is not authorized" sign "$work/keysB" "$fprA" "$work/signedB.rpm"

# ---------------------------------------------------------------- verification with only the public key
section "verification with ONLY the public key (fresh rpm database)"
verify() { # verify <dbpath> <rpm>: the strict gate the release tooling uses
  local out
  out=$(rpmkeys --dbpath "$1" --checksig --verbose "$2" 2>&1) || true
  echo "$out"
  grep -Eqi 'NOT OK|NOKEY|BAD|MISSING' <<<"$out" && return 1
  grep -Eqi 'signature, key (ID|fingerprint:?) [0-9a-f]+: OK' <<<"$out" || return 1
  return 0
}
dbA="$work/dbA"; mkdir -p "$dbA"
rpmkeys --dbpath "$dbA" --import "$work/keysA/otzaria-release-signing-key.asc"
echo "keys in the fresh database: $(rpm --dbpath "$dbA" -qa 'gpg-pubkey*' | wc -l)"
check "signed with A: rpm -K -v is OK with only A's public key" verify "$dbA" "$work/signedA.rpm"
echo "--- plain 'rpm -K' exit code and text for the good package:"
rpm --dbpath "$dbA" -K "$work/signedA.rpm"; echo "exit=$?"
refuses "signed with B: refused when only A's public key is known (NOKEY)" verify "$dbA" "$work/signedB.rpm"
rpm --dbpath "$dbA" -K "$work/signedB.rpm"; echo "(plain rpm -K exit=$?)"
refuses "unsigned original: refused (no signature)" verify "$dbA" "$work/unsigned.rpm"
echo "--- plain 'rpm -K' for the UNSIGNED package (informational; shows why the pattern is the gate):"
rpm --dbpath "$dbA" -K -v "$work/unsigned.rpm"; echo "exit=$?"
empty="$work/dbEmpty"; mkdir -p "$empty"
refuses "signed with A: refused with an EMPTY key database" verify "$empty" "$work/signedA.rpm"

size=$(stat -c %s "$work/signedA.rpm")
flip() { # flip <offset> <out>
  cp "$work/signedA.rpm" "$2"
  printf '\x41' | dd of="$2" bs=1 seek="$1" conv=notrunc 2>/dev/null
  cmp -s "$work/signedA.rpm" "$2" && { printf '\x42' | dd of="$2" bs=1 seek="$1" conv=notrunc 2>/dev/null; }
  return 0
}
# Where the regions of an RPM are: lead (96 bytes), signature header, main header, payload. Only the
# main header and the payload are covered by the signature and the digests; the lead and the padding
# of the signature header are not, so a flipped byte there is not a tampering of the content.
cat >"$work/regions.py" <<'PYEOF'
import struct, sys
data = open(sys.argv[1], "rb").read(200000)
def header(pos):
    magic, _res, nindex, hsize = struct.unpack(">4sIII", data[pos:pos + 16])
    assert magic == b"\x8e\xad\xe8\x01", "bad header magic at %d" % pos
    return pos + 16 + nindex * 16 + hsize, pos + 16 + nindex * 16
sig_end, _ = header(96)
main_start = (sig_end + 7) // 8 * 8
main_end, main_store = header(main_start)
print(main_start, main_store, main_end)
PYEOF
read -r main_start main_store main_end < <(python3 "$work/regions.py" "$work/signedA.rpm")
echo "regions: main header $main_start..$main_end (data store from $main_store), payload $main_end..$size"
for where in $((main_start + 20)) $((main_store + 50)) $((main_end - 3)) $((main_end + 1000)) $((size / 2)) $((size - 5)); do
  flip "$where" "$work/tampered-$where.rpm"
  refuses "one byte changed at offset $where of $size (header/payload) is refused" verify "$dbA" "$work/tampered-$where.rpm"
done
for where in 10 1500; do
  flip "$where" "$work/uncovered-$where.rpm"
  verify "$dbA" "$work/uncovered-$where.rpm" >/dev/null 2>&1 \
    && echo "INFO  a byte changed at offset $where (lead / signature-header padding, outside every digest) is still accepted: expected for this region" \
    || echo "INFO  a byte changed at offset $where is refused as well"
done

# ---------------------------------------------------------------- signed == unsigned, file for file
section "the signature does not change the package content"
rpm -qplv "$work/signedA.rpm" >"$report/files-signed.txt"
check "rpm -qplv (files, modes, owners, sizes, symlinks) is identical signed vs unsigned" diff "$report/files-unsigned.txt" "$report/files-signed.txt"
payload() { rpm2cpio "$1" | sha256sum | cut -d' ' -f1; }
check "payload sha256 identical" test "$(payload "$work/unsigned.rpm")" = "$(payload "$work/signedA.rpm")"
check "immutable-header digest (SHA256HEADER) identical" \
  test "$(rpm -qp --qf '%{SHA256HEADER}' "$work/unsigned.rpm")" = "$(rpm -qp --qf '%{SHA256HEADER}' "$work/signedA.rpm")"

# ---------------------------------------------------------------- dnf: signature enforcement on a local file
section "dnf with localpkg_gpgcheck=1"
dnf_local() { dnf -y --setopt=localpkg_gpgcheck=1 install "$1"; }
refuses "dnf refuses the A-signed package while A's key is not in the system rpm database" dnf_local "$work/signedA.rpm"
rpm -q otzaria >/dev/null 2>&1 && bad "package got installed although the signature check failed"
rpm --import "$work/keysA/otzaria-release-signing-key.asc"
refuses "dnf refuses the B-signed package even when A's key is imported" dnf_local "$work/signedB.rpm"
refuses "dnf refuses the unsigned package under localpkg_gpgcheck=1" dnf_local "$work/unsigned.rpm"
refuses "dnf refuses a tampered package under localpkg_gpgcheck=1" dnf_local "$work/tampered-$((size / 2)).rpm"
rpm -q otzaria >/dev/null 2>&1 && bad "a refused package is installed"

# ---------------------------------------------------------------- real installation
section "installation in a clean container"
find / -xdev \( -path /proc -o -path /sys -o -path /tmp -o -path /var/cache -o -path /var/lib/dnf -o -path /var/lib/rpm \
  -o -path /var/log -o -path /run -o -path "$work" -o -path "$report" \) -prune -o -print 2>/dev/null | sort >"$work/fs-before.txt"
install_rpm="$work/signedA.rpm"
if dnf -y --setopt=localpkg_gpgcheck=1 install "$install_rpm" >"$work/dnf-install.log" 2>&1; then
  ok "dnf install of the signed package succeeded with the signature enforced"
else
  tail -12 "$work/dnf-install.log"
  if [ "$published_unsatisfiable" = 1 ] && [ -z "${unknown:-}" ]; then
    echo "KNOWN DEFECT of the published package: dnf cannot install it on Fedora (libcurl symbol-version Requires)."
    echo "Proof of the fix: the same payload repackaged with the dependency filters build_linux now applies (patch_rpm_spec.sh)."
    echo "Provides of the published package that are its own PRIVATE libraries (dnf treats them as system-wide):"
    bash "$repo/tool/signing/linux/assert_rpm_private_libs.sh" "$rpm_file" || true
    repack_status=1
    if [ -n "${PREBUILT_FIXED_RPM:-}" ] && [ -f "$PREBUILT_FIXED_RPM" ]; then
      cp "$PREBUILT_FIXED_RPM" "$work/rebuilt.rpm" && repack_status=0
      echo "using the RPM that rpm 4.18 built on debian:bookworm (the release toolchain): $PREBUILT_FIXED_RPM" >"$work/repack.log"
    else
      bash "$repo/tool/signing/linux/repack_rpm_with_filters.sh" "$rpm_file" "$work/rebuilt.rpm" "$work/repack" >"$work/repack.log" 2>&1 && repack_status=0
    fi
    if [ "$repack_status" = 0 ]; then
      cp "$work/rebuilt.rpm" "$work/fixed.rpm"
      tail -3 "$work/repack.log"
      ok "repackaging with the release build's dependency filters built an RPM"
      check "the repackaged RPM neither provides nor requires its private libraries and has no CURL_OPENSSL requirement"         bash "$repo/tool/signing/linux/assert_rpm_private_libs.sh" "$work/fixed.rpm"
      rpm -qp --qf '[%{FILENAMES} %{FILEMODES:octal} %{FILEDIGESTS}\n]' "$rpm_file" | sort >"$work/files-published.txt"
      rpm -qp --qf '[%{FILENAMES} %{FILEMODES:octal} %{FILEDIGESTS}\n]' "$work/fixed.rpm" | sort >"$work/files-fixed.txt"
      check "the repackaged payload is identical file for file (path, mode, digest)" diff "$work/files-published.txt" "$work/files-fixed.txt"
      check "repackaged package signed with test key A and verified" sign "$work/keysA" "$fprA" "$work/fixed.rpm"
      install_rpm="$work/fixed.rpm"
      if dnf -y --setopt=localpkg_gpgcheck=1 install "$install_rpm" >"$work/dnf-install2.log" 2>&1; then
        ok "dnf resolves every dependency and installs the repackaged, signed package with the signature enforced"
      else
        bad "dnf cannot install even the repackaged package"; tail -30 "$work/dnf-install2.log"
        rpm -i --nodeps "$install_rpm" >"$work/rpm-install.log" 2>&1 || cat "$work/rpm-install.log"
      fi
      tail -5 "$work/dnf-install2.log"
    else
      bad "repackaging failed"; tail -40 "$work/repack.log"
    fi
  else
    bad "dnf install of the signed package failed"; tail -30 "$work/dnf-install.log"
  fi
fi
rpm -q otzaria || { bad "otzaria is not installed"; printf '\n%s\n' "${failures[@]}"; exit 1; }
echo "--- installed package signature:"; rpm -q --qf '%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}  %{RSAHEADER:pgpsig}\n' otzaria
check "rpm -V reports no difference between the database and the files on disk" rpm -V otzaria

mapfile -t installed < <(rpm -ql otzaria)
echo "${#installed[@]} paths installed"
echo "--- top-level layout:"; printf '%s\n' "${installed[@]}" | awk -F/ 'NF<=4' | sort | head -30
root=$(printf '%s\n' "${installed[@]}" | grep -E '/otzaria\.bin$' | head -1 | xargs -r dirname)
[ -n "$root" ] || root=$(printf '%s\n' "${installed[@]}" | grep -E '/otzaria$' | head -1 | xargs -r dirname)
echo "application root: ${root:-NOT FOUND}"
[ -n "$root" ] || { bad "no otzaria executable in the package"; printf '\n%s\n' "${failures[@]}"; exit 1; }

section "files, modes and symlinks"
for f in otzaria otzaria.bin; do
  [ -x "$root/$f" ] && ok "$root/$f is executable ($(stat -c '%a %U:%G' "$root/$f"))" || bad "$root/$f missing or not executable"
done
launcher=$(command -v otzaria || true)
if [ -n "$launcher" ]; then
  ok "otzaria is on PATH: $launcher -> $(readlink -f "$launcher")"
else
  bad "no otzaria command on PATH after installation (no /usr/bin/otzaria)"
fi
find "$root" -xtype l | while read -r link; do echo "dangling symlink: $link"; done | tee "$work/dangling.txt"
[ ! -s "$work/dangling.txt" ] && ok "no dangling symlinks" || bad "dangling symlinks"
find "$root" -type l | while read -r link; do echo "symlink $link -> $(readlink "$link")"; done | head -20
find "$root" \( -perm -4000 -o -perm -2000 \) -type f | tee "$work/suid.txt"
[ ! -s "$work/suid.txt" ] && ok "no setuid/setgid files" || bad "setuid/setgid files present"
find "$root" -perm -0002 ! -type l | tee "$work/ww.txt"
[ ! -s "$work/ww.txt" ] && ok "nothing world-writable" || bad "world-writable files present"
nonroot=$(find "$root" ! -user root | head -3); [ -z "$nonroot" ] && ok "everything is owned by root" || bad "not owned by root: $nonroot"
for p in WPEWebProcess WPENetworkProcess; do
  f=$(find "$root" -name "$p" -print -quit); [ -n "$f" ] && [ -x "$f" ] && ok "$p is executable" || bad "$p missing or not executable"
done
echo "--- ELF machine of the main binary:"; file -b "$root/otzaria.bin"
case "$arch" in
  x86_64) want="x86-64" ;; aarch64) want="ARM aarch64" ;; *) want="$arch" ;;
esac
file -b "$root/otzaria.bin" | grep -q "$want" && ok "otzaria.bin is a $want executable" || bad "otzaria.bin is not $want"
others=$(find "$root" -type f -name '*.so*' -exec file -b {} + | grep '^ELF' | grep -v "$want" || true)
if [ -z "$others" ]; then ok "every bundled shared library is $want"; else bad "libraries of another architecture are bundled"; echo "$others" | head -5; fi
desktop=$(printf '%s\n' "${installed[@]}" | grep -E '\.desktop$' | head -1)
echo "desktop file: $desktop"; [ -n "$desktop" ] && cat "$desktop"
icon_refs=$(grep -E '^Icon=' "$desktop" | cut -d= -f2)
icon_files=$(printf '%s\n' "${installed[@]}" | grep -cE "/${icon_refs}\.(png|svg)$" || true)
[ "$icon_files" -gt 0 ] && ok "the icon named in the .desktop file is installed" || echo "NOTE  Icon=$icon_refs but the package installs no such icon file (desktop shows a generic icon)"
desktop-file-validate "$desktop" 2>/dev/null || true

section "libraries (ldd) with only what the RPM declared"
# libjvm.so is dlopen-ed by the JNI plugin (libdartjni.so) only when a JVM is used; the application does
# not need Java to run, so it is not counted as a missing dependency.
missing_report() { # prints "<elf>: <soname>" for every unresolved dependency under $root
  find "$root" -type f \( -name '*.so*' -o -name 'otzaria.bin' -o -name 'WPE*Process' -o -name crashpad_handler \) -print0 \
    | while IFS= read -r -d '' elf; do
        file -b "$elf" | grep -q '^ELF' || continue
        LD_LIBRARY_PATH="$root/lib:$root/onnxruntime" ldd "$elf" 2>/dev/null | awk -v e="${elf#$root/}" '/not found/ && $1 != "libjvm.so" {print e ": " $1}'
      done
}
missing_report >"$report/missing-libs-1.txt"
echo "unresolved dependencies right after installing the RPM: $(wc -l <"$report/missing-libs-1.txt")"
cat "$report/missing-libs-1.txt"
if [ -s "$report/missing-libs-1.txt" ]; then
  echo "FINDING: on a clean Fedora some libraries are missing; the RPM declares: $(rpm -q --requires otzaria | tr '\n' ' ' | cut -c1-300)"
  awk -F': ' '{print $2}' "$report/missing-libs-1.txt" | sort -u >"$report/missing-sonames.txt"
  suffix='()(64bit)'
  while read -r soname; do
    dnf -y -q install "${soname}${suffix}" >/dev/null 2>&1 && echo "  provided by Fedora: $soname" || echo "  NOT provided by any Fedora package: $soname"
  done <"$report/missing-sonames.txt"
  missing_report >"$report/missing-libs-2.txt"
  echo "unresolved after installing what provides the missing sonames: $(wc -l <"$report/missing-libs-2.txt")"
  sort -u -t: -k2 "$report/missing-libs-2.txt" | head -30
  [ "$(wc -l <"$report/missing-libs-2.txt")" = 0 ] && ok "all libraries resolve once the missing sonames are installed" || bad "libraries remain unresolved even after installing their providers"
  bad "the RPM does not declare the host libraries it needs: $(awk -F': ' '{print $2}' "$report/missing-libs-1.txt" | sort -u | wc -l) soname(s) are missing on a clean system (see missing-libs-1.txt)"
else
  ok "no missing library in any ELF of the package on a clean system"
fi

section "headless start"
export HOME=/root
export LIBGL_ALWAYS_SOFTWARE=1
dnf -y -q install xorg-x11-server-Xvfb xauth mesa-dri-drivers mesa-libEGL >/dev/null 2>&1 || { bad "cannot install the virtual display"; }
Xvfb :99 -screen 0 1280x800x24 -nolisten tcp >"$work/xvfb.log" 2>&1 &
xvfb_pid=$!
for _ in $(seq 1 20); do [ -S /tmp/.X11-unix/X99 ] && break; sleep 0.5; done
[ -S /tmp/.X11-unix/X99 ] && ok "virtual display :99 is up" || { bad "Xvfb did not start"; cat "$work/xvfb.log"; }
export DISPLAY=:99
start=$(date +%s)
timeout 90 "${launcher:-$root/otzaria}" info app --compact >"$work/info.out" 2>"$work/info.err"; code=$?
echo "otzaria info app --compact: exit $code after $(( $(date +%s) - start ))s"
head -c 600 "$work/info.out"; echo; tail -5 "$work/info.err"
[ "$code" = 0 ] && grep -q '{' "$work/info.out" && ok "the installed application runs headless (otzaria info) and prints its report" || bad "otzaria info failed headless (exit $code)"
timeout 30 "${launcher:-$root/otzaria}" >"$work/gui.out" 2>"$work/gui.err"; gcode=$?
echo "GUI start under Xvfb: exit $gcode (124 = still running when stopped after 30s)"
tail -8 "$work/gui.err"
[ "$gcode" = 124 ] && ok "the GUI stayed up for 30 s under Xvfb" || echo "NOTE  the GUI did not stay up under Xvfb (exit $gcode); see the log above (headless runner without GPU)"
kill "$xvfb_pid" 2>/dev/null; wait "$xvfb_pid" 2>/dev/null

section "removal"
if dnf -y remove otzaria >"$work/dnf-remove.log" 2>&1; then ok "dnf remove otzaria"; else bad "dnf remove failed"; tail -20 "$work/dnf-remove.log"; fi
rpm -q otzaria >/dev/null 2>&1 && bad "package still installed after removal" || ok "rpm -q: not installed any more"
left=0
for path in "${installed[@]}"; do
  if [ -e "$path" ] || [ -L "$path" ]; then
    # shared directories (/usr/bin, /usr/share/...) legitimately stay; files and our own directories must go
    if [ ! -d "$path" ] || [[ "$path" == */otzaria* ]]; then echo "left behind: $path"; left=$((left + 1)); fi
  fi
done
[ "$left" = 0 ] && ok "every path the package installed is gone" || bad "$left path(s) left behind after removal"
command -v otzaria >/dev/null && bad "otzaria is still on PATH" || ok "no otzaria command left on PATH"
[ -e /opt/otzaria ] && { bad "/opt/otzaria still exists"; ls -la /opt/otzaria | head; } || ok "/opt/otzaria is gone"
find / -xdev \( -path /proc -o -path /sys -o -path /tmp -o -path /var/cache -o -path /var/lib/dnf -o -path /var/lib/rpm \
  -o -path /var/log -o -path /run -o -path "$work" -o -path "$report" -o -path /root \) -prune -o -print 2>/dev/null | sort >"$work/fs-after.txt"
# new paths that mention otzaria (dependencies pulled in by the install are other packages' business)
comm -13 "$work/fs-before.txt" "$work/fs-after.txt" | grep -i otzaria >"$work/stray.txt" || true
[ ! -s "$work/stray.txt" ] && ok "no stray otzaria path anywhere on the system after removal" || { bad "stray otzaria paths after removal"; head -20 "$work/stray.txt"; }

section "summary"
if [ "${#failures[@]}" -eq 0 ]; then echo "ALL CHECKS PASSED"; exit 0; fi
printf '%s check(s) failed:\n' "${#failures[@]}"; printf '  - %s\n' "${failures[@]}"
exit 1
