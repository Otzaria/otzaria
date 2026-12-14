"""מכין ומפרסם אינדקס רשות מוכן, בלי לשנות אפליקציה או ספרייה שפורסמו."""
import json
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
from pathlib import Path, PurePosixPath
from urllib.parse import quote

import library_index_append as append
from dispatch_library_index import released_commit
from library_release_trust import SIGNED_FILES, read_verified_manifest
from signing.common.keyring import load_keyring, revoked_subkeys
from signing.providers.openpgp import OpenPgpProvider
from signing.release import assets, sums
from signing.release.cli import _authorized_release_fingerprints

LIBRARY = "Otzaria/SeforimLibrary"
ARCHIVE = "otzaria-library-index.tar.zst"
ROOT = Path(__file__).resolve().parents[2]
UPLOADED = "refresh-uploaded.txt"


def retry(action):
    for attempt in range(3):
        try:
            return action()
        except (OSError, subprocess.SubprocessError):
            if attempt == 2:
                raise
            time.sleep(5 * (attempt + 1))


class GitHub:
    def get(self, path):
        return json.loads(retry(lambda: subprocess.check_output(["gh", "api", path], timeout=60)))

    def release(self, tag, repository=append.APP):
        return self.get(f"repos/{repository}/releases/tags/{quote(tag, safe='')}")

    def refresh(self, release):
        fresh = self.get(f"repos/{append.APP}/releases/{release['id']}")
        if append.application_identity(fresh) != append.application_identity(release):
            raise ValueError("published application release identity changed")
        return fresh

    def download(self, release, name, directory, repository=append.APP, timeout=120):
        return retry(lambda: append.download_asset(release, name, directory, repository=repository, timeout=timeout))

    def upload(self, release, path, *, replace=False):
        command = ["gh", "release", "upload", release["tag_name"], "--repo", append.APP]
        if replace:
            command.append("--clobber")
        command.append(str(path))
        subprocess.run(command, check=True, timeout=600)


def signing_provider():
    provider = OpenPgpProvider({
        "authorizedFingerprints": sorted(_authorized_release_fingerprints()),
        "revokedSubkeys": sorted(revoked_subkeys(load_keyring(), "release-manifest")),
        "secretKey": os.environ.get("RELEASE_GPG_PRIVATE_SUBKEY", ""),
        "passphrase": os.environ.get("RELEASE_GPG_PASSPHRASE", ""),
    })
    provider.initialize()
    return provider


def fetch_metadata(gh, release, directory):
    directory = Path(directory)
    directory.mkdir(parents=True, exist_ok=True)
    for row in release["assets"]:
        if row["name"] in SIGNED_FILES and row.get("state") == "uploaded":
            gh.download(release, row["name"], directory)


def read_index_archive(gh, release, provenance, directory):
    directory = Path(directory)
    directory.mkdir(parents=True, exist_ok=True)
    rows = append.records(release)
    destination = directory / ARCHIVE
    if ARCHIVE in rows:
        gh.download(release, ARCHIVE, directory, LIBRARY, timeout=1200)
    else:
        name = ARCHIVE + ".manifest.json"
        manifest = json.loads(gh.download(release, name, directory, LIBRARY).read_bytes())
        parts = assets.parse_record(manifest.get("parts"), "source index manifest")
        if (manifest.get("schemaVersion") != 1 or manifest.get("archive") != ARCHIVE or not parts
                or [p.name for p in parts] != [f"{ARCHIVE}.part-{i:03d}" for i in range(len(parts))]
                or any(p.name not in rows or append.asset_record(rows[p.name]) != p for p in parts)
                or sum(p.size for p in parts) != manifest.get("size")
                or manifest.get("sha256") != provenance.get("indexArchiveSha256")):
            raise ValueError("source index split manifest differs from the pinned release and provenance")
        with destination.open("wb") as output:
            for part in parts:
                source = gh.download(release, part.name, directory, LIBRARY, timeout=1200)
                with source.open("rb") as data:
                    shutil.copyfileobj(data, output, 1024 * 1024)
                source.unlink()
    if append.local_record(destination).sha256 != provenance.get("indexArchiveSha256"):
        raise ValueError("source index archive differs from its provenance")
    return destination


def inspect_index_archive(archive, provenance):
    limit = provenance.get("indexUncompressedBytes")
    if type(limit) is not int or limit <= 0:
        raise ValueError("index provenance has no positive uncompressed byte count")
    if not isinstance(provenance.get("searchEngineVersion"), str) or not provenance["searchEngineVersion"].strip():
        raise ValueError("index provenance has no search engine version")
    metadata = None
    marker = False
    total = 0
    count = 0
    members = {}
    process = subprocess.Popen(["zstd", "-d", "-c", str(archive)], stdout=subprocess.PIPE)
    try:
        with tarfile.open(fileobj=process.stdout, mode="r|") as tar:
            for member in tar:
                count += 1
                path = PurePosixPath(member.name)
                raw_parts = member.name.removesuffix("/").split("/")
                forbidden = '<>:"\\|?*'
                reserved = {"con", "prn", "aux", "nul", *(f"com{i}" for i in range(1, 10)),
                            *(f"lpt{i}" for i in range(1, 10))}
                if (count > 100000 or path.is_absolute() or ".." in path.parts
                        or not path.parts or path.parts[0] != "index"
                        or any(not part or part in {".", ".."} or part.endswith((".", " "))
                               or any(c in forbidden or ord(c) < 32 for c in part)
                               or part.split(".", 1)[0].casefold() in reserved for part in raw_parts)
                        or not (member.isfile() or member.isdir())):
                    raise ValueError("index archive has an unsafe or unsupported member")
                key = str(path).casefold()
                if (key in members
                        or any(members.get(str(parent).casefold()) == "file" for parent in path.parents)
                        or (member.isfile() and any(name.startswith(key + "/") for name in members))):
                    raise ValueError("index archive has duplicate or conflicting portable member paths")
                members[key] = "file" if member.isfile() else "directory"
                if member.isfile():
                    total += member.size
                    if total > limit:
                        raise ValueError("index archive exceeds its declared uncompressed size")
                if str(path) == "index/.otzaria_prebuilt_index":
                    if not member.isfile() or member.size != 0:
                        raise ValueError("prebuilt index marker must be an empty regular file")
                    marker = True
                if str(path) == "index/otzaria_index_meta.json":
                    if not member.isfile() or member.size > 1024 * 1024:
                        raise ValueError("invalid index metadata member")
                    metadata = json.loads(tar.extractfile(member).read())
        while process.stdout.read(1024 * 1024):
            pass
        if process.wait(timeout=30) != 0:
            raise ValueError("zstd could not verify the source index archive")
    finally:
        process.stdout.close()
        if process.poll() is None:
            process.kill()
            process.wait(timeout=30)
    if (not marker or not isinstance(metadata, dict)
            or metadata.get("format") != provenance.get("indexFormat")
            or metadata.get("schema_version") != provenance.get("indexSchemaVersion")
            or metadata.get("engine_version") != provenance.get("searchEngineVersion")
            or metadata.get("line_text_version") != provenance.get("lineTextVersion")):
        raise ValueError("source archive lacks the verified prebuilt marker or matching index metadata")


def stage_additions(gh, source_release, provenance_bytes, manifest, work):
    work = Path(work)
    provenance = json.loads(provenance_bytes)
    archive = read_index_archive(gh, source_release, provenance, work / "source")
    inspect_index_archive(archive, provenance)
    named = archive.with_name(append.index_archive_name(manifest))
    archive.rename(named)
    additions = work / "additions"
    if additions.exists():
        raise ValueError("index staging directory must be new")
    subprocess.run(["bash", str(ROOT / "tool/release/split_release_asset.sh"),
                    str(named), str(additions)], check=True, timeout=900)
    named.unlink()
    (additions / append.PROVENANCE).write_bytes(provenance_bytes)
    return additions


def same_descriptor(row, path):
    return (row is not None and row.get("state") == "uploaded"
            and append.asset_record(row) == append.local_record(path))


def prepare(app_tag, library_tag, work, gh, provider):
    from library_release_routing import require_legacy_writer
    require_legacy_writer(app_tag)
    work = Path(work)
    work.mkdir(parents=True, exist_ok=True)
    release = gh.release(app_tag)
    append.application_identity(release)
    source_sha = released_commit(release, token=os.environ.get("GH_TOKEN", ""), repository=append.APP)
    current = work / "current"
    fetch_metadata(gh, release, current)
    rows = {r["name"]: r for r in release["assets"]}
    receipt_path = work / append.RECEIPT
    if append.RECEIPT in rows:
        data = gh.download(release, append.RECEIPT, work).read_bytes()
        plan = append.read_receipt(data, release, provider)
        if plan["sourceCommit"] != source_sha or plan["libraryReleaseTag"] != library_tag:
            raise ValueError("existing receipt belongs to another source or database")
        try:
            live = read_verified_manifest(current, release, source_sha)
        except ValueError:
            live = append.validate_partial_metadata(plan, data, release, current, provider)
        else:
            if any(c.get("id") == "library-index" for c in live.get("components", [])):
                return False
        append.validate_snapshot(plan, data, release)
        pending = [a for a in plan["additions"]
                   if a["name"] not in rows or rows[a["name"]].get("state") != "uploaded"]
        if pending:
            manifest = json.loads(append.unblob(plan["manifest"]))
            additions = stage_additions(gh, plan["sourceRelease"], append.unblob(plan["provenance"]), manifest, work)
            staged = {append.local_record(p) for p in additions.iterdir()}
            if staged != set(assets.parse_record(plan["additions"], "receipt additions")):
                raise ValueError("recreated index differs from the one deterministic append plan")
    else:
        manifest = read_verified_manifest(current, release, source_sha)
        append.records(release)
        if manifest.get("libraryReleaseTag") != library_tag:
            raise ValueError("cannot replace the application's packaged database")
        if any(c.get("id") == "library-index" for c in manifest.get("components", [])):
            return False
        if not append.capable_installers(manifest):
            raise ValueError("published installers do not support authenticated deferred indexes")
        source_release = gh.release(library_tag, LIBRARY)
        provenance_bytes = gh.download(source_release, append.PROVENANCE, work, LIBRARY).read_bytes()
        provenance = json.loads(provenance_bytes)
        if (provenance.get("libraryReleaseTag") != library_tag
                or provenance.get("seforimDbZstSha256") != manifest.get("libraryDbSha256")
                or provenance.get("channel") != "released"
                or not append.index_for_release(provenance, release, manifest, source_sha)):
            raise ValueError("index is not built from this published application and packaged database")
        additions = stage_additions(gh, source_release, provenance_bytes, manifest, work)
        measured = [append.local_record(p).__dict__ for p in sorted(additions.iterdir())]
        (work / "additions.json").write_bytes(append.json_bytes(measured))
        intended = work / "intended-manifest.json"
        subprocess.run(["dart", "run", "tool/release/refresh_library_index_manifest.dart",
                        str(current / append.MANIFEST), str(additions), str(work / "additions.json"),
                        str(intended)], cwd=ROOT, check=True, timeout=120)
        data = append.create_receipt(release, current, source_sha, source_release, intended, additions, provider)
        receipt_path.write_bytes(data)
        plan = append.read_receipt(data, release, provider)
    (work / "release.json").write_bytes(append.json_bytes(release))
    prepare_metadata(plan, data, current, work / "metadata", provider)
    return True


def prepare_metadata(plan, receipt_bytes, current, destination, provider):
    current, destination = Path(current), Path(destination)
    destination.mkdir(parents=True, exist_ok=True)
    (destination / append.MANIFEST).write_bytes(append.unblob(plan["manifest"]))
    (destination / (append.MANIFEST + ".asc")).write_bytes(append.unblob(plan["manifestSignature"]))
    detailed = destination / assets.ASSETS_MANIFEST
    detailed.write_bytes(append.intended_detailed(plan, receipt_bytes))

    def sign_or_reuse(path):
        candidate = current / (path.name + ".asc")
        if candidate.is_file() and append.verify_bytes(provider, path.read_bytes(), candidate.read_bytes(),
                                                       destination, "signature-check"):
            Path(str(path) + ".asc").write_bytes(candidate.read_bytes())
        else:
            provider.sign(path)
        (destination / "signature-check").unlink(missing_ok=True)
        (destination / "signature-check.asc").unlink(missing_ok=True)

    sign_or_reuse(detailed)
    rows = append.intended_records(plan, receipt_bytes)
    for path in (detailed, Path(str(detailed) + ".asc")):
        rows[path.name] = append.local_record(path)
    checksums = destination / assets.SUMS_NAME
    checksums.write_text(sums.build_sums(rows.values()), encoding="utf-8")
    sign_or_reuse(checksums)


def publish(work, gh, provider):
    from library_release_routing import require_legacy_writer
    work = Path(work)
    release = json.loads((work / "release.json").read_bytes())
    require_legacy_writer(release["tag_name"])
    receipt_path = work / append.RECEIPT
    data = receipt_path.read_bytes()
    fresh = gh.refresh(release)
    plan = append.read_receipt(data, fresh, provider)
    rows = {r["name"]: r for r in fresh["assets"]}
    if append.RECEIPT not in rows and append.asset_identities(fresh) != append.asset_identities(plan["baseRelease"]):
        raise ValueError("release changed after the authenticated append was prepared")
    if append.RECEIPT in rows:
        current = work / "before-publish"
        fetch_metadata(gh, fresh, current)
        try:
            manifest = read_verified_manifest(current, fresh, plan["sourceCommit"])
        except ValueError:
            append.validate_partial_metadata(plan, data, fresh, current, provider)
        else:
            if any(c.get("id") == "library-index" for c in manifest["components"]):
                return []
            raise ValueError("receipt is present in an unrelated healthy release")
    attestation = work / "attestation"
    attestation.mkdir(exist_ok=True)
    listing = work / UPLOADED
    listing.write_text("")
    uploaded = []

    def upload(path, *, metadata=False):
        require_legacy_writer(release["tag_name"])
        expected = append.local_record(path)
        for attempt in range(3):
            fresh = gh.refresh(release)
            rows = {r["name"]: r for r in fresh["assets"]}
            if append.RECEIPT in rows:
                receipt_row = rows[append.RECEIPT]
                if path.name == append.RECEIPT and receipt_row.get("state") == "starter":
                    # Only this process holds the authenticated local plan. A new
                    # prepare still fails closed when its remote receipt is incomplete.
                    base_only = {**fresh, "assets": [r for r in fresh["assets"]
                                                    if r["name"] != append.RECEIPT]}
                    if (type(receipt_row.get("id")) is not int or receipt_row["id"] <= 0
                            or sum(r["name"] == append.RECEIPT for r in fresh["assets"]) != 1
                            or append.asset_identities(base_only) != append.asset_identities(plan["baseRelease"])):
                        raise ValueError("release changed during the initial receipt upload")
                else:
                    append.validate_snapshot(plan, data, fresh)
            elif path.name != append.RECEIPT:
                raise ValueError("signed receipt must be published before index assets")
            row = rows.get(path.name)
            if same_descriptor(row, path):
                break
            if row and row.get("state") == "uploaded" and not metadata:
                raise ValueError(f"refusing to replace existing asset {path.name}")
            require_legacy_writer(release["tag_name"])
            try:
                gh.upload(release, path, replace=bool(row))
                row = next((r for r in gh.refresh(release)["assets"] if r["name"] == path.name), None)
                if not same_descriptor(row, path):
                    raise ValueError(f"{path.name} did not reach GitHub with its planned bytes")
                break
            except (OSError, subprocess.SubprocessError, ValueError):
                try:
                    fresh = gh.refresh(release)
                    row = next((r for r in fresh["assets"] if r["name"] == path.name), None)
                except (OSError, subprocess.SubprocessError, ValueError):
                    pass
                else:
                    if same_descriptor(row, path):
                        append.validate_snapshot(plan, data, fresh)
                        break
                if attempt == 2:
                    raise
                time.sleep(5 * (attempt + 1))
        linked = attestation / path.name
        if not linked.exists():
            os.link(path, linked)
        with listing.open("a") as out:
            out.write(path.name + "\n")
        uploaded.append(expected)

    upload(receipt_path)
    for item in assets.parse_record(plan["additions"], "planned additions"):
        fresh = gh.refresh(release)
        rows = append.validate_snapshot(plan, data, fresh)
        row = rows.get(item.name)
        if row and row.get("state") == "uploaded":
            continue
        path = work / "additions" / item.name
        if append.local_record(path) != item:
            raise ValueError(f"staged {item.name} differs from the signed plan")
        upload(path)
    for name in append.UPLOAD_ORDER:
        upload(work / "metadata" / name, metadata=True)
    fresh = gh.refresh(release)
    append.validate_snapshot(plan, data, fresh)
    final = work / "verified"
    fetch_metadata(gh, fresh, final)
    manifest = read_verified_manifest(final, fresh, plan["sourceCommit"])
    if manifest != json.loads(append.unblob(plan["manifest"])):
        raise ValueError("published assistant manifest differs from the intended append")
    return uploaded


def main():
    if len(sys.argv) != 5 or sys.argv[1] not in {"prepare", "publish"}:
        raise ValueError("usage: publish_deferred_library_index.py <prepare|publish> <app-tag> <db-tag> <work-dir>")
    mode, app_tag, library_tag, work = sys.argv[1:]
    gh = GitHub()
    provider = signing_provider() if mode == "prepare" else append.verifier()
    try:
        if mode == "prepare":
            needed = prepare(app_tag, library_tag, work, gh, provider)
            if os.getenv("GITHUB_OUTPUT"):
                with Path(os.environ["GITHUB_OUTPUT"]).open("a") as out:
                    out.write(f"needed={str(needed).lower()}\n")
            print(f"index append needed: {str(needed).lower()}")
        else:
            plan = append.read_receipt((Path(work) / append.RECEIPT).read_bytes(),
                                       json.loads((Path(work) / "release.json").read_bytes()), provider)
            if plan["releaseTag"] != app_tag or plan["libraryReleaseTag"] != library_tag:
                raise ValueError("prepared append does not match the requested application and DB tags")
            publish(work, gh, provider)
    finally:
        provider.cleanup()


if __name__ == "__main__":
    main()
