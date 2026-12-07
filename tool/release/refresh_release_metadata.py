"""Publish changed assistant metadata, preserving the release's signatures and checksums."""
import hashlib
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from library_release_trust import release_is_signed
from signing.common.keyring import load_keyring, revoked_subkeys
from signing.release import assets, sums
from signing.release.cli import _authorized_release_fingerprints
from signing.providers.openpgp import OpenPgpProvider

MANIFEST = assets.LEGACY_MANIFEST
UPLOADED_LIST = "refresh-uploaded.txt"


def local_asset(path):
    return assets.Asset(path.name, path.stat().st_size, hashlib.sha256(path.read_bytes()).hexdigest())


def records(release):
    return assets.parse_record([
        {"name": a["name"], "size": a["size"], "sha256": (a.get("digest") or "").removeprefix("sha256:")}
        for a in release["assets"]], "GitHub release assets")


def prepare(release, work, *, provider=None):
    work = Path(work)
    manifest = work / MANIFEST
    original = work / (MANIFEST + ".original")
    signed = release_is_signed(release)
    if manifest.read_bytes() == original.read_bytes():
        return []
    current = {a.name: a for a in records(release)}
    if current[MANIFEST].sha256 != hashlib.sha256(original.read_bytes()).hexdigest():
        raise ValueError("the original manifest does not match GitHub's digest")
    if release.get('tag_name') and json.loads(original.read_text()).get('releaseTag') != release['tag_name']:
        raise ValueError('the assistant manifest belongs to another application release')
    current[MANIFEST] = local_asset(manifest)
    uploads = [manifest]
    if not signed:
        return uploads
    if provider is None:
        raise ValueError("a signed release requires its authorized signing key")
    # Verify the old metadata before replacing any published bytes.
    shutil.copyfile(work / (MANIFEST + ".asc"), Path(str(original) + ".asc"))
    provider.verify(original)
    provider.verify(work / assets.ASSETS_MANIFEST)
    provider.verify(work / assets.SUMS_NAME)
    authenticated = sums.parse_sums((work / assets.SUMS_NAME).read_text())
    if authenticated.keys() != current.keys() - assets.EXCLUDED_FROM_SUMS:
        raise ValueError("the signed checksum set differs from GitHub")
    for name, digest in authenticated.items():
        actual = hashlib.sha256(original.read_bytes()).hexdigest() if name == MANIFEST else current[name].sha256
        if actual != digest:
            raise ValueError(f"signed checksum {name} differs from GitHub")
    provider.sign(manifest)
    uploads.append(work / (MANIFEST + ".asc"))
    current[uploads[-1].name] = local_asset(uploads[-1])
    detailed = work / assets.ASSETS_MANIFEST
    document = json.loads(detailed.read_text())
    if release.get('tag_name') and (document.get('repository') != 'Otzaria/otzaria' or document.get('releaseTag') != release['tag_name']):
        raise ValueError('the signed assets manifest belongs to another application release')
    expected = {row["name"]: row for row in document["assets"]}
    for name, row in expected.items():
        if name not in {MANIFEST, MANIFEST + ".asc"} and (
                name not in current or row["sha256"] != current[name].sha256 or row["size"] != current[name].size):
            raise ValueError(f"signed asset {name} differs from GitHub")
    document["assets"] = json.loads(sums.build_assets_manifest(
        current.values(), repository=document["repository"], release_tag=document["releaseTag"],
        source_commit=document["sourceCommit"], trigger_commit=document["triggerCommit"],
        workflow_run_id=document["workflowRunId"], workflow_ref=document["workflowRef"],
        signing_policy=document["signingPolicy"]))["assets"]
    detailed.write_text(json.dumps(document, indent=2, ensure_ascii=False, sort_keys=True) + "\n")
    provider.sign(detailed)
    uploads += [detailed, work / (detailed.name + ".asc")]
    for path in uploads:
        current[path.name] = local_asset(path)
    checksum_file = work / assets.SUMS_NAME
    checksum_file.write_text(sums.build_sums(current.values()))
    provider.sign(checksum_file)
    return uploads + [checksum_file, work / assets.SUMS_SIGNATURE]


def main():
    release_file, directory = map(Path, sys.argv[1:])
    release = json.loads(release_file.read_text())
    signed = release_is_signed(release)
    if (directory / MANIFEST).read_bytes() == (directory / (MANIFEST + ".original")).read_bytes():
        print("The assistant manifest is already current")
        return
    provider = None
    try:
        if signed:
            provider = OpenPgpProvider({
                "authorizedFingerprints": sorted(_authorized_release_fingerprints()),
                "revokedSubkeys": sorted(revoked_subkeys(load_keyring(), "release-manifest")),
                "secretKey": os.environ.get("RELEASE_GPG_PRIVATE_SUBKEY", ""),
                "passphrase": os.environ.get("RELEASE_GPG_PASSPHRASE", ""),
            })
            provider.initialize()
        uploads = prepare(release, directory, provider=provider)
        if not uploads:
            print("The assistant manifest is already current")
            return
        fresh = json.loads(subprocess.check_output(["gh", "api", f"repos/Otzaria/otzaria/releases/{release['id']}"], timeout=60))
        if records(fresh) != records(release):
            raise ValueError("release assets changed while preparing the refresh; retry")
        subprocess.run(["gh", "release", "upload", release["tag_name"], "--repo", "Otzaria/otzaria",
                        "--clobber", *map(str, uploads)], check=True, timeout=300)
        # what was replaced, so the workflow can attest exactly these files (their digests are new)
        (directory / UPLOADED_LIST).write_text("".join(f"{Path(u).name}\n" for u in uploads), encoding="utf-8", newline="\n")
    finally:
        if provider is not None:
            provider.cleanup()


if __name__ == "__main__":
    main()
