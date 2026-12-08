#!/usr/bin/env python3
"""Regenerates test/update/signature/fixtures/library_metadata: signed documents (throw-away TEST keys) and
`vectors.json`, the expectations that BOTH verifiers (Python and Dart) must reproduce.

    py -3 tool/release/make_library_metadata_fixtures.py

Expectations are written by hand below, never computed by a verifier. Secret keys never leave the temp dir.
"""
import hashlib
import json
import re
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent))
import library_metadata as lm
from signing.providers.openpgp import OpenPgpProvider
from signing.release import assets as A
from signing.release import sums as S

OUT = HERE.parents[1] / "test/update/signature/fixtures/library_metadata"
APP = "0.9.98.3+809"
D0 = datetime(2026, 12, 8, 12, 0, 0, tzinfo=timezone.utc)
T = lm._time
MANIFEST = b'{"schemaVersion":1,"releaseTag":"0.9.98.3+809"}\n'
CONTENT_A = ("v42-20261206004418", [{"id": "semantic-model", "type": "semantic-model", "size": 3}])
CONTENT_B = ("v43-20261207000000", [{"id": "semantic-vectors", "type": "semantic-vectors", "size": 9}])
UNICODE = ("v42-20261206004418", [{"שם": "שלום עולם", "\U0001F600": 1, "～": 2, "ctl": "a\u0001b\n\"\\", "list": [True, None, -3, 0]}])


def sh(*args):
    done = subprocess.run(args, capture_output=True, text=True)
    assert done.returncode == 0, done.stderr
    return done.stdout


def keys(base, name):
    sh("bash", str(HERE.parent / "signing/scripts/new_openpgp_keys.sh"), "--test", "--out", str(base / name), "--subkey-expiry", "10y")
    text = (base / name / "fingerprints.txt").read_text()
    return (base / name, re.search(r"primary key\s+(\w+)", text).group(1), re.search(r"signing key\s+(\w+)", text).group(1))


def main():
    shutil.rmtree(OUT, ignore_errors=True)
    OUT.mkdir(parents=True)
    with tempfile.TemporaryDirectory() as temporary:
        base = Path(temporary)
        main_keys, primary, subkey = keys(base, "main")
        other_keys, other_primary, _ = keys(base, "other")
        for name, source in (("key.asc", main_keys), ("other-key.asc", other_keys)):
            shutil.copy(source / A.SIGNING_KEY_NAME, OUT / name)

        def sign(path, source=main_keys, fingerprint=primary):
            provider = OpenPgpProvider({"authorizedFingerprints": [fingerprint], "passphrase": "",
                                        "secretKey": (source / "release-signing-subkey.secret.asc").read_text()})
            try:
                provider.sign(path)
            finally:
                provider.cleanup()

        def permanent(folder, extra=b""):
            folder.mkdir(exist_ok=True)
            (folder / A.LEGACY_MANIFEST).write_bytes(MANIFEST)
            (folder / "otzaria-windows.zip").write_bytes(b"zip" + extra)
            records = [A.Asset(p.name, p.stat().st_size, S.sha256_file(p)) for p in folder.iterdir()]
            (folder / A.SUMS_NAME).write_bytes(S.build_sums(records).encode())
            sign(folder / A.SUMS_NAME)

        permanent(OUT)
        (OUT / "otzaria-windows.zip").unlink()
        sums = (OUT / A.SUMS_NAME).read_bytes()
        permanent(OUT / "other-sums", b"-other")
        (OUT / "other-sums" / "otzaria-windows.zip").unlink()
        (OUT / "other-sums" / A.LEGACY_MANIFEST).unlink()
        docs = OUT / "docs"
        docs.mkdir()
        digests = {}

        def doc(name, *, sequence, issued=D0, content=CONTENT_A, app=APP, doc_sums=sums, manifest=MANIFEST,
                source=main_keys, fingerprint=primary, raw=None, sign_it=True):
            data = raw if raw is not None else lm.build_document(
                app_tag=app, sums=doc_sums, manifest=manifest, sequence=sequence, issued_at=issued,
                library_release_tag=content[0], components=content[1])
            path = docs / f"{name}.json"
            path.write_bytes(data)
            if sign_it:
                sign(path, source, fingerprint)
            digests[name] = hashlib.sha256(data).hexdigest()
            return json.loads(data)

        def build(**kw):
            return lm.build_document(**{"app_tag": APP, "sums": sums, "manifest": MANIFEST, "issued_at": D0,
                                        "library_release_tag": CONTENT_A[0], "components": CONTENT_A[1], **kw})

        a5 = doc("d5", sequence=5)
        doc("d5-other-content", sequence=5, content=CONTENT_B)
        doc("d5-reissued", sequence=5, issued=D0 + timedelta(days=10))
        doc("d6-renewal", sequence=6, issued=D0 + timedelta(days=10))
        doc("d7-update", sequence=7, content=CONTENT_B)
        doc("d9-old-issue", sequence=9)
        doc("d-unicode", sequence=5, content=UNICODE)
        doc("d-other-app", sequence=5, app="0.9.98.4+810")
        doc("d-wrong-sums", sequence=5, doc_sums=(OUT / "other-sums" / A.SUMS_NAME).read_bytes())
        doc("d-wrong-manifest", sequence=5, manifest=MANIFEST + b" ")
        doc("d-future", sequence=5, issued=D0 + timedelta(days=2))
        doc("d-other-key", sequence=5, source=other_keys, fingerprint=other_primary)
        doc("d-tampered", sequence=5)
        (docs / "d-tampered.json").write_bytes((docs / "d-tampered.json").read_bytes().replace(b"v42", b"v99"))
        bad_content = json.loads(build(sequence=5))
        bad_content["libraryReleaseTag"] = "v50-20261201000000"
        doc("d-bad-content", sequence=5, raw=lm.canonical(bad_content))
        long_life = json.loads(build(sequence=5))
        long_life["notAfter"] = "2027-01-20T12:00:00Z"
        doc("d-long-life", sequence=5, raw=lm.canonical(long_life))
        doc("d-unsigned", sequence=5, sign_it=False)

        def st(name, sequence, content=CONTENT_A, issued="2026-12-08T12:00:00Z", not_after="2026-12-22T12:00:00Z", high=None):
            return {"sequence": sequence, "documentDigest": digests[name], "contentDigest": lm.content_digest(*content),
                    "notAfter": not_after, "highWaterIssuedAt": high or issued}

        s5, s7 = st("d5", 5), st("d7-update", 7, CONTENT_B)
        cases = []

        def case(name, document, expect, *, state=None, now=D0, offline=False, minimum=0, revoked=(), key="key.asc",
                 sums_dir="", sums_key="key.asc", app=APP):
            cases.append({"name": name, "document": f"docs/{document}.json", "key": key,
                          "sums": (sums_dir + "/" if sums_dir else "") + A.SUMS_NAME, "sumsKey": sums_key,
                          "manifest": A.LEGACY_MANIFEST, "appTag": app, "now": T(now), "offline": offline,
                          "minimumSequence": minimum, "revokedSubkeys": list(revoked), "state": state, "expect": expect})

        def ok(kind, state, freshness="fresh", **extra):
            return {"result": "accepted", "kind": kind, "freshness": freshness,
                    "allowAutomaticUpdate": freshness == "fresh", "state": state, **extra}

        def no(code):
            return {"result": "rejected", "code": code}

        case("first document", "d5", ok("first", s5))
        case("same document read again", "d5", ok("unchanged", s5), state=s5, now=D0 + timedelta(days=1))
        case("rollback", "d5", no("rollback"), state=s7)
        case("equivocation: same sequence, other content", "d5-other-content", no("equivocation"), state=s5)
        case("renewal in place at the same sequence", "d5-reissued", no("equivocation"), state=s5, now=D0 + timedelta(days=10))
        case("renewal: higher sequence, same content", "d6-renewal",
             ok("renewal", st("d6-renewal", 6, issued="2026-12-18T12:00:00Z", not_after="2027-01-01T12:00:00Z")),
             state=s5, now=D0 + timedelta(days=10))
        case("content update", "d7-update", ok("update", s7), state=s5)
        case("gap in the sequence", "d9-old-issue", ok("renewal", st("d9-old-issue", 9)), state=s5)
        case("below the built-in floor", "d5", no("below-floor"), minimum=6)
        case("at the built-in floor", "d5", ok("first", s5), minimum=5)
        case("canonical form with Hebrew, astral and control characters", "d-unicode", ok("first", st("d-unicode", 5, UNICODE)))
        case("replay of another application release", "d-other-app", no("wrong-app-release"))
        case("bound to other checksums", "d-wrong-sums", no("wrong-sums"))
        case("permanent manifest differs from the bound digest", "d-wrong-manifest", no("wrong-manifest"))
        case("content digest mismatch", "d-bad-content", no("content-digest"))
        case("issued too far in the future", "d-future", no("future-issued-at"))
        case("lifetime over 30 days", "d-long-life", no("lifetime"))
        case("signed by a key that is not pinned", "d-other-key", no("bad-signature"), key="other-key.asc")
        case("document changed after signing", "d-tampered", no("bad-signature"))
        case("no signature file", "d-unsigned", no("bad-signature"))
        case("revoked signing subkey", "d5", no("bad-signature"), revoked=[subkey])
        case("sums signed by an unpinned key", "d5", no("bad-signature"), sums_key="other-key.asc")
        case("expired, online: ignored, state untouched", "d5", {"result": "ignored", "code": "expired", "state": None, "allowAutomaticUpdate": False},
             now=D0 + timedelta(days=15))
        case("expired, offline: used with a stale warning", "d5", ok("first", s5, "stale-offline"), offline=True, now=D0 + timedelta(days=40))
        case("fresh, offline: authenticity only", "d5", ok("first", s5, "unverified-offline"), offline=True)
        case("offline keeps rollback protection", "d5", no("rollback"), state=s7, offline=True)
        case("clock set back cannot revive an expired document", "d9-old-issue",
             {"result": "ignored", "code": "expired", "state": None, "allowAutomaticUpdate": False},
             state=st("d5", 5, high="2026-12-28T12:00:00Z"), now=D0)
        (OUT / "vectors.json").write_text(json.dumps({
            "schemaVersion": 1, "fingerprint": primary, "revokedSubkey": subkey, "appTag": APP, "cases": cases},
            indent=1, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")
        print(f"{len(cases)} cases, {len(digests)} documents -> {OUT}")


if __name__ == "__main__":
    main()
