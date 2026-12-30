#!/usr/bin/env bash
# Uploads a build job's release assets straight to the run's draft release, and
# writes <record-dir>/uploaded-assets.json ({name, size, sha256} per asset) plus a
# copy of every JSON asset, so the publishing job never downloads the large files.
#
# usage: upload_release_assets.sh <release-id> <record-dir> [file...] [--optional file...] [--best-effort file...]
#   --optional tolerates missing files; --best-effort also tolerates upload failure.
#   A FULL package above the split threshold goes up as split_oversized_assets.sh
#   parts and manifest — the names the installers and the assistants read.
#   env: GH_TOKEN, GITHUB_REPOSITORY; GITHUB_API_URL and RELEASE_UPLOAD_URL override
#   the hosts. curl and jq only: build_linux runs in a container that has no gh.
set -euo pipefail

usage='usage: upload_release_assets.sh <release-id> <record-dir> [file...] [--optional file...] [--best-effort file...]'
release_id=${1:?$usage}
record_dir=${2:?$usage}
shift 2
: "${GH_TOKEN:?GH_TOKEN is not set}"
repo=${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}
api=${GITHUB_API_URL:-https://api.github.com}
upload_host=${RELEASE_UPLOAD_URL:-https://uploads.github.com}
attempts=${RELEASE_UPLOAD_ATTEMPTS:-5}
retry_delay=${RELEASE_UPLOAD_RETRY_DELAY:-15}
here=$(cd "$(dirname "$0")" && pwd)

file_size() { stat -c '%s' "$1" 2>/dev/null || stat -f '%z' "$1"; }

file_sha256() {
  local hash=(sha256sum)
  if ! command -v sha256sum >/dev/null 2>&1; then
    hash=(shasum -a 256)
  fi
  if command -v timeout >/dev/null 2>&1; then
    timeout 600 "${hash[@]}" "$1"
  else
    # macOS runners can ship sha256sum without GNU timeout. Keep the same deadline
    # across exec so the hash process itself receives SIGALRM if it stalls.
    perl -e 'alarm 600; exec @ARGV or die "cannot run hash command: $!"' -- "${hash[@]}" "$1"
  fi | awk '{print $1}'
}

# curl's own --max-time did not stop an upload that stalled for 38 minutes on a Windows ARM runner (a 1 GB part right after
# a 2 GB one that went up in 83 s); an outer deadline kills the process so the attempt is retried on a new connection.
attempt_timeout=${RELEASE_UPLOAD_ATTEMPT_TIMEOUT:-900}
with_deadline() { # with_deadline <seconds> <command...>
  local seconds=$1
  shift
  if command -v timeout >/dev/null 2>&1; then
    timeout -k 15 "$seconds" "$@"
  else
    perl -e 'my $s = shift; alarm $s; exec @ARGV or die "cannot run: $!"' "$seconds" "$@"
  fi
}

# Bounded tightly: a Windows ARM runner sat silent for over an hour between two uploads (cause not found), and
# each upload makes several of these calls, so a loose bound multiplies into hours.
github_api() { # github_api <method> <url>
  local retries=0
  if [ "$1" = GET ]; then
    retries=2
  else
    # Retry mutations only through the caller, after checking the release again.
    require_draft
  fi
  curl -fsSL --connect-timeout 20 --max-time 60 --retry "$retries" --retry-delay 5 -X "$1" \
    -H "Authorization: Bearer $GH_TOKEN" \
    -H "Accept: application/vnd.github+json" "$2"
}

# A manual publish can happen while a build job hashes, uploads or retries. This
# is fatal even for best-effort assets: never clean up or replace a published file.
require_draft() {
  local release
  if ! release=$(github_api GET "$api/repos/$repo/releases/$release_id"); then
    echo "::error::cannot confirm that release $release_id is still a draft" >&2
    exit 1
  fi
  if ! jq -e --arg id "$release_id" \
      'type == "object" and (.id | tostring) == $id and .draft == true' \
      <<<"$release" >/dev/null; then
    echo "::error::release $release_id is no longer a draft or its response is invalid; refusing to change assets" >&2
    exit 1
  fi
}

# One JSON object per asset of the draft. A native jq on Windows writes CRLF.
list_assets() {
  local page=1 batch
  while :; do
    batch=$(github_api GET "$api/repos/$repo/releases/$release_id/assets?per_page=100&page=$page")
    jq -c '.[] | {id, name, size, state, digest}' <<<"$batch" | tr -d '\r'
    [ "$(jq length <<<"$batch" | tr -d '\r')" -eq 100 ] || break
    page=$((page + 1))
  done
}

# The same name, size and digest is already up: another job uploaded the same file
# (the assemble scripts), or an earlier attempt of this one did.
already_uploaded() { # already_uploaded <name> <size> <sha256>
  list_assets | jq -se --arg name "$1" --argjson size "$2" --arg digest "sha256:$3" \
    'any(.[]; .name == $name and .size == $size and .state == "uploaded" and .digest == $digest)' \
    >/dev/null
}

upload() { # upload <path> <name> <size> <sha256>
  local attempt id name_enc failure_level=${5:-error}
  for attempt in $(seq 1 "$attempts"); do
    if already_uploaded "$2" "$3" "$4"; then
      echo "$2 is already on the release"
      return 0
    fi
    # Like gh --clobber: a stale copy, or a failed attempt's half upload, holds the name.
    for id in $(list_assets | jq -r --arg name "$2" 'select(.name == $name) | .id' | tr -d '\r'); do
      github_api DELETE "$api/repos/$repo/releases/assets/$id" >/dev/null || true
    done
    # '+' (DEB/RPM build numbers) would turn into a space unencoded.
    name_enc=$(jq -rn --arg name "$2" '$name|@uri' | tr -d '\r')
    require_draft
    if with_deadline "$attempt_timeout" curl -fsS -X POST --connect-timeout 30 --max-time 1800 --speed-limit 1024 --speed-time 120 \
      -H "Authorization: Bearer $GH_TOKEN" \
      -H "Accept: application/vnd.github+json" \
      -H "Content-Type: application/octet-stream" \
      -T "$1" -o /dev/null \
      "$upload_host/repos/$repo/releases/$release_id/assets?name=$name_enc"; then
      echo "Uploaded $2 ($3 bytes)"
      return 0
    fi
    echo "::warning::uploading $2 failed (attempt $attempt of $attempts)"
    [ "$attempt" -eq "$attempts" ] || sleep $((attempt * retry_delay))
  done
  # A half upload left in the draft is in no record, so create_release's check would reject it.
  for id in $(list_assets | jq -r --arg name "$2" 'select(.name == $name) | .id' | tr -d '\r'); do
    github_api DELETE "$api/repos/$repo/releases/assets/$id" >/dev/null || true
  done
  echo "::$failure_level::could not upload $2 to release $release_id" >&2
  return 1
}

# Beside the workspace, not in /tmp: a hard link to a 2 GB package needs the same volume.
stage=$(mktemp -d "$PWD/.release-upload.XXXXXX")
records=$(mktemp "$PWD/.release-upload-record.XXXXXX")
trap 'rm -rf "$stage" "$records"' EXIT

mode=required
inputs=()
best_effort=()
for file in "$@"; do
  case "$file" in
    --optional) mode=optional; continue ;;
    --best-effort) mode=best_effort; continue ;;
  esac
  if [ ! -f "$file" ]; then
    if [ "$mode" != required ]; then
      echo "::warning::$file is missing - the release goes out without it"
      continue
    fi
    echo "::error::release asset not found: $file" >&2
    exit 1
  fi
  name=$(basename "$file")
  [[ "$name" =~ ^[A-Za-z0-9._+-]+$ ]] || { echo "::error::unsafe release asset name: $name" >&2; exit 1; }
  [ ! -e "$stage/$name" ] || { echo "::error::two release assets are named $name" >&2; exit 1; }
  # Splitting removes the staged name only, never the job's own file.
  ln "$file" "$stage/$name" 2>/dev/null || cp "$file" "$stage/$name"
  inputs+=("$name")
  [ "$mode" != best_effort ] || best_effort+=("$name")
done

# Splitting copies a FULL package into parts; the log shows whether the disk held it.
df -h "$stage" || true
bash "$here/split_oversized_assets.sh" "$stage" \
  'otzaria-*-windows-full.exe' \
  'otzaria-*-windows_arm64-full.exe' \
  'otzaria-linux-full.tar.zst' \
  'otzaria-linux-full-arm64.tar.zst' \
  'otzaria-macos-full.tar.zst'
df -h "$stage" || true

# The splitter adds the assemble scripts; only build_library_assets uploads them, since
# a Windows checkout may hold them with CRLF and two jobs would report different files.
for script in assemble_split_asset.sh assemble_split_asset.ps1; do
  [[ " ${inputs[*]-} " == *" $script "* ]] || rm -f -- "$stage/$script"
done

mkdir -p "$record_dir"
shopt -s nullglob
for path in "$stage"/*; do
  name=$(basename "$path")
  echo "$(date -u +%H:%M:%S) hashing $name"
  size=$(file_size "$path")
  sha=$(file_sha256 "$path")
  echo "$(date -u +%H:%M:%S) uploading $name ($size bytes)"
  failure_level=error
  [[ " ${best_effort[*]-} " != *" $name "* ]] || failure_level=warning
  if ! upload "$path" "$name" "$size" "$sha" "$failure_level"; then
    [ "$failure_level" = warning ] || exit 1
    echo "::warning::$name upload failed - the release goes out without it"
    continue
  fi
  jq -n --arg name "$name" --argjson size "$size" --arg sha256 "$sha" \
    '{name: $name, size: $size, sha256: $sha256}' >>"$records"
  case "$name" in
    *.json) cp "$path" "$record_dir/$name" ;;
  esac
done
jq -s 'sort_by(.name)' "$records" >"$record_dir/uploaded-assets.json"
echo "Recorded $(jq length "$record_dir/uploaded-assets.json" | tr -d '\r') release assets in $record_dir"
