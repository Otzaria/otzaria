"""Assign one metadata publisher to each exact application release."""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import re
import subprocess
from pathlib import Path

POLICY = Path(__file__).resolve().parent / "ledger" / "routing.json"
POLICY_REPO_PATH = "tool/release/ledger/routing.json"
MAX_POLICY_BYTES = 1024 * 1024
TAG = re.compile(r"[A-Za-z0-9._+-]{1,128}")
REPOSITORY = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,99}/[A-Za-z0-9][A-Za-z0-9_.-]{0,99}")
HASH = re.compile(r"[0-9a-f]{64}")
COMMIT = re.compile(r"[0-9a-f]{40}")
ENTRY_FIELDS = {"sourceCommit", "appSha256sumsDigest", "permanentManifestDigest"}


def empty_policy():
    return {"schemaVersion": 1, "ledgerRepository": "", "applications": {}}


def _object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate routing policy field")
        result[key] = value
    return result


def parse_policy(data: bytes):
    if len(data) > MAX_POLICY_BYTES:
        raise ValueError("routing policy is too large")
    value = json.loads(data.decode("utf-8"), object_pairs_hook=_object)
    if (not isinstance(value, dict) or set(value) != set(empty_policy())
            or type(value["schemaVersion"]) is not int or value["schemaVersion"] != 1
            or not isinstance(value["applications"], dict)
            or len(value["applications"]) > 256):
        raise ValueError("invalid routing policy")
    repo = value["ledgerRepository"]
    if not isinstance(repo, str) or (repo and not REPOSITORY.fullmatch(repo)):
        raise ValueError("invalid ledger repository")
    if value["applications"] and not repo:
        raise ValueError("ledger-owned applications need an exact ledger repository")
    for app_tag, entry in value["applications"].items():
        if (not isinstance(app_tag, str) or TAG.fullmatch(app_tag) is None
                or not isinstance(entry, dict) or set(entry) != ENTRY_FIELDS
                or not isinstance(entry["sourceCommit"], str) or COMMIT.fullmatch(entry["sourceCommit"]) is None
                or any(not isinstance(entry[key], str) or HASH.fullmatch(entry[key]) is None
                       for key in ENTRY_FIELDS - {"sourceCommit"})):
            raise ValueError("invalid application routing entry")
    return value


def load_policy(path=None):
    return parse_policy(Path(path or POLICY).read_bytes())


def current_policy(local):
    if os.environ.get("SIGNING_ENVIRONMENT") == "test":
        return local
    if os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("GITHUB_REPOSITORY") != "Otzaria/otzaria":
        return local
    result = subprocess.run(["gh", "api", f"repos/Otzaria/otzaria/contents/{POLICY_REPO_PATH}?ref=dev"],
                            capture_output=True, timeout=15)
    if result.returncode or len(result.stdout) > 2 * MAX_POLICY_BYTES:
        raise ValueError("cannot authenticate the current protected routing policy")
    response = json.loads(result.stdout)
    if (response.get("type") != "file" or response.get("encoding") != "base64"
            or type(response.get("size")) is not int or not 0 < response["size"] <= MAX_POLICY_BYTES):
        raise ValueError("invalid protected routing response")
    data = base64.b64decode(response["content"].replace("\n", ""), validate=True)
    if len(data) != response["size"]:
        raise ValueError("protected routing response was truncated")
    effective = parse_policy(data)
    check_progress(local, effective)
    return effective


def owner(app_tag, policy=None):
    current = current_policy(load_policy() if policy is None else policy)
    return "ledger" if app_tag in current["applications"] else "legacy"


def require_legacy_writer(app_tag, policy=None):
    if owner(app_tag, policy) != "legacy":
        raise ValueError(f"{app_tag} belongs to the ledger publisher; its permanent metadata is frozen")


def require_ledger_writer(app_tag, repository, policy=None):
    local = load_policy() if policy is None else policy
    current = current_policy(local)
    if app_tag not in current["applications"] or current["ledgerRepository"] != repository:
        raise ValueError(f"{app_tag} is not assigned to this ledger publisher")
    if local["applications"].get(app_tag) != current["applications"][app_tag]:
        raise ValueError("the checked-out routing policy is stale; re-plan from current dev")
    return current["applications"][app_tag]


def check_baseline(entry, *, sums, manifest, source_commit=None):
    if source_commit is not None and source_commit != entry["sourceCommit"]:
        raise ValueError("the application tag no longer resolves to its enrolled source commit")
    for key, data in (("appSha256sumsDigest", sums), ("permanentManifestDigest", manifest)):
        if hashlib.sha256(data).hexdigest() != entry[key]:
            raise ValueError("the enrolled permanent metadata changed; refusing publication")


def check_progress(previous, current):
    if previous["applications"] and previous["ledgerRepository"] != current["ledgerRepository"]:
        raise ValueError("the repository of an existing ledger assignment cannot change")
    for app_tag, entry in previous["applications"].items():
        if current["applications"].get(app_tag) != entry:
            raise ValueError(f"the ledger assignment and permanent binding of {app_tag} cannot be removed or changed")


def from_git(ref):
    if COMMIT.fullmatch(ref) is None:
        raise ValueError("the routing comparison base must be a full commit SHA")
    root = Path(__file__).resolve().parents[2]
    subprocess.run(["git", "cat-file", "-e", ref], cwd=root, check=True, capture_output=True, timeout=15)
    result = subprocess.run(["git", "show", f"{ref}:{POLICY_REPO_PATH}"], cwd=root,
                            capture_output=True, timeout=15)
    if result.returncode:
        if b"does not exist in" in result.stderr or b"exists on disk, but not in" in result.stderr:
            return empty_policy()
        raise ValueError("cannot read the previous routing policy")
    return parse_policy(result.stdout)


def activation_preflight(policy, floor):
    if type(floor) is not int or floor <= 0:
        raise ValueError("ledger consumption requires a positive verified sequence floor")
    if not policy["ledgerRepository"] or not policy["applications"]:
        raise ValueError("ledger consumption requires a configured and enrolled ledger")
    if policy["ledgerRepository"] != "Otzaria/otzaria-library-metadata":
        raise ValueError("the production ledger repository differs from the compiled client destination")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
        epilog="Applications absent from routing.json keep the legacy publisher. Enroll only a fully "
               "verified release after its deferred index and metadata repair finish. Enrollment pins "
               "the source commit and permanent document hashes and cannot be rolled back. The "
               "OTZARIA_LIBRARY_METADATA workflow variable controls issuance, never ownership.")
    parser.add_argument("--policy", type=Path, default=POLICY)
    parser.add_argument("--base-ref")
    parser.add_argument("--activation", action="store_true")
    args = parser.parse_args(argv)
    current = load_policy(args.policy)
    if args.activation:
        from set_library_metadata_floor import read_source, check
        if not check():
            raise ValueError("the generated sequence floor differs from its source")
        activation_preflight(current, read_source())
    if args.base_ref:
        check_progress(from_git(args.base_ref), current)
    print(f"routing policy: {len(current['applications'])} ledger-owned application releases")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
