"""Publish changed assistant metadata, preserving the release's signatures and checksums.

A refresh replaces up to six signed documents of a published release, one upload at a time. Each upload is
retried a bounded number of times and checked against GitHub's digest. An interrupted run leaves a mixed
release, and the next run repairs it from the previous trusted state: a document is only ever signed when
its bytes were already authenticated by a valid signature of the authorized key or by a digest listed in a
validly signed SHA256SUMS. Data that nothing authenticates is refused, never re-signed.
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from library_index_append import application_identity
from library_release_routing import require_legacy_writer
from library_release_recovery import (LEGACY, MANIFEST, PINNED_RELEASE_KEY, UPLOAD_ORDER, VOLATILE,
                                      authenticate, release_records, sha256_of, signing_class, uploaded_assets)
from library_release_trust import SIGNED_FILES, read_verified_manifest
from signing.common.keyring import load_keyring, revoked_subkeys
from signing.common.provider import SigningError  # noqa: F401  (re-exported for callers)
from signing.release import assets, sums
from signing.release.cli import _authorized_release_fingerprints
from signing.providers.openpgp import OpenPgpProvider

APP = "Otzaria/otzaria"
UPLOADED_LIST = "refresh-uploaded.txt"
ATTEMPTS = 3
RETRY_DELAY = 5
UPLOAD_TIMEOUT = 120
READ_TIMEOUT = 60


def local_asset(path):
    return assets.Asset(path.name, path.stat().st_size, hashlib.sha256(path.read_bytes()).hexdigest())


records = release_records


def retry(action, *, attempts=ATTEMPTS, delay=RETRY_DELAY, sleep=time.sleep):
    """Run `action` up to `attempts` times, pausing longer each time; the last error is raised."""
    for number in range(attempts):
        try:
            return action()
        except (subprocess.SubprocessError, OSError, ValueError, KeyError) as error:
            if number + 1 == attempts:
                raise
            print(f"attempt {number + 1}/{attempts} failed ({type(error).__name__}); retrying", file=sys.stderr)
            sleep(delay * 2 ** number)


class GitHub:
    """The only place that touches the published release; every call has a timeout."""

    def __init__(self, repository=APP, sleep=time.sleep):
        self.repository, self.sleep = repository, sleep

    def release(self, release_id):
        return json.loads(retry(lambda: subprocess.check_output(
            ["gh", "api", f"repos/{self.repository}/releases/{release_id}"], timeout=READ_TIMEOUT), sleep=self.sleep))

    def upload(self, tag, path):
        subprocess.run(["gh", "release", "upload", tag, "--repo", self.repository,
                        "--clobber", str(path)], check=True, timeout=UPLOAD_TIMEOUT)

    def download(self, tag, directory, names):
        names = tuple(names)
        command = ["gh", "release", "download", tag, "--repo", self.repository, "--dir", str(directory)]
        for name in names:
            command += ["--pattern", name]

        def download():
            for name in names:
                (Path(directory) / name).unlink(missing_ok=True)
            subprocess.run(command, check=True, timeout=READ_TIMEOUT)
        retry(download, sleep=self.sleep)


def _check_original(release, current, original):
    if current[MANIFEST].sha256 != sha256_of(original):
        raise ValueError("the original manifest does not match GitHub's digest")
    if release.get('tag_name') and json.loads(original.read_text()).get('releaseTag') != release['tag_name']:
        raise ValueError('the assistant manifest belongs to another application release')


def prepare(release, work, *, provider=None, repository=APP, dry_run=False):
    """Files to upload, in upload order. Empty when the release is already current and consistent.

    `dry_run` only decides whether a refresh is needed (nothing is signed or written), so it works
    without a secret key."""
    require_legacy_writer(release["tag_name"])
    work = Path(work)
    manifest = work / MANIFEST
    original = work / (MANIFEST + ".original")
    kind = signing_class(release)
    release = uploaded_assets(release)
    changed = manifest.read_bytes() != original.read_bytes()
    current = {a.name: a for a in records(release)}
    if kind == LEGACY:
        if not changed:
            return []
        _check_original(release, current, original)
        return [manifest]
    if provider is None:
        raise ValueError("a signed release requires its authorized signing key")

    detailed = work / assets.ASSETS_MANIFEST
    checksum_file = work / assets.SUMS_NAME
    original_signature = Path(str(original) + ".asc")
    original_signature.unlink(missing_ok=True)
    if (work / (MANIFEST + ".asc")).is_file():
        shutil.copyfile(work / (MANIFEST + ".asc"), original_signature)
    # Which published documents can be trusted as they are is decided by the same code the reconcile job uses.
    state = authenticate(release, work, original, provider, repository)
    if release.get('tag_name') and json.loads(original.read_text()).get('releaseTag') != release['tag_name']:
        raise ValueError('the assistant manifest belongs to another application release')
    current = dict(state.current)
    document = state.document

    def rebuild(assets_now):
        rebuilt = dict(document)
        rebuilt["assets"] = json.loads(sums.build_assets_manifest(
            assets_now, repository=document["repository"], release_tag=document["releaseTag"],
            source_commit=document["sourceCommit"], trigger_commit=document["triggerCommit"],
            workflow_run_id=document["workflowRunId"], workflow_ref=document["workflowRef"],
            signing_policy=document["signingPolicy"]))["assets"]
        return json.dumps(rebuilt, indent=2, ensure_ascii=False, sort_keys=True) + "\n"

    healthy = state.consistent_signer is not None
    if healthy:
        healthy = (rebuild(current.values()) == state.detailed_text
                   and sums.build_sums(current.values()) == state.sums_text)
    if not changed and healthy:
        return []
    if dry_run:
        return [manifest]

    signer = provider.get_signer_identity().fingerprint
    replaced = set()

    def remember(*paths):
        for path in paths:
            current[path.name] = local_asset(path)
            replaced.add(path.name)

    if changed or state.manifest_signer is None or state.manifest_signer.fingerprint != signer:
        provider.sign(manifest)
        remember(work / (MANIFEST + ".asc"))
        if changed:
            remember(manifest)
    text = rebuild(current.values())
    if text != state.detailed_text or state.assets_signer is None or state.assets_signer.fingerprint != signer:
        if text != state.detailed_text:
            detailed.write_bytes(text.encode())
            remember(detailed)
        provider.sign(detailed)
        remember(work / (detailed.name + ".asc"))
    text = sums.build_sums(current.values())
    if text != state.sums_text or state.sums_signer is None or state.sums_signer.fingerprint != signer:
        if text != state.sums_text:
            checksum_file.write_bytes(text.encode())
            remember(checksum_file)
        provider.sign(checksum_file)
        remember(work / assets.SUMS_SIGNATURE)
    return [work / name for name in UPLOAD_ORDER if name in replaced]


def current_release(release, gh):
    expected = application_identity(release)
    fresh = gh.release(release["id"])
    if application_identity(fresh) != expected:
        raise ValueError("published application release identity changed")
    return fresh


def verify_published(release, gh, source_commit):
    """Download what is published now and require every signed document to be consistent."""
    current_release(release, gh)
    with tempfile.TemporaryDirectory() as temporary:
        directory = Path(temporary)
        gh.download(release["tag_name"], directory, sorted(SIGNED_FILES))
        fresh = current_release(release, gh)
        try:
            read_verified_manifest(directory, fresh, source_commit)
        except (ValueError, SigningError) as error:
            raise RuntimeError("the release is not consistent after the refresh; the next run repairs it") from error


def confirm_upload(release, path, gh):
    expected = f"sha256:{sha256_of(path)}"

    def check():
        row = next((a for a in current_release(release, gh)["assets"] if a["name"] == path.name), None)
        if row is None or row.get("digest") != expected or row.get("state", "uploaded") != "uploaded":
            raise ValueError(f"{path.name} is not on GitHub with the uploaded digest")
    retry(check, sleep=gh.sleep)


def execute(release, directory, provider, gh):
    """Prepare and publish. Returns the uploaded paths."""
    require_legacy_writer(release["tag_name"])
    directory = Path(directory)
    uploads = prepare(release, directory, provider=provider, repository=gh.repository)
    if not uploads:
        return []
    if records(current_release(release, gh)) != records(release):
        raise ValueError("release assets changed while preparing the refresh; retry")
    listing = directory / UPLOADED_LIST
    listing.unlink(missing_ok=True)
    for path in uploads:
        def upload():
            require_legacy_writer(release["tag_name"])
            current_release(release, gh)
            try:
                gh.upload(release["tag_name"], path)
            except (subprocess.SubprocessError, OSError) as error:
                # An accepted upload can lose its response; confirm it before retrying a destructive clobber.
                try:
                    confirm_upload(release, path, gh)
                except (subprocess.SubprocessError, OSError, ValueError):
                    raise error
                return True
            return False
        if not retry(upload, sleep=gh.sleep):
            confirm_upload(release, path, gh)
        # recorded per file so the workflow attests exactly what reached the release, even after a failure
        with listing.open("a", encoding="utf-8", newline="\n") as out:
            out.write(f"{path.name}\n")
    if provider is not None:
        verify_published(release, gh, json.loads((directory / assets.ASSETS_MANIFEST).read_bytes())["sourceCommit"])
    return uploads


def _provider(signed, *, signing):
    if not signed:
        return None
    secret = os.environ.get("RELEASE_GPG_PRIVATE_SUBKEY", "") if signing else ""
    config = {
        "authorizedFingerprints": sorted(_authorized_release_fingerprints()),
        "revokedSubkeys": sorted(revoked_subkeys(load_keyring(), "release-manifest")),
        "publicKeyFile": str(PINNED_RELEASE_KEY),
        "secretKey": secret,
        "passphrase": os.environ.get("RELEASE_GPG_PASSPHRASE", "") if signing else "",
    }
    provider = OpenPgpProvider(config)
    provider.initialize()
    return provider


def main(argv=None):
    arguments = list(sys.argv[1:] if argv is None else argv)
    plan = "--plan" in arguments
    release_file, directory = map(Path, [a for a in arguments if a != "--plan"])
    release = json.loads(release_file.read_text())
    provider = _provider(signing_class(release) != LEGACY, signing=not plan)
    try:
        if plan:
            # Runs outside the signing environment: decides, without any key, whether a refresh is needed.
            needed = bool(prepare(release, directory, provider=provider, dry_run=True))
            print(f"refresh needed: {str(needed).lower()}")
            if os.getenv("GITHUB_OUTPUT"):
                with Path(os.environ["GITHUB_OUTPUT"]).open("a") as out:
                    out.write(f"needed={str(needed).lower()}\n")
            return
        if not execute(release, directory, provider, GitHub()):
            print("The assistant manifest is already current")
    finally:
        if provider is not None:
            provider.cleanup()


if __name__ == "__main__":
    main()
