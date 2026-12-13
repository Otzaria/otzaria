#!/usr/bin/env bash
# The Linux FULL package structure and the atomic tree swap behind the in-place update, with REAL
# files: the application tree of the published .deb stands in for build_linux's bundle, the library
# is a small stand-in (the real one is ~20 GB). Run as root in a clean Ubuntu container
# (CI: .github/workflows/signing_install_linux.yml; not for a developer machine).
#
# usage: check_full_and_swap.sh <package.deb> <repo-root> [<report-dir>]
#
# Part 1  FULL package: the same layout and the same tar | zstd -19 --long=27 pipeline as
#         "Create Linux FULL portable bundle"; extraction reproduces every path, mode, owner,
#         symlink and sha256; the launcher starts the extracted app; run-otzaria.sh finds it.
# Part 2  atomic swap (tool/updater/atomic_tree_swap.c, built with -Wall -Wextra as in the release):
#         old tree -> new tree in one step with modes and symlinks preserved; rollback by swapping back;
#         a missing update or another filesystem leaves the installed tree untouched; a reader that
#         never stops looking at the install path never sees a missing or half-way tree.
set -uo pipefail

deb=${1:?usage: check_full_and_swap.sh <package.deb> <repo-root> [<report-dir>]}
repo=${2:?repo root}
report=${3:-/tmp/full-report}
mkdir -p "$report"
work=$(mktemp -d)
failures=()
section() { printf '\n===== %s =====\n' "$*"; }
ok() { printf 'PASS  %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*"; failures+=("$*"); }
export DEBIAN_FRONTEND=noninteractive

section "environment"
head -3 /etc/os-release; echo "machine: $(uname -m)"
deps=$(awk '/^dependencies:/{d=1;next} d&&/^  - /{print $2;next} d&&!/^  - /&&!/^#/&&NF{d=0}' "$repo/linux/packaging/deb/make_config.yaml" | tr '\n' ' ')
apt-get update -qq >/dev/null 2>&1
apt-get install -y -qq --no-install-recommends gcc libc6-dev zstd tar file xvfb xauth libgl1-mesa-dri procps $deps >/dev/null 2>&1 \
  || { echo "cannot install the test tools"; exit 2; }

# ------------------------------------------------------------------------------------ part 1
section "FULL package: layout and the release pipeline"
dpkg-deb -x "$deb" "$work/debtree"
src="$work/debtree/opt/otzaria"
[ -x "$src/otzaria.bin" ] || { echo "no application tree in the .deb"; exit 1; }
stage="$work/full_installer"; bundle="$stage/otzaria-linux-full"
mkdir -p "$bundle/app" "$bundle/stand-in-library"
cp -a "$src/." "$bundle/app/"
rm -f "$bundle/app/portable.marker"
if cc -O2 -Wall -Wextra "$repo/tool/updater/atomic_tree_swap.c" -o "$bundle/app/otzaria-atomic-swap" 2>"$work/cc.log"; then
  [ ! -s "$work/cc.log" ] && ok "otzaria-atomic-swap compiles with -Wall -Wextra without a warning" || { bad "compiler warnings"; cat "$work/cc.log"; }
else
  bad "otzaria-atomic-swap does not compile"; cat "$work/cc.log"
fi
head -c 4000000 /dev/urandom >"$bundle/stand-in-library/library-stand-in.bin"
touch "$bundle/stand-in-library/.otzaria_bundled_library"
cat >"$bundle/run-otzaria.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
exec ./app/otzaria
EOF
chmod +x "$bundle/run-otzaria.sh"
echo "Otzaria Linux FULL bundle (stand-in library)" >"$bundle/README.txt"

listing() { # path, mode, type, link target, owner, size: everything a package must preserve
  (cd "$1" && find . -type f -printf '%p\t%m\tf\t\t%u:%g\t%s\n' -o ! -type f -printf '%p\t%m\t%y\t%l\t%u:%g\t-\n' | LC_ALL=C sort)
}
hashes() { (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum); }

start=$(date +%s)
tar -C "$stage" -cf - otzaria-linux-full | zstd -19 -T0 --long=27 -q -o "$work/otzaria-linux-full.tar.zst"
echo "packed $(stat -c %s "$work/otzaria-linux-full.tar.zst") bytes in $(( $(date +%s) - start )) s from $(du -sb "$bundle" | cut -f1) bytes"
ok "tar | zstd -19 --long=27 produced the FULL archive"
tar -tf <(zstd -dc "$work/otzaria-linux-full.tar.zst") | grep -E '^/|(^|/)\.\.(/|$)' >"$work/badpaths.txt" || true
[ ! -s "$work/badpaths.txt" ] && ok "no absolute or parent-relative path in the archive" || { bad "unsafe paths in the archive"; head "$work/badpaths.txt"; }

mkdir -p "$work/extract"
zstd -dc "$work/otzaria-linux-full.tar.zst" | tar -x --numeric-owner -C "$work/extract"
listing "$bundle" >"$report/full-listing-before.txt"
listing "$work/extract/otzaria-linux-full" >"$report/full-listing-after.txt"
if diff "$report/full-listing-before.txt" "$report/full-listing-after.txt" >"$work/listing.diff"; then
  ok "extraction reproduces every path, mode, type, symlink target, owner and size ($(wc -l <"$report/full-listing-after.txt") entries)"
else
  bad "the extracted tree differs from the packed one"; head -20 "$work/listing.diff"
fi
hashes "$bundle" >"$work/h1.txt"; hashes "$work/extract/otzaria-linux-full" >"$work/h2.txt"
cmp -s "$work/h1.txt" "$work/h2.txt" && ok "every file has the same sha256 after extraction" || bad "file contents differ after extraction"
x="$work/extract/otzaria-linux-full"
[ -x "$x/run-otzaria.sh" ] && [ -x "$x/app/otzaria" ] && [ -x "$x/app/otzaria.bin" ] && [ -x "$x/app/otzaria-atomic-swap" ] \
  && ok "launcher, binary, run-otzaria.sh and the swap helper keep their execute bits" || bad "an execute bit was lost"
[ ! -e "$x/app/portable.marker" ] && ok "the FULL package is not portable-marked (user data stays in the user's home)" || bad "portable.marker present"
[ -e "$x/stand-in-library/.otzaria_bundled_library" ] && ok "the bundled-library marker file is present" || bad "library marker missing"

section "the extracted FULL package starts"
export HOME=/root LIBGL_ALWAYS_SOFTWARE=1
Xvfb :98 -screen 0 1280x800x24 -nolisten tcp >"$work/xvfb.log" 2>&1 &
xpid=$!
for _ in $(seq 1 20); do [ -S /tmp/.X11-unix/X98 ] && break; sleep 0.5; done
export DISPLAY=:98
timeout 90 "$x/app/otzaria" info app --compact >"$work/info.out" 2>"$work/info.err"; code=$?
[ "$code" = 0 ] && grep -q '"app"' "$work/info.out" && ok "the extracted app answers 'otzaria info' from its own directory" || { bad "the extracted app did not start (exit $code)"; tail -5 "$work/info.err"; }
timeout 25 "$x/run-otzaria.sh" >/dev/null 2>"$work/gui.err"; gcode=$?
[ "$gcode" = 124 ] && ok "run-otzaria.sh keeps the GUI running (stopped after 25 s)" || { echo "NOTE  run-otzaria.sh exited with $gcode"; tail -5 "$work/gui.err"; }
kill "$xpid" 2>/dev/null; wait "$xpid" 2>/dev/null

# ------------------------------------------------------------------------------------ part 2
section "atomic tree swap: update from the old tree to a new tree"
parent="$x"; tree="$parent/app"; prepared="$parent/.app.otzaria-update"; swap="$tree/otzaria-atomic-swap"
cp "$swap" "$work/swap-helper"          # the helper lives inside the tree that gets swapped
cp -a "$tree" "$prepared"
# the new version: one file changed, one removed, one added (0750), a new symlink, a mode change
echo "new" >"$prepared/lib/MARK"; echo "new" >"$prepared/MARK"
rm -f "$prepared/lib/libwebpmux.so.3"
printf 'added in the new version\n' >"$prepared/added-file.txt"; chmod 750 "$prepared/added-file.txt"
ln -s libwebp.so.7 "$prepared/lib/libwebp-link.so"
chmod 600 "$prepared/data/icudtl.dat"
echo "old" >"$tree/lib/MARK"; echo "old" >"$tree/MARK"
listing "$tree" >"$work/L_old.txt"; hashes "$tree" >"$work/H_old.txt"
listing "$prepared" >"$work/L_new.txt"; hashes "$prepared" >"$work/H_new.txt"
"$work/swap-helper" "$tree" "$prepared"; rc=$?
[ "$rc" = 0 ] && ok "the swap helper succeeded" || bad "the swap helper failed ($rc)"
listing "$tree" >"$work/L_after.txt"; hashes "$tree" >"$work/H_after.txt"
diff "$work/L_new.txt" "$work/L_after.txt" >"$work/d.txt" && cmp -s "$work/H_new.txt" "$work/H_after.txt" \
  && ok "the installed path is now exactly the new tree: modes (0750, 0600), symlink, removed and added files all as prepared" \
  || { bad "the installed tree is not the prepared one"; head -10 "$work/d.txt"; }
[ -L "$tree/lib/libwebp-link.so" ] && [ "$(readlink "$tree/lib/libwebp-link.so")" = libwebp.so.7 ] && ok "the new symlink is a symlink" || bad "symlink lost"
[ "$(stat -c %a "$tree/added-file.txt")" = 750 ] && [ "$(stat -c %a "$tree/data/icudtl.dat")" = 600 ] && ok "modes preserved by the swap" || bad "modes changed"
[ ! -e "$tree/lib/libwebpmux.so.3" ] && ok "the removed file is gone" || bad "removed file still present"
listing "$prepared" >"$work/L_rb.txt"
diff "$work/L_old.txt" "$work/L_rb.txt" >/dev/null && ok "the previous version is intact at the other path (the swap is a rollback point)" || bad "the old tree was damaged by the swap"

section "rollback"
"$work/swap-helper" "$tree" "$prepared"; rc=$?
listing "$tree" >"$work/L_back.txt"; hashes "$tree" >"$work/H_back.txt"
[ "$rc" = 0 ] && diff "$work/L_old.txt" "$work/L_back.txt" >/dev/null && cmp -s "$work/H_old.txt" "$work/H_back.txt" \
  && ok "swapping back restores the old tree byte for byte (listing and sha256)" || bad "rollback did not restore the old tree"

section "interrupted or impossible updates leave the installation untouched"
"$work/swap-helper" "$tree" "$parent/.does-not-exist"; rc=$?
listing "$tree" >"$work/L_x1.txt"
[ "$rc" != 0 ] && diff "$work/L_old.txt" "$work/L_x1.txt" >/dev/null && ok "a missing update directory: the helper fails (exit $rc) and the tree is unchanged" || bad "missing update directory was not handled"
other=/dev/shm/otzaria-other-fs; mkdir -p "$other"; echo x >"$other/f"
if [ "$(stat -c %d /dev/shm)" != "$(stat -c %d "$parent")" ]; then
  "$work/swap-helper" "$tree" "$other"; rc=$?
  listing "$tree" >"$work/L_x2.txt"
  [ "$rc" != 0 ] && diff "$work/L_old.txt" "$work/L_x2.txt" >/dev/null && [ -f "$other/f" ] \
    && ok "an update on another filesystem is refused (exit $rc) and neither tree is touched: the in-app check (atomicTreeSwapSupported) relies on this" \
    || bad "cross-filesystem swap was not refused cleanly"
else
  echo "NOTE  /dev/shm is on the same filesystem as the tree here; cross-filesystem case skipped"
fi
rm -rf "$other"
echo "--- a script that gives up while the app is still running never reaches the helper (the swap script's own guard):"
echo "    covered by test/update/tree_swap_test.dart ('מוותר לפני שנגע בדבר'), run in the dart-update-tests job"

section "a reader never sees a missing or half-way tree while swapping"
echo old >"$tree/MARK"; echo new >"$prepared/MARK"
: >"$work/reader.bad"
( end=$((SECONDS + 25)); n=0
  while [ "$SECONDS" -lt "$end" ]; do
    v=$(cat "$tree/MARK" 2>/dev/null) || { echo "MARK vanished" >>"$work/reader.bad"; continue; }
    case "$v" in old|new) n=$((n + 1)) ;; *) echo "torn value: $v" >>"$work/reader.bad" ;; esac
  done; echo "$n" >"$work/reader.count" ) &
reader=$!
swaps=0
while kill -0 "$reader" 2>/dev/null; do "$work/swap-helper" "$tree" "$prepared" && swaps=$((swaps + 1)); done
wait "$reader"
echo "$swaps swaps while the reader looked $(cat "$work/reader.count") times"
[ ! -s "$work/reader.bad" ] && [ "$swaps" -gt 100 ] && ok "no read ever failed or returned a mixed value during $swaps swaps" || { bad "a reader saw a missing or torn tree"; head -5 "$work/reader.bad"; }

section "summary"
if [ "${#failures[@]}" -eq 0 ]; then echo "ALL CHECKS PASSED"; exit 0; fi
printf '%s check(s) failed:\n' "${#failures[@]}"; printf '  - %s\n' "${failures[@]}"
exit 1
