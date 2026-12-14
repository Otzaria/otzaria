#!/usr/bin/env python3
"""Reconcile and renew every enrolled application without changing its permanent release."""
from __future__ import annotations

import argparse
import base64
import json
import os
import re
import subprocess
import tempfile
import time
from pathlib import Path
from urllib.parse import quote

import ledger_publish as lp
import library_metadata as lm
import library_release_routing as routing

LIBRARY_REPO = "Otzaria/SeforimLibrary"
CATALOG = "assets/semantic/catalog.json"
CATALOG_READER = "lib/semantic_search/models/semantic_model_catalog.dart"
MAX_SCOPES = 512
PLANNING_SECONDS = 30 * 60
ROOT = Path(__file__).resolve().parents[3]


def source_file(gh, app_repo, sha, path):
    value = gh.get(f"repos/{app_repo}/contents/{path}?ref={sha}")
    if (not isinstance(value, dict) or value.get("encoding") != "base64"
            or value.get("type") != "file" or type(value.get("size")) is not int
            or not 0 < value["size"] <= lp.MAX_API_BYTES):
        raise ValueError(f"target application lacks supported source data: {path}")
    raw = base64.b64decode(value["content"].replace("\n", ""), validate=True)
    if len(raw) != value["size"]:
        raise ValueError("source data size mismatch")
    return raw


def target_catalog(gh, app_repo, sha):
    raw = source_file(gh, app_repo, sha, CATALOG)
    reader = source_file(gh, app_repo, sha, CATALOG_READER).decode("utf-8")
    if re.search(r"json\[['\"]schemaVersion['\"]\]\s*!=\s*1\b", reader) is None:
        raise ValueError("target application has an unsupported catalog reader")
    catalog = json.loads(raw)
    if (not isinstance(catalog, dict) or type(catalog.get("schemaVersion")) is not int
            or catalog["schemaVersion"] != 1 or catalog.get("replaceLegacySelection") is not True
            or not isinstance(catalog.get("profiles"), list) or not 0 < len(catalog["profiles"]) <= 16):
        raise ValueError("unsupported target application catalog")
    preferred = next((p for p in catalog["profiles"] if p.get("id") == catalog.get("recommended")), None)
    if preferred is None or not isinstance(preferred.get("vectorReleasePrefix"), str):
        raise ValueError("target application has no supported preferred model")
    prefixes = []
    for profile in catalog["profiles"]:
        prefix = profile.get("vectorReleasePrefix")
        if not isinstance(prefix, str) or re.fullmatch(r"vectors-[A-Za-z0-9._+-]+-", prefix) is None:
            raise ValueError("invalid target vector release prefix")
        prefixes.append(prefix)
    return raw, prefixes


def scoped_libraries(gh, repo, app_repo, app_tag, *, now, pinned, revoked, policy):
    routing.require_ledger_writer(app_tag, repo, policy)
    prefix = lp.scope_registry_prefix(app_tag)
    return {lm._scope_tag(tag[len(prefix):]) for tag in lp._refs(gh, repo, prefix, MAX_SCOPES)}


def components_for(gh, *, library_tag, catalog, prefixes, work, run=subprocess.run):
    for prefix in prefixes:
        release_tag = prefix + library_tag
        release = gh.get(f"repos/{LIBRARY_REPO}/releases/tags/{quote(release_tag, safe='')}")
        if release is None or release.get("draft") is True:
            return None
        if release.get("prerelease") is not False or release.get("tag_name") != release_tag:
            raise ValueError("vectors are not a published stable release")
    catalog_path, output = work / "catalog.json", work / "components.json"
    catalog_path.write_bytes(catalog)
    run(["dart", "run", "tool/release/semantic_release_components.dart", "--strict", "--all-profiles",
         "--library-tag", library_tag, "--catalog", str(catalog_path), "--out", str(output)],
        cwd=ROOT, check=True, timeout=180)
    components = json.loads(output.read_bytes())
    if not isinstance(components, list) or not components:
        raise ValueError("published vectors yielded no compatible components")
    for component in components:
        if component.get("compatibility", {}).get("libraryReleaseTag") != library_tag:
            raise ValueError("semantic component belongs to another library")
    expected_profiles = {p["id"] for p in json.loads(catalog)["profiles"]}
    for platform in ("windows", "linux", "macos"):
        for kind in ("semantic-model", "semantic-vectors"):
            actual = [c.get("compatibility", {}).get("modelProfileId") for c in components
                      if c.get("platform") == platform and c.get("type") == kind]
            if set(actual) != expected_profiles or len(actual) != len(expected_profiles):
                raise ValueError("semantic output does not cover every selectable target profile")
    return {"libraryReleaseTag": library_tag, "components": components}


def plan_all(gh, *, policy, now, pinned, revoked, produce=components_for):
    started = time.monotonic()
    def budget():
        if time.monotonic() - started >= PLANNING_SECONDS:
            raise ValueError("public ledger planning exceeded its 30-minute budget; no partial plan will be signed")
    repo, app_repo = policy["ledgerRepository"], lm.REPOSITORY
    if not policy["applications"]:
        return {"schemaVersion": 1, "issue": False, "requests": [], "plans": []}
    latest = gh.get(f"repos/{LIBRARY_REPO}/releases/latest")
    if (not isinstance(latest, dict) or latest.get("draft") is not False
            or latest.get("prerelease") is not False
            or not re.fullmatch(r"v[0-9]+-[0-9]{14}", latest.get("tag_name", ""))):
        raise ValueError("latest database is not a published supported library")
    plans, requests, content_cache = [], [], {}
    for app_tag, entry in sorted(policy["applications"].items()):
        budget()
        with tempfile.TemporaryDirectory() as temporary:
            work = Path(temporary)
            permanent = work / "permanent"
            permanent.mkdir()
            manifest, _ = lp.fetch_permanent(gh, app_repo, app_tag, permanent,
                                             pinned=pinned, revoked=revoked, entry=entry)
            catalog, prefixes = target_catalog(gh, app_repo, entry["sourceCommit"])
            from sync_library_release import packaged_tag
            packaged = packaged_tag(manifest)
            if not packaged:
                raise ValueError("enrolled application has no packaged library tag")
            old = scoped_libraries(gh, repo, app_repo, app_tag, now=now,
                                  pinned=pinned, revoked=revoked, policy=policy)
            current = {packaged, latest["tag_name"]}
            for library_tag in [*sorted(current), *sorted(old - current)]:
                budget()
                cache_key = (lm.sha256_hex(catalog), library_tag)
                if cache_key not in content_cache:
                    content_cache[cache_key] = produce(
                        gh, library_tag=library_tag, catalog=catalog, prefixes=prefixes, work=work)
                content = content_cache[cache_key]
                budget()
                if content is None:
                    requests.append({"appTag": app_tag, "libraryTag": library_tag, "sourceCommit": entry["sourceCommit"]})
                    with tempfile.TemporaryDirectory() as verify_work:
                        lp.latest_verified(gh, repo, app_repo, app_tag=app_tag, library_tag=library_tag,
                            now=now, pinned=pinned, revoked=revoked, work=Path(verify_work),
                            policy=policy, permanent=permanent)
                    continue
                decided = lp.plan(gh, repo, app_repo, app_tag=app_tag, library_tag=library_tag, content=content,
                                  now=now, pinned=pinned, revoked=revoked, policy=policy)
                if decided["issue"]:
                    plans.append(decided)
    return {"schemaVersion": 1, "issue": bool(plans), "requests": requests, "plans": plans}


def dispatch_requests(data, *, policy):
    from sync_library_release import GitHub, LIBRARY
    from dispatch_library_index import api
    gh = GitHub()
    token = os.environ.get("SEFORIM_LIBRARY_DISPATCH_TOKEN", "")
    for request in data["requests"]:
        entry = routing.require_ledger_writer(request["appTag"], policy["ledgerRepository"], policy)
        if request["sourceCommit"] != entry["sourceCommit"]:
            raise ValueError("build request no longer matches the enrolled application")
        if not re.fullmatch(r"v[0-9]+-[0-9]{14}", request["libraryTag"]):
            raise ValueError("invalid requested library tag")
        if gh.busy("build-library-index.yml") or gh.busy("build-library-vectors.yml"):
            print("library production is already active; the next reconciliation will recheck")
            break
        if not token:
            raise ValueError("SEFORIM_LIBRARY_DISPATCH_TOKEN is required for missing vector data")
        api(f"repos/{LIBRARY}/actions/workflows/build-library-index.yml/dispatches", token=token, method="POST",
            data={"ref": "otzaria", "inputs": {"release_tag": request["libraryTag"], "otzaria_ref": request["appTag"]}})


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("plan", "publish", "dispatch"))
    parser.add_argument("--file", type=Path, required=True)
    parser.add_argument("--policy", type=Path, default=routing.POLICY)
    args = parser.parse_args(argv)
    policy = routing.load_policy(args.policy)
    if args.command == "plan":
        pinned, revoked = lp.pins()
        result = plan_all(lp.Gh(), policy=policy, now=lp._now(), pinned=pinned, revoked=revoked)
        args.file.write_text(json.dumps(result, sort_keys=True, indent=2) + "\n")
        if os.getenv("GITHUB_OUTPUT"):
            with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
                output.write(f"issue={str(result['issue']).lower()}\nrequests={str(bool(result['requests'])).lower()}\n")
        return 0
    data = json.loads(args.file.read_bytes())
    if args.command == "dispatch":
        dispatch_requests(data, policy=policy)
        return 0
    if not data["issue"]:
        return 0
    with tempfile.TemporaryDirectory() as temporary:
        for number, plan in enumerate(data["plans"]):
            path = Path(temporary) / f"plan-{number}.json"
            path.write_text(json.dumps(plan))
            lp.main(["--policy", str(args.policy), "publish", "--repo", policy["ledgerRepository"],
                     "--app-tag", plan["appTag"], "--library-tag", plan["libraryTag"], "--plan", str(path)])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
