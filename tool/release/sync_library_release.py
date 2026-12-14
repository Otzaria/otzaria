"""Reconcile Latest, including old tags and publication with GITHUB_TOKEN."""
import json
import os
import re
import subprocess
from pathlib import Path
from urllib.parse import quote

from dispatch_library_index import api, released_commit
from library_release_recovery import LEGACY, RECOVERABLE, UntrustedRelease, authenticated_release, signing_class
from library_index_append import RECEIPT, capable_installers, index_for_release, recoverable_manifest
from library_release_routing import owner

APP = "Otzaria/otzaria"
LIBRARY = "Otzaria/SeforimLibrary"
ACTIVE = {"queued", "in_progress", "waiting", "pending", "requested"}


class GitHub:
    def environment(self, repository):
        env = dict(os.environ)
        token = env.get('SEFORIM_LIBRARY_DISPATCH_TOKEN')
        if repository == LIBRARY and token:
            env['GH_TOKEN'] = token
        return env

    def get(self, path, missing=False):
        repository = '/'.join(path.split('/')[1:3])
        result = subprocess.run(["gh", "api", path], capture_output=True, text=True, timeout=60,
                                env=self.environment(repository))
        if result.returncode:
            if missing and "HTTP 404" in result.stderr:
                return None
            raise RuntimeError(result.stderr.strip())
        return json.loads(result.stdout)

    def asset(self, tag, name, repo):
        raw = subprocess.check_output(["gh", "release", "download", tag, "--repo", repo,
                                       "--pattern", name, "--output", "-"], timeout=60, env=self.environment(repo))
        return json.loads(raw)

    def busy(self, workflow):
        runs = self.get(f"repos/{LIBRARY}/actions/workflows/{workflow}/runs?per_page=100")
        return any(run["status"] in ACTIVE for run in runs["workflow_runs"])


def packaged_tag(manifest):
    tag = manifest.get("libraryReleaseTag")
    if tag:
        return tag
    tags = {c.get("compatibility", {}).get("libraryReleaseTag")
            for c in manifest.get("components", [])}
    tags.discard(None)
    if len(tags) > 1:
        raise ValueError("the application manifest names multiple database releases")
    return next(iter(tags), None)


def vectors_ready(gh, tag, provenance):
    models = provenance.get("semanticModels", {})
    required = provenance.get("requiredSemanticModels", ["meivin-qa491-onnx", "meivin-qa491-windows-onnx"])
    legacy = {"meivin-qa491-onnx": "vectors-qa491-",
              "meivin-qa491-windows-onnx": "vectors-qa491-windows-"}
    for family in required:
        prefix = models.get(family, {}).get("releasePrefix") or legacy.get(family)
        if not prefix:
            raise ValueError(f"no vector prefix recorded for {family}")
        release = gh.get(f"repos/{LIBRARY}/releases/tags/{prefix}{tag}", missing=True)
        if not release or release["draft"]:
            return False
        if not {"gates.json", "validation.json"} <= {a["name"] for a in release["assets"]}:
            return False
        manifests = [a["name"] for a in release["assets"] if a["name"].endswith('.manifest.json') and '.oxv.' not in a["name"]]
        if len(manifests) != 1:
            return False
        manifest = gh.asset(prefix + tag, manifests[0], LIBRARY)
        identity = manifest.get('identity', {})
        model = identity.get('model', {})
        expected = models.get(family, {})
        if (manifest.get('libraryReleaseTag') != tag
                or (expected.get('familyId') and model.get('family_id') != expected['familyId'])
                or (expected.get('chunkingIdentity') and str(model.get('chunking_identity')) != str(expected['chunkingIdentity']))
                or (provenance.get('lineTextVersion') and identity.get('text', {}).get('line_text_version') != provenance['lineTextVersion'])):
            return False
    return True


def reconcile(gh, *, read_token, dispatch_token, dispatch=api, legacy_tag='', legacy_app_tag=''):
    latest = gh.get(f"repos/{APP}/releases/latest")
    if owner(latest["tag_name"]) == "ledger":
        return {"app_tag": latest["tag_name"], "app_sha": "", "library_tag": "",
                "signed": "true", "state": "ledger-owned", "repair": "false", "refresh": "false",
                "index_append": "false", "append_pending": "false", "semantic_refresh": "false"}
    sha = released_commit(latest, token=read_token, repository=APP)
    state = LEGACY
    append_pending = False
    has_receipt = RECEIPT in {a["name"] for a in latest["assets"]}
    try:
        signed = signing_class(latest) != LEGACY
    except ValueError:
        if not has_receipt:
            raise
        signed = True
    if signed:
        try:
            state, manifest = authenticated_release(latest, sha)
        except ValueError:
            if not has_receipt:
                raise
            manifest = recoverable_manifest(latest, sha)
            append_pending = True
            state = RECOVERABLE
    elif any(a["name"] == "otzaria-release-manifest.json" for a in latest["assets"]):
        manifest = gh.asset(latest["tag_name"], "otzaria-release-manifest.json", APP)
    else:
        manifest = {}
    packaged = packaged_tag(manifest)
    result = {"app_tag": latest["tag_name"], "app_sha": sha, "library_tag": packaged or "",
              "signed": str(signed).lower(), "append_pending": str(append_pending).lower(),
              "state": state, "repair": str(state == RECOVERABLE and not append_pending).lower()}
    latest_db = packaged if append_pending else gh.get(f"repos/{LIBRARY}/releases/latest")["tag_name"]
    backfill = bool(legacy_tag)
    if legacy_tag:
        if legacy_app_tag != latest["tag_name"] or not re.fullmatch(r"v[0-9]+-[0-9]{14}", legacy_tag):
            raise ValueError("legacy backfill must name the exact Latest application and a database tag")
        if packaged and packaged != legacy_tag:
            raise ValueError("legacy backfill cannot change an already pinned database")
        packaged = legacy_tag
    semantic_refresh = backfill
    index_append = False
    has_index = any(c.get("id") == "library-index" for c in manifest.get("components", []))
    for tag in dict.fromkeys(filter(None, [latest_db, packaged])):
        release = gh.get(f"repos/{LIBRARY}/releases/tags/{tag}")
        names = {a["name"] for a in release["assets"]}
        provenance = gh.asset(tag, "otzaria-library-index.provenance.json", LIBRARY) \
            if "otzaria-library-index.provenance.json" in names else {}
        current = (provenance.get("libraryReleaseTag") == tag
                   and provenance.get("channel") == "released"
                   and index_for_release(provenance, latest, manifest, sha))
        if current and tag == packaged and capable_installers(manifest) and not has_index:
            if provenance.get("seforimDbZstSha256") != manifest.get("libraryDbSha256"):
                raise ValueError("index differs from the application's packaged database")
            if not signed:
                raise ValueError("deferred index publication requires a signed application release")
            index_append = True
        ready = current and vectors_ready(gh, tag, provenance)
        if ready:
            semantic_refresh |= tag == packaged
            continue
        if append_pending:
            continue
        workflow = "build-library-vectors.yml" if current else "build-library-index.yml"
        if gh.busy(workflow):
            print(f"{tag}: {workflow} already has active work")
            continue
        if not dispatch_token:
            raise ValueError("SEFORIM_LIBRARY_DISPATCH_TOKEN is required")
        dispatch(f"repos/{LIBRARY}/actions/workflows/build-library-index.yml/dispatches",
                 token=dispatch_token, method="POST",
                 data={"ref": "otzaria", "inputs": {"release_tag": tag, "otzaria_ref": latest["tag_name"]}})
        print(f"Dispatched released index and vector reconciliation: {tag} @ {latest['tag_name']}")
    return {**result, "library_tag": packaged or "",
            "refresh": str(semantic_refresh or index_append or append_pending).lower(),
            "index_append": str(index_append).lower(),
            "semantic_refresh": str(semantic_refresh).lower()}


def main():
    try:
        result = reconcile(GitHub(), read_token=os.getenv("GH_TOKEN", ""),
                           dispatch_token=os.getenv("SEFORIM_LIBRARY_DISPATCH_TOKEN", ""),
                           legacy_tag=os.getenv('LEGACY_LIBRARY_TAG', ''), legacy_app_tag=os.getenv('LEGACY_APP_TAG', ''))
    except UntrustedRelease as error:
        print(f"::error::{error}")
        raise SystemExit(1)
    print(json.dumps(result))
    if os.getenv("GITHUB_OUTPUT"):
        with Path(os.environ["GITHUB_OUTPUT"]).open("a") as out:
            out.writelines(f"{key}={value}\n" for key, value in result.items())


if __name__ == "__main__":
    main()
