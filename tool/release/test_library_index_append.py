"""Real OpenPGP receipts, exact release snapshots, and interrupted append states."""
import copy
import io
import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from contextlib import contextmanager, redirect_stdout
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import library_index_append as append
import library_release_trust as trust
import publish_deferred_library_index as publish
from signing.common.provider import SigningError
from signing.providers.openpgp import OpenPgpProvider
from signing.release import assets, sums

SOURCE = "a" * 40
TAG = "1.0.0+900"
DATABASE = "v43-20261212161059"
DB_SHA = "d" * 64
DEB = "otzaria-1.0.0-linux.deb"
LIBRARY = "otzaria-1.0.0-library.tar.zst"
INDEX = "otzaria-1.0.0-library-index.tar.zst"


def record(name, data):
    return assets.Asset(name, len(data), append.digest(data))


def remote_row(name, data, identity):
    return {"name": name, "id": identity, "size": len(data),
            "digest": "sha256:" + append.digest(data), "state": "uploaded"}


def single(name, data):
    return {"kind": "single", "repository": append.APP, "releaseTag": TAG,
            **record(name, data).__dict__}


def write_files(directory, files):
    directory.mkdir(parents=True, exist_ok=True)
    for name, data in files.items():
        (directory / name).write_bytes(data)


def folder_files(directory):
    return {p.name: p.read_bytes() for p in directory.iterdir() if p.is_file()}


class SignedAppendCase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        missing = [name for name in ("bash", "gpg", "gpgconf", "git") if not shutil.which(name)]
        if missing:
            raise RuntimeError("required signing-test tools are missing: " + ", ".join(missing))
        temporary = tempfile.TemporaryDirectory(prefix="append-signing-test-")
        cls.addClassCleanup(temporary.cleanup)
        cls.class_root = Path(temporary.name)
        script = Path(__file__).resolve().parents[1] / "signing/scripts/new_openpgp_keys.sh"
        cls.providers = []
        for name in ("release", "other"):
            keys = cls.class_root / name
            result = subprocess.run(["bash", str(script), "--test", "--out", str(keys)],
                                    capture_output=True, text=True, timeout=120)
            if result.returncode:
                raise RuntimeError(result.stderr)
            primary = re.search(r"primary key\s+(\w+)", (keys / "fingerprints.txt").read_text())[1]
            provider = OpenPgpProvider({"authorizedFingerprints": [primary],
                "secretKey": (keys / "release-signing-subkey.secret.asc").read_text()})
            provider.initialize()
            cls.addClassCleanup(provider.cleanup)
            cls.providers.append(provider)
            if name == "release":
                cls.primary = primary
                cls.public_key = (keys / assets.SIGNING_KEY_NAME).read_bytes()
        cls.provider, cls.other_provider = cls.providers
        cls.template = cls.class_root / "fixture"
        cls.template.mkdir()
        cls._build_fixture()

    @classmethod
    @contextmanager
    def authority(cls):
        # Only the authority configuration changes; all production verification runs.
        with patch.object(trust, "authorized", return_value={cls.primary}), \
                patch.object(trust, "revoked_subkeys", return_value=set()), redirect_stdout(io.StringIO()):
            yield

    @classmethod
    def strict(cls, directory, release, source):
        with cls.authority():
            return trust.read_verified_manifest(directory, release, source)

    @classmethod
    def _build_fixture(cls):
        base = cls.template / "base"
        payloads = {DEB: b"published app binary", "otzaria-1.0.0-windows.exe": b"published installer",
                    LIBRARY + ".part-000": b"published packaged database"}
        library_part = record(LIBRARY + ".part-000", payloads[LIBRARY + ".part-000"]).__dict__
        library = {"kind": "split", "repository": append.APP, "releaseTag": TAG,
                   "name": LIBRARY, "size": library_part["size"], "sha256": library_part["sha256"],
                   "manifestAsset": LIBRARY + ".manifest.json", "parts": [library_part]}
        payloads[LIBRARY + ".manifest.json"] = append.json_bytes({
            "schemaVersion": 1, "archive": LIBRARY, "size": library["size"],
            "sha256": library["sha256"], "parts": library["parts"]})
        cls.original = {"schemaVersion": 1, "releaseTag": TAG, "releaseVersion": "1.0.0",
            "libraryReleaseTag": DATABASE, "libraryDbSha256": DB_SHA,
            "installerCapabilities": {"deferredLibraryIndex": {"schemaVersion": 1,
                "installers": ["otzaria-windows-x64"]}},
            "components": [
                {"id": "otzaria-linux-deb-x64", "assets": [single(DEB, payloads[DEB])]},
                {"id": "otzaria-windows-x64", "assets": [single("otzaria-1.0.0-windows.exe",
                    payloads["otzaria-1.0.0-windows.exe"])]},
                {"id": "library-full", "assets": [library]}]}
        payloads[append.MANIFEST] = append.json_bytes(cls.original)
        payloads[assets.SIGNING_KEY_NAME] = cls.public_key
        write_files(base, payloads)
        cls.provider.sign(base / append.MANIFEST)
        detailed = sums.build_assets_manifest(
            (append.local_record(p) for p in base.iterdir()), repository=append.APP, release_tag=TAG,
            source_commit=SOURCE, trigger_commit="b" * 40, workflow_run_id="900",
            workflow_ref="Otzaria/otzaria/.github/workflows/build-and-announce.yml@refs/heads/dev",
            signing_policy="self-signed", keyring_version=1)
        (base / assets.ASSETS_MANIFEST).write_text(detailed)
        cls.provider.sign(base / assets.ASSETS_MANIFEST)
        (base / assets.SUMS_NAME).write_text(sums.build_sums(append.local_record(p) for p in base.iterdir()))
        cls.provider.sign(base / assets.SUMS_NAME)
        cls.base_files = folder_files(base)
        cls.base_release = {"id": 500000001, "tag_name": TAG, "target_commitish": SOURCE,
            "draft": False, "prerelease": False, "published_at": "2026-12-12T18:00:00Z",
            "assets": [remote_row(name, data, i + 1000)
                       for i, (name, data) in enumerate(sorted(cls.base_files.items()))]}
        deb = next(row for row in cls.base_release["assets"] if row["name"] == DEB)
        compressed = b"the same compressed index bytes are renamed and split, never recompressed"
        cls.provenance = {"libraryReleaseTag": DATABASE, "seforimDbZstSha256": DB_SHA,
            "channel": "released", "indexArchiveSha256": append.digest(compressed),
            "indexFormat": "otzaria-search-index", "indexSchemaVersion": 10, "lineTextVersion": 4,
            "searchEngineVersion": "7.0.1",
            "indexUncompressedBytes": 200,
            "otzaria": {"sha": SOURCE, "releaseTag": TAG, "appVersion": "1.0.0+900",
                "releasedApp": {"format": "otzaria-released-app-v1", "repository": append.APP,
                    "releaseId": cls.base_release["id"], "releaseTag": TAG, "releaseVersion": "1.0.0",
                    "architecture": "x86_64", "sourceExpectation": {"sha": SOURCE},
                    "runtimeApp": {"fullVersion": "1.0.0+900"},
                    "package": {"Package": "otzaria", "Architecture": "amd64"},
                    "asset": {"id": deb["id"], **record(DEB, payloads[DEB]).__dict__}}}}
        provenance = append.json_bytes(cls.provenance)
        cls.source_release = {"id": 600000001, "tag_name": DATABASE, "draft": False,
            "prerelease": False, "published_at": "2026-12-12T17:00:00Z", "assets": [
                remote_row(append.PROVENANCE, provenance, 6001),
                remote_row(publish.ARCHIVE, compressed, 6002)]}
        cls.source_files = {append.PROVENANCE: provenance, publish.ARCHIVE: compressed}
        additions = cls.template / "additions"
        half = len(compressed) // 2
        cls.addition_files = {INDEX + ".part-000": compressed[:half], INDEX + ".part-001": compressed[half:],
                              append.PROVENANCE: provenance}
        parts = [record(name, data).__dict__ for name, data in cls.addition_files.items() if ".part-" in name]
        cls.addition_files[INDEX + ".manifest.json"] = append.json_bytes({"schemaVersion": 1,
            "archive": INDEX, "size": len(compressed), "sha256": append.digest(compressed), "parts": parts})
        write_files(additions, cls.addition_files)
        cls.intended = copy.deepcopy(cls.original)
        cls.intended["components"].append({"id": "library-index", "type": "library-index", "required": False,
            "dependsOn": ["library-full"], "installedBy": ["otzaria-windows-x64"], "assets": [{
                "kind": "split", "repository": append.APP, "releaseTag": TAG, "name": INDEX,
                "manifestAsset": INDEX + ".manifest.json", "size": len(compressed),
                "sha256": append.digest(compressed), "parts": parts}]})
        intended = cls.template / "intended.json"
        intended.write_bytes(append.json_bytes(cls.intended))
        cls.receipt = append.create_receipt(cls.base_release, base, SOURCE, cls.source_release,
            intended, additions, cls.provider, strict=cls.strict)
        cls.plan = append.read_receipt(cls.receipt, cls.base_release, cls.provider, strict=cls.strict)
        (cls.template / append.RECEIPT).write_bytes(cls.receipt)
        (cls.template / "release.json").write_bytes(append.json_bytes(cls.base_release))
        publish.prepare_metadata(cls.plan, cls.receipt, base, cls.template / "metadata", cls.provider)
        cls.final_metadata = folder_files(cls.template / "metadata")

    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="append-case-")
        self.addCleanup(temporary.cleanup)
        self.work = Path(temporary.name)
        shutil.copytree(self.template, self.work, dirs_exist_ok=True)
        self.base_release = copy.deepcopy(type(self).base_release)
        self.plan = copy.deepcopy(type(self).plan)

    def read(self, data=None, release=None):
        return append.read_receipt(data or self.receipt, release or self.base_release,
                                   self.provider, strict=self.strict)

    def signed_plan(self, plan, *, sign_manifest=False, provider=None):
        signer = provider or self.provider
        if sign_manifest:
            intended = self.work / "alternate-manifest"
            intended.write_bytes(append.unblob(plan["manifest"]))
            signer.sign(intended)
            plan["manifestSignature"] = append.blob(Path(str(intended) + ".asc").read_bytes())
        path = self.work / "alternate-plan"
        path.write_bytes(append.json_bytes(plan))
        signer.sign(path)
        return append.json_bytes({"format": append.FORMAT, "payload": append.blob(path.read_bytes()),
            "signature": Path(str(path) + ".asc").read_text()})

    def current(self, additions=(), metadata=()):
        release = copy.deepcopy(self.base_release)
        files = dict(self.base_files)
        self.place(release, files, append.RECEIPT, self.receipt)
        for name in additions:
            self.place(release, files, name, self.addition_files[name])
        for name in metadata:
            self.place(release, files, name, self.final_metadata[name])
        return release, files

    @staticmethod
    def place(release, files, name, data, *, state="uploaded"):
        identity = max((r["id"] for r in release["assets"]), default=0) + 1
        release["assets"] = [r for r in release["assets"] if r["name"] != name]
        row = remote_row(name, data, identity)
        if state != "uploaded":
            row.update(state=state, size=0, digest=None)
        release["assets"].append(row)
        files[name] = data

    def partial(self, release, files):
        directory = self.work / "current-state"
        if directory.exists():
            shutil.rmtree(directory)
        write_files(directory, {name: data for name, data in files.items() if name in append.MUTABLE})
        return append.validate_partial_metadata(self.plan, self.receipt, release, directory, self.provider)


class ReceiptTest(SignedAppendCase):
    def test_invalid_intended_manifest_is_rejected_before_any_signing(self):
        path = self.work / "invalid-intended.json"
        invalid = copy.deepcopy(self.intended)
        invalid["components"][-1]["assets"][0]["sha256"] = "e" * 64
        path.write_bytes(append.json_bytes(invalid))
        with patch.object(self.provider, "sign", wraps=self.provider.sign) as sign:
            with self.assertRaises(ValueError):
                append.create_receipt(self.base_release, self.work / "base", SOURCE, self.source_release,
                    path, self.work / "additions", self.provider, strict=self.strict)
            self.assertEqual(sign.call_count, 0)
        self.assertFalse(Path(str(path) + ".asc").exists())

    def test_real_signature_round_trip_and_no_checksum_cycle(self):
        plan = self.read()
        self.assertEqual(json.loads(append.unblob(plan["manifest"])), self.intended)
        self.assertNotIn(append.RECEIPT, plan["metadata"])
        detailed = json.loads(self.final_metadata[assets.ASSETS_MANIFEST])
        receipt = next(r for r in detailed["assets"] if r["name"] == append.RECEIPT)
        self.assertEqual(receipt["sha256"], append.digest(self.receipt))
        expected = sums.parse_sums(self.final_metadata[assets.SUMS_NAME].decode())
        self.assertEqual(expected[append.RECEIPT], append.digest(self.receipt))
        self.assertEqual(expected[append.MANIFEST + ".asc"],
                         append.digest(append.unblob(plan["manifestSignature"])))
        release, files = self.current(self.addition_files, append.UPLOAD_ORDER)
        directory = self.work / "complete"
        write_files(directory, {n: files[n] for n in trust.SIGNED_FILES})
        self.assertEqual(self.strict(directory, release, SOURCE), self.intended)

    def test_missing_fields_unknown_format_and_unsigned_legacy_proof_are_rejected(self):
        wrapper = json.loads(self.receipt)
        for key in wrapper:
            with self.subTest(missing=key), self.assertRaises(ValueError):
                self.read(append.json_bytes({k: v for k, v in wrapper.items() if k != key}))
        for data in ({**wrapper, "format": "sha-only-v0"}, {**wrapper, "sha256": append.digest(self.receipt)},
                     {"sha256": append.digest(append.unblob(wrapper["payload"]))}):
            with self.subTest(wrapper=data.keys()), self.assertRaises(ValueError):
                self.read(append.json_bytes(data))
        with self.assertRaises(ValueError):
            self.read(b" " * (append.MAX_RECEIPT_BYTES + 1))

    def test_tampered_payload_bad_base64_and_untrusted_signature_are_rejected(self):
        wrapper = json.loads(self.receipt)
        for payload in (append.blob(b"{}"), "not base64"):
            with self.subTest(payload=payload), self.assertRaises(ValueError):
                self.read(append.json_bytes({**wrapper, "payload": payload}))
        with self.assertRaisesRegex(ValueError, "signature"):
            self.read(self.signed_plan(self.plan, provider=self.other_provider))

    def test_every_signed_plan_field_and_base_metadata_file_is_required(self):
        for key in self.plan:
            changed = copy.deepcopy(self.plan)
            del changed[key]
            with self.subTest(field=key), self.assertRaises(ValueError):
                self.read(self.signed_plan(changed))
        for name in trust.SIGNED_FILES:
            changed = copy.deepcopy(self.plan)
            del changed["metadata"][name]
            with self.subTest(metadata=name), self.assertRaises(ValueError):
                self.read(self.signed_plan(changed))

    def test_wrapping_tampered_original_metadata_in_a_valid_receipt_does_not_authorize_it(self):
        for name in (append.MANIFEST, assets.ASSETS_MANIFEST, assets.SUMS_NAME,
                     append.MANIFEST + ".asc", assets.SIGNING_KEY_NAME):
            changed = copy.deepcopy(self.plan)
            changed["metadata"][name] = append.blob(b"forged original metadata")
            with self.subTest(name=name), self.assertRaises((ValueError, SigningError)):
                self.read(self.signed_plan(changed))

    def test_intended_manifest_needs_its_own_valid_signature(self):
        for sig in (b"", b"forged signature"):
            changed = copy.deepcopy(self.plan)
            changed["manifestSignature"] = append.blob(sig)
            with self.subTest(signature=sig), self.assertRaisesRegex(ValueError, "assistant manifest signature"):
                self.read(self.signed_plan(changed))

    def test_receipt_is_bound_to_exact_published_application_identity(self):
        for change in ({"id": self.base_release["id"] + 1}, {"tag_name": "1.0.0+901"},
                       {"draft": True}, {"prerelease": True}, {"published_at": None}):
            release = {**self.base_release, **change}
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.read(release=release)
        for key, value in (("repository", "Other/repo"), ("sourceCommit", "b" * 40),
                           ("libraryReleaseTag", "v44-20261212161059")):
            changed = {**self.plan, key: value}
            with self.subTest(field=key), self.assertRaises(ValueError):
                self.read(self.signed_plan(changed))

    def test_intent_cannot_change_existing_metadata_or_advertise_unsupported_installers(self):
        mutations = [lambda m: m.update(releaseVersion="2.0.0"),
            lambda m: m.update(unrelated="field"), lambda m: m["components"].pop(0),
            lambda m: m["components"][-1].update(required=True),
            lambda m: m["components"][-1].update(dependsOn=[]),
            lambda m: m["components"][-1].update(installedBy=["otzaria-windows-full"])]
        for index, mutate in enumerate(mutations):
            intended = copy.deepcopy(self.intended)
            mutate(intended)
            changed = {**self.plan, "manifest": append.blob(append.json_bytes(intended))}
            with self.subTest(mutation=index), self.assertRaises(ValueError):
                self.read(self.signed_plan(changed, sign_manifest=True))

    def test_additions_are_exact_and_cannot_omit_duplicate_or_change_a_part(self):
        first = self.plan["additions"][0]
        variants = [self.plan["additions"][:-1], self.plan["additions"] + [first],
            self.plan["additions"] + [record("unrelated.bin", b"x").__dict__],
            [{**a, "size": a["size"] + 1} if ".part-000" in a["name"] else a
             for a in self.plan["additions"]]]
        for index, additions in enumerate(variants):
            with self.subTest(mutation=index), self.assertRaises((ValueError, SigningError)):
                self.read(self.signed_plan({**self.plan, "additions": additions}))

    def test_compressed_index_sha_is_identical_to_the_source_provenance(self):
        intended = copy.deepcopy(self.intended)
        intended["components"][-1]["assets"][0]["sha256"] = "e" * 64
        changed = {**self.plan, "manifest": append.blob(append.json_bytes(intended))}
        with self.assertRaises(ValueError):
            self.read(self.signed_plan(changed, sign_manifest=True))

    def test_index_proof_rejects_legacy_sha_only_and_wrong_runtime_deb_or_database(self):
        variants = []
        for path, value in [(('seforimDbZstSha256',), "e" * 64), (('channel',), "candidate"),
                (('libraryReleaseTag',), "v44-20261212161059"),
                (('otzaria', 'releasedApp', 'releaseId'), 500000002),
                (('otzaria', 'releasedApp', 'asset', 'id'), 3),
                (('otzaria', 'releasedApp', 'asset', 'size'), 1),
                (('otzaria', 'releasedApp', 'asset', 'sha256'), "e" * 64),
                (('otzaria', 'releasedApp', 'package', 'Architecture'), "arm64"),
                (('otzaria', 'releasedApp', 'runtimeApp', 'fullVersion'), "2.0.0+1")]:
            proof = copy.deepcopy(self.provenance)
            target = proof
            for key in path[:-1]:
                target = target[key]
            target[path[-1]] = value
            variants.append(proof)
        legacy = copy.deepcopy(self.provenance)
        del legacy["otzaria"]["releasedApp"]
        variants.append(legacy)
        for index, proof in enumerate(variants):
            data = append.json_bytes(proof)
            changed = copy.deepcopy(self.plan)
            changed["provenance"] = append.blob(data)
            changed["additions"] = [record(append.PROVENANCE, data).__dict__ if a["name"] == append.PROVENANCE else a
                                    for a in changed["additions"]]
            changed["sourceRelease"]["assets"] = [remote_row(append.PROVENANCE, data, r["id"])
                if r["name"] == append.PROVENANCE else r for r in changed["sourceRelease"]["assets"]]
            with self.subTest(mutation=index), self.assertRaises(ValueError):
                self.read(self.signed_plan(changed))

    def test_every_partial_upload_transition_is_recoverable(self):
        release, files = self.current()
        self.assertEqual(self.partial(release, files), self.intended)
        for name in [*(a["name"] for a in self.plan["additions"]), *append.UPLOAD_ORDER]:
            final = self.addition_files.get(name, self.final_metadata.get(name))
            release["assets"] = [r for r in release["assets"] if r["name"] != name]
            with self.subTest(name=name, state="missing"):
                self.assertEqual(self.partial(release, files), self.intended)
            self.place(release, files, name, final, state="starter")
            with self.subTest(name=name, state="starter"):
                self.assertEqual(self.partial(release, files), self.intended)
            self.place(release, files, name, final)
            with self.subTest(name=name, state="uploaded"):
                self.assertEqual(self.partial(release, files), self.intended)

    def test_unknown_extras_and_core_missing_id_size_digest_or_state_changes_are_rejected(self):
        for name in ("unknown.bin", "unknown.json", "unknown.asc"):
            release, files = self.current()
            self.place(release, files, name, b"unplanned")
            with self.subTest(extra=name), self.assertRaises(ValueError):
                self.partial(release, files)
        core = next(r for r in self.base_release["assets"] if r["name"] == DEB)
        for change in (None, {"id": core["id"] + 100}, {"size": core["size"] + 1},
                       {"digest": "sha256:" + "f" * 64}, {"state": "starter"}):
            release, files = self.current()
            release["assets"] = [dict(r, **change) if r["name"] == DEB and change else r
                                 for r in release["assets"] if change is not None or r["name"] != DEB]
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.partial(release, files)

    def test_uploaded_additions_receipt_and_local_metadata_must_match_exactly(self):
        for name in [*self.addition_files, append.RECEIPT]:
            release, files = self.current(self.addition_files)
            self.place(release, files, name, b"different bytes")
            with self.subTest(name=name), self.assertRaises(ValueError):
                self.partial(release, files)
        release, files = self.current()
        files[append.MANIFEST] += b" "
        with self.assertRaisesRegex(ValueError, "differs from GitHub"):
            self.partial(release, files)

    def test_all_identifying_metadata_missing_is_not_recovery(self):
        release, files = self.current()
        release["assets"] = [r for r in release["assets"] if r["name"] not in append.MUTABLE]
        with self.assertRaisesRegex(ValueError, "no published metadata"):
            self.partial(release, files)

    def test_stale_receipt_cannot_revert_a_later_legitimate_signed_refresh(self):
        release, files = self.current(self.addition_files, append.UPLOAD_ORDER)
        later = self.work / "later"
        write_files(later, files)
        manifest = copy.deepcopy(self.intended)
        manifest["components"][-1]["description"] = "newer assistant metadata"
        (later / append.MANIFEST).write_bytes(append.json_bytes(manifest))
        self.provider.sign(later / append.MANIFEST)
        detailed = json.loads(self.final_metadata[assets.ASSETS_MANIFEST])
        detailed["assets"] = json.loads(sums.build_assets_manifest(
            (append.local_record(p) for p in later.iterdir()), repository=append.APP, release_tag=TAG,
            source_commit=SOURCE, trigger_commit="b" * 40, workflow_run_id="900",
            workflow_ref=detailed["workflowRef"], signing_policy="self-signed"))["assets"]
        (later / assets.ASSETS_MANIFEST).write_bytes(append.json_bytes(detailed))
        self.provider.sign(later / assets.ASSETS_MANIFEST)
        (later / assets.SUMS_NAME).write_text(sums.build_sums(append.local_record(p) for p in later.iterdir()))
        self.provider.sign(later / assets.SUMS_NAME)
        for name in append.MUTABLE:
            self.place(release, files, name, (later / name).read_bytes())
        self.assertEqual(self.strict(later, release, SOURCE), manifest)
        with self.assertRaisesRegex(ValueError, "neither original nor intended"):
            self.partial(release, files)

    def test_recovery_requires_a_receipt_and_the_same_source_commit(self):
        with self.assertRaisesRegex(ValueError, "no signed index append receipt"):
            append.recoverable_manifest(self.base_release, SOURCE)
        release, files = self.current()

        def fetch(snapshot, name, directory):
            path = directory / name
            path.write_bytes(files[name])
            return path

        verifier = OpenPgpProvider({"authorizedFingerprints": [self.primary],
            "publicKeyFile": str(self.work / "base" / assets.SIGNING_KEY_NAME)})
        with self.assertRaisesRegex(ValueError, "another published source"):
            append.recoverable_manifest(release, "b" * 40, fetch=fetch,
                                       provider_factory=lambda: verifier, strict=self.strict)
        self.assertIsNone(verifier._home)


if __name__ == "__main__":
    unittest.main()
