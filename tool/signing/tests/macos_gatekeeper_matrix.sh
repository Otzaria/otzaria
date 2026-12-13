#!/usr/bin/env bash
# CI only (signing_install_macos.yml). Measures how macOS treats THREE signatures of the SAME real app
# after a simulated download (com.apple.quarantine), so the ad-hoc / self-signed decision rests on
# facts:
#   A  ad-hoc      the published release exactly as Xcode + the release re-sign step left it
#   B  self-signed our TEST identity, signed with tool/signing/macos/sign_app.sh
#   C  unsigned    every signature removed
# For each: codesign --verify, the designated requirement, spctl --assess (app and DMG, quarantined),
# whether the app is allowed to start when launched with `open` and when its executable is run directly.
#
# usage: macos_gatekeeper_matrix.sh <A.app> <B.app> <C.app> <work-dir>
# Results go to stdout and to $GITHUB_STEP_SUMMARY. Exit 1 only when the DECISION RULE is violated:
# the self-signed variant behaves measurably WORSE than ad-hoc.
set -uo pipefail

A=${1:?}; B=${2:?}; C=${3:?}; work=${4:?}
mkdir -p "$work"
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
quarantine_value="0083;$(printf '%x' "$(date +%s)");Safari;"

echo "== host: $(uname -m), macOS $(sw_vers -productVersion), $(spctl --status 2>&1)"
{
  echo "### Gatekeeper matrix on $(uname -m), macOS $(sw_vers -productVersion)"
  echo
  echo "spctl --status: $(spctl --status 2>&1)"
  echo
  echo "| variant | codesign --verify --deep --strict | Signature / authority | spctl --assess --type execute (quarantined app) | spctl DMG (quarantined) | executable run directly (quarantined) | open -a (quarantined) |"
  echo "|---|---|---|---|---|---|---|"
} >>"$summary"

main_exec() { echo "$1/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$1/Contents/Info.plist")"; }

kill_app() {
  local app=$1
  pkill -f "$app/Contents/MacOS" 2>/dev/null || true
  sleep 1
  pkill -9 -f "$app/Contents/MacOS" 2>/dev/null || true
}

one_line() { tr '\n' ' ' | sed 's/  */ /g; s/|/\//g; s/ $//'; }

measure() { # <label> <app>
  local label=$1 app=$2 dir verify sig spctl_app spctl_dmg direct opened dr
  dir="$work/$label"; rm -rf "$dir"; mkdir -p "$dir"
  local copy="$dir/$(basename "$app")"
  ditto "$app" "$copy"
  # what Archive Utility does after a browser download: every extracted file is quarantined
  xattr -r -w com.apple.quarantine "$quarantine_value" "$copy"

  if out=$(codesign --verify --deep --strict "$copy" 2>&1); then verify="valid"; else verify="FAILED: $out"; fi
  sig=$(codesign -dvv "$copy" 2>&1 | grep -E '^(Signature|Authority|TeamIdentifier|flags=)|CodeDirectory' | one_line)
  [ -n "$sig" ] || sig="no signature"
  dr=$(codesign -d -r- "$copy" 2>&1 | grep -E 'designated' | one_line)

  spctl_app=$( { perl -e 'alarm 60; exec @ARGV' spctl --assess --type execute -vv "$copy" 2>&1; echo "exit=$?"; } | one_line)

  # a downloaded DMG: quarantined as a whole
  hdiutil create -quiet -volname "Otzaria-$label" -srcfolder "$app" -ov -format UDZO "$dir/test.dmg" >/dev/null 2>&1
  xattr -w com.apple.quarantine "$quarantine_value" "$dir/test.dmg"
  spctl_dmg=$( { perl -e 'alarm 60; exec @ARGV' spctl --assess --type open --context context:primary-signature -vv "$dir/test.dmg" 2>&1; echo "exit=$?"; } | one_line)

  # the executable started straight from a shell (not through LaunchServices)
  local exe
  exe=$(main_exec "$copy")
  chmod +x "$exe" 2>/dev/null || true
  ( cd "$dir" && perl -e 'alarm 12; exec @ARGV' "$exe" >"$dir/direct.log" 2>&1; echo "exit=$?" >"$dir/direct.exit" ) || true
  direct=$(cat "$dir/direct.exit" 2>/dev/null | one_line)
  case "$direct" in
    exit=142) direct="started and kept running (killed by the 12 s alarm)" ;;
    exit=137 | exit=9) direct="KILLED by the system (exit $direct)" ;;
  esac
  kill_app "$copy"

  # through LaunchServices, as a double click does. A Gatekeeper dialog makes `open` wait for a click that
  # never comes on a headless runner, so it runs in the background and is abandoned after 20 s.
  ( open -n -a "$copy" >"$dir/open.log" 2>&1; echo "open exit=$?" >"$dir/open.exit" ) &
  local open_job=$! alive=0 i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    sleep 2
    if pgrep -f "$copy/Contents/MacOS" >/dev/null 2>&1; then alive=1; break; fi
  done
  local open_state="$(cat "$dir/open.exit" 2>/dev/null || echo 'open still waiting (a dialog?)')"
  if [ "$alive" = 1 ]; then opened="process running ($open_state)"; else opened="NO process after 20 s ($open_state: $(one_line <"$dir/open.log"))"; fi
  kill "$open_job" 2>/dev/null || true
  pkill -f "open -n -a $copy" 2>/dev/null || true
  kill_app "$copy"
  pkill -f CoreServicesUIAgent 2>/dev/null || true

  echo "---- $label"
  echo "verify:   $verify"
  echo "sig:      $sig"
  echo "dr:       $dr"
  echo "spctl:    $spctl_app"
  echo "spctl dmg:$spctl_dmg"
  echo "direct:   $direct"
  echo "open -a:  $opened"
  echo "| $label | $(printf '%s' "$verify" | one_line | cut -c1-160) | $sig | $spctl_app | $spctl_dmg | $direct | $opened |" >>"$summary"
  printf '%s' "$spctl_app" >"$work/$label.spctl"
  printf '%s' "$verify" >"$work/$label.verify"
  printf '%s' "$direct" >"$work/$label.direct"
  printf '%s' "$opened" >"$work/$label.open"
  printf '%s' "$dr" >"$work/$label.dr"
}

measure A-adhoc-as-released "$A"
measure B-self-signed "$B"
measure C-unsigned "$C"

echo "== decision rule"
status=0
a_spctl=$(sed 's/exit=.*//; s/^[^:]*: *//' "$work/A-adhoc-as-released.spctl")
b_spctl=$(sed 's/exit=.*//; s/^[^:]*: *//' "$work/B-self-signed.spctl")
a_word=$(grep -oE '(accepted|rejected)' "$work/A-adhoc-as-released.spctl" | head -1)
b_word=$(grep -oE '(accepted|rejected)' "$work/B-self-signed.spctl" | head -1)
echo "spctl verdicts: ad-hoc=${a_word:-none} self-signed=${b_word:-none}"
if [ "$a_word" = accepted ] && [ "$b_word" != accepted ]; then
  echo "::error::DECISION RULE: the self-signed app is rejected by Gatekeeper where the ad-hoc app is accepted"; status=1
fi
if [ "$(cat "$work/A-adhoc-as-released.verify")" = valid ] && [ "$(cat "$work/B-self-signed.verify")" != valid ]; then
  echo "::error::DECISION RULE: the self-signed bundle does not verify where the ad-hoc one does"; status=1
fi
if grep -q 'KILLED' "$work/B-self-signed.direct" && ! grep -q 'KILLED' "$work/A-adhoc-as-released.direct"; then
  echo "::error::DECISION RULE: the self-signed executable is killed at launch where the ad-hoc one runs"; status=1
fi
if grep -q 'NO process' "$work/B-self-signed.open" && grep -q 'process running' "$work/A-adhoc-as-released.open"; then
  echo "::error::DECISION RULE: the self-signed app is blocked at launch where the ad-hoc app starts"; status=1
fi
[ "$status" = 0 ] && echo "the self-signed identity is NOT measurably worse than ad-hoc on this host"
{
  echo
  echo "Decision rule (self-signed must not be worse than ad-hoc): $([ "$status" = 0 ] && echo 'not violated' || echo 'VIOLATED')"
} >>"$summary"
exit "$status"
