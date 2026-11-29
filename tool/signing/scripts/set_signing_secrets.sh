#!/usr/bin/env bash
# One-off (repository owner): uploads the PRODUCTION signing secrets from the key-ceremony output
# folders into the GitHub Environment. Secret values are streamed from files to `gh` and are never
# printed, logged or put on a command line.
#
# usage: set_signing_secrets.sh [--windows DIR] [--macos DIR] [--rpm DIR] [--release DIR]
#                               [--repo OWNER/REPO] [--environment production-signing]
#                               [--allow-test] [--dry-run]
#   DIR = the --out folder of new_windows_certificate.ps1 / new_macos_identity.sh /
#         new_openpgp_keys.sh (run with --production). --rpm and --release are two separate
#         OpenPGP key sets. Android secrets already exist and are not touched.
set -euo pipefail

repo="Otzaria/otzaria"; env_name="production-signing"; dry=0; allow_test=0
win=""; mac=""; rpm=""; rel=""
while [ $# -gt 0 ]; do
  case "$1" in
    --windows) win=${2:?}; shift 2 ;;
    --macos) mac=${2:?}; shift 2 ;;
    --rpm) rpm=${2:?}; shift 2 ;;
    --release) rel=${2:?}; shift 2 ;;
    --repo) repo=${2:?}; shift 2 ;;
    --environment) env_name=${2:?}; shift 2 ;;
    --allow-test) allow_test=1; shift ;;
    --dry-run) dry=1; shift ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$win$mac$rpm$rel" ] || { echo "nothing to do: pass at least one of --windows --macos --rpm --release" >&2; exit 2; }
if [ "$allow_test" = 1 ] && [ "$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')" = "otzaria/otzaria" ]; then
  echo "refusing: test keys must never be set on the official repository" >&2
  exit 2
fi

require_production() { # <dir>
  grep -Eq '^mode[[:space:]]+production[[:space:]]*$' "$1/fingerprints.txt" 2>/dev/null || {
    [ "$allow_test" = 1 ] && return 0
    echo "refusing $1: it is not a production key set (no 'production' in fingerprints.txt); use --allow-test only for a test environment" >&2
    exit 2
  }
}
put() { # <secret-name> <file>
  [ -s "$2" ] || { echo "missing or empty: $2" >&2; exit 2; }
  if [ "$dry" = 1 ]; then echo "+ would set $env_name secret $1 from $(basename "$2")"; else
    gh secret set "$1" --env "$env_name" --repo "$repo" <"$2" >/dev/null && echo "set $1"
  fi
}
put_pass() { # <secret-name> <file>   (passphrase files may legitimately hold one line)
  local password
  if ! password=$(head -n 1 <"$2" | tr -d '\r\n') || [ -z "$password" ]; then
    echo "missing or empty first line: $2" >&2
    exit 2
  fi
  if [ "$dry" = 1 ]; then echo "+ would set $env_name secret $1 from $(basename "$2")"; else
    printf '%s' "$password" | gh secret set "$1" --env "$env_name" --repo "$repo" >/dev/null
    echo "set $1"
  fi
}

if [ -n "$win" ]; then
  require_production "$win"
  put WINDOWS_SIGNING_PFX_BASE64 "$win/WINDOWS_SIGNING_PFX_BASE64.txt"
  [ -s "${WINDOWS_PASSWORD_FILE:-}" ] || { echo "set WINDOWS_PASSWORD_FILE to the file you gave new_windows_certificate.ps1 -PasswordFile" >&2; exit 2; }
  put_pass WINDOWS_SIGNING_PFX_PASSWORD "$WINDOWS_PASSWORD_FILE"
fi
if [ -n "$mac" ]; then
  require_production "$mac"
  put MACOS_SIGNING_P12_BASE64 "$mac/MACOS_SIGNING_P12_BASE64.txt"
  [ -s "${MACOS_PASSWORD_FILE:-}" ] || { echo "set MACOS_PASSWORD_FILE to the file you gave new_macos_identity.sh --password-file" >&2; exit 2; }
  put_pass MACOS_SIGNING_P12_PASSWORD "$MACOS_PASSWORD_FILE"
fi
if [ -n "$rpm" ]; then
  require_production "$rpm"
  put LINUX_RPM_SIGNING_KEY "$rpm/release-signing-subkey.secret.asc"
  [ -s "${RPM_PASSPHRASE_FILE:-}" ] || { echo "set RPM_PASSPHRASE_FILE to the passphrase file used for the RPM key" >&2; exit 2; }
  put_pass LINUX_RPM_SIGNING_PASSPHRASE "$RPM_PASSPHRASE_FILE"
fi
if [ -n "$rel" ]; then
  require_production "$rel"
  put RELEASE_GPG_PRIVATE_SUBKEY "$rel/release-signing-subkey.secret.asc"
  [ -s "${RELEASE_PASSPHRASE_FILE:-}" ] || { echo "set RELEASE_PASSPHRASE_FILE to the passphrase file used for the release key" >&2; exit 2; }
  put_pass RELEASE_GPG_PASSPHRASE "$RELEASE_PASSPHRASE_FILE"
fi
echo "Finished. The PRIMARY keys (primary-key.secret.asc) and revocation certificates must NOT be uploaded: keep them offline."
