#!/usr/bin/env bash
# One-off (repository owner): creates the GitHub Environment that holds the production signing
# secrets, restricted to the dev branch and to required reviewers.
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

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
args=(apply --environment-only --repo "$repo" --environment "$env_name")
for reviewer in "${reviewers[@]}"; do
  args+=(--reviewer "$reviewer")
done
if [ "$dry" = 1 ]; then
  printf '%q ' python3 "$script_dir/configure_repository.py" "${args[@]}"
  printf '\n'
  exit 0
fi
exec python3 "$script_dir/configure_repository.py" "${args[@]}"
