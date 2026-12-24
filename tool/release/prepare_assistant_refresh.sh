#!/usr/bin/env bash
# Download the published release metadata and compute the desired assistant manifest next to it.
# Shared by the planning job (no secrets) and the signing job, so both decide on the same bytes.
# Needs APP_TAG, GH_TOKEN, GITHUB_REPOSITORY and RUNNER_TEMP, and LIBRARY_TAG unless REFRESH_WANTED=false;
# run from the dev checkout with the released application's assets/semantic and pubspec.lock in ./released-app.
# REFRESH_WANTED=false is a repair-only run (an interrupted refresh left the signed documents inconsistent):
# the published manifest is kept as it is and only its signatures and checksums are rebuilt.
# Every GitHub call runs under a timeout and is retried a bounded number of times (GH_TIMEOUT seconds,
# GH_ATTEMPTS tries, GH_RETRY_DELAY seconds doubling between tries).
set -euo pipefail
work="${1:-$RUNNER_TEMP/assistant-refresh}"
mkdir -p "$work"
limit="${GH_TIMEOUT:-60}"
attempts="${GH_ATTEMPTS:-3}"
pause="${GH_RETRY_DELAY:-5}"

# retry [--out FILE] COMMAND...
retry() {
  local out="" n=1 wait
  if [ "$1" = "--out" ]; then out="$2"; shift 2; fi
  while true; do
    if [ -n "$out" ]; then
      timeout "$limit" "$@" > "$out" && return 0
    else
      timeout "$limit" "$@" && return 0
    fi
    if [ "$n" -ge "$attempts" ]; then
      echo "::error::'$1 $2' failed after $n attempts" >&2
      return 1
    fi
    wait=$((pause * 2 ** (n - 1)))
    echo "attempt $n/$attempts of '$1 $2' failed; retrying in ${wait}s" >&2
    sleep "$wait"
    n=$((n + 1))
  done
}

retry --out "$work/release.json" gh api "repos/$GITHUB_REPOSITORY/releases/tags/$APP_TAG"
names="$(python3 - "$work/release.json" <<'PY'
import json, sys
wanted = {"otzaria-release-manifest.json", "otzaria-release-manifest.json.asc", "otzaria-release-assets.json",
          "otzaria-release-assets.json.asc", "SHA256SUMS", "SHA256SUMS.asc"}
for asset in json.load(open(sys.argv[1], encoding="utf-8"))["assets"]:
    if asset["name"] in wanted and asset.get("state", "uploaded") == "uploaded":
        print(asset["name"])
PY
)"
names="$(tr -d '\r' <<< "$names")"
if ! grep -qx 'otzaria-release-manifest.json' <<< "$names"; then
  echo "::error::$APP_TAG has no assistant manifest; it cannot be rebuilt from signed data, restore it by hand" >&2
  exit 1
fi
while IFS= read -r name; do
  retry bash -c 'rm -f "$0/$1" && gh release download "$2" --dir "$0" --pattern "$1"' "$work" "$name" "$APP_TAG"
done <<< "$names"
cp "$work/otzaria-release-manifest.json" "$work/otzaria-release-manifest.json.original"
if [ "${REFRESH_WANTED:-true}" = "false" ]; then
  echo "Repair only: the assistant manifest keeps its published content"
  exit 0
fi
model=(--catalog released-app/assets/semantic/catalog.json)
if [ ! -f released-app/assets/semantic/catalog.json ]; then
  model=(--model-identity released-app/assets/semantic/meivin-qa491-onnx/model.json)
fi
bash "$(dirname "${BASH_SOURCE[0]}")/resolve_semantic_components.sh" released-app/pubspec.lock "$work/components.json" \
  --library-tag "$LIBRARY_TAG" "${model[@]}"
# "dart run" would also run the build hooks of the app, which compile the search engine.
dart tool/release/refresh_semantic_manifest.dart \
  "$work/otzaria-release-manifest.json" "$work/components.json" "$LIBRARY_TAG"
