"""Records -> SHA256SUMS / assets manifest -> OpenPGP signatures -> offline verification.

The signature tests use real gpg with throw-away TEST keys (skipped without bash/gpg)."""
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

from signing.common.provider import SigningError
from signing.providers.openpgp import OpenPgpProvider
from signing.release import assets as A
from signing.release import cli as release_cli
from signing.release import sums as S

SCRIPTS = Path(__file__).resolve().parent.parent / "scripts"
BASH = shutil.which("bash")
HAVE_GPG = bool(BASH and shutil.which("gpg"))
SHA_A, SHA_B, SHA_C = "a" * 64, "b" * 64, "c" * 64


def record(*assets):
    return json.dumps([{"name": n, "size": s, "sha256": h} for n, s, h in assets])


class RecordsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)

    def write(self, directory, text):
        folder = self.root / directory
        folder.mkdir(parents=True, exist_ok=True)
        (folder / A.RECORD_FILE).write_text(text, encoding="utf-8")
        return folder

    def test_merges_records_of_several_jobs_sorted(self):
        self.write("otzaria-release-record-windows", record(("otzaria-windows.zip", 10, SHA_A)))
        self.write("otzaria-release-record-linux", record(("otzaria-1.0-linux.deb", 20, SHA_B), ("a.rpm", 5, SHA_C)))
        names = [a.name for a in A.load_records([self.root])]
        self.assertEqual(names, ["a.rpm", "otzaria-1.0-linux.deb", "otzaria-windows.zip"])

    def test_identical_duplicate_is_merged_but_conflicting_one_is_refused(self):
        self.write("r1", record(("x.zip", 1, SHA_A)))
        self.write("r2", record(("x.zip", 1, SHA_A)))
        self.assertEqual(len(A.load_records([self.root])), 1)
        self.write("r3", record(("x.zip", 1, SHA_B)))
        with self.assertRaisesRegex(SigningError, "two different contents"):
            A.load_records([self.root])

    def test_bad_entries_are_refused(self):
        bad = [
            record(("../evil", 1, SHA_A)),
            record(("a b.zip", 1, SHA_A)),
            record(("a.zip\n", 1, SHA_A)),
            record(("a.zip", 1, SHA_A + "\n")),
            record(("a;rm.zip", 1, SHA_A)),
            record(("ok.zip", -1, SHA_A)),
            record(("ok.zip", 1, "xyz")),
            record(("ok.zip", 1, "A" * 64 + "0")),
            "{}",
            "not json",
        ]
        for text in bad:
            folder = self.write("bad", text)
            with self.assertRaises(SigningError, msg=text):
                A.load_records([folder])

    def test_no_record_at_all_is_an_error_not_an_empty_release(self):
        with self.assertRaisesRegex(SigningError, "no release record"):
            A.load_records([self.root])

    def test_uppercase_sha_is_normalised(self):
        folder = self.write("u", record(("x.zip", 1, SHA_A.upper())))
        self.assertEqual(A.load_records([folder])[0].sha256, SHA_A)


class ClassificationTest(unittest.TestCase):
    def test_names_of_a_real_release(self):
        cases = {
            "otzaria-0.9.98-windows.exe": ("windows", "x64", "installer", "authenticode"),
            "otzaria-0.9.98-windows_arm64.exe": ("windows", "arm64", "installer", "authenticode"),
            "otzaria-0.9.98-windows-full.exe.part-000": ("windows", "x64", "split-part", "none"),
            "otzaria-0.9.98+99803-99803.aarch64.rpm": ("linux", "arm64", "installer", "rpm"),
            "otzaria-0.9.98+99803-linux.deb": ("linux", "x64", "installer", "none"),
            "otzaria-macos.dmg": ("macos", "universal", "installer", "codesign"),
            "otzaria-macos.zip": ("macos", "universal", "archive", "none"),
            "app-release.apk": ("android", "any", "installer", "apk-v2-v3"),
            "otzaria-release-manifest.json": ("shared", "any", "manifest", "none"),
            "Otzaria-Download-Assistant-windows.exe": ("windows", "x64", "download-assistant", "authenticode"),
            "Otzaria-Download-Assistant-linux-arm64.tar.gz": ("linux", "arm64", "download-assistant", "none"),
            "otzaria-update-linux-x64-1_1-to-2_2.zip": ("linux", "x64", "update-package", "none"),
            "otzaria-dart-symbols-windows-x64.debug": ("windows", "x64", "symbols", "none"),
            "otzaria-dart-symbols-android-arm.debug": ("android", "arm", "symbols", "none"),
        }
        for name, expected in cases.items():
            info = A.classify(name)
            got = (info["platform"], info["architecture"], info["kind"], info["nativeSignature"])
            self.assertEqual(got, expected, name)


class SumsAndManifestTest(unittest.TestCase):
    ASSETS = [
        A.Asset("b.zip", 2, SHA_B),
        A.Asset("a.zip", 1, SHA_A),
        A.Asset("otzaria-1.0-linux.deb", 3, SHA_C),
    ]

    def test_sums_are_sorted_stable_and_sha256sum_compatible(self):
        text = S.build_sums(self.ASSETS)
        self.assertEqual(text, f"{SHA_A}  a.zip\n{SHA_B}  b.zip\n{SHA_C}  otzaria-1.0-linux.deb\n")
        self.assertEqual(S.build_sums(list(reversed(self.ASSETS))), text)
        self.assertEqual(S.parse_sums(text), {"a.zip": SHA_A, "b.zip": SHA_B, "otzaria-1.0-linux.deb": SHA_C})

    def test_signature_material_is_not_listed_in_what_it_signs(self):
        text = S.build_sums(self.ASSETS + [A.Asset("SHA256SUMS", 1, SHA_A), A.Asset("SHA256SUMS.asc", 1, SHA_B)])
        self.assertNotIn("SHA256SUMS", text)

    def test_empty_release_is_refused(self):
        with self.assertRaises(SigningError):
            S.build_sums([])

    def test_parse_rejects_malformed_and_dangerous_lines(self):
        for line in (f"{SHA_A} a.zip", f"{SHA_A}  ../x", f"{SHA_A}  a b", "short  a.zip", f"{SHA_A}  a.zip\n{SHA_B}  a.zip"):
            with self.assertRaises(SigningError, msg=line):
                S.parse_sums(line + "\n")

    def test_manifest_is_deterministic_and_complete(self):
        kwargs = dict(repository="Otzaria/otzaria", release_tag="1.0+5", source_commit="s" * 40, trigger_commit="t" * 40,
                      workflow_run_id="7", workflow_ref="Otzaria/otzaria/.github/workflows/build-and-announce.yml@refs/heads/dev",
                      signing_policy="self-signed")
        one = S.build_assets_manifest(self.ASSETS, **kwargs)
        two = S.build_assets_manifest(list(reversed(self.ASSETS)), **kwargs)
        self.assertEqual(one, two)
        self.assertTrue(one.endswith("}\n"))
        data = json.loads(one)
        self.assertEqual([a["name"] for a in data["assets"]], ["a.zip", "b.zip", "otzaria-1.0-linux.deb"])
        self.assertEqual(data["sourceCommit"], "s" * 40)
        self.assertEqual(data["triggerCommit"], "t" * 40)
        self.assertEqual(data["assets"][0]["sha256"], SHA_A)

    def test_manifest_does_not_list_itself_or_the_sums(self):
        extra = self.ASSETS + [A.Asset(A.ASSETS_MANIFEST, 1, SHA_A), A.Asset("SHA256SUMS", 1, SHA_B)]
        text = S.build_assets_manifest(extra, repository="r", release_tag="t", source_commit="s", trigger_commit="t",
                                       workflow_run_id="1", workflow_ref="w", signing_policy="p")
        self.assertNotIn("SHA256SUMS", text)
        self.assertNotIn(A.ASSETS_MANIFEST, text)

    def test_compare_with_github_catches_every_kind_of_mismatch(self):
        recorded = [A.Asset("a.zip", 1, SHA_A), A.Asset("b.zip", 2, SHA_B)]
        good = [{"name": "a.zip", "size": 1, "digest": f"sha256:{SHA_A}", "state": "uploaded"},
                {"name": "b.zip", "size": 2, "digest": f"sha256:{SHA_B}", "state": "uploaded"}]
        self.assertEqual(S.compare_with_github(recorded, good), [])
        wrong_digest = [dict(good[0], digest=f"sha256:{SHA_C}"), good[1]]
        self.assertTrue(any("does not match the record" in p for p in S.compare_with_github(recorded, wrong_digest)))
        no_digest = [dict(good[0], digest=None), good[1]]
        self.assertTrue(S.compare_with_github(recorded, no_digest))
        wrong_size = [dict(good[0], size=9), good[1]]
        self.assertTrue(any("size" in p for p in S.compare_with_github(recorded, wrong_size)))
        self.assertTrue(any("not in the release" in p for p in S.compare_with_github(recorded, good[:1])))
        extra = good + [{"name": "sneaky.exe", "size": 1, "digest": f"sha256:{SHA_C}", "state": "uploaded"}]
        self.assertTrue(any("in no record" in p for p in S.compare_with_github(recorded, extra)))
        partial = [dict(good[0], state="starter"), good[1]]
        self.assertTrue(any("not fully uploaded" in p for p in S.compare_with_github(recorded, partial)))
        for name in (A.SUMS_NAME, A.SUMS_SIGNATURE, A.ASSETS_MANIFEST, "VERIFY.md", "x.json.asc"):
            with self.subTest(name=name):
                uploaded = {"name": name, "size": 1, "digest": f"sha256:{SHA_A}", "state": "uploaded"}
                signed = good + [uploaded]
                self.assertTrue(any("in no record" in p for p in S.compare_with_github(recorded, signed)))
                signed_records = recorded + [A.Asset(name, 1, SHA_A)]
                self.assertEqual(S.compare_with_github(signed_records, signed), [])
                wrong = good + [dict(uploaded, digest=f"sha256:{SHA_B}")]
                self.assertTrue(S.compare_with_github(signed_records, wrong))


class VerifyDocTest(unittest.TestCase):
    FP = "BA07EA9392CB521DA968A1E3671585E3827AA8C2"

    def test_fingerprint_tag_and_repository_are_filled_in(self):
        from signing.release.verify_doc import build_verify_doc

        text = build_verify_doc(repository="Otzaria/otzaria", tag="1.0+5", fingerprint=self.FP.lower())
        self.assertIn("BA07 EA93 92CB 521D A968 A1E3 6715 85E3 827A A8C2", text)
        self.assertIn(f"gpg --fingerprint {self.FP}", text)
        self.assertIn("gh attestation verify FILE --repo Otzaria/otzaria", text)
        self.assertIn("1.0+5", text)
        self.assertIn("אימות", text)  # bilingual

    def test_a_malformed_fingerprint_is_refused(self):
        from signing.release.verify_doc import build_verify_doc

        with self.assertRaises(SigningError):
            build_verify_doc(repository="r", tag="t", fingerprint="not hex")

    def test_attest_subjects_use_the_checksums_format(self):
        text = S.build_attest_subjects([
            A.Asset("x.zip", 1, SHA_A), A.Asset("a_b", 1, SHA_B),
            A.Asset(A.SUMS_NAME, 1, SHA_C), A.Asset(A.SUMS_SIGNATURE, 1, SHA_A),
        ])
        self.assertEqual(text, f"{SHA_C}  SHA256SUMS\n{SHA_A}  SHA256SUMS.asc\n{SHA_B}  a_b\n{SHA_A}  x.zip\n")
        self.assertEqual(S.build_attest_subjects([]), "")

    def test_sha256sums_and_its_signature_are_attested_although_they_are_not_in_sha256sums(self):
        """Found by the first real end-to-end run: the gate wanted attestations for SHA256SUMS and
        SHA256SUMS.asc, but the subject list was built with build_sums, which leaves both out."""
        assets = [A.Asset("x.zip", 1, SHA_A), A.Asset(A.SUMS_NAME, 1, SHA_B), A.Asset(A.SUMS_SIGNATURE, 1, SHA_C)]
        subjects = S.build_attest_subjects(assets)
        self.assertIn(f"{SHA_B}  {A.SUMS_NAME}\n", subjects)
        self.assertIn(f"{SHA_C}  {A.SUMS_SIGNATURE}\n", subjects)
        self.assertNotIn(A.SUMS_NAME, S.build_sums(assets), "...while SHA256SUMS itself still must not list them")


class EvidenceCommandTest(unittest.TestCase):
    def test_evidence_is_recorded_per_file_and_bound_to_its_bytes(self):
        import json as _json
        import tempfile as _tempfile
        from signing.release import cli as release_cli
        from signing.release import gate as G

        with _tempfile.TemporaryDirectory() as tmp:
            record = Path(tmp) / "record"
            installer = Path(tmp) / "otzaria-1.0-windows.exe"
            installer.write_bytes(b"installer bytes")
            args = ["evidence", "--record-dir", str(record), "--file", str(installer), "--method", "authenticode", "--signer", "ab:" * 15 + "ab"]
            self.assertEqual(release_cli.main(args), 0)
            entries = _json.loads((record / G.EVIDENCE_FILE).read_text())
            self.assertEqual(len(entries), 1)
            self.assertEqual(entries[0]["sha256"], S.sha256_file(installer))
            self.assertEqual(entries[0]["method"], "authenticode")
            self.assertTrue(entries[0]["verified"])
            # recording the same file again replaces, it does not duplicate
            installer.write_bytes(b"changed")
            self.assertEqual(release_cli.main(args), 0)
            entries = _json.loads((record / G.EVIDENCE_FILE).read_text())
            self.assertEqual([e["sha256"] for e in entries], [S.sha256_file(installer)])
            # the gate reads exactly this file
            self.assertEqual(set(G.load_evidence([record])), {"otzaria-1.0-windows.exe"})

    def test_evidence_for_a_missing_file_is_refused(self):
        from signing.release import cli as release_cli

        self.assertEqual(release_cli.main(["evidence", "--record-dir", "nowhere", "--file", "does-not-exist.exe", "--method", "rpm"]), 1)


def run(args, **kw):
    return subprocess.run(args, capture_output=True, text=True, **kw)


@unittest.skipUnless(HAVE_GPG, "bash and gpg are required")
class SignedReleaseEndToEndTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        base = Path(cls.tmp.name)
        for name in ("keys", "other"):
            result = run([BASH, str(SCRIPTS / "new_openpgp_keys.sh"), "--test", "--out", str(base / name)])
            assert result.returncode == 0, result.stderr
        cls.keys = base / "keys"
        cls.other = base / "other"
        cls.primary = re.search(r"primary key\s+(\w+)", (cls.keys / "fingerprints.txt").read_text()).group(1)
        cls.other_primary = re.search(r"primary key\s+(\w+)", (cls.other / "fingerprints.txt").read_text()).group(1)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def setUp(self):
        environment = patch.dict(os.environ, {"SIGNING_ENVIRONMENT": "test"})
        environment.start()
        self.addCleanup(environment.stop)
        self.work = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.work, ignore_errors=True)
        self.release = self.work / "release"
        self.release.mkdir()
        self.files = {"a.zip": b"alpha" * 100, "b.json": b'{"x": 1}\n', "c.apk": b"\x00apk"}
        records = []
        for name, content in self.files.items():
            (self.release / name).write_bytes(content)
            import hashlib

            records.append((name, len(content), hashlib.sha256(content).hexdigest()))
        (self.release / A.LEGACY_MANIFEST).write_text('{"legacy": true, "releaseTag": "1.0+1"}\n')
        legacy = (self.release / A.LEGACY_MANIFEST).read_bytes()
        records.append((A.LEGACY_MANIFEST, len(legacy), hashlib.sha256(legacy).hexdigest()))
        rec = self.work / "records" / "r1"
        rec.mkdir(parents=True)
        (rec / A.RECORD_FILE).write_text(record(*records))
        out = io.StringIO()
        with redirect_stdout(out):
            code = release_cli.main(["build", "--records", str(self.work / "records"), "--out", str(self.release),
                                     "--repository", "Otzaria/otzaria", "--tag", "1.0+1", "--source-commit", "s" * 40,
                                     "--trigger-commit", "t" * 40, "--run-id", "1", "--workflow-ref", "w"])
        self.assertEqual(code, 0, out.getvalue())

    def sign_all(self, key_dir=None, primary=None):
        key_dir = key_dir or self.keys
        provider = OpenPgpProvider({
            "authorizedFingerprints": [primary or self.primary],
            "secretKey": (key_dir / "release-signing-subkey.secret.asc").read_text(),
            "passphrase": "",
        })
        try:
            provider.initialize()
            for name in (A.ASSETS_MANIFEST, A.LEGACY_MANIFEST):
                provider.sign(self.release / name)
            shutil.copy(key_dir / A.SIGNING_KEY_NAME, self.release / A.SIGNING_KEY_NAME)
            records = [
                A.Asset(path.name, path.stat().st_size, S.sha256_file(path))
                for path in self.release.iterdir() if path.name not in A.EXCLUDED_FROM_SUMS
            ]
            sums_path = self.release / A.SUMS_NAME
            sums_path.write_text(S.build_sums(records), encoding="utf-8", newline="\n")
            provider.sign(sums_path)
        finally:
            provider.cleanup()

    def verify(self, fingerprint=None, key_file=None):
        return release_cli.verify_release_folder(self.release, fingerprint or self.primary, key_file)

    def test_signed_release_verifies(self):
        self.sign_all()
        with redirect_stdout(io.StringIO()):
            self.assertEqual(self.verify(), [])

    def test_a_changed_asset_is_detected(self):
        self.sign_all()
        (self.release / "a.zip").write_bytes(b"tampered")
        with redirect_stdout(io.StringIO()):
            problems = self.verify()
        self.assertTrue(any("a.zip" in p and "does not match" in p for p in problems), problems)

    def test_an_unlisted_download_is_rejected(self):
        self.sign_all()
        (self.release / "unlisted.exe").write_bytes(b"unlisted fixture")
        with redirect_stdout(io.StringIO()):
            self.assertIn("unlisted.exe is not listed in SHA256SUMS", self.verify())

    def test_a_changed_sums_file_fails_the_signature(self):
        self.sign_all()
        path = self.release / A.SUMS_NAME
        path.write_text(path.read_text().replace("a" * 1, "e", 1))
        with redirect_stdout(io.StringIO()):
            problems = self.verify()
        self.assertTrue(any("does not verify" in p for p in problems), problems)

    def test_a_deleted_signature_is_detected(self):
        self.sign_all()
        (self.release / (A.SUMS_NAME + ".asc")).unlink()
        with redirect_stdout(io.StringIO()):
            self.assertTrue(any("signature file missing" in p for p in self.verify()))

    def test_a_deleted_companion_signature_is_detected(self):
        self.sign_all()
        (self.release / (A.LEGACY_MANIFEST + ".asc")).unlink()
        with redirect_stdout(io.StringIO()):
            self.assertTrue(any(A.LEGACY_MANIFEST + ".asc" in p for p in self.verify()))

    def test_a_fake_public_key_does_not_pass_the_pinned_fingerprint(self):
        self.sign_all()
        # an attacker re-signs everything with their own key and ships their own public key
        attacker = OpenPgpProvider({
            "authorizedFingerprints": [self.other_primary],
            "secretKey": (self.other / "release-signing-subkey.secret.asc").read_text(),
        })
        try:
            attacker.initialize()
            for name in (A.SUMS_NAME, A.ASSETS_MANIFEST, A.LEGACY_MANIFEST):
                attacker.sign(self.release / name)
        finally:
            attacker.cleanup()
        shutil.copy(self.other / "otzaria-release-signing-key.asc", self.release / A.SIGNING_KEY_NAME)
        with redirect_stdout(io.StringIO()):
            problems = self.verify()  # pinned to the REAL fingerprint
        self.assertTrue(any("unauthorized key" in p for p in problems), problems)

    def test_signing_with_an_unauthorized_key_is_refused_before_anything_is_written(self):
        with self.assertRaisesRegex(SigningError, "not an authorized signing identity"):
            self.sign_all(key_dir=self.other, primary=self.primary)
        self.assertFalse((self.release / (A.SUMS_NAME + ".asc")).exists())

    def test_two_authorized_keys_still_pin_the_actual_signer(self):
        fingerprint_file = self.work / "signing-fingerprint"
        sums_path = self.release / A.SUMS_NAME
        env = {
            "SIGNING_ENVIRONMENT": "test",
            "SIGNING_TEST_FINGERPRINTS_RELEASE_MANIFEST": f"{self.other_primary},{self.primary}",
            "RELEASE_GPG_PRIVATE_SUBKEY": (self.keys / "release-signing-subkey.secret.asc").read_text(),
            "RELEASE_GPG_PASSPHRASE": "",
        }
        with patch.dict(os.environ, env), redirect_stdout(io.StringIO()):
            self.assertEqual(release_cli.main(["sign", "--fingerprint-out", str(fingerprint_file), str(sums_path)]), 0)
        fingerprint = fingerprint_file.read_text().strip()
        self.assertEqual(fingerprint, self.primary)

        key_file = self.keys / A.SIGNING_KEY_NAME
        with redirect_stdout(io.StringIO()):
            problems = self.verify(self.other_primary, key_file)
        self.assertTrue(any("unauthorized key" in problem for problem in problems), problems)

    def test_signing_rejects_a_full_private_key_export(self):
        provider = OpenPgpProvider({
            "authorizedFingerprints": [self.primary],
            "secretKey": (self.keys / "primary-key.secret.asc").read_text(),
        })
        try:
            with self.assertRaisesRegex(SigningError, "primary-key stub only"):
                provider.sign(self.release / A.SUMS_NAME)
            self.assertFalse((self.release / A.SUMS_SIGNATURE).exists())
        finally:
            provider.cleanup()

    def test_signing_without_any_authorized_fingerprint_is_refused(self):
        provider = OpenPgpProvider({"authorizedFingerprints": [], "secretKey": "x"})
        with self.assertRaises(SigningError):
            provider.sign(self.release / A.SUMS_NAME)

    def test_missing_public_key_is_reported(self):
        self.sign_all()
        (self.release / A.SIGNING_KEY_NAME).unlink()
        self.assertTrue(any("public key" in p for p in self.verify()))

    def test_offline_files_not_downloaded_are_simply_not_checked(self):
        self.sign_all()
        (self.release / "c.apk").unlink()
        with redirect_stdout(io.StringIO()):
            self.assertEqual(self.verify(), [])

    def test_cli_verify_exit_codes(self):
        self.sign_all()
        out = io.StringIO()
        with redirect_stdout(out):
            self.assertEqual(release_cli.main(["verify", "--dir", str(self.release), "--fingerprint", self.primary]), 0)
        self.assertIn("VERIFIED", out.getvalue())
        (self.release / "a.zip").write_bytes(b"x")
        with redirect_stdout(io.StringIO()):
            self.assertEqual(release_cli.main(["verify", "--dir", str(self.release), "--fingerprint", self.primary]), 1)

    def test_signing_and_public_key_import_support_unicode_paths_with_spaces(self):
        directory = self.work / "ספר עם רווחים"
        directory.mkdir()
        payload = directory / "נתוני שחרור.txt"
        payload.write_bytes("release fixture\n".encode("utf-8"))
        public = directory / "מפתח ציבורי.asc"
        shutil.copy(self.keys / A.SIGNING_KEY_NAME, public)
        signer = OpenPgpProvider({
            "authorizedFingerprints": [self.primary],
            "secretKey": (self.keys / "release-signing-subkey.secret.asc").read_text(),
        })
        verifier = OpenPgpProvider({
            "authorizedFingerprints": [self.primary],
            "publicKeyFile": str(public),
        })
        try:
            signer.sign(payload)
            self.assertEqual(verifier.verify(payload).fingerprint, self.primary)
            payload.write_bytes(b"tampered")
            with self.assertRaisesRegex(SigningError, "does not verify"):
                verifier.verify(payload)
        finally:
            try:
                signer.cleanup()
            finally:
                verifier.cleanup()

    def test_cleanup_removes_the_temporary_key_home(self):
        provider = OpenPgpProvider({"authorizedFingerprints": [self.primary],
                                    "secretKey": (self.keys / "release-signing-subkey.secret.asc").read_text()})
        provider.initialize()
        home = Path(provider._home)
        self.assertTrue(home.exists())
        provider.cleanup()
        provider.cleanup()
        self.assertFalse(home.exists())


    def test_library_reconciliation_authenticates_metadata_and_binds_the_commit(self):
        from unittest.mock import patch
        sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "release"))
        import library_release_trust as trust

        (self.release / A.LEGACY_MANIFEST).write_text('{"releaseTag": "1.0+1"}\n')
        self.sign_all()
        release = {"tag_name": "1.0+1", "assets": [
            {"name": p.name, "digest": "sha256:" + S.sha256_file(p)} for p in self.release.iterdir()]}
        metadata = self.work / "metadata"
        metadata.mkdir()
        for name in trust.SIGNED_FILES:
            shutil.copyfile(self.release / name, metadata / name)
        with patch.object(trust, "authorized", return_value={self.primary}):
            self.assertEqual(trust.read_verified_manifest(metadata, release, "s" * 40), {"releaseTag": "1.0+1"})
            with self.assertRaisesRegex(ValueError, "commit"):
                trust.read_verified_manifest(metadata, release, "b" * 40)
            bad = {**release, "assets": release["assets"] + [{"name": "extra.exe", "digest": "sha256:" + "a" * 64}]}
            with self.assertRaisesRegex(ValueError, "differ from signed checksums"):
                trust.read_verified_manifest(metadata, bad, "s" * 40)
            (metadata / A.LEGACY_MANIFEST).write_text("{}")
            with self.assertRaisesRegex(ValueError, "cannot authenticate"):
                trust.read_verified_manifest(metadata, release, "s" * 40)

    def test_late_semantic_metadata_is_resigned_without_changing_application_bytes(self):
        sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "release"))
        import refresh_release_metadata as refresh
        self.sign_all()
        release = {"tag_name": "1.0+1", "assets": [{"name": p.name, "size": p.stat().st_size,
                    "digest": "sha256:" + S.sha256_file(p)} for p in self.release.iterdir()]}
        path = self.release / A.LEGACY_MANIFEST
        original = Path(str(path) + ".original")
        original.write_bytes(path.read_bytes())
        path.write_text('{"legacy": true, "releaseTag": "1.0+1", "semantic": "ready"}\n')
        provider = OpenPgpProvider({"authorizedFingerprints": [self.primary],
            "secretKey": (self.keys / "release-signing-subkey.secret.asc").read_text(), "passphrase": ""})
        try:
            provider.initialize()
            uploads = refresh.prepare(release, self.release, provider=provider)
            self.assertEqual({p.name for p in uploads}, {A.LEGACY_MANIFEST, A.LEGACY_MANIFEST + ".asc",
                A.ASSETS_MANIFEST, A.ASSETS_MANIFEST + ".asc", A.SUMS_NAME, A.SUMS_SIGNATURE})
            for name, content in self.files.items():
                self.assertEqual((self.release / name).read_bytes(), content)
            delivered = self.work / 'delivered'
            delivered.mkdir()
            for row in release['assets']:
                shutil.copyfile(self.release / row['name'], delivered / row['name'])
            self.assertEqual(release_cli.verify_release_folder(delivered, self.primary), [])
        finally:
            provider.cleanup()

    def test_an_interrupted_refresh_is_repaired_from_the_previous_trusted_state(self):
        import hashlib
        import subprocess as sp
        sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "release"))
        import refresh_release_metadata as refresh

        # a release whose manifest names its tag, as the real one does
        manifest = self.release / A.LEGACY_MANIFEST
        manifest.write_text('{"releaseTag": "1.0+1", "components": []}\n')
        rows = [(p.name, p.stat().st_size, S.sha256_file(p)) for p in self.release.iterdir()
                if p.name not in (A.ASSETS_MANIFEST, A.SUMS_NAME)]
        (self.work / "records" / "r1" / A.RECORD_FILE).write_text(record(*rows))
        with redirect_stdout(io.StringIO()):
            release_cli.main(["build", "--records", str(self.work / "records"), "--out", str(self.release),
                              "--repository", "Otzaria/otzaria", "--tag", "1.0+1", "--source-commit", "s" * 40,
                              "--trigger-commit", "t" * 40, "--run-id", "1", "--workflow-ref", "w"])
        self.sign_all()
        trusted_manifest = manifest.read_bytes()

        class Gh:
            repository = refresh.APP

            def __init__(self, files):
                self.files, self.fail_after, self.uploads = files, None, 0

            def sleep(self, seconds):
                pass

            def release(self, release_id):
                return {"id": 1, "tag_name": "1.0+1", "published_at": "2026-12-01T00:00:00Z", "draft": False,
                        "prerelease": False, "assets": [{"name": n, "size": len(d), "digest": "sha256:" + hashlib.sha256(d).hexdigest()}
                                   for n, d in self.files.items()]}

            def upload(self, tag, path):
                if self.fail_after is not None and self.uploads >= self.fail_after:
                    raise sp.CalledProcessError(1, "gh")
                self.files[Path(path).name] = Path(path).read_bytes()
                self.uploads += 1

            def download(self, tag, directory, names):
                for name in names:
                    (Path(directory) / name).write_bytes(self.files[name])

        def run_refresh(gh, provider):
            with tempfile.TemporaryDirectory() as temporary:
                directory = Path(temporary)
                gh.download("1.0+1", directory, sorted(refresh.SIGNED_FILES))
                (directory / (A.LEGACY_MANIFEST + ".original")).write_bytes((directory / A.LEGACY_MANIFEST).read_bytes())
                document = json.loads((directory / A.LEGACY_MANIFEST).read_text())
                document["components"] = [{"id": "vectors"}]
                (directory / A.LEGACY_MANIFEST).write_text(json.dumps(document, sort_keys=True) + "\n")
                import library_release_trust as trust
                with patch.object(trust, "authorized", return_value={self.primary}):
                    return refresh.execute(gh.release(1), directory, provider, gh)

        for done in (1, 2, 3, 4, 5):
            with self.subTest(uploads_done=done):
                gh = Gh({p.name: p.read_bytes() for p in self.release.iterdir()})
                provider = OpenPgpProvider({"authorizedFingerprints": [self.primary], "passphrase": "",
                    "secretKey": (self.keys / "release-signing-subkey.secret.asc").read_text()})
                try:
                    provider.initialize()
                    gh.fail_after = done
                    with self.assertRaises(sp.CalledProcessError):
                        run_refresh(gh, provider)
                    gh.fail_after = None
                    self.assertTrue(run_refresh(gh, provider))
                    self.assertNotEqual(gh.files[A.LEGACY_MANIFEST], trusted_manifest)
                    delivered = self.work / f"delivered-{done}"
                    delivered.mkdir()
                    for name, data in gh.files.items():
                        (delivered / name).write_bytes(data)
                    self.assertEqual(release_cli.verify_release_folder(delivered, self.primary), [])
                    self.assertEqual(run_refresh(gh, provider), [])
                finally:
                    provider.cleanup()

    def test_rotation_repairs_mixed_authorized_signatures_and_passes_the_strict_reader(self):
        sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "release"))
        import library_release_recovery as recovery
        import library_release_trust as trust
        import refresh_release_metadata as refresh
        import test_library_release_sync as fixture

        published = self.work / "rotation"
        published.mkdir()
        for name, data in self.files.items():
            (published / name).write_bytes(data)
        public = published / A.SIGNING_KEY_NAME
        public.write_bytes((self.keys / A.SIGNING_KEY_NAME).read_bytes()
                           + (self.other / A.SIGNING_KEY_NAME).read_bytes())
        manifest = published / A.LEGACY_MANIFEST
        manifest.write_text(json.dumps({"releaseTag": fixture.TAG, "components": []}) + "\n")
        authorized = {self.primary, self.other_primary}
        previous = OpenPgpProvider({
            "authorizedFingerprints": sorted(authorized), "publicKeyFile": str(public),
            "secretKey": (self.keys / "release-signing-subkey.secret.asc").read_text(),
        })
        environment = {"RELEASE_GPG_PRIVATE_SUBKEY": (self.other / "release-signing-subkey.secret.asc").read_text(),
                       "RELEASE_GPG_PASSPHRASE": ""}
        with patch.object(refresh, "PINNED_RELEASE_KEY", public), patch.object(
                refresh, "_authorized_release_fingerprints", return_value=authorized), patch.dict(os.environ, environment):
            active = refresh._provider(True, signing=True)
        try:
            previous.sign(manifest)
            (published / A.ASSETS_MANIFEST).write_text(S.build_assets_manifest(
                [refresh.local_asset(path) for path in published.iterdir()],
                repository=trust.APP, release_tag=fixture.TAG, source_commit=fixture.SHA,
                trigger_commit="t" * 40, workflow_run_id="1", workflow_ref="w", signing_policy="release"))
            active.sign(published / A.ASSETS_MANIFEST)
            (published / A.SUMS_NAME).write_text(S.build_sums(
                [refresh.local_asset(path) for path in published.iterdir()]))
            previous.sign(published / A.SUMS_NAME)
            gh = fixture.FakeGitHub({path.name: path.read_bytes() for path in published.iterdir()})
            before = dict(gh.files)
            with patch.object(trust, "authorized", return_value=authorized), redirect_stdout(io.StringIO()):
                self.assertEqual(recovery.classify(gh.release(7), fixture.SHA, published, active)[0],
                                 recovery.RECOVERABLE)
                with tempfile.TemporaryDirectory() as temporary:
                    work = Path(temporary)
                    gh.download(fixture.TAG, work, trust.SIGNED_FILES)
                    shutil.copyfile(work / A.LEGACY_MANIFEST, work / (A.LEGACY_MANIFEST + ".original"))
                    self.assertTrue(refresh.prepare(gh.release(7), work, provider=active, dry_run=True))
                    with patch.object(gh, "download", wraps=gh.download) as downloaded:
                        self.assertTrue(refresh.execute(gh.release(7), work, active, gh))
                    self.assertEqual(set(downloaded.call_args.args[2]), trust.SIGNED_FILES)
                with tempfile.TemporaryDirectory() as temporary:
                    work = Path(temporary)
                    gh.download(fixture.TAG, work, trust.SIGNED_FILES)
                    self.assertEqual(recovery.classify(gh.release(7), fixture.SHA, work, active)[0], recovery.HEALTHY)
                    self.assertEqual({active.verify(work / name).fingerprint for name in trust.METADATA},
                                     {self.other_primary})
                    shutil.copyfile(work / A.LEGACY_MANIFEST, work / (A.LEGACY_MANIFEST + ".original"))
                    self.assertEqual(refresh.execute(gh.release(7), work, active, gh), [])
            for name in (*self.files, A.LEGACY_MANIFEST, A.SIGNING_KEY_NAME):
                self.assertEqual(gh.files[name], before[name])
        finally:
            previous.cleanup()
            active.cleanup()


if __name__ == "__main__":
    unittest.main()
