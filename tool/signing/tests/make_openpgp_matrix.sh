#!/usr/bin/env bash
# Generates the GnuPG differential-test matrix of the pure-Dart OpenPGP verifier
# (test/update/signature/openpgp_matrix_test.dart).
#
# Every case is made with REAL gpg (keys from the project's own key script
# tool/signing/scripts/new_openpgp_keys.sh --test, plus keys generated here with
# --faked-system-time so that dates are reproducible), then GnuPG's own verdict for it is
# recorded next to the files. The Dart test replays the same files through the Dart verifier
# and compares: Dart may be STRICTER than gpg (each such case carries a "stricter" reason),
# but must never accept what gpg rejects.
#
# Only PUBLIC keys, signatures and sample data are written; every secret key stays in a
# temporary GNUPGHOME that is deleted at the end.
#
# usage: bash tool/signing/tests/make_openpgp_matrix.sh [<out-dir>]
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
out=${1:-$repo/test/update/signature/matrix}
rm -rf "$out"
mkdir -p "$out"
W=$(mktemp -d)
chmod 700 "$W"
cleanup() {
  for h in "$W"/h-*; do gpgconf --homedir "$h" --kill all >/dev/null 2>&1 || true; done
  rm -rf "$W"
}
trap cleanup EXIT

T0=1767225600                      # 2026-01-01T00:00:00Z: base time of every faked key
DAY=86400
printf 'release data for the OpenPGP matrix\n' >"$out/data.bin"
printf 'release data for the OpenPGP matrix, TAMPERED\n' >"$out/data-tampered.bin"
printf 'text mode data\r\nwith CRLF lines\r\n' >"$out/data-text.bin"

ftime() { date -u -d "@$1" +%Y%m%dT%H%M%S 2>/dev/null || date -u -r "$1" +%Y%m%dT%H%M%S; }   # GNU or BSD date
FAKE=$(ftime "$T0")

mkhome() { mkdir -p "$W/h-$1"; chmod 700 "$W/h-$1"; }
# gpgx <home-name> <args...>: gpg with the fake clock, no prompts, empty passphrase
gpgx() {
  local h=$1; shift
  gpg --homedir "$W/h-$h" --batch --yes --no-tty --pinentry-mode loopback --passphrase '' \
      --trust-model always --no-auto-check-trustdb --faked-system-time "$FAKE" "$@" 2>>"$W/gpg.err"
}
primary_of() { cat "$W/prim-$1"; }   # recorded right after the key was generated
sub_fprs() { # <home> -> subkey fingerprints of THAT primary, one per line (creation order)
  gpg --homedir "$W/h-$1" --list-keys --with-colons "$(primary_of "$1")" 2>/dev/null |
    awk -F: '$1=="sub"{s=1;next} $1=="fpr"&&s{print $10; s=0}'
}
last_sub() { sub_fprs "$1" | tail -1; }
# sub_where <home> <algo-id> <capability-letter>: subkeys of that algorithm and capability
# (several subkeys made in the same second have no stable listing order: never use indexes)
sub_where() {
  gpg --homedir "$W/h-$1" --list-keys --with-colons "$(primary_of "$1")" 2>/dev/null |
    awk -F: -v alg="$2" -v cap="$3" '$1=="sub"{ok=($4==alg && index($12,cap)>0); next} $1=="fpr"&&ok{print $10; ok=0}'
}

# newkey <name> <algo> <usage> <expiry> [uid]
newkey() {
  mkhome "$1"
  gpgx "$1" --quick-generate-key "${5:-Matrix $1 <$1@example.invalid>}" "$2" "$3" "$4" >/dev/null || { echo "keygen failed: $1: $(tail -2 "$W/gpg.err")" >&2; return 1; }
  gpg --homedir "$W/h-$1" --list-keys --with-colons 2>/dev/null | awk -F: '$1=="fpr"{print $10; exit}' >"$W/prim-$1"
}
# addsub <name> <algo> <usage> <expiry>
addsub() { gpgx "$1" --quick-add-key "$(primary_of "$1")" "$2" "$3" "$4" >/dev/null || { echo "add-key failed: $1: $(tail -2 "$W/gpg.err")" >&2; return 1; }; }
export_pub() { gpgx "$1" --armor --export "$(primary_of "$1")" >"$2" 2>/dev/null; }
# sign <name> <out> <signer-fpr-or-empty> <data-file> [extra gpg args]
sign() {
  local h=$1 o=$2 u=$3 d=$4; shift 4
  if [ -n "$u" ]; then
    gpgx "$h" "$@" --armor --detach-sign -u "$u!" --output "$o" "$d" 2>/dev/null
  else
    gpgx "$h" "$@" --armor --detach-sign --output "$o" "$d" 2>/dev/null
  fi
}
# revoke_subkey <home> <subkey fingerprint> <reason 0-3> : edit-key scripted
revoke_subkey() {
  local h=$1 idx=$2 reason=$3
  printf 'key %s\nrevkey\ny\n%s\ntest revocation\n\ny\nsave\n' "$idx" "$reason" |
    gpgx "$h" --command-fd 0 --status-fd 2 --edit-key "$(primary_of "$h")" >/dev/null 2>&1 || true
}
revoke_primary_cert() { # <home> <out> <reason>
  printf 'y\n%s\ntest primary revocation\n\ny\n' "$3" |
    gpg --homedir "$W/h-$1" --yes --no-tty --pinentry-mode loopback --passphrase '' --faked-system-time "$FAKE" \
        --command-fd 0 --output "$2" --armor --gen-revoke "$(primary_of "$1")" >/dev/null 2>>"$W/gpg.err" || true
}

# ----------------------------------------------------------------- verdicts
JSON="$W/cases.jsonl"
: >"$JSON"
# gpg_verdict <keyfile> <sigfile> <datafile> <epoch>  -> sets V_VERDICT V_RC V_TAGS
gpg_verdict() {
  local keyfile=$1 sigfile=$2 datafile=$3 epoch=$4
  local vh="$W/h-verify"
  rm -rf "$vh"; mkdir -p "$vh"; chmod 700 "$vh"
  gpg --homedir "$vh" --batch --no-tty --import "$keyfile" >/dev/null 2>&1 || true
  local statusfile="$W/status.txt"
  gpg --homedir "$vh" --batch --no-tty --faked-system-time "$(ftime "$epoch")" \
      --status-fd 1 --verify "$sigfile" "$datafile" >"$statusfile" 2>"$W/verify.err"
  V_RC=$?
  gpgconf --homedir "$vh" --kill all >/dev/null 2>&1 || true
  V_TAGS=$(awk '/^\[GNUPG:\] /{print $2}' "$statusfile" | sort -u | tr '\n' ' ' | sed 's/ $//')
  if [ "$V_RC" -eq 0 ] && grep -q '^\[GNUPG:\] GOODSIG' "$statusfile" && grep -q '^\[GNUPG:\] VALIDSIG' "$statusfile" &&
     ! grep -qE '^\[GNUPG:\] (EXPKEYSIG|EXPSIG|REVKEYSIG|BADSIG|ERRSIG)' "$statusfile"; then
    V_VERDICT=valid
  else
    V_VERDICT=invalid
  fi
  # which failure class gpg named (informational)
  V_CLASS=$(grep -oE '^\[GNUPG:\] (EXPKEYSIG|EXPSIG|REVKEYSIG|BADSIG|ERRSIG|NO_PUBKEY|BADARMOR|NODATA|UNEXPECTED)' "$statusfile" | head -1 | awk '{print $2}')
  [ -n "${V_CLASS:-}" ] || V_CLASS=${V_VERDICT}
}

NCASES=0
# emit <id> <description> <keyfile> <sigfile> <datafile> <epoch> <pinned-fpr> [stricter-reason]
emit() {
  local id=$1 desc=$2 keyfile=$3 sigfile=$4 datafile=$5 epoch=$6 pinned=$7 stricter=${8:-}
  [ -s "$keyfile" ] && [ -s "$sigfile" ] || { echo "SKIP $id: missing key or signature file" >&2; return 0; }
  gpg_verdict "$keyfile" "$sigfile" "$datafile" "$epoch"
  local k s d
  [ "$V_VERDICT" = valid ] || stricter=""      # nothing to explain when gpg rejects too
  k=$(basename "$keyfile"); s=$(basename "$sigfile"); d=$(basename "$datafile")
  printf '{"id":"%s","description":"%s","key":"%s","signature":"%s","data":"%s","verifyAt":%s,"pinned":"%s","gpg":{"verdict":"%s","class":"%s","rc":%s,"status":"%s"},"stricter":"%s"}\n' \
    "$id" "$desc" "$k" "$s" "$d" "$epoch" "$pinned" "$V_VERDICT" "$V_CLASS" "$V_RC" "$V_TAGS" "$stricter" >>"$JSON"
  NCASES=$((NCASES+1))
  printf '  %-34s gpg=%-8s class=%-10s %s\n' "$id" "$V_VERDICT" "$V_CLASS" "${stricter:+(Dart stricter: $stricter)}"
}
VERIFY_AT=$((T0 + 30*DAY))
DATA="$out/data.bin"

# ============================================================ 1. real key script
echo "== keys from tool/signing/scripts/new_openpgp_keys.sh --test"
# the key script wants a NEW directory (ypl hardening): it creates script-main / script-other itself
bash "$repo/tool/signing/scripts/new_openpgp_keys.sh" --test --out "$W/script-main" >/dev/null || { echo "key script failed" >&2; exit 1; }
bash "$repo/tool/signing/scripts/new_openpgp_keys.sh" --test --out "$W/script-other" >/dev/null || exit 1
now=$(date -u +%s)
mkhome sm; mkhome so
gpg --homedir "$W/h-sm" --batch --quiet --import "$W/script-main/release-signing-subkey.secret.asc" 2>/dev/null
gpg --homedir "$W/h-so" --batch --quiet --import "$W/script-other/release-signing-subkey.secret.asc" 2>/dev/null
SM_FPR=$(awk '/^primary key/{print $3}' "$W/script-main/fingerprints.txt")
SO_FPR=$(awk '/^primary key/{print $3}' "$W/script-other/fingerprints.txt")
echo "$SM_FPR" >"$W/prim-sm"; echo "$SO_FPR" >"$W/prim-so"; echo "$SM_FPR" >"$W/prim-sr"
SM_KEY="$out/script.key.asc"; cp "$W/script-main/otzaria-release-signing-key.asc" "$SM_KEY"
SO_KEY="$out/script-other.key.asc"; cp "$W/script-other/otzaria-release-signing-key.asc" "$SO_KEY"
FAKE=$(ftime "$now")                       # the script keys carry the REAL creation time
V1=$((now + 3600))
gsign() { # <out> <data> [extra]
  local o=$1 d=$2; shift 2
  gpgx sm "$@" --armor --detach-sign --output "$o" "$d" 2>/dev/null
}
gsign "$out/script-valid.sig.asc" "$DATA"
emit script-valid "release key made by the key script, signature by the signing subkey" "$SM_KEY" "$out/script-valid.sig.asc" "$DATA" "$V1" "$SM_FPR"
gpgx sm --detach-sign --output "$out/script-valid.sig" "$DATA" 2>/dev/null
emit script-binary-sig "same, binary (non-armored) signature file" "$SM_KEY" "$out/script-valid.sig" "$DATA" "$V1" "$SM_FPR"
for algo in SHA384 SHA512; do
  gsign "$out/script-$algo.sig.asc" "$DATA" --digest-algo "$algo"
  emit "script-$algo" "signature with $algo" "$SM_KEY" "$out/script-$algo.sig.asc" "$DATA" "$V1" "$SM_FPR"
done
for algo in SHA1 SHA224 RIPEMD160 MD5; do
  gsign "$out/script-$algo.sig.asc" "$DATA" --digest-algo "$algo" --allow-weak-digest-algos
  emit "script-$algo" "signature with the weak digest $algo" "$SM_KEY" "$out/script-$algo.sig.asc" "$DATA" "$V1" "$SM_FPR" "digest allow-list is SHA-256/384/512"
done
gpgx sm --textmode --armor --detach-sign --output "$out/script-text.sig.asc" "$out/data-text.bin" 2>/dev/null
emit script-text-sig "text-mode signature (type 0x01)" "$SM_KEY" "$out/script-text.sig.asc" "$out/data-text.bin" "$V1" "$SM_FPR" "only binary document signatures (0x00) are accepted"
emit script-tampered-data "valid signature, data changed" "$SM_KEY" "$out/script-valid.sig.asc" "$out/data-tampered.bin" "$V1" "$SM_FPR"
emit script-expired-subkey "verified 400 days later: the 1 year signing subkey has expired" "$SM_KEY" "$out/script-valid.sig.asc" "$DATA" "$((now + 400*DAY))" "$SM_FPR" "expired keys are refused at install time, gpg only warns"
emit script-future-signature "verified one day BEFORE the signature was made" "$SM_KEY" "$out/script-valid.sig.asc" "$DATA" "$((now - 2*DAY))" "$SM_FPR"
gpgx so --armor --detach-sign --output "$out/script-other.sig.asc" "$DATA" 2>/dev/null
emit script-other-keys-signature "signature by a different (attacker) key, our key imported" "$SM_KEY" "$out/script-other.sig.asc" "$DATA" "$V1" "$SM_FPR"
cat "$SO_KEY" "$SM_KEY" >"$out/script-bundle-other-first.key.asc"
cat "$SM_KEY" "$SO_KEY" >"$out/script-bundle-other-second.key.asc"
emit script-bundle-other-first "two keys concatenated (attacker first), signature by ours" "$out/script-bundle-other-first.key.asc" "$out/script-valid.sig.asc" "$DATA" "$V1" "$SM_FPR"
emit script-bundle-other-second "two keys concatenated (ours first), signature by ours" "$out/script-bundle-other-second.key.asc" "$out/script-valid.sig.asc" "$DATA" "$V1" "$SM_FPR"
emit script-bundle-pin-other "attacker's signature, bundle holds both, we pin OUR key" "$out/script-bundle-other-second.key.asc" "$out/script-other.sig.asc" "$DATA" "$V1" "$SM_FPR" "the app trusts only the pinned primary key; gpg trusts any key in the keyring"
emit script-bundle-pin-ours-sigs-other "our signature, bundle holds both, we pin the OTHER key" "$out/script-bundle-other-second.key.asc" "$out/script-valid.sig.asc" "$DATA" "$V1" "$SO_FPR" "the app trusts only the pinned primary key; gpg trusts any key in the keyring"

# revocation certificate that the key script wrote at key-generation time (reason: none)
cat "$SM_KEY" "$W/script-main/revocation-certificate.asc" >"$out/script-revoked-by-cert.key.asc"
emit script-revoked-primary-cert "bundle + the script's pre-made revocation certificate in a 2nd armor block" "$out/script-revoked-by-cert.key.asc" "$out/script-valid.sig.asc" "$DATA" "$V1" "$SM_FPR"

# subkey revoked through the primary secret key from the script
mkhome sr
gpg --homedir "$W/h-sr" --batch --quiet --import "$W/script-main/primary-key.secret.asc" 2>/dev/null
FAKE=$(ftime "$((now + 2*3600))")
revoke_subkey sr "$(sub_fprs sr | head -1)" 2
export_pub sr "$out/script-revoked-subkey.key.asc"
emit script-revoked-subkey "signing subkey revoked (compromised) AFTER it signed" "$out/script-revoked-subkey.key.asc" "$out/script-valid.sig.asc" "$DATA" "$((now + 3*3600))" "$SM_FPR" "any revocation rejects an update, gpg also reports REVKEYSIG"
cat "$SM_KEY" "$out/script-revoked-subkey.key.asc" >"$out/script-revoked-later-block.key.asc"
emit script-revoked-later-block "old key block, then the updated block with the subkey revocation" "$out/script-revoked-later-block.key.asc" "$out/script-valid.sig.asc" "$DATA" "$((now + 3*3600))" "$SM_FPR"
emit script-stale-bundle-before-revocation "stale copy of the key from BEFORE the revocation (undetectable without freshness)" "$SM_KEY" "$out/script-valid.sig.asc" "$DATA" "$((now + 3*3600))" "$SM_FPR"

# ------------------------------------------------------------------ armor variants
echo "== armor variants of the script signature"
sig="$out/script-valid.sig.asc"
awk '{printf "%s\r\n", $0}' "$sig" >"$out/armor-crlf.sig.asc"
emit armor-crlf "CRLF line endings" "$SM_KEY" "$out/armor-crlf.sig.asc" "$DATA" "$V1" "$SM_FPR"
awk '{printf "%s   \n", $0}' "$sig" >"$out/armor-trailing-ws.sig.asc"
emit armor-trailing-whitespace "trailing spaces on every line" "$SM_KEY" "$out/armor-trailing-ws.sig.asc" "$DATA" "$V1" "$SM_FPR"
grep -v '^=' "$sig" >"$out/armor-no-crc.sig.asc"
emit armor-no-crc "CRC-24 line removed" "$SM_KEY" "$out/armor-no-crc.sig.asc" "$DATA" "$V1" "$SM_FPR"
awk '{print} /^-----BEGIN PGP SIGNATURE-----$/{print "Comment: hello world"; print "Version: test"}' "$sig" >"$out/armor-comments.sig.asc"
emit armor-comment-headers "Comment and Version armor headers" "$SM_KEY" "$out/armor-comments.sig.asc" "$DATA" "$V1" "$SM_FPR"
{ echo "some text before the block"; cat "$sig"; } >"$out/armor-leading-text.sig.asc"
emit armor-leading-text "free text before the armor block" "$SM_KEY" "$out/armor-leading-text.sig.asc" "$DATA" "$V1" "$SM_FPR" "no data outside armor blocks is accepted"
{ cat "$sig"; echo "trailing text after the block"; } >"$out/armor-trailing-text.sig.asc"
emit armor-trailing-text "free text after the armor block" "$SM_KEY" "$out/armor-trailing-text.sig.asc" "$DATA" "$V1" "$SM_FPR" "no data outside armor blocks is accepted"
cat "$sig" "$out/script-other.sig.asc" >"$out/armor-two-blocks.sig.asc"
emit armor-two-blocks-bad-second "valid signature block followed by a bad one" "$SM_KEY" "$out/armor-two-blocks.sig.asc" "$DATA" "$V1" "$SM_FPR" "a signature file must hold exactly one armor block"
cat "$sig" "$sig" >"$out/armor-same-twice.sig.asc"
emit armor-same-block-twice "the same signature block twice" "$SM_KEY" "$out/armor-same-twice.sig.asc" "$DATA" "$V1" "$SM_FPR" "a signature file must hold exactly one armor block"
awk 'NR==1{print;next} /^$/ && !d {print; print ""; d=1; next} {print}' "$sig" >"$out/armor-blank-in-body.sig.asc"
emit armor-blank-line-in-body "an extra blank line at the start of the base64 body" "$SM_KEY" "$out/armor-blank-in-body.sig.asc" "$DATA" "$V1" "$SM_FPR" "blank lines inside the base64 body are refused"
sed 's/^-----BEGIN PGP SIGNATURE-----$/-----BEGIN PGP MESSAGE-----/; s/^-----END PGP SIGNATURE-----$/-----END PGP MESSAGE-----/' "$sig" >"$out/armor-wrong-label.sig.asc"
emit armor-wrong-label "armor label is PGP MESSAGE" "$SM_KEY" "$out/armor-wrong-label.sig.asc" "$DATA" "$V1" "$SM_FPR" "the armor label must be PGP SIGNATURE"
# damaged CRC / body
awk '/^=/{print "=AAAA"; next} {print}' "$sig" >"$out/armor-bad-crc.sig.asc"
emit armor-bad-crc "CRC-24 line replaced by a wrong value" "$SM_KEY" "$out/armor-bad-crc.sig.asc" "$DATA" "$V1" "$SM_FPR"
# key block variants
awk '{printf "%s\r\n", $0}' "$SM_KEY" >"$out/armor-crlf.key.asc"
emit armor-key-crlf "public key block with CRLF line endings" "$out/armor-crlf.key.asc" "$sig" "$DATA" "$V1" "$SM_FPR"
grep -v '^=' "$SM_KEY" >"$out/armor-no-crc.key.asc"
emit armor-key-no-crc "public key block without CRC line" "$out/armor-no-crc.key.asc" "$sig" "$DATA" "$V1" "$SM_FPR"
cat "$SM_KEY" "$SM_KEY" >"$out/armor-key-twice.key.asc"
emit armor-key-twice "the same public key block twice" "$out/armor-key-twice.key.asc" "$sig" "$DATA" "$V1" "$SM_FPR"

# ===================================================== 2. gpg keys at a fixed clock
FAKE=$(ftime "$T0")
echo "== gpg-generated keys (fake clock 2026-01-01)"
for bits in 2048 3072 4096; do
  newkey "rsa$bits" "rsa$bits" cert 5y && addsub "rsa$bits" "rsa$bits" sign 1y || continue
  export_pub "rsa$bits" "$out/rsa$bits.key.asc"
  sign "rsa$bits" "$out/rsa$bits.sig.asc" "$(last_sub rsa$bits)" "$DATA"
  emit "rsa$bits-subkey" "RSA $bits primary + RSA $bits signing subkey" "$out/rsa$bits.key.asc" "$out/rsa$bits.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of rsa$bits)"
done

newkey multi rsa2048 cert 5y "Multi One <one@example.invalid>" && addsub multi rsa2048 sign 1y && addsub multi rsa2048 sign 1y && addsub multi rsa2048 encr 1y
gpgx multi --quick-add-uid "$(primary_of multi)" "Multi Two <two@example.invalid>" >/dev/null 2>&1
export_pub multi "$out/multi.key.asc"
for i in 1 2; do
  f=$(sub_where multi 1 s | sed -n "${i}p")
  sign multi "$out/multi-sub$i.sig.asc" "$f" "$DATA"
  emit "multi-subkey-$i" "two UIDs, two signing subkeys + encryption subkey: signed by signing subkey $i" "$out/multi.key.asc" "$out/multi-sub$i.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of multi)"
done

newkey primsign rsa2048 cert,sign 5y && export_pub primsign "$out/primsign.key.asc"
sign primsign "$out/primsign.sig.asc" "$(primary_of primsign)" "$DATA"
emit primary-signs "the PRIMARY key (cert+sign) signs directly" "$out/primsign.key.asc" "$out/primsign.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of primsign)" "default policy: only signing SUBKEYS may sign, the primary stays offline"

for algo in SHA384 SHA512; do
  sign rsa2048 "$out/rsa2048-$algo.sig.asc" "$(last_sub rsa2048)" "$DATA" --digest-algo "$algo"
  emit "gpgkey-$algo" "gpg key, $algo signature" "$out/rsa2048.key.asc" "$out/rsa2048-$algo.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of rsa2048)"
done
sign rsa2048 "$out/rsa2048-sha1.sig.asc" "$(last_sub rsa2048)" "$DATA" --digest-algo SHA1 --allow-weak-digest-algos
emit gpgkey-SHA1 "gpg key, SHA-1 signature" "$out/rsa2048.key.asc" "$out/rsa2048-sha1.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of rsa2048)" "digest allow-list is SHA-256/384/512"

# expiry
newkey expiring rsa2048 cert 30d && addsub expiring rsa2048 sign 20d && export_pub expiring "$out/expiring.key.asc"
sign expiring "$out/expiring.sig.asc" "$(last_sub expiring)" "$DATA"
emit subkey-valid-before-expiry "subkey (20d) verified on day 10" "$out/expiring.key.asc" "$out/expiring.sig.asc" "$DATA" "$((T0 + 10*DAY))" "$(primary_of expiring)"
emit subkey-expired "subkey (20d) verified on day 25" "$out/expiring.key.asc" "$out/expiring.sig.asc" "$DATA" "$((T0 + 25*DAY))" "$(primary_of expiring)" "expired keys are refused at install time, gpg only warns"
emit primary-expired "primary (30d) verified on day 40" "$out/expiring.key.asc" "$out/expiring.sig.asc" "$DATA" "$((T0 + 40*DAY))" "$(primary_of expiring)" "expired keys are refused at install time, gpg only warns"
# extend the subkey expiry (new binding signature must keep the back-signature)
FAKE=$(ftime "$((T0 + 15*DAY))")
gpgx expiring --quick-set-expire "$(primary_of expiring)" 400d "$(last_sub expiring)" >/dev/null 2>&1
export_pub expiring "$out/expiring-extended.key.asc"
emit subkey-expiry-extended "subkey expiry extended on day 15 (re-signed binding), verified on day 25" "$out/expiring-extended.key.asc" "$out/expiring.sig.asc" "$DATA" "$((T0 + 25*DAY))" "$(primary_of expiring)"
FAKE=$(ftime "$T0")

# time of the signature
FAKE=$(ftime "$((T0 + 300*DAY))")
sign rsa2048 "$out/rsa2048-future.sig.asc" "$(last_sub rsa2048)" "$DATA" 2>/dev/null
FAKE=$(ftime "$T0")
emit signature-in-the-future "signature made on day 300, verified on day 30" "$out/rsa2048.key.asc" "$out/rsa2048-future.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of rsa2048)" "a signature dated more than 24 hours ahead of the clock is refused (gpg only warns)"
FAKE=$(ftime "$((T0 + DAY))")
sign rsa2048 "$out/rsa2048-sigexp.sig.asc" "$(last_sub rsa2048)" "$DATA" --default-sig-expire 2d
FAKE=$(ftime "$T0")
emit signature-expired "signature with a 2 day validity, verified on day 30" "$out/rsa2048.key.asc" "$out/rsa2048-sigexp.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of rsa2048)" "a signature that has expired is refused (gpg reports EXPSIG)"
emit signature-before-key-creation "signature made on day 1, key verified on day -30" "$out/rsa2048.key.asc" "$out/rsa2048.sig.asc" "$DATA" "$((T0 - 30*DAY))" "$(primary_of rsa2048)"

# revocations on gpg keys
newkey rev rsa2048 cert 5y && addsub rev rsa2048 sign 1y && addsub rev rsa2048 sign 1y
export_pub rev "$out/rev-before.key.asc"
REV1=$(sub_fprs rev | sed -n 1p); REV2=$(sub_fprs rev | sed -n 2p)
sign rev "$out/rev-sub1.sig.asc" "$REV1" "$DATA"
sign rev "$out/rev-sub2.sig.asc" "$REV2" "$DATA"
FAKE=$(ftime "$((T0 + 5*DAY))")
revoke_subkey rev "$REV1" 2
export_pub rev "$out/rev-after.key.asc"
cat "$out/rev-before.key.asc" "$out/rev-after.key.asc" >"$out/rev-both-blocks.key.asc"
emit subkey-revoked-signed-before "subkey 1 revoked (compromised) on day 5, signature made on day 0" "$out/rev-after.key.asc" "$out/rev-sub1.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of rev)" "a revoked key never installs an update, whatever the signature date"
emit subkey-revoked-other-subkey-ok "same bundle, signature by the NOT revoked subkey 2" "$out/rev-after.key.asc" "$out/rev-sub2.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of rev)"
emit subkey-revoked-two-blocks "old block then the new block (with the revocation)" "$out/rev-both-blocks.key.asc" "$out/rev-sub1.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of rev)" "a revoked key never installs an update, whatever the signature date"
emit subkey-revoked-stale-copy "only the OLD block (no revocation)" "$out/rev-before.key.asc" "$out/rev-sub1.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of rev)"
FAKE=$(ftime "$T0")

newkey revsoft rsa2048 cert 5y && addsub revsoft rsa2048 sign 1y
sign revsoft "$out/revsoft.sig.asc" "$(last_sub revsoft)" "$DATA"
FAKE=$(ftime "$((T0 + 5*DAY))")
revoke_subkey revsoft "$(last_sub revsoft)" 1
export_pub revsoft "$out/revsoft.key.asc"
emit subkey-revoked-superseded "subkey revoked as SUPERSEDED on day 5, signature made on day 0" "$out/revsoft.key.asc" "$out/revsoft.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of revsoft)" "a revoked key never installs an update (only the historical policy honours a soft revocation)"
FAKE=$(ftime "$T0")

newkey revp rsa2048 cert 5y && addsub revp rsa2048 sign 1y && export_pub revp "$out/revp-before.key.asc"
sign revp "$out/revp.sig.asc" "$(last_sub revp)" "$DATA"
FAKE=$(ftime "$((T0 + 5*DAY))")
revoke_primary_cert revp "$out/revp.rev.asc" 1
FAKE=$(ftime "$T0")
cat "$out/revp-before.key.asc" "$out/revp.rev.asc" >"$out/revp-with-cert.key.asc"
emit primary-revoked-cert-block "primary revoked by a stand-alone revocation certificate (2nd block)" "$out/revp-with-cert.key.asc" "$out/revp.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of revp)"

# cross-signed primaries (migration)
newkey oldp rsa2048 cert 5y && addsub oldp rsa2048 sign 1y
newkey newp rsa2048 cert 5y && addsub newp rsa2048 sign 1y
mkdir -p "$W/xs"; gpg --homedir "$W/h-oldp" --export-secret-keys --armor >"$W/xs/old.sec" 2>/dev/null
gpgx newp --armor --export "$(primary_of newp)" >"$W/xs/new.pub" 2>/dev/null
gpgx oldp --import "$W/xs/new.pub" >/dev/null 2>&1
gpgx oldp --quick-sign-key "$(primary_of newp)" >/dev/null 2>&1
gpgx oldp --armor --export "$(primary_of newp)" >"$out/newp-crosssigned.key.asc" 2>/dev/null
export_pub oldp "$out/oldp.key.asc"
sign newp "$out/newp.sig.asc" "$(last_sub newp)" "$DATA"
sign oldp "$out/oldp.sig.asc" "$(last_sub oldp)" "$DATA"
cat "$out/oldp.key.asc" "$out/newp-crosssigned.key.asc" >"$out/migration.key.asc"
emit migration-new-signs-pin-old "migration bundle (old + cross-signed new primary): signed by NEW, pinned OLD only" "$out/migration.key.asc" "$out/newp.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of oldp)" "a certification is not trust: only the pinned primary counts"
emit migration-new-signs-pin-new "same, pinned NEW" "$out/migration.key.asc" "$out/newp.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of newp)"
emit migration-old-signs-pin-old "same, signed by OLD, pinned OLD" "$out/migration.key.asc" "$out/oldp.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of oldp)"

# unsupported algorithms
for spec in "ed25519:ed25519/cv25519" "nistp256:nistp256" "dsa2048:dsa2048"; do
  n=${spec%%:*}; alg=${spec##*:}
  newkey "alg-$n" "${alg%%/*}" cert 5y && addsub "alg-$n" "${alg%%/*}" sign 1y || continue
  export_pub "alg-$n" "$out/alg-$n.key.asc"
  sign "alg-$n" "$out/alg-$n.sig.asc" "$(last_sub alg-$n)" "$DATA"
  emit "alg-$n" "primary and signing subkey are $n" "$out/alg-$n.key.asc" "$out/alg-$n.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of alg-$n)" "only RSA keys are supported; the release key script generates rsa4096"
done
newkey rsa1024 rsa1024 cert 5y && addsub rsa1024 rsa1024 sign 1y && export_pub rsa1024 "$out/rsa1024.key.asc"
sign rsa1024 "$out/rsa1024.sig.asc" "$(last_sub rsa1024)" "$DATA"
emit rsa1024 "RSA 1024 primary and subkey" "$out/rsa1024.key.asc" "$out/rsa1024.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of rsa1024)" "RSA keys below 2048 bits are refused"
# RSA primary with an ed25519 signing subkey, and an RSA signing subkey + ed25519 encryption subkey
newkey mixed rsa2048 cert 5y && addsub mixed ed25519 sign 1y && addsub mixed rsa2048 sign 1y && addsub mixed cv25519 encr 1y
export_pub mixed "$out/mixed.key.asc"
sign mixed "$out/mixed-rsa.sig.asc" "$(sub_where mixed 1 s | head -1)" "$DATA"
emit mixed-rsa-sub-signs "RSA primary, ed25519 + RSA signing subkeys, cv25519 encryption subkey: the RSA one signs" "$out/mixed.key.asc" "$out/mixed-rsa.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of mixed)"
sign mixed "$out/mixed-ed.sig.asc" "$(sub_where mixed 22 s | head -1)" "$DATA"
emit mixed-ed25519-sub-signs "same bundle: the ed25519 subkey signs" "$out/mixed.key.asc" "$out/mixed-ed.sig.asc" "$DATA" "$VERIFY_AT" "$(primary_of mixed)" "only RSA keys are supported"

# ------------------------------------------------------------------- write cases.json
{
  echo '{"generatedBy":"tool/signing/tests/make_openpgp_matrix.sh","gpgVersion":"'"$(gpg --version | head -1)"'","cases":['
  paste -sd, "$JSON"
  echo ']}'
} >"$out/cases.json"
echo "wrote $NCASES cases to $out/cases.json"
exit 0
