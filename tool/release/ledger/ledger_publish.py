#!/usr/bin/env python3
"""Publish immutable library metadata for an exact application/library pair."""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path
from urllib.parse import quote

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import library_metadata as lm
import library_release_routing as routing
from signing.release import assets as A, sums as S
from signing.release.cli import verify_release_folder
try:
    from . import sequence_counter
except ImportError:
    import sequence_counter

TAG_PREFIX = "meta-"
TAG_PATTERN = re.compile(r"meta-([1-9][0-9]{0,15})")
LEDGER_ASSETS = (lm.METADATA_NAME, lm.METADATA_NAME + ".asc", A.SIGNING_KEY_NAME)
PERMANENT_FILES = (A.SUMS_NAME, A.SUMS_NAME + ".asc", A.LEGACY_MANIFEST,
                   A.LEGACY_MANIFEST + ".asc", A.ASSETS_MANIFEST, A.ASSETS_MANIFEST + ".asc", A.SIGNING_KEY_NAME)
MAX_SCOPE_REFS = 512
MAX_GLOBAL_REFS = 10000
MAX_RELEASE_LOOKUPS = 64
MAX_API_BYTES = 1024 * 1024
DISCOVERY_SECONDS = 60


class TagExists(Exception):
    pass


class StalePlan(ValueError):
    pass


def predecessor(document):
    return None if document is None else {
        "sequence": document["sequence"], "documentDigest": lm.sha256_hex(lm.canonical(document))}


def source_snapshots(gh, content):
    releases = {}
    for component in content["components"]:
        for asset in component.get("assets", []):
            repo, tag = asset.get("repository"), asset.get("releaseTag")
            if (not isinstance(repo, str) or routing.REPOSITORY.fullmatch(repo) is None
                    or not repo.startswith("Otzaria/") or not isinstance(tag, str)
                    or lm.TAG.fullmatch(tag) is None or asset.get("kind") != "single"):
                raise ValueError("unsupported semantic asset source")
            key = (repo, tag)
            if key not in releases:
                release = gh.get(f"repos/{repo}/releases/tags/{quote(tag, safe='')}")
                _published(release, tag)
                rows = release.get("assets", [])
                if not isinstance(rows, list) or len({r.get("name") for r in rows}) != len(rows):
                    raise ValueError("ambiguous semantic asset inventory")
                releases[key] = {"repository": repo, "releaseTag": tag, "id": release["id"],
                    "body": release.get("body", ""),
                    "assets": sorted([{k: r.get(k) for k in ("id", "name", "size", "digest", "state", "browser_download_url")} for r in rows],
                                     key=lambda r: r["name"])}
            row = next((r for r in releases[key]["assets"] if r["name"] == asset.get("name")), None)
            if (row is None or row["size"] != asset.get("size") or row["state"] != "uploaded"
                    or row["digest"] != "sha256:" + str(asset.get("sha256", ""))):
                raise StalePlan("a semantic asset changed or disappeared; re-run content generation")
    return [releases[key] for key in sorted(releases)]


class Gh:
    """GitHub transport. Read-only planning never requires a signing secret."""

    def get(self, path, *, max_bytes=MAX_API_BYTES):
        result = subprocess.run(["gh", "api", "--include", path], capture_output=True, timeout=15)
        if result.returncode:
            if b"HTTP 404" in result.stderr:
                return None
            raise RuntimeError(f"GitHub read failed: {path}")
        raw = result.stdout.replace(b"\r\n", b"\n")
        headers, separator, body = raw.partition(b"\n\n")
        if not separator or len(body) > max_bytes or re.search(br"(?im)^link:", headers):
            raise ValueError("incomplete or oversized GitHub response")
        return json.loads(body)

    def create_tag(self, repo, tag, sha):
        done = subprocess.run(["gh", "api", "-X", "POST", f"repos/{repo}/git/refs", "-f",
                               f"ref=refs/tags/{tag}", "-f", f"sha={sha}"],
                              capture_output=True, text=True, timeout=30)
        if done.returncode:
            if "already exists" in done.stderr:
                raise TagExists(tag)
            raise RuntimeError(f"creating tag {tag} failed")

    def _write(self, path, data, method="POST"):
        return subprocess.run(["gh", "api", "-X", method, path, "--input", "-"],
                              input=json.dumps(data), capture_output=True, text=True, timeout=30)

    def create_commit(self, repo, message, tree, parent):
        result = self._write(f"repos/{repo}/git/commits", {"message": message, "tree": tree, "parents": [parent]})
        if result.returncode:
            raise RuntimeError("cannot create a sequence counter commit")
        sha = json.loads(result.stdout).get("sha")
        if not isinstance(sha, str) or routing.COMMIT.fullmatch(sha) is None:
            raise ValueError("invalid sequence commit response")
        return sha

    def create_counter(self, repo, name, sha):
        result = self._write(f"repos/{repo}/git/refs", {"ref": "refs/heads/" + name, "sha": sha})
        if result.returncode:
            raise RuntimeError("sequence cursor initialization raced; retry from its current state")

    def advance_counter(self, repo, name, sha):
        result = self._write(f"repos/{repo}/git/refs/heads/{name}", {"sha": sha, "force": False}, "PATCH")
        if result.returncode and not any(code in result.stderr for code in ("HTTP 422", "HTTP 409")):
            raise RuntimeError("cannot advance the sequence cursor")
        return result.returncode == 0

    def download(self, repo, tag, names, directory):
        command = ["gh", "release", "download", tag, "--repo", repo, "--dir", str(directory)]
        for name in names:
            command += ["--pattern", name]
        subprocess.run(command, check=True, timeout=60)

    def create_draft(self, repo, tag, title, notes, files):
        subprocess.run(["gh", "release", "create", tag, "--repo", repo, "--draft", "--verify-tag",
                        "--title", title, "--notes", notes, *map(str, files)], check=True, timeout=120)

    def publish(self, repo, tag):
        subprocess.run(["gh", "release", "edit", tag, "--repo", repo, "--draft=false", "--latest=false"],
                       check=True, timeout=30)


def _refs(gh, repo, prefix, limit=MAX_SCOPE_REFS):
    rows = gh.get(f"repos/{repo}/git/matching-refs/tags/{prefix}",
                  max_bytes=MAX_API_BYTES if limit == MAX_SCOPE_REFS else 8 * MAX_API_BYTES)
    if not isinstance(rows, list) or len(rows) >= limit:
        raise ValueError("incomplete or oversized ledger tag enumeration")
    result = []
    for row in rows:
        if not isinstance(row, dict) or not isinstance(row.get("ref"), str):
            raise ValueError("malformed ledger tag enumeration")
        tag = row["ref"].removeprefix("refs/tags/")
        if not row["ref"].startswith("refs/tags/") or not tag.startswith(prefix):
            raise ValueError("ledger tag enumeration escaped its scope")
        result.append(tag)
    if len(set(result)) != len(result):
        raise ValueError("duplicate ledger refs")
    return result


def tag_numbers(gh, repo):
    numbers = []
    for tag in _refs(gh, repo, TAG_PREFIX, MAX_GLOBAL_REFS):
        reservation = TAG_PATTERN.fullmatch(tag)
        scoped = lm.parse_issuance_tag(tag)
        if reservation:
            number = int(reservation.group(1))
            if number > lm.MAX_SEQUENCE:
                raise ValueError("ledger sequence exceeds the supported maximum")
            numbers.append(number)
        elif scoped:
            numbers.append(scoped[2])
        else:
            raise ValueError("unknown tag in the ledger namespace")
    return numbers


def scope_registry_prefix(app_tag):
    return "scope-" + lm.sha256_hex(lm._scope_tag(app_tag).encode("utf-8")) + "-"


def register_scope(gh, repo, app_tag, library_tag, sha, guard):
    tag = scope_registry_prefix(app_tag) + lm._scope_tag(library_tag)
    if gh.get(f"repos/{repo}/git/ref/tags/{quote(tag, safe='')}") is not None:
        return
    guard()
    try:
        gh.create_tag(repo, tag, sha)
    except TagExists:
        pass


def scoped_releases(gh, repo, app_tag, library_tag):
    start = time.monotonic()
    tags = _refs(gh, repo, lm.scope_prefix(app_tag, library_tag))
    numbers = {}
    for tag in tags:
        parsed = lm.parse_issuance_tag(tag)
        if parsed is None:
            raise ValueError("malformed scoped issuance tag")
        numbers[parsed[2]] = tag
    for count, number in enumerate(sorted(numbers, reverse=True)):
        if count >= MAX_RELEASE_LOOKUPS or time.monotonic() - start >= DISCOVERY_SECONDS:
            raise ValueError("ledger discovery budget exhausted")
        tag = numbers[number]
        release = gh.get(f"repos/{repo}/releases/tags/{quote(tag, safe='')}")
        if time.monotonic() - start >= DISCOVERY_SECONDS:
            raise ValueError("ledger discovery budget exhausted")
        if release is None or release.get("draft") is True:
            continue
        if (release.get("tag_name") != tag or release.get("draft") is not False
                or release.get("prerelease") is not False):
            raise ValueError("a scoped release is not a published stable issuance")
        yield release


def pins():
    from signing.cli import authorized
    from signing.common.keyring import load_keyring, revoked_subkeys
    return sorted(authorized("release-manifest")), revoked_subkeys(load_keyring(), "release-manifest")


def _published(release, app_tag):
    if (not isinstance(release, dict) or type(release.get("id")) is not int
            or release.get("tag_name") != app_tag or release.get("draft") is not False
            or release.get("prerelease") is not False):
        raise ValueError("application release identity or publication state changed")


def _asset_rows(release, names, *, exact=False):
    rows = release.get("assets")
    if not isinstance(rows, list) or len({r.get("name") for r in rows}) != len(rows):
        raise ValueError("invalid release asset inventory")
    selected = {r["name"]: r for r in rows if r.get("name") in names}
    if set(selected) != set(names) or (exact and len(rows) != len(names)):
        raise ValueError("release is not a well-formed issuance")
    for row in selected.values():
        if (row.get("state") != "uploaded" or type(row.get("size")) is not int
                or not 0 < row["size"] <= MAX_API_BYTES
                or not re.fullmatch(r"sha256:[0-9a-f]{64}", row.get("digest", ""))):
            raise ValueError("incomplete or oversized metadata asset")
    return selected


def _download(gh, repo, release, names, directory, *, exact=False):
    rows = _asset_rows(release, names, exact=exact)
    gh.download(repo, release["tag_name"], names, directory)
    for name, row in rows.items():
        path = directory / name
        if (not path.is_file() or path.is_symlink() or path.stat().st_size != row["size"]
                or lm.sha256_hex(path.read_bytes()) != row["digest"][7:]):
            raise ValueError("downloaded metadata differs from its published digest")


def fetch_permanent(gh, app_repo, app_tag, directory, *, pinned, revoked, entry=None):
    release = gh.get(f"repos/{app_repo}/releases/tags/{quote(app_tag, safe='')}")
    _published(release, app_tag)
    _download(gh, app_repo, release, PERMANENT_FILES, directory)
    problems = verify_release_folder(directory, pinned, revoked_subkeys=revoked)
    if problems:
        raise ValueError("cannot authenticate permanent metadata: " + "; ".join(problems))
    assets = json.loads((directory / A.ASSETS_MANIFEST).read_bytes())
    source = assets.get("sourceCommit")
    if (assets.get("releaseTag") != app_tag or assets.get("repository") != app_repo
            or not isinstance(source, str) or routing.COMMIT.fullmatch(source) is None):
        raise ValueError("permanent metadata belongs to another application release")
    ref = gh.get(f"repos/{app_repo}/git/ref/tags/{quote(app_tag, safe='')}")
    obj = ref.get("object", {}) if isinstance(ref, dict) else {}
    for _ in range(5):
        if obj.get("type") != "tag":
            break
        annotated = gh.get(f"repos/{app_repo}/git/tags/{obj['sha']}")
        obj = annotated.get("object", {})
    if obj.get("type") != "commit" or obj.get("sha") != source:
        raise ValueError("application tag no longer names its authenticated source commit")
    expected = S.parse_sums((directory / A.SUMS_NAME).read_text())
    actual = {r["name"]: (r.get("digest") or "").removeprefix("sha256:")
              for r in release["assets"] if r["name"] not in A.EXCLUDED_FROM_SUMS}
    if actual != expected:
        raise ValueError("application assets differ from signed checksums")
    manifest = json.loads((directory / A.LEGACY_MANIFEST).read_bytes())
    if manifest.get("releaseTag") != app_tag:
        raise ValueError("assistant manifest belongs to another application release")
    if entry is not None:
        routing.check_baseline(entry, sums=(directory / A.SUMS_NAME).read_bytes(),
                               manifest=(directory / A.LEGACY_MANIFEST).read_bytes(), source_commit=source)
    again = gh.get(f"repos/{app_repo}/releases/{release['id']}")
    _published(again, app_tag)
    if again["id"] != release["id"] or again["assets"] != release["assets"]:
        raise ValueError("application release changed during verification")
    return manifest, source


def verify_in(directory, permanent, app_tag, library_tag, *, now, pinned, revoked, offline):
    return lm.verify_files(document=directory / lm.METADATA_NAME, key_file=directory / A.SIGNING_KEY_NAME,
        sums=permanent / A.SUMS_NAME, sums_key_file=permanent / A.SIGNING_KEY_NAME,
        manifest=permanent / A.LEGACY_MANIFEST, app_tag=app_tag, library_tag=library_tag,
        pinned=pinned, now=now, offline=offline, revoked_subkeys=revoked)


def latest_verified(gh, repo, app_repo, *, app_tag, library_tag, now, pinned, revoked, work,
                    policy=None, permanent=None):
    entry = routing.require_ledger_writer(app_tag, repo, policy)
    release = next(scoped_releases(gh, repo, app_tag, library_tag), None)
    if release is None:
        return None, True
    directory = work / "latest"
    directory.mkdir()
    _download(gh, repo, release, LEDGER_ASSETS, directory, exact=True)
    document = lm.parse_document((directory / lm.METADATA_NAME).read_bytes())
    if permanent is None:
        permanent = work / "latest-permanent"
        permanent.mkdir()
        fetch_permanent(gh, app_repo, app_tag, permanent, pinned=pinned, revoked=revoked, entry=entry)
    try:
        verify_in(directory, permanent, app_tag, library_tag, now=now, pinned=pinned, revoked=revoked, offline=True)
    except lm.Rejected as error:
        raise ValueError(f"newest published ledger issuance does not verify: {error}") from error
    if release["tag_name"] != lm.issuance_tag(app_tag, library_tag, document["sequence"]):
        raise ValueError("release tag does not match the signed sequence and scope")
    return document, False


def plan(gh, repo, app_repo, *, app_tag, library_tag, content, now, pinned, revoked, policy=None):
    entry = routing.require_ledger_writer(app_tag, repo, policy)
    if content is not None and content.get("libraryReleaseTag") != library_tag:
        raise ValueError("content belongs to another library scope")
    with tempfile.TemporaryDirectory() as temporary:
        work = Path(temporary)
        permanent = work / "permanent"
        permanent.mkdir()
        fetch_permanent(gh, app_repo, app_tag, permanent, pinned=pinned, revoked=revoked, entry=entry)
        latest, empty = latest_verified(gh, repo, app_repo, app_tag=app_tag, library_tag=library_tag,
            now=now, pinned=pinned, revoked=revoked, work=work, policy=policy, permanent=permanent)
    result = {"issue": False, "reason": "no-content", "appTag": app_tag, "libraryTag": library_tag,
              "baseline": entry, "previous": predecessor(latest)}
    if content is None:
        if latest is None:
            return result
        content = {"libraryReleaseTag": library_tag, "components": latest["components"]}
    decision = lm.plan_issue(latest, lm.content_digest(library_tag, content["components"]), now, ledger_is_empty=empty)
    return {**result, "issue": decision.issue, "reason": decision.reason,
            "content": content if decision.issue else None,
            "sources": source_snapshots(gh, content) if decision.issue else []}


def publish(gh, repo, app_repo, *, app_tag, library_tag, content, now, pinned, revoked, sign, work,
            policy=None, lifetime=lm.DEFAULT_LIFETIME, expected_previous=..., expected_sources=...):
    decision = plan(gh, repo, app_repo, app_tag=app_tag, library_tag=library_tag, content=content,
                    now=now, pinned=pinned, revoked=revoked, policy=policy)
    if expected_previous is not ... and decision["previous"] != expected_previous:
        raise StalePlan("the predecessor changed; discard this plan and reconcile current content")
    if expected_sources is not ... and decision.get("sources") != expected_sources and decision["issue"]:
        raise StalePlan("semantic source releases changed; re-run content generation")
    if not decision["issue"]:
        return None
    if gh.get(f"repos/{repo}/immutable-releases") != {"enabled": True}:
        raise ValueError("the ledger must keep Immutable Releases enabled")
    permanent = work / "permanent"
    permanent.mkdir()
    fetch_permanent(gh, app_repo, app_tag, permanent, pinned=pinned, revoked=revoked, entry=decision["baseline"])
    guard = lambda: routing.require_ledger_writer(app_tag, repo, policy)
    sequence, sha = sequence_counter.allocate(
        gh, repo, legacy_numbers=lambda: tag_numbers(gh, repo), guard=guard, tag_exists=TagExists)
    register_scope(gh, repo, app_tag, library_tag, sha, guard)
    tag = lm.issuance_tag(app_tag, library_tag, sequence)
    routing.require_ledger_writer(app_tag, repo, policy)
    gh.create_tag(repo, tag, sha)
    out = work / "issuance"
    out.mkdir()
    data = lm.build_document(app_tag=app_tag, sums=(permanent / A.SUMS_NAME).read_bytes(),
        manifest=(permanent / A.LEGACY_MANIFEST).read_bytes(), sequence=sequence, issued_at=now,
        library_release_tag=library_tag, components=decision["content"]["components"], lifetime=lifetime)
    document = out / lm.METADATA_NAME
    document.write_bytes(data)
    sign(document, lm._parse_time(json.loads(data)["notAfter"]))
    key = out / A.SIGNING_KEY_NAME
    key.write_bytes((work / "signing-key.asc").read_bytes())
    verdict = verify_in(out, permanent, app_tag, library_tag, now=now, pinned=pinned, revoked=revoked, offline=False)
    if verdict.result != "accepted" or not verdict.allow_automatic_update:
        raise RuntimeError("new metadata does not satisfy the client acceptance contract")
    routing.require_ledger_writer(app_tag, repo, policy)
    gh.create_draft(repo, tag, f"Library metadata {sequence}", f"{app_tag} / {library_tag}",
                    [document, Path(str(document) + ".asc"), key])
    with tempfile.TemporaryDirectory() as temporary:
        current, _ = latest_verified(gh, repo, app_repo, app_tag=app_tag, library_tag=library_tag,
            now=now, pinned=pinned, revoked=revoked, policy=policy, work=Path(temporary), permanent=permanent)
    if predecessor(current) != decision["previous"]:
        raise StalePlan("the predecessor changed while signing; this draft must not be published")
    confirmation = work / "confirm-permanent"
    confirmation.mkdir()
    fetch_permanent(gh, app_repo, app_tag, confirmation, pinned=pinned, revoked=revoked, entry=decision["baseline"])
    if source_snapshots(gh, decision["content"]) != decision["sources"]:
        raise StalePlan("semantic source releases changed while signing; this draft must not be published")
    routing.require_ledger_writer(app_tag, repo, policy)
    if gh.get(f"repos/{repo}/immutable-releases") != {"enabled": True}:
        raise ValueError("the ledger must keep Immutable Releases enabled")
    gh.publish(repo, tag)
    published = gh.get(f"repos/{repo}/releases/tags/{tag}")
    _published(published, tag)
    if published.get("immutable") is not True:
        raise ValueError("GitHub did not confirm an immutable published issuance")
    return tag


def require_drained_publishers(gh, repo):
    writers = {"build-and-announce.yml", "library-release-sync.yml", "library-ledger.yml", "ledger-publish.yml"}
    for status in ("queued", "in_progress", "waiting", "pending", "requested"):
        result = gh.get(f"repos/{repo}/actions/runs?status={status}&per_page=100")
        if (not isinstance(result, dict) or type(result.get("total_count")) is not int
                or result["total_count"] >= 100 or not isinstance(result.get("workflow_runs"), list)):
            raise ValueError("cannot prove the publication queue is drained")
        if any(Path(run.get("path", "")).name in writers for run in result["workflow_runs"]):
            raise ValueError("drain all old publication and reconciliation runs before enrollment")


def enroll(gh, app_repo, app_tag, repo, *, policy, pinned, revoked):
    if app_tag in policy["applications"]:
        raise ValueError("application is already enrolled")
    if policy["ledgerRepository"] and policy["ledgerRepository"] != repo:
        raise ValueError("cannot change the registered ledger repository")
    for repository in (app_repo, repo):
        require_drained_publishers(gh, repository)
    if gh.get(f"repos/{repo}/immutable-releases") != {"enabled": True}:
        raise ValueError("enable Immutable Releases in the ledger before enrollment")
    with tempfile.TemporaryDirectory() as temporary:
        folder = Path(temporary)
        manifest, sha = fetch_permanent(gh, app_repo, app_tag, folder, pinned=pinned, revoked=revoked)
        from library_index_append import capable_installers
        if capable_installers(manifest) and not any(c.get("id") == "library-index" for c in manifest.get("components", [])):
            raise ValueError("finish the deferred library index before enrollment")
        entry = {"sourceCommit": sha, "appSha256sumsDigest": lm.sha256_hex((folder / A.SUMS_NAME).read_bytes()),
                 "permanentManifestDigest": lm.sha256_hex((folder / A.LEGACY_MANIFEST).read_bytes())}
        from ledger_sync import target_catalog
        target_catalog(gh, app_repo, sha)
    result = {**policy, "ledgerRepository": repo, "applications": {**policy["applications"], app_tag: entry}}
    routing.parse_policy(json.dumps(result).encode())
    routing.check_progress(policy, result)
    for repository in (app_repo, repo):
        require_drained_publishers(gh, repository)
    return result


def _now():
    return datetime.now(timezone.utc).replace(microsecond=0)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--policy", type=Path, default=routing.POLICY)
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("plan", "publish", "enroll-plan"):
        p = sub.add_parser(name)
        p.add_argument("--repo", required=True)
        p.add_argument("--app-repo", default=lm.REPOSITORY)
        p.add_argument("--app-tag", required=True)
        if name != "enroll-plan":
            p.add_argument("--library-tag", required=True)
        if name == "plan":
            p.add_argument("--content", type=Path)
        if name != "publish":
            p.add_argument("--out", type=Path, required=True)
    sub.choices["publish"].add_argument("--plan", type=Path, required=True)
    sub.choices["publish"].add_argument("--lifetime-days", type=int, default=14)
    args = parser.parse_args(argv)
    policy = routing.load_policy(args.policy)
    gh, now = Gh(), _now()
    pinned, revoked = pins()
    if args.command == "enroll-plan":
        result = enroll(gh, args.app_repo, args.app_tag, args.repo, policy=policy, pinned=pinned, revoked=revoked)
    elif args.command == "plan":
        content = json.loads(args.content.read_bytes()) if args.content else None
        result = plan(gh, args.repo, args.app_repo, app_tag=args.app_tag, library_tag=args.library_tag,
                      content=content, now=now, pinned=pinned, revoked=revoked, policy=policy)
    else:
        decided = json.loads(args.plan.read_bytes())
        if (decided.get("appTag") != args.app_tag or decided.get("libraryTag") != args.library_tag
                or decided.get("baseline") != routing.require_ledger_writer(args.app_tag, args.repo, policy)):
            raise ValueError("publication plan does not match its scope and current ownership")
        if not decided.get("issue"):
            print("nothing to publish")
            return 0
        current = plan(gh, args.repo, args.app_repo, app_tag=args.app_tag, library_tag=args.library_tag,
                       content=decided["content"], now=now, pinned=pinned, revoked=revoked, policy=policy)
        if "previous" not in decided or current["previous"] != decided["previous"]:
            raise StalePlan("the predecessor changed; re-run public reconciliation")
        if current["issue"] and current["sources"] != decided.get("sources"):
            raise StalePlan("semantic source releases changed; re-run public content generation")
        if not current["issue"]:
            print("nothing to publish")
            return 0
        from signing.providers.openpgp import OpenPgpProvider
        secret = os.environ.get("RELEASE_GPG_PRIVATE_SUBKEY", "")
        if not secret.strip():
            raise ValueError("RELEASE_GPG_PRIVATE_SUBKEY is not set")
        def sign(path, not_after):
            provider = OpenPgpProvider({"authorizedFingerprints": pinned, "revokedSubkeys": sorted(revoked),
                "secretKey": secret, "passphrase": os.environ.get("RELEASE_GPG_PASSPHRASE", "")})
            try:
                lm.sign_document(path, provider, not_after=not_after)
            finally:
                provider.cleanup()
        public_key = Path(os.environ["LEDGER_PUBLIC_KEY_FILE"])
        with tempfile.TemporaryDirectory() as temporary:
            work = Path(temporary)
            shutil.copyfile(public_key, work / "signing-key.asc")
            tag = publish(gh, args.repo, args.app_repo, app_tag=args.app_tag, library_tag=args.library_tag,
                content=current["content"], now=now, pinned=pinned, revoked=revoked, sign=sign, work=work,
                policy=policy, lifetime=timedelta(days=args.lifetime_days), expected_previous=decided["previous"],
                expected_sources=decided["sources"])
        print(f"published {tag}" if tag else "nothing to publish")
        return 0
    args.out.write_text(json.dumps(result, sort_keys=True, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({k: v for k, v in result.items() if k != "content"}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
