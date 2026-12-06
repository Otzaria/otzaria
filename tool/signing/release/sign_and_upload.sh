#!/usr/bin/env bash
# Signs the release manifests and publishes the verification files into the DRAFT release.
# One script for the real create_release job AND for the signing-validation end-to-end workflow,
# so the real path is exercised by the validation run.
#
#   1. otzaria-release-assets.json (detailed manifest) from the build jobs' records
#   2. detached OpenPGP signatures for it and for the existing otzaria-release-manifest.json
#   3. public key + VERIFY.md uploaded; SHA256SUMS over everything uploaded so far, signed, uploaded
#   4. the verification a user would do, and a comparison of the draft with GitHub's own digests
#
# env (all required unless marked): RELEASE_ID RELEASE_TAG SOURCE_COMMIT TRIGGER_COMMIT GH_TOKEN
#   GITHUB_REPOSITORY GITHUB_RUN_ID GITHUB_WORKFLOW_REF RUNNER_TEMP
#   RELEASE_GPG_PRIVATE_SUBKEY [RELEASE_GPG_PASSPHRASE] (and SIGNING_ENVIRONMENT /
#   SIGNING_TEST_FINGERPRINTS_RELEASE_MANIFEST for a validation run)
#   RECORDS            space separated record directories of the build jobs
#   LEGACY_MANIFEST    path of otzaria-release-manifest.json, when it exists (optional)
#   OUT_DIR            where the signing files are written (default $RUNNER_TEMP/release-signing)
# Writes the record directories signing-record-1 and signing-record-2 under $RUNNER_TEMP.
set -euo pipefail

: "${RELEASE_ID:?}" "${RELEASE_TAG:?}" "${SOURCE_COMMIT:?}" "${TRIGGER_COMMIT:?}" "${GH_TOKEN:?}"
: "${GITHUB_REPOSITORY:?}" "${GITHUB_RUN_ID:?}" "${GITHUB_WORKFLOW_REF:?}" "${RUNNER_TEMP:?}" "${RECORDS:?}"
here=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "$here/../../.." && pwd)
out="${OUT_DIR:-$RUNNER_TEMP/release-signing}"
mkdir -p "$out"
cli=(python3 "$here/cli.py")
common=(--repository "$GITHUB_REPOSITORY" --tag "$RELEASE_TAG" --source-commit "$SOURCE_COMMIT"
        --trigger-commit "$TRIGGER_COMMIT" --run-id "$GITHUB_RUN_ID" --workflow-ref "$GITHUB_WORKFLOW_REF")
records=()
for dir in $RECORDS; do records+=("$dir"); done
key="$repo_root/tool/signing/keys/otzaria-release-signing-key.asc"
[ -n "${PUBLIC_KEY_FILE:-}" ] && key="$PUBLIC_KEY_FILE"
[ -s "$key" ] || { echo "::error::the public release key $key is missing"; exit 1; }
upload="$repo_root/tool/release/upload_release_assets.sh"

# 1 + 2. detailed assets manifest, then detached signatures for both manifests
"${cli[@]}" build --only manifest --records "${records[@]}" --out "$out" "${common[@]}"
to_sign=("$out/otzaria-release-assets.json")
if [ -n "${LEGACY_MANIFEST:-}" ] && [ -f "$LEGACY_MANIFEST" ]; then
  cp "$LEGACY_MANIFEST" "$out/"
  to_sign+=("$out/otzaria-release-manifest.json")
fi
fingerprint_file="$RUNNER_TEMP/release-signing-fingerprint"
"${cli[@]}" sign --fingerprint-out "$fingerprint_file" "${to_sign[@]}"
# the primary-key fingerprint that REALLY signed (cmd_sign has already checked it is authorised): VERIFY.md and the
# user-side check below use it, not a value looked up again
VERIFY_FINGERPRINT=${VERIFY_FINGERPRINT:-$(head -n 1 "$fingerprint_file" | tr -d '\r\n')}
[ -n "$VERIFY_FINGERPRINT" ] || { echo "::error::the signing step did not report its key fingerprint"; exit 1; }

# 3. public key and VERIFY.md; upload the new files and record them
cp "$key" "$out/otzaria-release-signing-key.asc"
"${cli[@]}" verify-doc --repository "$GITHUB_REPOSITORY" --tag "$RELEASE_TAG" --out "$out/VERIFY.md" \
  ${VERIFY_FINGERPRINT:+--fingerprint "$VERIFY_FINGERPRINT"}
uploads=("$out/otzaria-release-assets.json" "$out/otzaria-release-assets.json.asc"
         "$out/otzaria-release-signing-key.asc" "$out/VERIFY.md")
[ ! -f "$out/otzaria-release-manifest.json.asc" ] || uploads+=("$out/otzaria-release-manifest.json.asc")
bash "$upload" "$RELEASE_ID" "$RUNNER_TEMP/signing-record-1" "${uploads[@]}"

# SHA256SUMS over everything uploaded so far, signed, uploaded
records+=("$RUNNER_TEMP/signing-record-1")
"${cli[@]}" build --only sums --records "${records[@]}" --out "$out" "${common[@]}"
"${cli[@]}" sign "$out/SHA256SUMS"
bash "$upload" "$RELEASE_ID" "$RUNNER_TEMP/signing-record-2" "$out/SHA256SUMS" "$out/SHA256SUMS.asc"
records+=("$RUNNER_TEMP/signing-record-2")

# 4. what a user will do: verify the signed files against the pinned key
"${cli[@]}" verify --dir "$out" ${VERIFY_FINGERPRINT:+--fingerprint "$VERIFY_FINGERPRINT"}

# every asset in the draft must match the records, as GitHub itself computed it
gh api --paginate "repos/$GITHUB_REPOSITORY/releases/$RELEASE_ID/assets?per_page=100" --jq '.[]' | jq -s . > "$RUNNER_TEMP/draft-assets.json"
"${cli[@]}" check-draft --records "${records[@]}" --github-assets "$RUNNER_TEMP/draft-assets.json"
