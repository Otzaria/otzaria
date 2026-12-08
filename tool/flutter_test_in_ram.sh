#!/usr/bin/env bash
# Runs `flutter test` with its temp directory in RAM. Each test file makes
# flutter write ~440MB of throwaway kernel (.dill) files there; ~1TB per full run.
# Usage: tool/flutter_test_in_ram.sh [flutter test arguments]
# OTZARIA_TEST_TMP, a folder on a RAM disk mounted once, is used first and shared by parallel runs.
set -u

if [ -n "${OTZARIA_TEST_TMP:-}" ]; then
  # A full RAM disk fails compilation with confusing errors, so check room for a run first.
  free_kb=$(df -Pk "$OTZARIA_TEST_TMP" 2>/dev/null | awk 'NR==2 {print $4}')
  if [ "${free_kb:-0}" -ge 2097152 ] && tmp=$(mktemp -d "$OTZARIA_TEST_TMP/flutter_test.XXXXXX" 2>/dev/null); then
    trap 'rm -rf "$tmp"' EXIT
    export TMPDIR="$tmp"
  else
    echo "flutter_test_in_ram: OTZARIA_TEST_TMP ($OTZARIA_TEST_TMP) does not exist or has less than 2GB free, using the regular temp dir" >&2
  fi
else
  case "$(uname -s)" in
    Darwin)
      dev=$(hdiutil attach -nomount ram://8388608 2>/dev/null | awk '{print $1}') # 4 GiB
      volume="FlutterTestTmp$$"
      if [ -n "$dev" ] && diskutil erasevolume APFS "$volume" "$dev" >/dev/null; then
        trap 'hdiutil detach -force "$dev" >/dev/null 2>&1' EXIT
        export TMPDIR="/Volumes/$volume/"
      else
        echo "flutter_test_in_ram: could not create a RAM disk, using the regular temp dir" >&2
      fi
      ;;
    Linux)
      if tmp=$(mktemp -d /dev/shm/flutter_test.XXXXXX 2>/dev/null); then
        trap 'rm -rf "$tmp"' EXIT
        export TMPDIR="$tmp"
      else
        echo "flutter_test_in_ram: /dev/shm is not available, using the regular temp dir" >&2
      fi
      ;;
  esac
fi

flutter test "$@"
