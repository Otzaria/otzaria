#!/usr/bin/env bash
set -euo pipefail

head_ref="$(git rev-parse HEAD)"
if [ -n "${REPORT_QA_BASE_SHA:-}" ]; then
  if ! git cat-file -e "${REPORT_QA_BASE_SHA}^{commit}" 2>/dev/null; then
    git fetch --no-tags --depth=1 origin "$REPORT_QA_BASE_SHA" >&2
  fi
  if ! base_ref="$(git merge-base "$REPORT_QA_BASE_SHA" "$head_ref")"; then
    shallow="$(git rev-parse --is-shallow-repository)"
    if [ "$shallow" = true ]; then
      git fetch --no-tags --unshallow origin "$REPORT_QA_BASE_SHA" "$head_ref" >&2
    fi
    base_ref="$(git merge-base "$REPORT_QA_BASE_SHA" "$head_ref")" || {
      printf 'Cannot find a common ancestor for %s and %s\n' \
        "$REPORT_QA_BASE_SHA" "$head_ref" >&2
      exit 1
    }
  fi
else
  git fetch --no-tags --depth=2 origin "$GITHUB_SHA" >&2
  base_ref="$(git rev-parse HEAD^)"
fi

# Vendored Dart has its own provenance check and must not be reformatted.
git diff --name-only -z --diff-filter=ACMRT "$base_ref" "$head_ref" \
  -- '*.dart' ':!packages/super_native_extensions/**'
