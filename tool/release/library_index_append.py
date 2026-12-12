"""תכנית חתומה להוספת אינדקס אחד לגרסת אפליקציה ולמסד המקובע שלה.

הקבלה מאמתת snapshot מקורי, תוספות מדויקות ומניפסט יעד. התאוששות מקבלת
רק את המטא־דאטה המקורית או המיועדת; עדכון מאוחר אחר אינו מוחזר לאחור.
החתימה והמטען נשמרים בנכס JSON יחיד, לפני כל תוספת; המטא־דאטה הסופית
כוללת גם את הקבלה, בלי מחזור checksum. קבלה ראשונית שלא הושלמה ניתנת
לתיקון רק בניסיון החוזר של התהליך המחזיק בתכנית המקומית המאומתת.
ריצה חדשה מסרבת לקבלה לא שלמה ואינה מתירה חריג לנכסים לא מוכחים.
"""
import base64
import hashlib
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from library_release_trust import APP, SIGNED_FILES, read_verified_manifest
from signing.cli import authorized
from signing.common.keyring import load_keyring, revoked_subkeys
from signing.common.provider import SigningError
from signing.providers.openpgp import OpenPgpProvider
from signing.release import assets, sums

RECEIPT = "otzaria-library-index-append.json"
FORMAT = "otzaria-library-index-append-v1"
MANIFEST = assets.LEGACY_MANIFEST
PROVENANCE = "otzaria-library-index.provenance.json"
UPLOAD_ORDER = (MANIFEST + ".asc", MANIFEST, assets.ASSETS_MANIFEST + ".asc",
                assets.ASSETS_MANIFEST, assets.SUMS_SIGNATURE, assets.SUMS_NAME)
MUTABLE = frozenset(UPLOAD_ORDER)
MAX_RECEIPT_BYTES = 4 * 1024 * 1024
DIGEST = re.compile(r"sha256:[0-9a-f]{64}")
DB_TAG = re.compile(r"v[0-9]+-[0-9]{14}")


def json_bytes(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2) + "\n").encode()


def digest(data):
    return hashlib.sha256(data).hexdigest()


def blob(data):
    return base64.b64encode(data).decode("ascii")


def unblob(value):
    if not isinstance(value, str):
        raise ValueError("receipt data must be base64 text")
    return base64.b64decode(value, validate=True)


def local_record(path):
    path = Path(path)
    hasher = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            hasher.update(block)
    return assets.Asset(path.name, path.stat().st_size, hasher.hexdigest())


def records(release, *, pending=frozenset()):
    result = {}
    for row in release["assets"]:
        name = row.get("name")
        if (not isinstance(name, str) or not assets.SAFE_NAME.fullmatch(name)
                or name in (".", "..") or name in result
                or type(row.get("id")) is not int or row["id"] <= 0):
            raise ValueError("release has an unsafe, duplicate or unidentified asset")
        if row.get("state") != "uploaded":
            if name not in pending:
                raise ValueError(f"{name} is not uploaded")
        elif (type(row.get("size")) is not int or row["size"] < 0
              or not isinstance(row.get("digest"), str) or not DIGEST.fullmatch(row["digest"])):
            raise ValueError(f"{name} has an invalid size or digest")
        result[name] = row
    return result


def asset_record(row):
    return assets.Asset(row["name"], row["size"], row["digest"].removeprefix("sha256:"))


def asset_identities(release):
    return {name: tuple(row[k] for k in ("id", "name", "size", "digest", "state"))
            for name, row in records(release).items()}


def application_identity(release):
    if (type(release.get("id")) is not int or release["id"] <= 0
            or release.get("draft") is not False or release.get("prerelease") is not False
            or not release.get("published_at") or not isinstance(release.get("tag_name"), str)
            or not assets.SAFE_NAME.fullmatch(release["tag_name"])):
        raise ValueError("application release must be a published stable release")
    return release["id"], release["tag_name"]


def index_for_release(provenance, release, manifest, source_sha):
    proof = provenance.get("otzaria", {}).get("releasedApp", {})
    architecture = proof.get("architecture")
    component_id = {"x86_64": "otzaria-linux-deb-x64", "aarch64": "otzaria-linux-deb-arm64"}.get(architecture)
    package_arch = {"x86_64": "amd64", "aarch64": "arm64"}.get(architecture)
    if (not component_id or proof.get("format") != "otzaria-released-app-v1"
            or proof.get("repository") != APP or proof.get("releaseId") != release.get("id")
            or proof.get("releaseTag") != release.get("tag_name")
            or proof.get("releaseVersion") != manifest.get("releaseVersion")
            or proof.get("sourceExpectation", {}).get("sha") != source_sha
            or provenance.get("otzaria", {}).get("sha") != source_sha
            or provenance.get("otzaria", {}).get("releaseTag") != release.get("tag_name")
            or not proof.get("runtimeApp", {}).get("fullVersion")
            or provenance.get("otzaria", {}).get("appVersion") != proof["runtimeApp"]["fullVersion"]
            or proof.get("package", {}).get("Package") != "otzaria"
            or proof.get("package", {}).get("Architecture") != package_arch):
        return False
    components = [c for c in manifest.get("components", []) if c.get("id") == component_id]
    if len(components) != 1 or len(components[0].get("assets", [])) != 1:
        return False
    canonical = components[0]["assets"][0]
    wanted = proof.get("asset", {})
    row = next((r for r in release["assets"] if r.get("name") == wanted.get("name")), {})
    return (canonical.get("kind") == "single" and canonical.get("repository") == APP
            and canonical.get("releaseTag") == release.get("tag_name")
            and all(canonical.get(key) == wanted.get(key) for key in ("name", "size", "sha256"))
            and row.get("state") == "uploaded" and type(wanted.get("id")) is int
            and wanted.get("id") == row.get("id") and wanted.get("size") == row.get("size")
            and row.get("digest") == "sha256:" + str(wanted.get("sha256", "")))


def index_archive_name(manifest):
    components = [c for c in manifest.get("components", []) if c.get("id") == "library-full"]
    if len(components) != 1 or len(components[0].get("assets", [])) != 1:
        raise ValueError("the application has no single packaged library")
    asset = components[0]["assets"][0]
    name = asset.get("name", "")
    if (asset.get("kind") != "split" or asset.get("repository") != APP
            or asset.get("releaseTag") != manifest.get("releaseTag")
            or not re.fullmatch(r"otzaria-[A-Za-z0-9._+-]+-library\.tar\.zst", name)):
        raise ValueError("the packaged library identity is invalid")
    return name.removesuffix("-library.tar.zst") + "-library-index.tar.zst"


def capable_installers(manifest):
    capability = manifest.get("installerCapabilities", {}).get("deferredLibraryIndex", {})
    ids = capability.get("installers")
    present = {c.get("id") for c in manifest.get("components", [])}
    if (capability.get("schemaVersion") != 1 or not isinstance(ids, list) or not ids
            or len(set(ids)) != len(ids)
            or any(i not in {"otzaria-windows-x64", "otzaria-windows-arm64"} or i not in present for i in ids)):
        return []
    return ids


def validate_intent(plan, original):
    intended = json.loads(unblob(plan["manifest"]))
    if any(k != "components" and intended.get(k) != v for k, v in original.items()):
        raise ValueError("index append changes existing application metadata")
    if set(intended) != set(original):
        raise ValueError("index append adds unrelated application metadata")
    before = original.get("components", [])
    after = intended.get("components", [])
    additions = [c for c in after if c.get("id") == "library-index"]
    if (any(c.get("id") == "library-index" for c in before) or len(additions) != 1
            or [c for c in after if c.get("id") != "library-index"] != before):
        raise ValueError("index append must add exactly one optional index component")
    component = additions[0]
    allowed_installers = set(capable_installers(original))
    if not allowed_installers:
        raise ValueError("published installers do not support an authenticated deferred index")
    if any(c.get("id") == "otzaria-android" for c in before):
        allowed_installers.add("otzaria-android")
    if (component.get("type") != "library-index" or component.get("required") is not False
            or component.get("dependsOn") != ["library-full"]
            or not component.get("installedBy")
            or not set(component["installedBy"]) <= allowed_installers
            or len(component.get("assets", [])) != 1):
        raise ValueError("invalid deferred index component")
    archive = component["assets"][0]
    name = index_archive_name(original)
    if (archive.get("kind") != "split" or archive.get("name") != name
            or archive.get("manifestAsset") != name + ".manifest.json"
            or archive.get("repository") != APP or archive.get("releaseTag") != plan["releaseTag"]
            or not isinstance(archive.get("sha256"), str)
            or not re.fullmatch(r"[0-9a-f]{64}", archive["sha256"])):
        raise ValueError("index archive is not bound to the packaged application")
    additions = assets.parse_record(plan["additions"], "index append additions")
    by_name = {a.name: a for a in additions}
    parts = assets.parse_record(archive.get("parts"), "index component parts")
    if (not parts or len(by_name) != len(additions)
            or [p.name for p in parts] != [f"{name}.part-{i:03d}" for i in range(len(parts))]
            or any(by_name.get(p.name) != p for p in parts)
            or sum(p.size for p in parts) != archive.get("size")
            or set(by_name) != {name + ".manifest.json", PROVENANCE} | {p.name for p in parts}):
        raise ValueError("receipt additions differ from the exact index part set")
    provenance_bytes = unblob(plan["provenance"])
    if by_name[PROVENANCE] != assets.Asset(PROVENANCE, len(provenance_bytes), digest(provenance_bytes)):
        raise ValueError("receipt provenance differs from its declared bytes")
    provenance = json.loads(provenance_bytes)
    tag = original.get("libraryReleaseTag", "")
    sha = original.get("libraryDbSha256", "")
    if (not DB_TAG.fullmatch(tag) or not re.fullmatch(r"[0-9a-f]{64}", sha)
            or plan["libraryReleaseTag"] != tag or provenance.get("libraryReleaseTag") != tag
            or provenance.get("seforimDbZstSha256") != sha or provenance.get("channel") != "released"
            or archive["sha256"] != provenance.get("indexArchiveSha256")
            or not index_for_release(provenance, plan["baseRelease"], original, plan["sourceCommit"])):
        raise ValueError("index provenance is not bound to the published application and packaged database")
    source = plan["sourceRelease"]
    if (source.get("tag_name") != tag or source.get("draft") is not False
            or type(source.get("id")) is not int or source["id"] <= 0):
        raise ValueError("index source release identity differs from the packaged database")
    source_rows = records(source)
    if PROVENANCE not in source_rows or asset_record(source_rows[PROVENANCE]) != by_name[PROVENANCE]:
        raise ValueError("source index provenance descriptor differs from the receipt")
    return intended, by_name


def verifier():
    provider = OpenPgpProvider({
        "authorizedFingerprints": sorted(authorized("release-manifest", env={"SIGNING_ENVIRONMENT": "production"})),
        "revokedSubkeys": sorted(revoked_subkeys(load_keyring(), "release-manifest")),
        "publicKeyFile": str(Path(__file__).resolve().parents[1] / "signing/keys" / assets.SIGNING_KEY_NAME),
    })
    provider.initialize()
    return provider


def verify_bytes(provider, data, signature, directory, name):
    path = Path(directory) / name
    path.write_bytes(data)
    Path(str(path) + ".asc").write_bytes(signature)
    try:
        provider.verify(path)
    except SigningError:
        return False
    return True


def create_receipt(base_release, base_directory, source_commit, source_release,
                   intended_manifest, additions, provider, *, strict=read_verified_manifest):
    base_directory = Path(base_directory)
    original = strict(base_directory, base_release, source_commit)
    application_identity(base_release)
    records(base_release)
    if RECEIPT in {a["name"] for a in base_release["assets"]}:
        raise ValueError("an index append receipt already exists; resume that exact plan")
    intended_manifest = Path(intended_manifest)
    plan = {
        "format": FORMAT, "repository": APP, "releaseId": base_release["id"],
        "releaseTag": base_release["tag_name"], "sourceCommit": source_commit,
        "libraryReleaseTag": original["libraryReleaseTag"], "baseRelease": base_release,
        "metadata": {name: blob((base_directory / name).read_bytes()) for name in sorted(SIGNED_FILES)},
        "sourceRelease": source_release,
        "provenance": blob((Path(additions) / PROVENANCE).read_bytes()),
        "manifest": blob(intended_manifest.read_bytes()),
        "manifestSignature": "",
        "additions": [a.__dict__ for a in sorted(
            (local_record(p) for p in Path(additions).iterdir() if p.is_file()), key=lambda a: a.name)],
    }
    validate_intent(plan, original)
    provider.sign(intended_manifest)
    plan["manifestSignature"] = blob(Path(str(intended_manifest) + ".asc").read_bytes())
    with tempfile.TemporaryDirectory() as temporary:
        path = Path(temporary) / "index-append-plan.json"
        path.write_bytes(json_bytes(plan))
        provider.sign(path)
        wrapper = {"format": FORMAT, "payload": blob(path.read_bytes()),
                   "signature": Path(str(path) + ".asc").read_text()}
    result = json_bytes(wrapper)
    if len(result) > MAX_RECEIPT_BYTES:
        raise ValueError("index append receipt is too large")
    return result


def read_receipt(data, release, provider, *, strict=read_verified_manifest):
    if len(data) > MAX_RECEIPT_BYTES:
        raise ValueError("index append receipt is too large")
    wrapper = json.loads(data)
    if set(wrapper) != {"format", "payload", "signature"} or wrapper["format"] != FORMAT:
        raise ValueError("unsupported index append receipt")
    raw = unblob(wrapper["payload"])
    with tempfile.TemporaryDirectory() as temporary:
        if not verify_bytes(provider, raw, wrapper["signature"].encode(), temporary, "receipt"):
            raise ValueError("index append receipt signature is invalid")
        plan = json.loads(raw)
        required = {"format", "repository", "releaseId", "releaseTag", "sourceCommit",
                    "libraryReleaseTag", "baseRelease", "metadata", "sourceRelease",
                    "provenance", "manifest", "manifestSignature", "additions"}
        if set(plan) != required or plan["format"] != FORMAT or plan["repository"] != APP:
            raise ValueError("unsupported signed index append plan")
        if application_identity(release) != (plan["releaseId"], plan["releaseTag"]):
            raise ValueError("index append receipt belongs to another application release")
        if application_identity(plan["baseRelease"]) != application_identity(release):
            raise ValueError("receipt snapshot belongs to another application release")
        if set(plan["metadata"]) != SIGNED_FILES:
            raise ValueError("receipt does not retain the complete authenticated original metadata")
        base = Path(temporary) / "base"
        base.mkdir()
        for name, value in plan["metadata"].items():
            (base / name).write_bytes(unblob(value))
        original = strict(base, plan["baseRelease"], plan["sourceCommit"])
        if not verify_bytes(provider, unblob(plan["manifest"]), unblob(plan["manifestSignature"]),
                            temporary, "intended"):
            raise ValueError("intended assistant manifest signature is invalid")
        validate_intent(plan, original)
    return plan


def validate_snapshot(plan, receipt_bytes, release):
    original = records(plan["baseRelease"])
    additions = {a.name: a for a in assets.parse_record(plan["additions"], "append additions")}
    current = records(release, pending=MUTABLE | additions.keys())
    if set(current) - (original.keys() | additions.keys() | {RECEIPT}):
        raise ValueError("release contains an asset not named by the signed append receipt")
    for name, row in original.items():
        if name not in MUTABLE:
            if name not in current or any(current[name].get(k) != row.get(k)
                                          for k in ("id", "name", "size", "digest", "state")):
                raise ValueError(f"pre-existing core asset {name} changed")
    expected_receipt = assets.Asset(RECEIPT, len(receipt_bytes), digest(receipt_bytes))
    if RECEIPT not in current or asset_record(current[RECEIPT]) != expected_receipt:
        raise ValueError("published receipt differs from the verified receipt")
    for name, expected in additions.items():
        row = current.get(name)
        if row and row.get("state") == "uploaded" and asset_record(row) != expected:
            raise ValueError(f"planned addition {name} has different published bytes")
    return current


def intended_records(plan, receipt_bytes):
    result = {a["name"]: asset_record(a) for a in plan["baseRelease"]["assets"]}
    result.update({a.name: a for a in assets.parse_record(plan["additions"], "append additions")})
    result[RECEIPT] = assets.Asset(RECEIPT, len(receipt_bytes), digest(receipt_bytes))
    for name, key in ((MANIFEST, "manifest"), (MANIFEST + ".asc", "manifestSignature")):
        data = unblob(plan[key])
        result[name] = assets.Asset(name, len(data), digest(data))
    return result


def intended_detailed(plan, receipt_bytes):
    current = intended_records(plan, receipt_bytes)
    document = json.loads(unblob(plan["metadata"][assets.ASSETS_MANIFEST]))
    document["assets"] = json.loads(sums.build_assets_manifest(
        current.values(), repository=document["repository"], release_tag=document["releaseTag"],
        source_commit=document["sourceCommit"], trigger_commit=document["triggerCommit"],
        workflow_run_id=document["workflowRunId"], workflow_ref=document["workflowRef"],
        signing_policy=document["signingPolicy"]))["assets"]
    return json_bytes(document)


def validate_partial_metadata(plan, receipt_bytes, release, directory, provider):
    current = validate_snapshot(plan, receipt_bytes, release)
    directory = Path(directory)
    original = {name: unblob(value) for name, value in plan["metadata"].items()}
    intended = {MANIFEST: unblob(plan["manifest"]), MANIFEST + ".asc": unblob(plan["manifestSignature"]),
                assets.ASSETS_MANIFEST: intended_detailed(plan, receipt_bytes)}
    present = {}
    for name in MUTABLE:
        row = current.get(name)
        if row and row.get("state") == "uploaded":
            data = (directory / name).read_bytes()
            if asset_record(row) != assets.Asset(name, len(data), digest(data)):
                raise ValueError(f"downloaded {name} differs from GitHub")
            present[name] = data
    with tempfile.TemporaryDirectory() as temporary:
        sig = present.get(assets.ASSETS_MANIFEST + ".asc")
        if sig and verify_bytes(provider, intended[assets.ASSETS_MANIFEST], sig, temporary, "detailed"):
            state = intended_records(plan, receipt_bytes)
            for name, data in ((assets.ASSETS_MANIFEST, intended[assets.ASSETS_MANIFEST]),
                               (assets.ASSETS_MANIFEST + ".asc", sig)):
                state[name] = assets.Asset(name, len(data), digest(data))
            intended[assets.SUMS_NAME] = sums.build_sums(state.values()).encode()
        for name in (MANIFEST, assets.ASSETS_MANIFEST, assets.SUMS_NAME):
            data = present.get(name)
            if data is not None and data not in (original[name], intended.get(name)):
                raise ValueError(f"{name} is neither original nor intended metadata; receipt is stale or unrelated")
            sig = present.get(name + ".asc")
            if sig is not None and not any(verify_bytes(provider, candidate, sig, temporary, "candidate")
                                           for candidate in (original[name], intended.get(name)) if candidate is not None):
                raise ValueError(f"{name} signature is neither original nor intended")
    if not any(name in present for name in (MANIFEST, assets.ASSETS_MANIFEST, assets.SUMS_NAME)):
        raise ValueError("no published metadata remains to identify this append state")
    return json.loads(unblob(plan["manifest"]))


def download_asset(release, name, directory, *, repository=APP, timeout=120):
    row = next(r for r in release["assets"] if r["name"] == name and r.get("state") == "uploaded")
    path = Path(directory) / name
    with path.open("wb") as out:
        subprocess.run(["gh", "api", "-H", "Accept: application/octet-stream",
                        f"repos/{repository}/releases/assets/{row['id']}"], stdout=out,
                       check=True, timeout=timeout)
    if local_record(path) != asset_record(row):
        raise ValueError(f"downloaded {name} differs from the pinned release asset")
    return path


def recoverable_manifest(release, source_sha, *, fetch=download_asset, provider_factory=verifier,
                         strict=read_verified_manifest):
    if RECEIPT not in {a.get("name") for a in release["assets"]}:
        raise ValueError("release has no signed index append receipt")
    provider = provider_factory()
    try:
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            data = fetch(release, RECEIPT, directory).read_bytes()
            plan = read_receipt(data, release, provider, strict=strict)
            if plan["sourceCommit"] != source_sha:
                raise ValueError("receipt belongs to another published source commit")
            for row in release["assets"]:
                if row["name"] in MUTABLE and row.get("state") == "uploaded":
                    fetch(release, row["name"], directory)
            return validate_partial_metadata(plan, data, release, directory, provider)
    finally:
        provider.cleanup()
