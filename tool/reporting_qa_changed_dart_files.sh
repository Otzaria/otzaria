#!/usr/bin/env bash
set -euo pipefail

head_ref="$(git rev-parse HEAD)"
base_sha="${REPORT_QA_BASE_SHA:-}"
if [ -n "$base_sha" ]; then
  if ! git cat-file -e "${base_sha}^{commit}" 2>/dev/null; then
    git fetch --no-tags --depth=1 origin "$base_sha" >&2
  fi
  base_ref="$(git merge-base "$base_sha" "$head_ref")" || [ "$?" -eq 1 ]
  shallow="$(git rev-parse --is-shallow-repository)"
  if [[ "$shallow" = true && -n "$base_ref" && "$base_ref" != "$base_sha" && "$base_ref" != "$head_ref" ]]; then
    # A shallow boundary above this base can hide a newer common ancestor.
    shallow_file="$(git rev-parse --git-path shallow)"
    roots_above_base="$(git rev-list --max-parents=0 "$base_sha" "$head_ref" "^${base_ref}")"
    shallow_above_base="$(grep -Fxf "$shallow_file" <<< "$roots_above_base")" || [ "$?" -eq 1 ]
    if [ -n "$shallow_above_base" ]; then
      base_ref=''
    fi
  fi
  if [ "$shallow" = true ] && [ -z "$base_ref" ]; then
    git fetch --no-tags --unshallow origin "$base_sha" "$head_ref" >&2
    if [ "$(git rev-parse --is-shallow-repository)" != false ]; then
      printf 'Cannot complete shallow history from origin\n' >&2
      exit 1
    fi
    base_ref="$(git merge-base "$base_sha" "$head_ref")" || [ "$?" -eq 1 ]
  fi
  if [ -z "$base_ref" ]; then
    printf 'Cannot find a common ancestor for %s and %s\n' "$base_sha" "$head_ref" >&2
    exit 1
  fi
else
  git fetch --no-tags --depth=2 origin "$GITHUB_SHA" >&2
  base_ref="$(git rev-parse HEAD^)"
fi

# Vendored Dart has its own provenance check and must not be reformatted.
git diff --name-only -z --diff-filter=ACMRT "$base_ref" "$head_ref" \
  -- '*.dart' ':!packages/super_native_extensions/**'
