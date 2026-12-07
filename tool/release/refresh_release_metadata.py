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
from library_release_trust import SIGNED_FILES, release_is_signed
from signing.common.keyring import load_keyring, revoked_subkeys
from signing.common.provider import SigningError
from signing.release import assets, sums
from signing.release.cli import _authorized_release_fingerprints
from signing.providers.openpgp import OpenPgpProvider

APP = "Otzaria/otzaria"
MANIFEST = assets.LEGACY_MANIFEST
UPLOADED_LIST = "refresh-uploaded.txt"
PINNED_RELEASE_KEY = Path(__file__).resolve().parents[1] / "signing" / "keys" / assets.SIGNING_KEY_NAME

# The documents a refresh may replace, in upload order. A detached signature goes up before its document, so
# an interruption leaves either a document whose old signature still matches, or a document and a signature
# that both come from this run (a signature the authorized key made is the proof that its bytes are ours).
UPLOAD_ORDER = (MANIFEST + ".asc", MANIFEST, assets.ASSETS_MANIFEST + ".asc", assets.ASSETS_MANIFEST,
                assets.SUMS_SIGNATURE, assets.SUMS_NAME)
VOLATILE = frozenset(UPLOAD_ORDER[:4])
ATTEMPTS = 3
RETRY_DELAY = 5
UPLOAD_TIMEOUT = 120
READ_TIMEOUT = 60


def local_asset(path):
    return assets.Asset(path.name, path.stat().st_size, hashlib.sha256(path.read_bytes()).hexdigest())


def records(release):
    return assets.parse_record([
        {"name": a["name"], "size": a["size"], "sha256": (a.get("digest") or "").removeprefix("sha256:")}
        for a in release["assets"]], "GitHub release assets")


def sha256_of(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def signature_ok(provider, path):
    try:
        provider.verify(path)
    except SigningError:
        return False
    return True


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
        retry(lambda: subprocess.run(["gh", "release", "upload", tag, "--repo", self.repository,
                                      "--clobber", str(path)], check=True, timeout=UPLOAD_TIMEOUT), sleep=self.sleep)

    def download(self, tag, directory, names):
        command = ["gh", "release", "download", tag, "--repo", self.repository, "--dir", str(directory)]
        for name in names:
            command += ["--pattern", name]
        retry(lambda: subprocess.run(command, check=True, timeout=READ_TIMEOUT), sleep=self.sleep)


def _check_original(release, current, original):
    if current[MANIFEST].sha256 != sha256_of(original):
        raise ValueError("the original manifest does not match GitHub's digest")
    if release.get('tag_name') and json.loads(original.read_text()).get('releaseTag') != release['tag_name']:
        raise ValueError('the assistant manifest belongs to another application release')


def prepare(release, work, *, provider=None, repository=APP, dry_run=False):
    """Files to upload, in upload order. Empty when the release is already current and consistent.

    `dry_run` only decides whether a refresh is needed (nothing is signed or written), so it works
    without a secret key."""
    work = Path(work)
    manifest = work / MANIFEST
    original = work / (MANIFEST + ".original")
    signed = release_is_signed(release)
    changed = manifest.read_bytes() != original.read_bytes()
    current = {a.name: a for a in records(release)}
    if not signed:
        if not changed:
            return []
        _check_original(release, current, original)
        return [manifest]
    _check_original(release, current, original)
    if provider is None:
        raise ValueError("a signed release requires its authorized signing key")

    detailed = work / assets.ASSETS_MANIFEST
    checksum_file = work / assets.SUMS_NAME
    # Which of the published documents can be trusted as they are. This must not depend on comparing the
    # manifest with anything: after an interrupted refresh the manifest may already be the new one.
    shutil.copyfile(work / (MANIFEST + ".asc"), Path(str(original) + ".asc"))
    manifest_signed = signature_ok(provider, original)
    assets_signed = signature_ok(provider, detailed)
    sums_signed = signature_ok(provider, checksum_file)
    authenticated = sums.parse_sums(checksum_file.read_text()) if sums_signed else None
    if not (manifest_signed or (authenticated is not None and authenticated.get(MANIFEST) == sha256_of(original))):
        raise ValueError("the published manifest is neither signed nor listed in a signed checksum file; "
                         "refusing to sign it")
    if not (assets_signed or (authenticated is not None and authenticated.get(assets.ASSETS_MANIFEST) == sha256_of(detailed))):
        raise ValueError("the published assets manifest is neither signed nor listed in a signed checksum file; "
                         "refusing to sign it")

    binaries = current.keys() - VOLATILE - assets.EXCLUDED_FROM_SUMS
    if authenticated is not None:
        if authenticated.keys() - VOLATILE != binaries:
            raise ValueError("the signed checksum set differs from GitHub")
        for name in binaries:
            if authenticated[name] != current[name].sha256:
                raise ValueError(f"signed checksum {name} differs from GitHub")
    document = json.loads(detailed.read_text())
    if release.get('tag_name') and (document.get('repository') != repository or document.get('releaseTag') != release['tag_name']):
        raise ValueError('the signed assets manifest belongs to another application release')
    expected = {row["name"]: row for row in document["assets"]}
    if authenticated is None and expected.keys() - {MANIFEST, MANIFEST + ".asc"} != binaries:
        raise ValueError("the signed assets manifest differs from GitHub")
    for name, row in expected.items():
        if name not in {MANIFEST, MANIFEST + ".asc"} and (
                name not in current or row["sha256"] != current[name].sha256 or row["size"] != current[name].size):
            raise ValueError(f"signed asset {name} differs from GitHub")

    def rebuild(assets_now):
        rebuilt = dict(document)
        rebuilt["assets"] = json.loads(sums.build_assets_manifest(
            assets_now, repository=document["repository"], release_tag=document["releaseTag"],
            source_commit=document["sourceCommit"], trigger_commit=document["triggerCommit"],
            workflow_run_id=document["workflowRunId"], workflow_ref=document["workflowRef"],
            signing_policy=document["signingPolicy"]))["assets"]
        return json.dumps(rebuilt, indent=2, ensure_ascii=False, sort_keys=True) + "\n"

    healthy = manifest_signed and assets_signed and sums_signed
    if healthy:
        healthy = (rebuild(current.values()) == detailed.read_text()
                   and sums.build_sums(current.values()) == checksum_file.read_text())
    if not changed and healthy:
        return []
    if dry_run:
        return [manifest]

    replaced = set()

    def remember(*paths):
        for path in paths:
            current[path.name] = local_asset(path)
            replaced.add(path.name)

    if changed or not manifest_signed:
        provider.sign(manifest)
        remember(work / (MANIFEST + ".asc"))
        if changed:
            remember(manifest)
    text = rebuild(current.values())
    if text != detailed.read_text() or not assets_signed:
        if text != detailed.read_text():
            detailed.write_bytes(text.encode())
            remember(detailed)
        provider.sign(detailed)
        remember(work / (detailed.name + ".asc"))
    text = sums.build_sums(current.values())
    if text != checksum_file.read_text() or not sums_signed:
        if text != checksum_file.read_text():
            checksum_file.write_bytes(text.encode())
            remember(checksum_file)
        provider.sign(checksum_file)
        remember(work / assets.SUMS_SIGNATURE)
    return [work / name for name in UPLOAD_ORDER if name in replaced]


def verify_published(release, gh, provider):
    """Download what is published now and require every signed document to be consistent."""
    fresh = gh.release(release["id"])
    with tempfile.TemporaryDirectory() as temporary:
        directory = Path(temporary)
        gh.download(release["tag_name"], directory, sorted(SIGNED_FILES))
        shutil.copyfile(directory / MANIFEST, directory / (MANIFEST + ".original"))
        if prepare(fresh, directory, provider=provider, repository=gh.repository, dry_run=True):
            raise RuntimeError("the release is not consistent after the refresh; the next run repairs it")


def confirm_upload(release_id, path, gh):
    expected = f"sha256:{sha256_of(path)}"

    def check():
        row = next((a for a in gh.release(release_id)["assets"] if a["name"] == path.name), None)
        if row is None or row.get("digest") != expected:
            raise ValueError(f"{path.name} is not on GitHub with the uploaded digest")
    retry(check, sleep=gh.sleep)


def execute(release, directory, provider, gh):
    """Prepare and publish. Returns the uploaded paths."""
    directory = Path(directory)
    uploads = prepare(release, directory, provider=provider, repository=gh.repository)
    if not uploads:
        return []
    if records(gh.release(release["id"])) != records(release):
        raise ValueError("release assets changed while preparing the refresh; retry")
    listing = directory / UPLOADED_LIST
    listing.unlink(missing_ok=True)
    for path in uploads:
        gh.upload(release["tag_name"], path)
        # recorded per file so the workflow attests exactly what reached the release, even after a failure
        with listing.open("a", encoding="utf-8", newline="\n") as out:
            out.write(f"{path.name}\n")
        confirm_upload(release["id"], path, gh)
    if provider is not None:
        verify_published(release, gh, provider)
    return uploads


def _provider(signed, *, signing):
    if not signed:
        return None
    secret = os.environ.get("RELEASE_GPG_PRIVATE_SUBKEY", "") if signing else ""
    config = {
        "authorizedFingerprints": sorted(_authorized_release_fingerprints()),
        "revokedSubkeys": sorted(revoked_subkeys(load_keyring(), "release-manifest")),
        "secretKey": secret,
        "passphrase": os.environ.get("RELEASE_GPG_PASSPHRASE", "") if signing else "",
    }
    if not secret:
        config["publicKeyFile"] = str(PINNED_RELEASE_KEY)
    provider = OpenPgpProvider(config)
    provider.initialize()
    return provider


def main(argv=None):
    arguments = list(sys.argv[1:] if argv is None else argv)
    plan = "--plan" in arguments
    release_file, directory = map(Path, [a for a in arguments if a != "--plan"])
    release = json.loads(release_file.read_text())
    provider = _provider(release_is_signed(release), signing=not plan)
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
