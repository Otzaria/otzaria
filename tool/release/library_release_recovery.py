"""Tell a healthy signed release from one left half-refreshed, and refuse everything else.

A metadata refresh replaces six documents one upload at a time (replacing an asset deletes the old
asset before it uploads the new one), so an interrupted run can leave a release the strict verification
rejects. Three states are told apart:

  healthy      strict verification of the signed documents passes.
  recoverable  strict verification fails, but every document that is still needed is authenticated by a valid
               signature of the authorized key, or by a digest listed in a validly signed SHA256SUMS, and the
               binaries match what was signed. The rest can be rebuilt from that state.
  untrusted    anything else. `UntrustedRelease` is raised and nothing is signed, uploaded or dispatched.

Nothing here accepts an unsigned manifest or signs bytes that no signature or signed digest vouches for.
"""
import hashlib
import json
import subprocess
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path

from library_release_trust import APP, SIGNED_FILES, read_verified_manifest, release_is_signed
from signing.cli import authorized
from signing.common.keyring import load_keyring, revoked_subkeys
from signing.common.provider import SignerIdentity, SigningError
from signing.providers.openpgp import OpenPgpProvider
from signing.release import assets, sums

MANIFEST = assets.LEGACY_MANIFEST
PINNED_RELEASE_KEY = Path(__file__).resolve().parents[1] / "signing" / "keys" / assets.SIGNING_KEY_NAME

# The documents a refresh may replace, in upload order. A detached signature goes up before its document, so
# an interruption leaves either a document whose old signature still matches, or a document and a signature
# that both come from this run (a signature the authorized key made is the proof that its bytes are ours).
UPLOAD_ORDER = (MANIFEST + ".asc", MANIFEST, assets.ASSETS_MANIFEST + ".asc", assets.ASSETS_MANIFEST,
                assets.SUMS_SIGNATURE, assets.SUMS_NAME)
VOLATILE = frozenset(UPLOAD_ORDER[:4])

HEALTHY, RECOVERABLE = "healthy", "recoverable"
LEGACY, SIGNED, INTERRUPTED = "legacy", "signed", "interrupted"
DOWNLOAD_TIMEOUT = 120
DOWNLOAD_ATTEMPTS = 3
DOWNLOAD_DELAY = 5


class UntrustedRelease(ValueError):
    """The release cannot be verified and cannot be rebuilt from signed data: a person must act."""


def uploaded_assets(release):
    """The release as GitHub really holds it: an asset that is not fully uploaded does not exist.

    A half-uploaded copy of one of the refreshed documents is ignored (the next upload replaces it); any other
    half-uploaded asset is something this tooling never creates, so it is refused."""
    rows = []
    for row in release["assets"]:
        if row.get("state", "uploaded") == "uploaded":
            rows.append(row)
        elif row["name"] not in UPLOAD_ORDER:
            raise UntrustedRelease(f"{row['name']} is an incomplete upload of an asset this refresh never replaces; "
                                   "delete it from the release by hand")
    return {**release, "assets": rows}


def release_records(release):
    return assets.parse_record([
        {"name": a["name"], "size": a["size"], "sha256": (a.get("digest") or "").removeprefix("sha256:")}
        for a in uploaded_assets(release)["assets"]], "GitHub release assets")


def signing_class(release):
    """`legacy` (published before signing existed), `signed`, or `interrupted` (signed, but some of the six
    refreshed documents are missing). Anything else raises exactly like `release_is_signed`."""
    release = uploaded_assets(release)
    names = {row["name"] for row in release["assets"]}
    if SIGNED_FILES <= names:
        return SIGNED
    if assets.SIGNING_KEY_NAME in names and (SIGNED_FILES - names) <= set(UPLOAD_ORDER):
        return INTERRUPTED
    return SIGNED if release_is_signed(release) else LEGACY


def sha256_of(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def signature_identity(provider, path):
    if not Path(str(path) + ".asc").is_file():
        return None
    try:
        return provider.verify(Path(path))
    except SigningError:
        return None


@dataclass
class Authenticated:
    current: dict
    document: dict
    detailed_text: str
    sums_text: "str | None"
    manifest_signer: "SignerIdentity | None"
    assets_signer: "SignerIdentity | None"
    sums_signer: "SignerIdentity | None"
    authenticated: "dict | None"
    binaries: set

    @property
    def consistent_signer(self):
        signers = (self.manifest_signer, self.assets_signer, self.sums_signer)
        if all(signers) and len({signer.fingerprint for signer in signers}) == 1:
            return self.manifest_signer
        return None


def authenticate(release, directory, manifest, provider, repository=APP):
    """What of the published documents can be trusted as they are; raises `UntrustedRelease` when the signed
    state is not enough to rebuild the rest.

    `manifest` is the published assistant manifest (its signature is `<manifest>.asc`); the other documents are
    read from `directory`. A missing document counts as unsigned. The assistant manifest and the assets manifest
    cannot be reconstructed, so they must be present. This never compares the manifest with a wanted one:
    after an interrupted refresh it may already be the new one."""
    directory, manifest = Path(directory), Path(manifest)
    release = uploaded_assets(release)
    detailed = directory / assets.ASSETS_MANIFEST
    checksum_file = directory / assets.SUMS_NAME
    if not manifest.is_file():
        raise UntrustedRelease("the assistant manifest is missing from the release and cannot be rebuilt from "
                               "signed data; restore it from the build artifacts")
    if not detailed.is_file():
        raise UntrustedRelease("the signed assets manifest is missing from the release and cannot be rebuilt from "
                               "signed data (its provenance fields are not recorded elsewhere); restore it from "
                               "the build artifacts")
    current = {a.name: a for a in release_records(release)}
    for path, name in ((manifest, MANIFEST), (detailed, assets.ASSETS_MANIFEST), (checksum_file, assets.SUMS_NAME)):
        if path.is_file() and (name not in current or current[name].sha256 != sha256_of(path)):
            raise ValueError(f"the downloaded {name} does not match GitHub's digest")
    manifest_signer = signature_identity(provider, manifest)
    assets_signer = signature_identity(provider, detailed)
    sums_signer = signature_identity(provider, checksum_file) if checksum_file.is_file() else None
    try:
        authenticated = sums.parse_sums(checksum_file.read_text()) if sums_signer else None
    except SigningError as error:
        raise UntrustedRelease(f"the signed checksum file is malformed: {error}") from error
    if not (manifest_signer or (authenticated is not None and authenticated.get(MANIFEST) == sha256_of(manifest))):
        raise UntrustedRelease("the published manifest is neither signed nor listed in a signed checksum file; "
                               "refusing to sign it")
    if not (assets_signer or (authenticated is not None and authenticated.get(assets.ASSETS_MANIFEST) == sha256_of(detailed))):
        raise UntrustedRelease("the published assets manifest is neither signed nor listed in a signed checksum "
                               "file; refusing to sign it")

    binaries = current.keys() - VOLATILE - assets.EXCLUDED_FROM_SUMS
    if authenticated is not None:
        if authenticated.keys() - VOLATILE != binaries:
            raise UntrustedRelease("the signed checksum set differs from GitHub")
        for name in binaries:
            if authenticated[name] != current[name].sha256:
                raise UntrustedRelease(f"signed checksum {name} differs from GitHub")
    document = json.loads(detailed.read_text())
    if release.get("tag_name") and (document.get("repository") != repository or document.get("releaseTag") != release["tag_name"]):
        raise UntrustedRelease("the signed assets manifest belongs to another application release")
    expected = {row["name"]: row for row in document["assets"]}
    if authenticated is None and expected.keys() - {MANIFEST, MANIFEST + ".asc"} != binaries:
        raise UntrustedRelease("the signed assets manifest differs from GitHub")
    for name, row in expected.items():
        if name not in {MANIFEST, MANIFEST + ".asc"} and (
                name not in current or row["sha256"] != current[name].sha256 or row["size"] != current[name].size):
            raise UntrustedRelease(f"signed asset {name} differs from GitHub")
    return Authenticated(current, document, detailed.read_text(),
                         checksum_file.read_text() if checksum_file.is_file() else None,
                         manifest_signer, assets_signer, sums_signer, authenticated, binaries)


def classify(release, sha, directory, provider, *, strict=read_verified_manifest, repository=APP):
    """`(state, manifest)` for a release whose documents were downloaded into `directory`.

    The manifest is returned only after something vouched for it. `UntrustedRelease` carries the reason and
    the manual step."""
    directory = Path(directory)
    kind = signing_class(release)
    release = uploaded_assets(release)
    tag = release.get("tag_name")
    if kind == LEGACY:
        raise ValueError("a legacy release has no signed state to classify")
    if kind == SIGNED:
        try:
            return HEALTHY, strict(directory, release, sha)
        except ValueError as error:
            strict_failure = str(error)
    else:
        missing = sorted(SIGNED_FILES - {a["name"] for a in release["assets"]})
        strict_failure = "missing from the release: " + ", ".join(missing)
    try:
        state = authenticate(release, directory, Path(directory) / MANIFEST, provider, repository)
        if state.document.get("sourceCommit") != sha:
            raise UntrustedRelease("the signed assets manifest names another commit than the published release")
        manifest = json.loads((Path(directory) / MANIFEST).read_bytes())
        if manifest.get("releaseTag") != tag:
            raise UntrustedRelease("the assistant manifest belongs to another release")
    except (ValueError, KeyError, TypeError, SigningError) as error:
        raise UntrustedRelease(
            f"release {tag} is untrusted: strict verification failed ({strict_failure}) and the signed state "
            f"cannot rebuild it ({error}). Manual action is required: compare the release with its build "
            f"artifacts, restore the signed documents, and only then rerun the workflow.") from error
    return RECOVERABLE, manifest


def verifier(repository=APP):
    """A verify-only OpenPgp provider pinned to the keys the repository authorizes for release manifests."""
    provider = OpenPgpProvider({
        "authorizedFingerprints": sorted(authorized("release-manifest", env={"SIGNING_ENVIRONMENT": "production"})),
        "revokedSubkeys": sorted(revoked_subkeys(load_keyring(), "release-manifest")),
        "publicKeyFile": str(PINNED_RELEASE_KEY),
    })
    provider.initialize()
    return provider


def authenticated_release(release, sha, *, provider_factory=verifier, download=None, strict=read_verified_manifest,
                          sleep=time.sleep):
    """Download the signed documents that exist and classify the release. Returns `(state, manifest)`."""
    release = uploaded_assets(release)
    names = sorted(SIGNED_FILES & {a["name"] for a in release["assets"]})

    def fetch(directory):
        command = ["gh", "release", "download", release["tag_name"], "--repo", APP, "--dir", str(directory)]
        for name in names:
            command.extend(["--pattern", name])
        for number in range(DOWNLOAD_ATTEMPTS):
            for leftover in Path(directory).iterdir():
                leftover.unlink()
            try:
                return subprocess.run(command, check=True, timeout=DOWNLOAD_TIMEOUT)
            except (subprocess.SubprocessError, OSError):
                if number + 1 == DOWNLOAD_ATTEMPTS:
                    raise
                sleep(DOWNLOAD_DELAY * 2 ** number)

    with tempfile.TemporaryDirectory() as temporary:
        (download or fetch)(Path(temporary))
        provider = provider_factory()
        try:
            return classify(release, sha, temporary, provider, strict=strict)
        finally:
            provider.cleanup()
