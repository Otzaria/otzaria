#!/usr/bin/env python3
"""Runs the ledger end to end against TEST repositories with Immutable Releases ENABLED and prints the evidence.

    py -3 tool/release/ledger/prove_in_test_repo.py --ledger USER/ledger-test --app USER/app-test [--probe-delete]

Both repositories must be private, outside the Otzaria organization, and have "test" in their names. Only
throw-away TEST keys (generated here, outside any checkout) are used; no production key or secret is read.
Run it from a fresh clone to prove that a fresh checkout verifies the published issuances.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
RELEASE = HERE.parent
sys.path.insert(0, str(RELEASE.parent))
sys.path.insert(0, str(RELEASE))
import library_metadata as lm
from signing.release import assets as A
from signing.release import sums as S

APP_TAG = "0.0.1-test+1"
TRANSCRIPT: list[str] = []


def say(text: str = "") -> None:
    TRANSCRIPT.append(text)
    print(text, flush=True)


def run(command, *, env=None, check=True, label=None, cwd=None):
    shown = label or " ".join(str(c) for c in command)
    done = subprocess.run([str(c) for c in command], capture_output=True, text=True, env=env, cwd=cwd, timeout=600)
    say(f"$ {shown}")
    for stream in (done.stdout, done.stderr):
        for line in stream.strip().splitlines()[-12:]:
            say(f"  {line}")
    say(f"  -> exit {done.returncode}")
    if check and done.returncode != 0:
        raise SystemExit(f"FAILED: {shown}")
    return done


def must_fail(command, what, **kw):
    done = run(command, check=False, **kw)
    if done.returncode == 0:
        raise SystemExit(f"EXPECTED REFUSAL BUT SUCCEEDED: {what}")
    say(f"  OK: refused ({what})")
    return done


def gh_json(path):
    return json.loads(subprocess.run(["gh", "api", path], capture_output=True, text=True, check=True).stdout)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--ledger", required=True)
    parser.add_argument("--app", required=True)
    parser.add_argument("--probe-delete", action="store_true")
    parser.add_argument("--transcript")
    args = parser.parse_args()
    for repo in (args.ledger, args.app):
        owner, name = repo.split("/")
        if owner.lower() == "otzaria" or "test" not in name:
            raise SystemExit(f"refusing {repo}: test repositories only")
        info = gh_json(f"repos/{repo}")
        if not info["private"]:
            raise SystemExit(f"refusing {repo}: it must be private")
        if gh_json(f"repos/{repo}/immutable-releases").get("enabled") is not True:
            raise SystemExit(f"{repo}: Immutable Releases is not enabled; enable it first (this is the point of the proof)")
        say(f"{repo}: private, Immutable Releases enabled")
    work = Path(tempfile.mkdtemp(prefix="ledger-proof-"))
    say(f"python {sys.version.split()[0]}, gh {subprocess.run(['gh', '--version'], capture_output=True, text=True).stdout.splitlines()[0]}")

    # test keys, outside any checkout
    run([shutil.which("bash") or "bash", RELEASE.parent / "signing/scripts/new_openpgp_keys.sh", "--test", "--out", work / "keys", "--subkey-expiry", "5y"],
        label="new_openpgp_keys.sh --test (throw-away key)")
    fingerprints = (work / "keys/fingerprints.txt").read_text()
    primary = re.search(r"primary key\s+(\w+)", fingerprints).group(1)
    say(f"test key primary fingerprint {primary}")
    env = dict(os.environ, SIGNING_ENVIRONMENT="test", SIGNING_TEST_FINGERPRINTS_RELEASE_MANIFEST=primary,
               RELEASE_GPG_PRIVATE_SUBKEY=(work / "keys/release-signing-subkey.secret.asc").read_text(), RELEASE_GPG_PASSPHRASE="",
               LEDGER_PUBLIC_KEY_FILE=str(work / "keys" / A.SIGNING_KEY_NAME))
    pub = work / "keys" / A.SIGNING_KEY_NAME

    # the permanent application release (published with all its assets at once)
    permanent = work / "permanent"
    permanent.mkdir()
    (permanent / "otzaria-test-app.zip").write_bytes(b"test application bytes")
    (permanent / A.LEGACY_MANIFEST).write_text(json.dumps({"schemaVersion": 1, "releaseTag": APP_TAG, "components": []}) + "\n")
    records = [A.Asset(p.name, p.stat().st_size, S.sha256_file(p)) for p in permanent.iterdir()]
    (permanent / A.SUMS_NAME).write_bytes(S.build_sums(records).encode())
    from signing.providers.openpgp import OpenPgpProvider
    provider = OpenPgpProvider({"authorizedFingerprints": [primary], "passphrase": "",
                                "secretKey": (work / "keys/release-signing-subkey.secret.asc").read_text()})
    try:
        provider.sign(permanent / A.SUMS_NAME)
    finally:
        provider.cleanup()
    shutil.copy(pub, permanent / A.SIGNING_KEY_NAME)
    files = sorted(p for p in permanent.iterdir())
    run(["gh", "release", "create", APP_TAG, *files, "--repo", args.app, "--title", APP_TAG, "--notes", "test permanent release"],
        label=f"gh release create {APP_TAG} <{len(files)} files> --repo {args.app}")
    say(f"app release {APP_TAG} immutable: {gh_json(f'repos/{args.app}/releases/tags/{APP_TAG}').get('immutable')}")

    publisher = [sys.executable, "-I", HERE / "ledger_publish.py"]
    common = ["--repo", args.ledger, "--app-repo", args.app, "--app-tag", APP_TAG]
    content = {"A": {"libraryReleaseTag": "v42-20261206004418", "components": [{"type": "semantic-model", "size": 3}]},
               "B": {"libraryReleaseTag": "v43-20261207000000", "components": [{"type": "semantic-vectors", "size": 9}]}}
    for key, value in content.items():
        (work / f"content-{key}.json").write_text(json.dumps(value))

    def plan(label, content_key):
        done = run([*publisher, "plan", *common, "--out", work / "plan.json", *(["--content", work / f"content-{content_key}.json"] if content_key else [])],
                   env=env, label=f"ledger_publish.py plan ({label})")
        return json.loads(done.stdout.strip().splitlines()[-1])

    def publish(lifetime=None):
        run([*publisher, "publish", *common, "--plan", work / "plan.json", *(["--lifetime-days", str(lifetime)] if lifetime else [])],
            env=env, label="ledger_publish.py publish")

    say("\n== 1. first issuance (3-day lifetime so the next plan sees a renewal due) ==")
    assert plan("empty ledger", "A")["reason"] == "first"
    publish(lifetime=3)
    say("\n== 2. renewal: a new sequence, the same content ==")
    assert plan("renewal due", None)["reason"] == "renewal"
    publish()
    say("\n== 3. nothing to do while current and unchanged ==")
    assert plan("current", None)["issue"] is False
    say("\n== 4. content change ==")
    assert plan("new content", "B")["reason"] == "content"
    publish()

    releases = {r["tag_name"]: r for r in gh_json(f"repos/{args.ledger}/releases")}
    say("\nledger releases: " + ", ".join(f"{t} (immutable={r.get('immutable')}, draft={r['draft']})" for t, r in sorted(releases.items())))
    say("latest: " + gh_json(f"repos/{args.ledger}/releases/latest")["tag_name"])
    assert sorted(releases) == ["meta-1", "meta-2", "meta-3"], sorted(releases)

    say("\n== 5. Immutable: every attempt to change a published issuance must be refused ==")
    junk = work / "junk.txt"
    junk.write_text("x")
    must_fail(["gh", "release", "upload", "meta-3", junk, "--repo", args.ledger], "add an asset to a published release")
    replacement = work / lm.METADATA_NAME
    replacement.write_text("{}")
    must_fail(["gh", "release", "upload", "meta-3", replacement, "--clobber", "--repo", args.ledger], "replace the signed document")
    must_fail(["gh", "release", "delete-asset", "meta-3", lm.METADATA_NAME, "--yes", "--repo", args.ledger], "delete an asset")
    sha = gh_json(f"repos/{args.ledger}/git/ref/tags/meta-3")["object"]["sha"]
    other = gh_json(f"repos/{args.ledger}/git/ref/tags/meta-1")["object"]["sha"]
    # a real, different commit to move the tag to (a bogus object id would be refused for the wrong reason)
    moved_to = subprocess.run(["gh", "api", "-X", "PUT", f"repos/{args.ledger}/contents/proof-tag-move.txt", "-f", "message=proof commit",
                               "-f", "content=eA==", "--jq", ".commit.sha"], capture_output=True, text=True, check=True).stdout.strip()
    say(f"another commit on the default branch: {moved_to} (meta-3 points at {sha})")
    assert moved_to != sha
    must_fail(["gh", "api", "-X", "PATCH", f"repos/{args.ledger}/git/refs/tags/meta-3", "-f", f"sha={moved_to}", "-F", "force=true"], "move the tag")
    must_fail(["gh", "api", "-X", "DELETE", f"repos/{args.ledger}/git/refs/tags/meta-3"], "delete the tag")
    must_fail(["gh", "api", "-X", "POST", f"repos/{args.ledger}/git/refs", "-f", "ref=refs/tags/meta-3", "-f", f"sha={other}"], "recreate an existing sequence")
    after = {r["tag_name"]: r for r in gh_json(f"repos/{args.ledger}/releases")}
    for tag in ("meta-1", "meta-2", "meta-3"):
        assert sorted(a["name"] for a in after[tag]["assets"]) == sorted(lm.METADATA_NAME + s for s in ("", ".asc")) + [A.SIGNING_KEY_NAME], tag
    say("assets of meta-1..3 unchanged after the attempts")

    say("\n== 6. clients: fresh checkout verification, state, rollback, equivocation, offline ==")
    pinned = ["--fingerprint", primary]
    downloads = {}
    for tag in ("meta-1", "meta-2", "meta-3"):
        folder = work / "dl" / tag
        folder.mkdir(parents=True)
        run(["gh", "release", "download", tag, "--repo", args.ledger, "--dir", folder], label=f"gh release download {tag}")
        downloads[tag] = folder
    perm_dir = work / "perm-dl"
    perm_dir.mkdir()
    run(["gh", "release", "download", APP_TAG, "--repo", args.app, "--dir", perm_dir], label=f"gh release download {APP_TAG} (permanent)")
    state = work / "client-state.json"

    def verify(tag, *extra, check=True):
        folder = downloads[tag]
        return run([sys.executable, "-I", RELEASE / "library_metadata.py", "verify", "--document", folder / lm.METADATA_NAME,
                    "--key-file", folder / A.SIGNING_KEY_NAME, "--sums", perm_dir / A.SUMS_NAME,
                    "--sums-key-file", perm_dir / A.SIGNING_KEY_NAME, "--manifest", perm_dir / A.LEGACY_MANIFEST,
                    "--app-tag", APP_TAG, *pinned, "--state", state, *extra],
                   env=env, check=check, label=f"library_metadata.py verify {tag} {' '.join(map(str, extra))}")

    kinds = []
    for tag in ("meta-1", "meta-2", "meta-3"):
        kinds.append(json.loads(verify(tag).stdout)["kind"])
    assert kinds == ["first", "renewal", "update"], kinds
    say(f"accepted in order: {kinds}")
    rolled = verify("meta-1", check=False)
    assert rolled.returncode == 1 and json.loads(rolled.stdout)["code"] == "rollback"
    say("rollback to meta-1 after meta-3: rejected (rollback)")
    rolled = verify("meta-2", "--offline", check=False)
    assert json.loads(rolled.stdout)["code"] == "rollback"
    say("rollback is rejected offline too")
    # equivocation: a different document that carries sequence 3, signed with the same (test) key
    forged = work / "forged"
    forged.mkdir()
    (forged / lm.METADATA_NAME).write_bytes(lm.build_document(
        app_tag=APP_TAG, sums=(perm_dir / A.SUMS_NAME).read_bytes(), manifest=(perm_dir / A.LEGACY_MANIFEST).read_bytes(), sequence=3,
        issued_at=lm._parse_time(json.loads((downloads["meta-3"] / lm.METADATA_NAME).read_text())["issuedAt"]),
        library_release_tag="v44-20261208000000", components=[]))
    run([sys.executable, "-I", RELEASE / "library_metadata.py", "sign", forged / lm.METADATA_NAME], env=env, label="sign a forged document with sequence 3")
    shutil.copy(pub, forged / A.SIGNING_KEY_NAME)
    downloads["forged"] = forged
    equivocation = verify("forged", check=False)
    assert json.loads(equivocation.stdout)["code"] == "equivocation"
    say("a different document with sequence 3: rejected (equivocation)")
    say(f"stored state: {state.read_text().strip()[:400]}")

    say("\n== 7. offline: local files only, no gh on PATH, network unreachable ==")
    gpg_dir = str(Path(shutil.which("gpg")).parent)
    offline_env = dict(env, PATH=gpg_dir, HTTPS_PROXY="http://127.0.0.1:9", HTTP_PROXY="http://127.0.0.1:9", ALL_PROXY="http://127.0.0.1:9")
    done = run([sys.executable, "-I", RELEASE / "library_metadata.py", "verify", "--offline", "--document", downloads["meta-3"] / lm.METADATA_NAME,
                "--key-file", downloads["meta-3"] / A.SIGNING_KEY_NAME, "--sums", perm_dir / A.SUMS_NAME,
                "--sums-key-file", perm_dir / A.SIGNING_KEY_NAME, "--manifest", perm_dir / A.LEGACY_MANIFEST, "--app-tag", APP_TAG, *pinned],
               env=offline_env, label="library_metadata.py verify --offline (PATH=gpg only, proxies dead)")
    report = json.loads(done.stdout)
    assert report["freshness"] == "unverified-offline" and report["allowAutomaticUpdate"] is False
    say("offline verdict: authentic, freshness unverified-offline, automatic update not allowed")

    if args.probe_delete:
        say("\n== 8. probe: what can a writer do by deleting the newest release? ==")
        run(["gh", "release", "delete", "meta-3", "--repo", args.ledger, "--yes"], check=False, label="gh release delete meta-3")
        say("latest now: " + str((gh_json(f"repos/{args.ledger}/releases/latest") or {}).get("tag_name")))
        again = run(["gh", "release", "create", "meta-3", junk, "--repo", args.ledger, "--title", "reuse", "--notes", "x"], check=False,
                    label="gh release create meta-3 (reuse the tag after deleting the release)")
        say(f"  reuse of the deleted release's tag: {'ALLOWED' if again.returncode == 0 else 'refused'}")
    if args.transcript:
        Path(args.transcript).write_text("\n".join(TRANSCRIPT) + "\n", encoding="utf-8")
    say("\nPROOF COMPLETE")


if __name__ == "__main__":
    main()
