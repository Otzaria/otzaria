#!/usr/bin/env bash
# Prints linux/packaging/rpm/make_config.yaml with its `requires:` list emptied.
#
# usage: strip_rpm_requires.sh <make_config.yaml>   (result on stdout)
#
# The RPM job of build-and-announce.yml relies on `flutter_distributor` FAILING once: the failure leaves the
# generated .spec in dist/, which the job then patches and builds with rpmbuild itself. The failure comes from
# an EMPTY requires list (the tool writes a bare "Requires:" line). With a non-empty list (libGLESv2, needed on
# a minimal Fedora) the x86_64 run succeeds, leaves no spec behind and the job stops with
# "Could not find the .spec file to patch" (found by the signing validation run). So the distributor is given
# this stripped copy, and patch_rpm_spec.sh reads the real list from the untouched original (RPM_MAKE_CONFIG).
set -euo pipefail
config=${1:?usage: strip_rpm_requires.sh <make_config.yaml>}
[ -f "$config" ] || { echo "::error::make_config not found: $config" >&2; exit 1; }
awk '
  /^requires:/ { print "requires: []"; skipping = 1; next }
  skipping && /^[[:space:]]+-/ { next }
  { skipping = 0; print }
' "$config"
