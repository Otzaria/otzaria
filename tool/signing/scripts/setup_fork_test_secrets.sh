#!/usr/bin/env bash
# Superseded. This script used to put throw-away TEST keys into a fork's secrets and set the repository variables
# SIGNING_ENVIRONMENT / SIGNING_TEST_FINGERPRINTS_*, so that a fork's release run could sign with them.
#
# The release workflow no longer reads those variables (the signing mode comes from the run's inputs only, so that
# nobody who can edit repository variables can authorise a test key). Signing with throw-away keys is now the
# `signing_validation` input of "Build, Release and Announce": it generates the test keys INSIDE the run, needs no
# secrets and no variables, creates real Artifact Attestations, runs the release gate in enforce mode and can never
# publish (docs/security/release-verification.md, "signing_validation").
#
# usage: setup_fork_test_secrets.sh   (prints this and exits 2: nothing is configured)
echo "setup_fork_test_secrets.sh is superseded: run 'Build, Release and Announce' with signing_validation=true instead" >&2
echo "(no secrets or variables are needed; see docs/security/release-verification.md)." >&2
exit 2
