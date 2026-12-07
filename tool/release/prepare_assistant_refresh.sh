#!/usr/bin/env bash
# Download the published release metadata and compute the desired assistant manifest next to it.
# Shared by the planning job (no secrets) and the signing job, so both decide on the same bytes.
# Needs APP_TAG, LIBRARY_TAG, GH_TOKEN, GITHUB_REPOSITORY and RUNNER_TEMP; run from the dev checkout
# with the released application's assets/semantic in ./released-app.
set -euo pipefail
work="$RUNNER_TEMP/assistant-refresh"
mkdir -p "$work"
gh api "repos/$GITHUB_REPOSITORY/releases/tags/$APP_TAG" > "$work/release.json"
gh release download "$APP_TAG" --dir "$work" --pattern otzaria-release-manifest.json
cp "$work/otzaria-release-manifest.json" "$work/otzaria-release-manifest.json.original"
while IFS= read -r name; do
  gh release download "$APP_TAG" --dir "$work" --pattern "$name"
done < <(jq -r '.assets[].name | select(. == "otzaria-release-manifest.json.asc" or
  . == "otzaria-release-assets.json" or . == "otzaria-release-assets.json.asc" or
  . == "SHA256SUMS" or . == "SHA256SUMS.asc")' "$work/release.json")
flutter pub get --enforce-lockfile
model=(--catalog released-app/assets/semantic/catalog.json)
if [ ! -f released-app/assets/semantic/catalog.json ]; then
  model=(--model-identity released-app/assets/semantic/meivin-qa491-onnx/model.json)
fi
dart run tool/release/semantic_release_components.dart --library-tag "$LIBRARY_TAG" \
  "${model[@]}" --out "$work/components.json"
dart run tool/release/refresh_semantic_manifest.dart \
  "$work/otzaria-release-manifest.json" "$work/components.json" "$LIBRARY_TAG"
