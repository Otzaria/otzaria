#!/usr/bin/env bash
# The Linux download assistant tarball, in a clean Ubuntu container (CI only):
# layout and modes, no unsafe tar members, ELF architecture, only GTK3-family libraries needed
# (the contract of `make check-needed`), nothing unresolved with just libgtk-3-0 installed, and
# `Otzaria-Download-Assistant --self-test` under a virtual display.
#
# usage: check_assistant_tarball.sh <Otzaria-Download-Assistant-linux-*.tar.gz> <x64|arm64>
set -uo pipefail
tarball=${1:?tarball}; arch=${2:?x64|arm64}
failures=()
ok() { printf 'PASS  %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*"; failures+=("$*"); }
export DEBIAN_FRONTEND=noninteractive
work=$(mktemp -d)

apt-get update -qq >/dev/null 2>&1
apt-get install -y -qq --no-install-recommends file binutils libgtk-3-0 >/dev/null 2>&1 || { echo "cannot install the base"; exit 2; }
echo "--- tar members:"; tar -tvzf "$tarball"
tar -tzf "$tarball" | grep -E '^/|(^|/)\.\.(/|$)' && bad "unsafe member names" || ok "no absolute or parent-relative member names"
mkdir "$work/x"; tar -xzf "$tarball" -C "$work/x" --no-same-owner
bin="$work/x/Otzaria-Download-Assistant/Otzaria-Download-Assistant"
[ -x "$bin" ] && ok "the assistant binary is executable ($(stat -c %a "$bin"))" || bad "binary missing or not executable"
[ "$(find "$work/x" -type l | wc -l)" = 0 ] && ok "no symlinks in the tarball" || bad "unexpected symlinks"
find "$work/x" \( -perm -4000 -o -perm -2000 -o -perm -0002 \) ! -type l | grep . && bad "setuid/setgid or world-writable member" || ok "no setuid, setgid or world-writable member"
case "$arch" in x64) want="x86-64" ;; arm64) want="ARM aarch64" ;; esac
file -b "$bin" | grep -q "$want" && ok "the binary is a $want executable" || bad "wrong architecture: $(file -b "$bin")"
allowed='^(libgtk-3|libgdk-3|libpango-1\.0|libpangocairo-1\.0|libcairo|libcairo-gobject|libgdk_pixbuf-2\.0|libgio-2\.0|libgobject-2\.0|libglib-2\.0|libc|libm|libpthread|libdl|librt|ld-linux[-a-z0-9_]*)\.so'
readelf -d "$bin" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' >"$work/needed.txt"
cat "$work/needed.txt"
grep -Ev "$allowed" "$work/needed.txt" && bad "unexpected NEEDED entries (see above)" || ok "only GTK3-family libraries and libc are needed"
missing=$(ldd "$bin" | grep 'not found' || true)
[ -z "$missing" ] && ok "ldd: nothing unresolved with only libgtk-3-0 installed" || { bad "unresolved libraries: $missing"; }
apt-get install -y -qq --no-install-recommends xvfb xauth libgl1-mesa-dri >/dev/null 2>&1
export HOME=/root LIBGL_ALWAYS_SOFTWARE=1
timeout 120 xvfb-run -a "$bin" --self-test >"$work/self.out" 2>&1; code=$?
tail -15 "$work/self.out"
[ "$code" = 0 ] && ok "--self-test passes under a virtual display" || bad "--self-test failed (exit $code)"
if [ "${#failures[@]}" -eq 0 ]; then echo "ALL CHECKS PASSED"; exit 0; fi
printf '%s check(s) failed:\n' "${#failures[@]}"; printf '  - %s\n' "${failures[@]}"; exit 1
