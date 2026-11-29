#!/usr/bin/env bash
# Deletes the temporary signing keychain (and the trust entry added for it).
# Safe when nothing was imported and after a failed job: use `if: always()`.
set -uo pipefail
failed=0
if [ -n "${MACOS_SIGNING_TRUSTED_CERT:-}" ] && [ -f "$MACOS_SIGNING_TRUSTED_CERT" ]; then
  sudo -n security remove-trusted-cert -d "$MACOS_SIGNING_TRUSTED_CERT" || failed=1
  sudo -n security delete-certificate -Z "${MACOS_SIGNING_IDENTITY:?}" /Library/Keychains/System.keychain || failed=1
  if [ "$failed" = 0 ]; then
    rm -f "$MACOS_SIGNING_TRUSTED_CERT" || failed=1
  fi
fi
keychain=${MACOS_SIGNING_KEYCHAIN:-${1:-}}
if [ -n "$keychain" ] && [ -f "$keychain" ]; then
  security delete-keychain "$keychain" || failed=1
fi
case "$keychain" in
  */otzaria-sign.??????/otzaria-signing.keychain-db)
    work=${keychain%/*}
    rm -f "$work/identity.p12" "$work/probe" || failed=1
    if [ -d "$work" ] && [ "$failed" = 0 ]; then rmdir "$work" || failed=1; fi
    ;;
esac
exit "$failed"
