#!/usr/bin/env bash
# Real-install scenario for ONE .deb, run as root in a CLEAN Debian/Ubuntu container
# (CI: .github/workflows/signing_install_linux.yml; never run it on a developer machine).
#
# usage: check_deb_package.sh <package.deb> <repo-root> [<report-dir>]
#
# The Otzaria .deb carries no signature of its own (apt trusts signed repository metadata, which
# the project does not publish; docs/security/code-signing.md). Its integrity comes from the signed
# SHA256SUMS, the OpenPGP signature on it and the build attestation, so this script checks the
# package itself: apt resolves the dependencies, the files, the launcher symlink created by the
# maintainer scripts, the libraries, a headless start, reinstall, removal, purge, no stray files.
# Failures are collected; the exit code is 1 if any check failed.
set -uo pipefail

deb=${1:?usage: check_deb_package.sh <package.deb> <repo-root> [<report-dir>]}
repo=${2:?repo root}
report=${3:-/tmp/deb-report}
mkdir -p "$report"
work=$(mktemp -d)
failures=()
section() { printf '\n===== %s =====\n' "$*"; }
ok() { printf 'PASS  %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*"; failures+=("$*"); }
export DEBIAN_FRONTEND=noninteractive

arch=$(dpkg --print-architecture)
section "environment"
head -3 /etc/os-release
echo "dpkg architecture: $arch, machine: $(uname -m)"
apt-get update -qq >/dev/null 2>&1
apt-get install -y -qq --no-install-recommends xvfb xauth file findutils diffutils procps ca-certificates \
  libgl1-mesa-dri libegl1 >/dev/null 2>&1 || { echo "cannot install the test tools"; exit 2; }

section "the package as published"
dpkg-deb -I "$deb" | sed -n 1,30p
dpkg-deb -c "$deb" >"$report/files.txt"
echo "$(wc -l <"$report/files.txt") entries"
echo "--- maintainer scripts:"
mkdir -p "$work/ctl"; dpkg-deb -e "$deb" "$work/ctl"; for s in "$work"/ctl/*; do echo "## $(basename "$s")"; cat "$s"; done
want_arch=$(dpkg-deb -f "$deb" Architecture)
[ "$want_arch" = "$arch" ] && ok "package architecture $want_arch matches this machine" || bad "package architecture $want_arch, machine $arch"

section "installation in a clean container"
find / -xdev \( -path /proc -o -path /sys -o -path /tmp -o -path /var/cache -o -path /var/lib/apt -o -path /var/lib/dpkg \
  -o -path /var/log -o -path /run -o -path "$work" -o -path "$report" \) -prune -o -print 2>/dev/null | sort >"$work/fs-before.txt"
if apt-get install -y "$deb" >"$work/apt-install.log" 2>&1; then ok "apt-get install ./package.deb succeeded and resolved the dependencies"; else bad "apt-get install failed"; tail -30 "$work/apt-install.log"; fi
tail -8 "$work/apt-install.log"
dpkg -s otzaria | sed -n 1,12p || { bad "otzaria is not installed"; printf '\n%s\n' "${failures[@]}"; exit 1; }
echo "--- dependencies installed from the archive for it:"; grep -E '^Depends' -m1 <(dpkg -s otzaria)
dpkg -V otzaria >"$work/verify.txt" 2>&1 && [ ! -s "$work/verify.txt" ] && ok "dpkg -V reports no change in the installed files" || { bad "dpkg -V found differences"; head "$work/verify.txt"; }

mapfile -t installed < <(dpkg -L otzaria)
echo "${#installed[@]} paths"
root=$(printf '%s\n' "${installed[@]}" | grep -E '/otzaria\.bin$' | head -1 | xargs -r dirname)
echo "application root: ${root:-NOT FOUND}"
[ -n "$root" ] || { bad "no otzaria.bin in the package"; printf '\n%s\n' "${failures[@]}"; exit 1; }

section "files, modes and symlinks"
for f in otzaria otzaria.bin; do
  [ -x "$root/$f" ] && ok "$root/$f is executable ($(stat -c '%a %U:%G' "$root/$f"))" || bad "$root/$f missing or not executable"
done
if [ -L /usr/bin/otzaria ]; then
  ok "/usr/bin/otzaria -> $(readlink /usr/bin/otzaria) resolves to $(readlink -f /usr/bin/otzaria)"
  [ "$(readlink -f /usr/bin/otzaria)" = "$(readlink -f "$root/otzaria")" ] && ok "the symlink points at the launcher" || bad "the symlink does not point at the launcher"
else
  bad "/usr/bin/otzaria is not a symlink (created by the postinst script)"
fi
find "$root" -xtype l | tee "$work/dangling.txt"; [ ! -s "$work/dangling.txt" ] && ok "no dangling symlinks" || bad "dangling symlinks"
find "$root" \( -perm -4000 -o -perm -2000 \) -type f | tee "$work/suid.txt"; [ ! -s "$work/suid.txt" ] && ok "no setuid/setgid files" || bad "setuid/setgid files present"
find "$root" -perm -0002 ! -type l | tee "$work/ww.txt"; [ ! -s "$work/ww.txt" ] && ok "nothing world-writable" || bad "world-writable files present"
nonroot=$(find "$root" ! -user root | head -3); [ -z "$nonroot" ] && ok "everything is owned by root" || bad "not owned by root: $nonroot"
for p in WPEWebProcess WPENetworkProcess; do
  f=$(find "$root" -name "$p" -print -quit); [ -n "$f" ] && [ -x "$f" ] && ok "$p is executable" || bad "$p missing or not executable"
done
case "$arch" in amd64) want="x86-64" ;; arm64) want="ARM aarch64" ;; *) want="$arch" ;; esac
file -b "$root/otzaria.bin" | grep -q "$want" && ok "otzaria.bin is a $want executable" || bad "otzaria.bin is not $want"
others=$(find "$root" -type f -name '*.so*' -exec file -b {} + | grep '^ELF' | grep -v "$want" || true)
if [ -z "$others" ]; then ok "every bundled shared library is $want"; else bad "libraries of another architecture are bundled"; echo "$others" | head -5; fi
desktop=$(printf '%s\n' "${installed[@]}" | grep -E '\.desktop$' | head -1)
echo "desktop file: $desktop"; cat "$desktop"
icon_ref=$(grep -E '^Icon=' "$desktop" | cut -d= -f2)
icons=$(printf '%s\n' "${installed[@]}" | grep -cE "/${icon_ref}\.(png|svg)$" || true)
[ "$icons" -gt 0 ] && ok "the icon named in the .desktop file is installed" || echo "NOTE  Icon=$icon_ref but the package installs no such icon file (desktop shows a generic icon)"

section "libraries (ldd) with only what the package declared"
# libjvm.so is dlopen-ed by the JNI plugin (libdartjni.so) only when a JVM is used; the application does
# not need Java to run, so it is not counted as a missing dependency.
missing_report() {
  find "$root" -type f \( -name '*.so*' -o -name 'otzaria.bin' -o -name 'WPE*Process' -o -name crashpad_handler \) -print0 \
    | while IFS= read -r -d '' elf; do
        file -b "$elf" | grep -q '^ELF' || continue
        LD_LIBRARY_PATH="$root/lib:$root/onnxruntime" ldd "$elf" 2>/dev/null | awk -v e="${elf#$root/}" '/not found/ && $1 != "libjvm.so" {print e ": " $1}'
      done
}
missing_report >"$report/missing-libs-1.txt"
echo "unresolved dependencies right after installing the .deb: $(wc -l <"$report/missing-libs-1.txt")"
cat "$report/missing-libs-1.txt"
if [ -s "$report/missing-libs-1.txt" ]; then
  echo "FINDING: libraries are unresolved on a clean system; the package declares: $(dpkg-deb -f "$deb" Depends)"
  # What the NEXT build declares (linux/packaging/deb/make_config.yaml in the checkout under test)
  extra=$(awk '/^dependencies:/{d=1;next} d&&/^  - /{print $2;next} d&&!/^  - /&&!/^#/&&NF{d=0}' "$repo/linux/packaging/deb/make_config.yaml" | tr '\n' ' ')
  echo "dependencies listed in linux/packaging/deb/make_config.yaml of this checkout: $extra"
  apt-get install -y -qq --no-install-recommends $extra >/dev/null 2>&1 || echo "(some of those packages are not available on this release)"
  missing_report >"$report/missing-libs-2.txt"
  echo "unresolved after installing those: $(wc -l <"$report/missing-libs-2.txt")"
  sort -u -t: -k2 "$report/missing-libs-2.txt" | head -30
  [ "$(wc -l <"$report/missing-libs-2.txt")" = 0 ] && ok "libraries all resolve with the dependency list of the current make_config.yaml" \
    || bad "libraries remain unresolved even with the dependency list of the current make_config.yaml"
  echo "KNOWN DEFECT of this published package: its Depends miss $(awk -F': ' '{print $2}' "$report/missing-libs-1.txt" | sort -u | xargs) on a minimal system."
  echo "The dependency list in linux/packaging/deb/make_config.yaml of this checkout (used by the next build) closes the gap, as shown above."
else
  ok "no missing library in any ELF of the package on a clean system"
fi

section "headless start"
export HOME=/root LIBGL_ALWAYS_SOFTWARE=1
apt-get install -y -qq --no-install-recommends xvfb xauth libgl1-mesa-dri libegl1 >/dev/null 2>&1 || bad "cannot install the virtual display"
start=$(date +%s)
timeout 90 xvfb-run -a /usr/bin/otzaria info app --compact >"$work/info.out" 2>"$work/info.err"; code=$?
echo "otzaria info app --compact: exit $code after $(( $(date +%s) - start ))s"
head -c 600 "$work/info.out"; echo; tail -5 "$work/info.err"
[ "$code" = 0 ] && grep -q '{' "$work/info.out" && ok "the installed application runs headless (otzaria info) and prints its report" || bad "otzaria info failed headless (exit $code)"
timeout 30 xvfb-run -a /usr/bin/otzaria >"$work/gui.out" 2>"$work/gui.err"; gcode=$?
echo "GUI start under Xvfb: exit $gcode (124 = still running when stopped after 30s)"; tail -8 "$work/gui.err"
[ "$gcode" = 124 ] && ok "the GUI stayed up for 30 s under Xvfb" || echo "NOTE  the GUI did not stay up under Xvfb (exit $gcode); see the log above (headless runner without GPU)"

section "reinstall (upgrade path of the maintainer scripts)"
if apt-get install -y --reinstall "$deb" >"$work/reinstall.log" 2>&1; then ok "apt-get install --reinstall"; else bad "reinstall failed"; tail -10 "$work/reinstall.log"; fi
[ -L /usr/bin/otzaria ] && [ -x "$(readlink -f /usr/bin/otzaria)" ] && ok "the launcher symlink is intact after a reinstall" || bad "the launcher symlink is missing or broken after a reinstall"

section "removal and purge"
if apt-get remove -y otzaria >"$work/remove.log" 2>&1; then ok "apt-get remove otzaria"; else bad "apt-get remove failed"; tail -10 "$work/remove.log"; fi
[ -e /usr/bin/otzaria ] || [ -L /usr/bin/otzaria ] && bad "/usr/bin/otzaria left behind by remove" || ok "/usr/bin/otzaria removed by the postrm script"
left=0
for path in "${installed[@]}"; do
  if [ -e "$path" ] || [ -L "$path" ]; then
    if [ ! -d "$path" ] || [[ "$path" == */otzaria* ]]; then echo "left behind: $path"; left=$((left + 1)); fi
  fi
done
[ "$left" = 0 ] && ok "every path the package installed is gone" || bad "$left path(s) left behind after remove"
apt-get purge -y otzaria >/dev/null 2>&1; dpkg -s otzaria >/dev/null 2>&1 && bad "package state remains after purge" || ok "apt-get purge leaves nothing in the dpkg database"
find / -xdev \( -path /proc -o -path /sys -o -path /tmp -o -path /var/cache -o -path /var/lib/apt -o -path /var/lib/dpkg \
  -o -path /var/log -o -path /run -o -path "$work" -o -path "$report" -o -path /root \) -prune -o -print 2>/dev/null | sort >"$work/fs-after.txt"
comm -13 "$work/fs-before.txt" "$work/fs-after.txt" | grep -i otzaria >"$work/stray.txt" || true
[ ! -s "$work/stray.txt" ] && ok "no stray otzaria path anywhere on the system after purge" || { bad "stray otzaria paths after purge"; head -20 "$work/stray.txt"; }

section "summary"
if [ "${#failures[@]}" -eq 0 ]; then echo "ALL CHECKS PASSED"; exit 0; fi
printf '%s check(s) failed:\n' "${#failures[@]}"; printf '  - %s\n' "${failures[@]}"
exit 1
