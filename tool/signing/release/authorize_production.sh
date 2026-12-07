#!/usr/bin/env bash
# Verify the initiator and the user requesting this *attempt*. GitHub can rerun
# a single failed job without repeating signing_preflight. Keep this check in
# each job that uses production signing credentials, the push key or publishes.
set -euo pipefail

fail() { echo "::error::$1" >&2; exit 1; }

[[ $GITHUB_REPOSITORY == Otzaria/otzaria && $GITHUB_REF == refs/heads/dev &&
   $GITHUB_EVENT_NAME == workflow_dispatch && $USE_SIGNING_ENVIRONMENT == true ]] ||
  fail "Production signing requires a manual release on the official dev branch with the protected signing environment enabled."
jq -e '.enforcement.mode == "enforce"' tool/signing/policy.json >/dev/null ||
  fail "Production signing requires an enforcing release policy."

# The workflow-run attempt endpoint records immutable user IDs for both actors,
# including a re-run initiated by a different owner. Use the exact attempt,
# since an earlier attempt of the same run may have been properly authorized.
attempt_url="$GITHUB_API_URL/repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/attempts/$GITHUB_RUN_ATTEMPT"
curl --fail --silent --show-error --retry 3 --max-time 30 \
  --header "Authorization: Bearer $GH_TOKEN" --header 'Accept: application/vnd.github+json' \
  "$attempt_url" |
  jq -e --arg original "$GITHUB_ACTOR_ID" --arg attempt "$GITHUB_RUN_ATTEMPT" --arg run "$GITHUB_RUN_ID" '
    def owner: . == 216508796 or . == 116633732;
    (.id | tostring) == $run and (.run_attempt | tostring) == $attempt and
    (.actor.id | tostring) == $original and (.actor.id | owner) and (.triggering_actor.id | owner)
  ' >/dev/null || fail "Only the two Otzaria signing owners may start or re-run a production release."
