#!/usr/bin/env bash
# One-off (repository owner): creates the GitHub Environment that holds the production signing
# secrets, restricted to the authorised branches/tags and to required reviewers.
#
# usage: setup_github_environment.sh --reviewer LOGIN [--reviewer LOGIN ...] [--repo OWNER/REPO]
#                                    [--environment production-signing] [--dry-run]
#
# Needs `gh` logged in as a repository ADMIN. Nothing is created without --reviewer: an
# environment without reviewers would let any run on an allowed branch use the keys unattended.
set -euo pipefail

repo="Otzaria/otzaria"; env_name="production-signing"; dry=0; reviewers=()
while [ $# -gt 0 ]; do
  case "$1" in
    --reviewer) reviewers+=("${2:?}"); shift 2 ;;
    --repo) repo=${2:?}; shift 2 ;;
    --environment) env_name=${2:?}; shift 2 ;;
    --dry-run) dry=1; shift ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ ${#reviewers[@]} -gt 0 ] || { echo "at least one --reviewer is required" >&2; exit 2; }

run() { if [ "$dry" = 1 ]; then echo "+ $*"; else "$@"; fi; }

ids=()
for login in "${reviewers[@]}"; do
  if [ "$dry" = 1 ]; then ids+=("<id of $login>"); else ids+=("$(gh api "users/$login" --jq .id)"); fi
done
reviewer_json=$(printf '{"type":"User","id":%s},' "${ids[@]}" | sed 's/,$//')
body="{\"wait_timer\":0,\"prevent_self_review\":false,\"reviewers\":[${reviewer_json}],\"deployment_branch_policy\":{\"protected_branches\":false,\"custom_branch_policies\":true}}"

echo "Creating environment $env_name on $repo (reviewers: ${reviewers[*]})"
if [ "$dry" = 1 ]; then echo "+ gh api -X PUT repos/$repo/environments/$env_name --input - <<< '$body'"; else
  gh api -X PUT "repos/$repo/environments/$env_name" --input - <<<"$body" >/dev/null
fi
for branch in dev main; do
  run gh api -X POST "repos/$repo/environments/$env_name/deployment-branch-policies" -f "name=$branch" -f type=branch
done
run gh api -X POST "repos/$repo/environments/$env_name/deployment-branch-policies" -f 'name=*' -f type=tag
echo "Done. Next: set_signing_secrets.sh, then set SIGNING_USE_PRODUCTION_ENVIRONMENT=true (docs/security/OWNER-ACTIONS.md, step 3)."
