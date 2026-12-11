#!/usr/bin/env python3
"""Plans and publishes `meta-<sequence>` releases of the library metadata ledger repository.

    ledger_publish.py plan    --repo L --app-repo A [--app-tag T] [--content FILE] --out plan.json
    ledger_publish.py publish --repo L --app-repo A --plan plan.json [--content FILE]

`plan` needs no key and no write access: it verifies the ledger's latest issuance and decides whether a new
one is needed (new content, or less than 5 days of validity left). `publish` allocates the sequence by
CREATING THE TAG `meta-<N>` (it fails if the tag exists, so two runs can never sign the same sequence), builds
and signs the document, verifies it exactly as a client would, and only then publishes the release: a draft
with the three assets, then published, which Immutable Releases lock. Nothing is ever replaced or deleted.

Needs the `gh` CLI, a token with `contents: write` on the ledger repository (publish only) and, for publish,
RELEASE_GPG_PRIVATE_SUBKEY / RELEASE_GPG_PASSPHRASE. Tools come from a pinned checkout of the application
repository (see README.md); test keys are used with SIGNING_ENVIRONMENT=test.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import library_metadata as lm
from signing.release import assets as A

TAG_PREFIX = "meta-"
TAG_PATTERN = re.compile(r"meta-([1-9][0-9]{0,15})")
LEDGER_ASSETS = (lm.METADATA_NAME, lm.METADATA_NAME + ".asc", A.SIGNING_KEY_NAME)
PERMANENT_FILES = (A.SUMS_NAME, A.SUMS_NAME + ".asc", A.LEGACY_MANIFEST, A.SIGNING_KEY_NAME)
ALLOCATION_ATTEMPTS = 5


class TagExists(Exception):
    pass


class Superseded(Exception):
    """A higher sequence was published while this one was being prepared; this one must not become Latest."""


class Gh:
    """The only place that talks to GitHub. Tests replace it."""

    def get(self, path):
        done = subprocess.run(["gh", "api", path], capture_output=True, text=True, timeout=120)
        if done.returncode != 0:
            if "HTTP 404" in done.stderr or "Not Found" in done.stderr:
                return None
            raise RuntimeError(f"gh api {path} failed: {done.stderr.strip()}")
        return json.loads(done.stdout or "null")

    def create_tag(self, repo, tag, sha):
        done = subprocess.run(["gh", "api", "-X", "POST", f"repos/{repo}/git/refs", "-f", f"ref=refs/tags/{tag}", "-f", f"sha={sha}"],
                              capture_output=True, text=True, timeout=120)
        if done.returncode != 0:
            if "already exists" in done.stderr or "HTTP 422" in done.stderr:
                raise TagExists(tag)
            raise RuntimeError(f"creating tag {tag} failed: {done.stderr.strip()}")

    def download(self, repo, tag, names, directory):
        command = ["gh", "release", "download", tag, "--repo", repo, "--dir", str(directory)]
        for name in names:
            command += ["--pattern", name]
        subprocess.run(command, check=True, timeout=180)

    def create_draft(self, repo, tag, title, notes, files):
        subprocess.run(["gh", "release", "create", tag, "--repo", repo, "--draft", "--verify-tag", "--title", title,
                        "--notes", notes, *map(str, files)], check=True, timeout=300)

    def publish(self, repo, tag):
        subprocess.run(["gh", "release", "edit", tag, "--repo", repo, "--draft=false", "--latest"], check=True, timeout=120)

    def set_latest(self, repo, tag):
        subprocess.run(["gh", "release", "edit", tag, "--repo", repo, "--latest"], check=True, timeout=120)


def tag_numbers(gh, repo) -> list[int]:
    refs = gh.get(f"repos/{repo}/git/matching-refs/tags/{TAG_PREFIX}") or []
    return [int(m.group(1)) for r in refs if (m := TAG_PATTERN.fullmatch(r["ref"].removeprefix("refs/tags/")))]


def published_sequences(gh, repo) -> list[int]:
    """Sequences of the published (non-draft) issuances."""
    releases = gh.get(f"repos/{repo}/releases?per_page=100") or []
    return [int(m.group(1)) for r in releases if not r.get("draft") and (m := TAG_PATTERN.fullmatch(r.get("tag_name", "")))]


def pins():
    from signing.cli import authorized
    from signing.common.keyring import load_keyring, revoked_subkeys
    return sorted(authorized("release-manifest")), revoked_subkeys(load_keyring(), "release-manifest")


def fetch_permanent(gh, app_repo, app_tag, directory: Path) -> None:
    gh.download(app_repo, app_tag, PERMANENT_FILES, directory)
    missing = [n for n in PERMANENT_FILES if not (directory / n).is_file()]
    if missing:
        raise ValueError(f"release {app_tag} of {app_repo} lacks {', '.join(missing)}")


def verify_in(directory: Path, permanent: Path, app_tag: str, *, now, pinned, revoked, offline) -> lm.Verdict:
    return lm.verify_files(
        document=directory / lm.METADATA_NAME, key_file=directory / A.SIGNING_KEY_NAME, sums=permanent / A.SUMS_NAME,
        sums_key_file=permanent / A.SIGNING_KEY_NAME, manifest=permanent / A.LEGACY_MANIFEST, app_tag=app_tag,
        pinned=pinned, now=now, offline=offline, revoked_subkeys=revoked)


def latest_verified(gh, repo, app_repo, *, now, pinned, revoked, work: Path):
    """The ledger's latest issuance as a verified document, or (None, True) for an empty ledger.
    Authenticity only (offline=True): an expired latest is still the latest. Anything else is a loud failure."""
    release = gh.get(f"repos/{repo}/releases/latest")
    if release is None:
        return None, True
    names = sorted(a["name"] for a in release.get("assets", []))
    if names != sorted(LEDGER_ASSETS) or release.get("draft") or release.get("prerelease"):
        raise ValueError(f"the latest ledger release {release.get('tag_name')} is not a well-formed issuance")
    directory = work / "latest"
    directory.mkdir()
    gh.download(repo, release["tag_name"], LEDGER_ASSETS, directory)
    document = lm.parse_document((directory / lm.METADATA_NAME).read_bytes())
    permanent = work / "latest-permanent"
    permanent.mkdir()
    fetch_permanent(gh, app_repo, document["appReleaseTag"], permanent)
    try:
        verify_in(directory, permanent, document["appReleaseTag"], now=now, pinned=pinned, revoked=revoked, offline=True)
    except lm.Rejected as error:
        raise ValueError(f"the latest ledger release does not verify: {error}")
    if release["tag_name"] != f"{TAG_PREFIX}{document['sequence']}":
        raise ValueError("the latest release tag does not match the signed sequence")
    return document, False


def app_latest_tag(gh, app_repo) -> str:
    release = gh.get(f"repos/{app_repo}/releases/latest")
    if release is None or not release.get("tag_name"):
        raise ValueError(f"{app_repo} has no latest release")
    return release["tag_name"]


def publish_app_tag(decided: dict, given: str | None, latest) -> str | None:
    """The application tag a plan may be published for, or None when it no longer applies. A plan made for an
    explicit tag is final; one made for "the latest release" is published only while that is still the latest."""
    if given is not None and given != decided.get("appTag"):
        return None
    if decided.get("explicitAppTag"):
        return decided.get("appTag")
    return decided.get("appTag") if latest() == decided.get("appTag") else None


def plan(gh, repo, app_repo, *, app_tag, content, now, pinned, revoked) -> dict:
    with tempfile.TemporaryDirectory() as temporary:
        latest, empty = latest_verified(gh, repo, app_repo, now=now, pinned=pinned, revoked=revoked, work=Path(temporary))
    if content is None:
        if latest is None or latest["appReleaseTag"] != app_tag:
            return {"issue": False, "reason": "no-content", "appTag": app_tag}
        content = {"libraryReleaseTag": latest["libraryReleaseTag"], "components": latest["components"]}
    desired = lm.content_digest(content["libraryReleaseTag"], content["components"])
    if latest is not None and latest["appReleaseTag"] != app_tag:
        # a new application release starts its own document, whatever the old one's window says
        return {"issue": True, "reason": "new-application-release", "appTag": app_tag, "content": content}
    decision = lm.plan_issue(latest, desired, now, ledger_is_empty=empty)
    return {"issue": decision.issue, "reason": decision.reason, "appTag": app_tag, "content": content if decision.issue else None}


def publish(gh, repo, app_repo, *, app_tag, content, now, pinned, revoked, sign, work: Path,
            lifetime: timedelta = lm.DEFAULT_LIFETIME) -> str:
    """Returns the published tag. `sign(path, not_after)` signs the document."""
    permanent = work / "permanent"
    permanent.mkdir()
    fetch_permanent(gh, app_repo, app_tag, permanent)
    latest, empty = latest_verified(gh, repo, app_repo, now=now, pinned=pinned, revoked=revoked, work=work)
    latest_sequence = latest["sequence"] if latest else None
    default_branch = gh.get(f"repos/{repo}")["default_branch"]
    sha = gh.get(f"repos/{repo}/git/ref/heads/{default_branch}")["object"]["sha"]
    for _ in range(ALLOCATION_ATTEMPTS):
        sequence = lm.next_sequence(latest_sequence, tag_numbers(gh, repo))
        tag = f"{TAG_PREFIX}{sequence}"
        try:
            gh.create_tag(repo, tag, sha)
            break
        except TagExists:
            continue
    else:
        raise RuntimeError("could not allocate a sequence: the tag kept being taken")
    out = work / "issuance"
    out.mkdir()
    data = lm.build_document(app_tag=app_tag, sums=(permanent / A.SUMS_NAME).read_bytes(),
                             manifest=(permanent / A.LEGACY_MANIFEST).read_bytes(), sequence=sequence, issued_at=now,
                             library_release_tag=content["libraryReleaseTag"], components=content["components"], lifetime=lifetime)
    document = out / lm.METADATA_NAME
    document.write_bytes(data)
    sign(document, lm._parse_time(json.loads(data)["notAfter"]))
    key = out / A.SIGNING_KEY_NAME
    key.write_bytes((work / "signing-key.asc").read_bytes())
    verdict = verify_in(out, permanent, app_tag, now=now, pinned=pinned, revoked=revoked, offline=False)
    if verdict.result != "accepted" or not verdict.allow_automatic_update:
        raise RuntimeError("the freshly signed document does not verify as a client would see it")
    gh.create_draft(repo, tag, f"Library metadata {sequence}", f"sequence {sequence} for {app_tag} ({content['libraryReleaseTag']})",
                    [document, Path(str(document) + ".asc"), key])
    higher = [n for n in published_sequences(gh, repo) if n > sequence]
    if higher:
        raise Superseded(f"{tag} was not published: meta-{max(higher)} is already published and stays Latest")
    gh.publish(repo, tag)
    newest = max(published_sequences(gh, repo), default=sequence)
    if newest > sequence:
        # a competing issuance published between the check and our publish: Latest must be the highest sequence
        gh.set_latest(repo, f"{TAG_PREFIX}{newest}")
    return tag


def _content(path):
    return json.loads(Path(path).read_text(encoding="utf-8")) if path else None


def _now():
    return datetime.now(timezone.utc).replace(microsecond=0)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("plan", "publish"):
        p = sub.add_parser(name)
        p.add_argument("--repo", required=True)
        p.add_argument("--app-repo", default=lm.REPOSITORY)
        p.add_argument("--app-tag")
        p.add_argument("--content")
    sub.choices["plan"].add_argument("--out", required=True)
    sub.choices["publish"].add_argument("--plan", required=True)
    sub.choices["publish"].add_argument("--lifetime-days", type=int, default=14, help="validity window (at most 30)")
    args = parser.parse_args(argv)
    gh, now = Gh(), _now()
    pinned, revoked = pins()
    if args.command == "plan":
        app_tag = args.app_tag or app_latest_tag(gh, args.app_repo)
        result = plan(gh, args.repo, args.app_repo, app_tag=app_tag, content=_content(args.content), now=now, pinned=pinned, revoked=revoked)
        result["explicitAppTag"] = bool(args.app_tag)
        Path(args.out).write_text(json.dumps(result, sort_keys=True, indent=1) + "\n", encoding="utf-8")
        print(json.dumps({k: v for k, v in result.items() if k != "content"}))
        return 0
    decided = json.loads(Path(args.plan).read_text(encoding="utf-8"))
    app_tag = publish_app_tag(decided, args.app_tag, lambda: app_latest_tag(gh, args.app_repo)) if decided.get("issue") else None
    if app_tag is None:
        print("nothing to publish")
        return 0
    key = os.environ.get("RELEASE_GPG_PRIVATE_SUBKEY", "")
    if not key.strip():
        print("::error::RELEASE_GPG_PRIVATE_SUBKEY is not set", file=sys.stderr)
        return 1
    from signing.common.keyring import load_keyring, revoked_subkeys
    from signing.providers.openpgp import OpenPgpProvider
    import shutil

    def sign(path, not_after):
        provider = OpenPgpProvider({"authorizedFingerprints": pinned, "revokedSubkeys": sorted(revoked_subkeys(load_keyring(), "release-manifest")),
                                    "secretKey": key, "passphrase": os.environ.get("RELEASE_GPG_PASSPHRASE", "")})
        try:
            lm.sign_document(path, provider, not_after=not_after)
        finally:
            provider.cleanup()

    public_key = os.environ.get("LEDGER_PUBLIC_KEY_FILE", "")
    if not public_key or not Path(public_key).is_file():
        print("::error::LEDGER_PUBLIC_KEY_FILE must name the current otzaria-release-signing-key.asc", file=sys.stderr)
        return 1
    with tempfile.TemporaryDirectory() as temporary:
        shutil.copyfile(public_key, Path(temporary) / "signing-key.asc")
        tag = publish(gh, args.repo, args.app_repo, app_tag=app_tag, content=decided["content"], now=now, pinned=pinned,
                      revoked=revoked, sign=sign, work=Path(temporary), lifetime=timedelta(days=args.lifetime_days))
    print(f"published {tag}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
