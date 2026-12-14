"""Offline publication tests: real signed bytes, in-memory GitHub transport."""
import copy
import io
import json
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_library_index_append import (SignedAppendCase, SOURCE, TAG, DATABASE, INDEX,
    DEB, append, publish, assets, record, remote_row, write_files)


class MemoryGitHub:
    def __init__(self, release, files, source_release=None, source_files=None):
        self.current = copy.deepcopy(release)
        self.files = dict(files)
        self.source_release = copy.deepcopy(source_release)
        self.source_files = dict(source_files or {})
        self.uploads = []
        self.downloads = []
        self.after_upload = None

    def release(self, tag, repository=append.APP):
        value = self.current if repository == append.APP else self.source_release
        if value["tag_name"] != tag:
            raise ValueError("unexpected release identity")
        return copy.deepcopy(value)

    def refresh(self, release):
        if release["id"] != self.current["id"]:
            raise ValueError("unexpected release ID")
        return copy.deepcopy(self.current)

    def download(self, release, name, directory, repository=append.APP, timeout=120):
        row = next(r for r in release["assets"] if r["name"] == name and r["state"] == "uploaded")
        data = (self.files if repository == append.APP else self.source_files)[name]
        if record(name, data) != append.asset_record(row):
            raise ValueError("fixture download differs from the exact snapshot")
        self.downloads.append(name)
        if repository == append.APP:
            live = next(r for r in self.current["assets"] if r["name"] == name)
            live["download_count"] = live.get("download_count", 0) + 1
        path = Path(directory) / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return path

    def upload(self, release, path, *, replace=False):
        path = Path(path)
        if release["id"] != self.current["id"]:
            raise ValueError("unexpected upload release")
        old = next((r for r in self.current["assets"] if r["name"] == path.name), None)
        if bool(old) != replace:
            raise ValueError("incorrect clobber policy")
        self.uploads.append((path.name, replace))
        SignedAppendCase.place(self.current, self.files, path.name, path.read_bytes())
        if self.after_upload:
            self.after_upload(path.name)


class PublishTest(SignedAppendCase):
    def github(self, additions=(), metadata=(), *, receipt=False):
        if receipt:
            release, files = self.current(additions, metadata)
        else:
            release, files = copy.deepcopy(self.base_release), dict(self.base_files)
        return MemoryGitHub(release, files, self.source_release, self.source_files)

    def run_publish(self, gh, work=None):
        with self.authority(), patch.object(publish.time, "sleep"):
            return publish.publish(work or self.work, gh, self.provider)

    def assert_core_unchanged(self, gh):
        current = append.records(gh.current)
        for name, row in append.records(self.base_release).items():
            if name not in append.MUTABLE:
                self.assertEqual({k: current[name][k] for k in ("id", "name", "size", "digest", "state")},
                                 {k: row[k] for k in ("id", "name", "size", "digest", "state")})

    def test_first_publish_preserves_core_and_uploads_receipt_before_all_additions(self):
        gh = self.github()
        uploaded = self.run_publish(gh)
        self.assertEqual(gh.uploads[0], (append.RECEIPT, False))
        self.assertEqual([name for name, _ in gh.uploads[-6:]], list(append.UPLOAD_ORDER))
        self.assertEqual(set(a.name for a in uploaded),
                         {append.RECEIPT, *self.addition_files, *append.UPLOAD_ORDER})
        self.assertEqual((self.work / publish.UPLOADED).read_text().splitlines(), [a.name for a in uploaded])
        self.assert_core_unchanged(gh)
        for asset in uploaded:
            self.assertEqual(append.local_record(self.work / "attestation" / asset.name), asset)

    def test_download_count_and_harmless_rest_metadata_drift_do_not_block_first_publish(self):
        gh = self.github()
        for row in gh.current["assets"]:
            row.update(download_count=42, updated_at="2026-12-12T20:00:00Z", label="updated label")
        self.assertTrue(self.run_publish(gh))
        self.assert_core_unchanged(gh)

    def test_first_publish_refuses_real_asset_drift_before_receipt_upload(self):
        for key, value in (("id", 90001), ("size", 9876), ("digest", "sha256:" + "e" * 64),
                           ("state", "starter"), ("name", "unexpected.deb")):
            gh = self.github()
            next(r for r in gh.current["assets"] if r["name"] == DEB)[key] = value
            with self.subTest(field=key), self.assertRaises(ValueError):
                self.run_publish(gh)
            self.assertEqual(gh.uploads, [])

    def test_every_successful_upload_prefix_resumes_without_reuploading_immutable_assets(self):
        order = [*(a["name"] for a in self.plan["additions"]), *append.UPLOAD_ORDER]
        for count in range(len(order) + 1):
            prefix = order[:count]
            additions = [n for n in prefix if n in self.addition_files]
            metadata = [n for n in prefix if n in append.MUTABLE]
            gh = self.github(additions, metadata, receipt=True)
            work = self.work / f"prefix-{count}"
            shutil.copytree(self.template, work)
            with self.subTest(prefix=count):
                self.run_publish(gh, work)
                self.assert_core_unchanged(gh)
                self.assertFalse(set(additions) & {n for n, _ in gh.uploads})
                self.assertFalse(any(n == append.RECEIPT for n, _ in gh.uploads))

    def test_partial_asset_upload_and_success_followed_by_transport_error_resume_safely(self):
        gh = self.github(receipt=True)
        name = INDEX + ".part-000"
        self.place(gh.current, gh.files, name, b"unfinished", state="starter")
        reported = False

        def after_upload(uploaded):
            nonlocal reported
            if uploaded == name and not reported:
                reported = True
                raise OSError("response lost after GitHub accepted the complete upload")

        gh.after_upload = after_upload
        self.run_publish(gh)
        self.assertTrue(reported)
        self.assertEqual([n for n, _ in gh.uploads].count(name), 1)
        self.assert_core_unchanged(gh)

    def test_pending_first_receipt_upload_retries_only_the_locally_authenticated_plan(self):
        gh = self.github()
        interrupted = False

        def after_upload(name):
            nonlocal interrupted
            if name == append.RECEIPT and not interrupted:
                interrupted = True
                self.place(gh.current, gh.files, name, b"interrupted receipt", state="starter")
                raise OSError("connection dropped during the first receipt upload")

        gh.after_upload = after_upload
        self.run_publish(gh)
        self.assertTrue(interrupted)
        receipt_uploads = [(n, replace) for n, replace in gh.uploads if n == append.RECEIPT]
        self.assertEqual(receipt_uploads, [(append.RECEIPT, False), (append.RECEIPT, True)])
        self.assertEqual(gh.files[append.RECEIPT], self.receipt)
        self.assert_core_unchanged(gh)

    def test_enrollment_between_upload_attempts_stops_the_legacy_writer(self):
        import library_release_routing as routing
        gh = self.github()
        enrolled = False

        def interrupted(name):
            nonlocal enrolled
            self.place(gh.current, gh.files, name, b"interrupted receipt", state="starter")
            enrolled = True
            raise OSError("response lost before ownership changed")

        gh.after_upload = interrupted
        with patch.object(routing, "owner", side_effect=lambda *args: "ledger" if enrolled else "legacy"):
            with self.assertRaisesRegex(ValueError, "frozen"):
                self.run_publish(gh)
        self.assertEqual(gh.uploads, [(append.RECEIPT, False)])

    def test_final_attempt_accepted_then_timed_out_is_recorded_for_attestation(self):
        gh = self.github()
        target = append.UPLOAD_ORDER[-1]
        upload = gh.upload
        attempts = []

        def uncertain(release, path, *, replace=False):
            if path.name != target:
                return upload(release, path, replace=replace)
            attempts.append(path.name)
            if len(attempts) == 3:
                upload(release, path, replace=replace)
            raise subprocess.TimeoutExpired("gh release upload", 120)

        with patch.object(gh, "upload", side_effect=uncertain):
            uploaded = self.run_publish(gh)
        self.assertEqual(len(attempts), 3)
        self.assertEqual([name for name, _ in gh.uploads].count(target), 1)
        self.assertEqual((self.work / publish.UPLOADED).read_text().splitlines().count(target), 1)
        self.assertIn(target, [asset.name for asset in uploaded])
        self.assertEqual((self.work / "attestation" / target).read_bytes(), gh.files[target])
        self.assert_core_unchanged(gh)

    def test_a_different_completed_receipt_is_never_replaced(self):
        gh = self.github(receipt=True)
        self.place(gh.current, gh.files, append.RECEIPT, b"a different completed receipt")
        with self.assertRaises(ValueError):
            self.run_publish(gh)
        self.assertEqual(gh.uploads, [])

    def test_fresh_prepare_without_a_complete_remote_receipt_fails_closed(self):
        gh = self.github()
        self.place(gh.current, gh.files, append.RECEIPT, b"partial receipt", state="starter")
        with self.authority(), self.assertRaises((ValueError, StopIteration)):
            publish.prepare(TAG, DATABASE, self.work / "fresh-job", gh, self.provider)
        self.assertEqual(gh.uploads, [])

    def test_unknown_extra_wrong_published_addition_or_changed_core_is_never_clobbered(self):
        for name in ("unknown.json", INDEX + ".part-000", DEB):
            gh = self.github(receipt=True)
            self.place(gh.current, gh.files, name, b"unexpected bytes")
            with self.subTest(asset=name), self.assertRaises(ValueError):
                self.run_publish(gh)
            self.assertEqual(gh.uploads, [])

    def test_core_change_after_receipt_upload_stops_before_further_publication(self):
        gh = self.github()

        def after_upload(name):
            if name == append.RECEIPT:
                self.place(gh.current, gh.files, DEB, b"concurrently changed core")

        gh.after_upload = after_upload
        with self.assertRaises(ValueError):
            self.run_publish(gh)
        self.assertEqual(gh.uploads, [(append.RECEIPT, False)])

    def test_staged_addition_mismatch_is_never_uploaded(self):
        gh = self.github()
        name = INDEX + ".part-000"
        (self.work / "additions" / name).write_bytes(b"different local bytes")
        with self.assertRaisesRegex(ValueError, "differs from the signed plan"):
            self.run_publish(gh)
        self.assertNotIn(name, [n for n, _ in gh.uploads])
        self.assert_core_unchanged(gh)

    def test_completed_publication_is_idempotent(self):
        gh = self.github(self.addition_files, append.UPLOAD_ORDER, receipt=True)
        self.assertEqual(self.run_publish(gh), [])
        self.assertEqual(gh.uploads, [])

    def test_prepare_resumes_exact_receipt_and_checks_deterministic_recreated_parts(self):
        for corrupt in (False, True):
            gh = self.github(receipt=True)
            work = self.work / ("prepare-corrupt" if corrupt else "prepare-good")

            def restage(_gh, source, provenance, manifest, destination):
                self.assertEqual(source, self.plan["sourceRelease"])
                self.assertEqual(provenance, append.unblob(self.plan["provenance"]))
                self.assertEqual(manifest, self.intended)
                additions = Path(destination) / "additions"
                write_files(additions, self.addition_files)
                if corrupt:
                    (additions / (INDEX + ".part-000")).write_bytes(b"not deterministic")
                return additions

            with self.subTest(corrupt=corrupt), self.authority(), \
                    patch.object(publish, "stage_additions", side_effect=restage):
                if corrupt:
                    with self.assertRaisesRegex(ValueError, "recreated index differs"):
                        publish.prepare(TAG, DATABASE, work, gh, self.provider)
                else:
                    self.assertTrue(publish.prepare(TAG, DATABASE, work, gh, self.provider))
                    self.assertEqual((work / append.RECEIPT).read_bytes(), self.receipt)
            self.assertEqual(gh.uploads, [])


class ArchiveTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        missing = [name for name in ("bash", "zstd", "jq") if not shutil.which(name)]
        if missing:
            raise RuntimeError("required archive-test tools are missing: " + ", ".join(missing))

    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="index-archive-test-")
        self.addCleanup(temporary.cleanup)
        self.work = Path(temporary.name)

    def source(self, files):
        release = {"id": 17, "tag_name": DATABASE, "draft": False,
            "assets": [remote_row(n, data, i + 1) for i, (n, data) in enumerate(files.items())]}
        return release, MemoryGitHub({"id": 9, "assets": []}, {}, release, files)

    def test_whole_and_split_source_download_preserve_the_same_compressed_sha(self):
        data = b"already compressed bytes; do not reconstruct the tar"
        proof = {"indexArchiveSha256": append.digest(data)}
        name = publish.ARCHIVE
        release, gh = self.source({name: data})
        whole = publish.read_index_archive(gh, release, proof, self.work / "whole")
        self.assertEqual(whole.read_bytes(), data)
        files = {name + ".part-000": data[:13], name + ".part-001": data[13:]}
        manifest = {"schemaVersion": 1, "archive": name, "size": len(data), "sha256": append.digest(data),
                    "parts": [record(n, part).__dict__ for n, part in files.items()]}
        files[name + ".manifest.json"] = append.json_bytes(manifest)
        release, gh = self.source(files)
        split = publish.read_index_archive(gh, release, proof, self.work / "split")
        self.assertEqual(split.read_bytes(), data)

    def test_split_source_requires_exact_names_sizes_descriptors_and_archive_hash(self):
        name = publish.ARCHIVE
        data = b"compressed source"
        part = name + ".part-000"
        good = {"schemaVersion": 1, "archive": name, "size": len(data), "sha256": append.digest(data),
                "parts": [record(part, data).__dict__]}
        variants = [{**good, "archive": "different.tar.zst"}, {**good, "size": len(data) + 1},
            {**good, "sha256": "e" * 64}, {**good, "parts": []},
            {**good, "parts": [record(name + ".part-001", data).__dict__]},
            {**good, "parts": [{**good["parts"][0], "sha256": "f" * 64}]}]
        for index, manifest in enumerate(variants):
            files = {part: data, name + ".manifest.json": append.json_bytes(manifest)}
            release, gh = self.source(files)
            with self.subTest(mutation=index), self.assertRaises((ValueError, append.assets.SigningError)):
                publish.read_index_archive(gh, release, {"indexArchiveSha256": append.digest(data)},
                                           self.work / str(index))

    def test_staging_renames_and_splits_without_recompression(self):
        metadata = {"format": "otzaria-search-index", "schema_version": 10, "line_text_version": 4,
                    "engine_version": "7.0.1"}
        contents = {"index/.otzaria_prebuilt_index": b"", "index/otzaria_index_meta.json": append.json_bytes(metadata),
                    "index/segment.bin": b"tiny index segment"}
        buffer = io.BytesIO()
        with tarfile.open(fileobj=buffer, mode="w") as tar:
            for name, data in contents.items():
                info = tarfile.TarInfo(name)
                info.size = len(data)
                tar.addfile(info, io.BytesIO(data))
        compressed = subprocess.run(["zstd", "-q", "-c"], input=buffer.getvalue(),
                                    capture_output=True, check=True).stdout
        proof = {"indexArchiveSha256": append.digest(compressed), "indexUncompressedBytes": sum(map(len, contents.values())),
                 "indexFormat": metadata["format"], "indexSchemaVersion": 10, "lineTextVersion": 4,
                 "searchEngineVersion": "7.0.1"}
        proof_bytes = append.json_bytes(proof)
        release, gh = self.source({publish.ARCHIVE: compressed})
        manifest = {"releaseTag": TAG, "components": [{"id": "library-full", "assets": [{
            "name": "otzaria-1.0.0-library.tar.zst", "kind": "split", "repository": append.APP, "releaseTag": TAG}]}]}
        additions = publish.stage_additions(gh, release, proof_bytes, manifest, self.work / "staging")
        staged = json.loads((additions / (INDEX + ".manifest.json")).read_bytes())
        assembled = b"".join((additions / p["name"]).read_bytes() for p in staged["parts"])
        self.assertEqual(assembled, compressed)
        self.assertEqual(staged["sha256"], proof["indexArchiveSha256"])
        self.assertEqual((additions / append.PROVENANCE).read_bytes(), proof_bytes)

    def test_archive_rejects_wrong_engine_version_duplicate_and_nonportable_members(self):
        metadata = {"format": "otzaria-search-index", "schema_version": 10, "line_text_version": 4,
                    "engine_version": "7.0.1"}
        base = [("index/.otzaria_prebuilt_index", b""),
                ("index/otzaria_index_meta.json", append.json_bytes(metadata))]
        variants = [
            (base, "wrong-engine"),
            ([base[0], (base[1][0], append.json_bytes({k: v for k, v in metadata.items()
                                                     if k != "engine_version"}))], "missing-engine"),
            ([base[0], (base[1][0], append.json_bytes({**metadata, "engine_version": ""}))], "empty-engine"),
            (base + [("index/segment.bin", b"one"), ("index/segment.bin", b"two")], "duplicate"),
            (base + [("index/Segment.bin", b"one"), ("index/segment.bin", b"two")], "case-collision"),
            (base + [("index/invalid\\name", b"x")], "backslash"),
            (base + [("index/file:stream", b"x")], "colon"),
            (base + [("index/trailing.", b"x")], "trailing-dot"),
            (base + [("index/trailing ", b"x")], "trailing-space"),
            (base + [("index/NUL", b"x")], "device-name"),
            (base + [("index/PRN.txt", b"x")], "device-name-with-extension"),
        ]
        for entries, label in variants:
            buffer = io.BytesIO()
            with tarfile.open(fileobj=buffer, mode="w") as tar:
                for name, data in entries:
                    info = tarfile.TarInfo(name)
                    info.size = len(data)
                    tar.addfile(info, io.BytesIO(data))
            compressed = subprocess.run(["zstd", "-q", "-c"], input=buffer.getvalue(),
                                        capture_output=True, check=True).stdout
            archive = self.work / f"{label}.tar.zst"
            archive.write_bytes(compressed)
            proof = {"indexArchiveSha256": append.digest(compressed),
                     "indexUncompressedBytes": sum(len(data) for _, data in entries),
                     "indexFormat": metadata["format"], "indexSchemaVersion": 10, "lineTextVersion": 4,
                     "searchEngineVersion": "7.0.2" if label == "wrong-engine" else "7.0.1"}
            if label == "missing-engine":
                del proof["searchEngineVersion"]
            elif label == "empty-engine":
                proof["searchEngineVersion"] = ""
            with self.subTest(case=label), self.assertRaises(ValueError):
                publish.inspect_index_archive(archive, proof)


if __name__ == "__main__":
    unittest.main()
