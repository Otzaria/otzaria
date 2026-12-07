"""Android FULL bundle (APK + library volumes) and the distributed APK.

verify-android-zip must find the verified APK inside the volumes byte for byte, refuse any other
APK or a changed one, and fail cleanly (not with a traceback) on a missing or damaged volume.
verify-android --uploaded-record proves that the file that was verified is the file recorded as
uploaded to the release. The real tool/release/pack_android_full.sh is used where it can run
(Linux: it needs GNU find/stat)."""
import hashlib
import json
import os
import platform
import shutil
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

from signing import cli
from signing.common.provider import SigningError

REPO = Path(__file__).resolve().parents[3]
PACK = REPO / "tool" / "release" / "pack_android_full.sh"
APK = b"PK-pretend-apk" + bytes(range(256)) * 40


def sha(data):
    return hashlib.sha256(data).hexdigest()


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)
        patcher = mock.patch.object(cli, "find_apksigner", return_value="apksigner")
        patcher.start()
        self.addCleanup(patcher.stop)
        verify = mock.patch.object(cli, "verify_apk", return_value="AA")
        self.verify = verify.start()
        self.addCleanup(verify.stop)
        env = mock.patch.dict(os.environ, {}, clear=False)
        env.start()
        self.addCleanup(env.stop)

    def volume(self, name, members):
        path = self.dir / name
        with zipfile.ZipFile(path, "w", zipfile.ZIP_STORED) as z:
            for member, data in members.items():
                z.writestr(member, data)
        return str(path)

    def run_zip(self, volumes, expected=None, *extra):
        return cli.main(["verify-android-zip", "--zip", *volumes, "--apk-sha256", expected or sha(APK),
                         "--workdir", str(self.dir / "work"), *extra])


class VerifyAndroidZipTest(Base):
    def test_multi_volume_bundle_finds_the_apk_in_the_first_volume(self):
        v1 = self.volume("full-part1.zip", {"b/otzaria-android.apk": APK, "b/README.txt": b"hi"})
        v2 = self.volume("full-part2.zip", {"b/otzaria-1-library.tar.zst.part-000": b"x" * 50, "b/README.txt": b"hi"})
        self.assertEqual(self.run_zip([v1, v2]), 0)
        self.assertEqual(self.verify.call_count, 1)
        self.assertEqual(list((self.dir / "work").iterdir()), [], "the extracted APK must not be left behind")

    def test_a_tampered_apk_in_the_bundle_fails_and_is_not_even_verified(self):
        v1 = self.volume("v1.zip", {"b/otzaria-android.apk": APK[:-1] + b"\x00"})
        self.assertEqual(self.run_zip([v1]), 1)
        self.verify.assert_not_called()

    def test_an_apk_signed_by_an_unauthorized_key_fails(self):
        self.verify.side_effect = SigningError("unauthorized key")
        self.assertEqual(self.run_zip([self.volume("v1.zip", {"b/otzaria-android.apk": APK})]), 1)

    def test_a_bundle_without_any_apk_fails(self):
        self.assertEqual(self.run_zip([self.volume("v1.zip", {"b/README.txt": b"x"})]), 1)

    def test_a_second_different_apk_in_a_later_volume_fails(self):
        v1 = self.volume("v1.zip", {"b/otzaria-android.apk": APK})
        v2 = self.volume("v2.zip", {"b/evil.apk": b"other"})
        self.assertEqual(self.run_zip([v1, v2]), 1)

    def test_apk_name_is_enforced_when_asked(self):
        v1 = self.volume("v1.zip", {"b/renamed.apk": APK})
        self.assertEqual(self.run_zip([v1]), 0)
        self.assertEqual(self.run_zip([v1], None, "--apk-name", "otzaria-android.apk"), 1)
        v2 = self.volume("v2.zip", {"b/otzaria-android.apk": APK})
        self.assertEqual(self.run_zip([v2], None, "--apk-name", "otzaria-android.apk"), 0)

    def test_missing_or_damaged_volume_is_a_clean_failure_not_a_traceback(self):
        self.assertEqual(self.run_zip([str(self.dir / "does-not-exist.zip")]), 1)
        broken = self.dir / "broken.zip"
        broken.write_bytes(b"this is not a zip" * 10)
        self.assertEqual(self.run_zip([str(broken)]), 1)

    def test_a_zip_slip_member_name_cannot_write_outside_the_work_directory(self):
        v1 = self.volume("v1.zip", {"../../escape.apk": APK})
        self.assertEqual(self.run_zip([v1]), 0)
        self.assertFalse((self.dir.parent / "escape.apk").exists())
        self.assertEqual(list((self.dir / "work").iterdir()), [])


class UploadedRecordTest(Base):
    def record(self, entries):
        directory = self.dir / "release-record"
        directory.mkdir(exist_ok=True)
        (directory / "uploaded-assets.json").write_text(json.dumps(entries), encoding="utf-8")
        return str(directory)

    def apk(self):
        path = self.dir / "otzaria-android.apk"
        path.write_bytes(APK)
        return str(path)

    def run_verify(self, record):
        return cli.main(["verify-android", "--apk", self.apk(), "--uploaded-record", record])

    def test_the_recorded_upload_is_the_verified_file(self):
        record = self.record([{"name": "otzaria-android.apk", "size": len(APK), "sha256": sha(APK)}])
        self.assertEqual(self.run_verify(record), 0)

    def test_a_different_uploaded_file_fails(self):
        record = self.record([{"name": "otzaria-android.apk", "size": 1, "sha256": sha(b"other")}])
        self.assertEqual(self.run_verify(record), 1)

    def test_an_apk_missing_from_the_record_fails(self):
        self.assertEqual(self.run_verify(self.record([{"name": "other.apk", "size": 1, "sha256": sha(APK)}])), 1)

    def test_without_the_option_nothing_changes(self):
        self.assertEqual(cli.main(["verify-android", "--apk", self.apk()]), 0)


@unittest.skipUnless(
    platform.system() == "Linux" and shutil.which("bash") and shutil.which("zip") and PACK.exists(),
    "needs Linux, bash and zip (pack_android_full.sh uses GNU find -printf)",
)
class RealPackingTest(Base):
    def pack(self, threshold, files):
        parent = self.dir / "stage"
        bundle = parent / "otzaria-android-full"
        bundle.mkdir(parents=True)
        for name, data in files.items():
            (bundle / name).write_bytes(data)
        out = self.dir / "out"
        env = {**os.environ, "SPLIT_THRESHOLD": str(threshold), "ZIP_OVERHEAD_MARGIN": "0"}
        subprocess.run(["bash", str(PACK), str(parent), "otzaria-android-full", str(out)], check=True, env=env,
                       capture_output=True)
        return sorted(str(p) for p in out.glob("*.zip"))

    def files(self):
        return {"otzaria-android.apk": APK, "README.txt": b"readme", "otzaria-1-library.tar.zst.part-000": b"a" * 6000,
                "otzaria-1-library.tar.zst.part-001": b"b" * 6000, "otzaria-1-library.tar.zst.manifest.json": b"{}"}

    def test_single_volume(self):
        volumes = self.pack(10 ** 9, self.files())
        self.assertEqual(len(volumes), 1)
        self.assertEqual(self.run_zip(volumes, None, "--apk-name", "otzaria-android.apk"), 0)

    def test_multi_volume_keeps_the_apk_whole_in_the_first_volume(self):
        volumes = self.pack(20000, self.files())
        self.assertGreaterEqual(len(volumes), 2)
        self.assertTrue(volumes[0].endswith("part1.zip"))
        with zipfile.ZipFile(volumes[0]) as z:
            self.assertIn("otzaria-android-full/otzaria-android.apk", z.namelist())
        self.assertEqual(self.run_zip(volumes, None, "--apk-name", "otzaria-android.apk"), 0)
        self.assertEqual(self.verify.call_count, 1)

    def test_a_volume_whose_apk_was_replaced_after_packing_fails(self):
        volumes = self.pack(20000, self.files())
        with zipfile.ZipFile(volumes[0], "a") as z:
            z.writestr("otzaria-android-full/evil.apk", b"evil")
        self.assertEqual(self.run_zip(volumes), 1)


if __name__ == "__main__":
    unittest.main()
