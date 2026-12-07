import hashlib
import io
import os
import struct
import tempfile
import unittest
import zipfile
from datetime import date
from pathlib import Path
from unittest.mock import patch

from signing import cli
from signing.android.apk_signer_certs import (
    APK_SIG_BLOCK_MAGIC,
    SCHEME_V2,
    SCHEME_V3,
    ApkFormatError,
    signer_certificates,
    signer_fingerprints,
)
from signing.common.provider import SigningError

CERT_A = b"\x30\x82\x01\x0aFAKE-CERT-A" + bytes(range(40))
CERT_B = b"\x30\x82\x01\x0bFAKE-CERT-B" + bytes(range(50))


def lp(data: bytes) -> bytes:
    return struct.pack("<I", len(data)) + data


def signer_block(certs, v3=False):
    digests = lp(b"")
    certs_seq = lp(b"".join(lp(c) for c in certs))
    extra = (struct.pack("<II", 24, 2 ** 31 - 1) if v3 else b"") + lp(b"")
    signed_data = lp(digests + certs_seq + extra)
    return lp(signed_data + lp(b"sigs") + lp(b"pubkey"))


def build_apk(signers, scheme=SCHEME_V2, with_block=True):
    """A zip with a hand-built APK signing block in front of the central directory."""
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        archive.writestr("classes.dex", b"dex")
    raw = buffer.getvalue()
    eocd = raw.rfind(b"PK\x05\x06")
    cd_offset = struct.unpack_from("<I", raw, eocd + 16)[0]
    if not with_block:
        return raw
    seq = lp(b"".join(signer_block(c, v3=scheme == SCHEME_V3) for c in signers))
    pair = struct.pack("<I", scheme) + seq
    pairs = struct.pack("<Q", len(pair)) + pair
    size = len(pairs) + 8 + 16  # trailing size + magic
    block = struct.pack("<Q", size) + pairs + struct.pack("<Q", size) + APK_SIG_BLOCK_MAGIC
    patched = raw[:cd_offset] + block + raw[cd_offset:eocd] + raw[eocd:]
    new_eocd = patched.rfind(b"PK\x05\x06")
    patched = bytearray(patched)
    struct.pack_into("<I", patched, new_eocd + 16, cd_offset + len(block))
    return bytes(patched)


class ApkSignerCertsTest(unittest.TestCase):
    def write(self, data):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        path = Path(directory.name) / "a.apk"
        path.write_bytes(data)
        return path

    def test_v2_fingerprint(self):
        path = self.write(build_apk([[CERT_A]]))
        self.assertEqual(signer_fingerprints(path), [hashlib.sha256(CERT_A).hexdigest().upper()])

    def test_v3_and_chain_uses_the_leaf(self):
        path = self.write(build_apk([[CERT_A, CERT_B]], scheme=SCHEME_V3))
        self.assertEqual(signer_fingerprints(path), [hashlib.sha256(CERT_A).hexdigest().upper()])
        self.assertEqual(signer_certificates(path), [[CERT_A, CERT_B]])

    def test_two_signers(self):
        path = self.write(build_apk([[CERT_A], [CERT_B]]))
        self.assertEqual(len(signer_fingerprints(path)), 2)

    def test_unsigned_or_v1_only_apk_is_an_error(self):
        with self.assertRaisesRegex(ApkFormatError, "no APK signing block"):
            signer_fingerprints(self.write(build_apk([], with_block=False)))

    def test_not_a_zip(self):
        with self.assertRaises(ApkFormatError):
            signer_fingerprints(self.write(b"not an apk at all" * 10))

    def test_corrupt_block_sizes(self):
        data = bytearray(build_apk([[CERT_A]]))
        index = data.find(APK_SIG_BLOCK_MAGIC)
        struct.pack_into("<Q", data, index - 8, 5)  # wrong trailing size
        with self.assertRaises(ApkFormatError):
            signer_fingerprints(self.write(bytes(data)))

    def test_truncated_signing_block_entry_is_an_error(self):
        data = bytearray(build_apk([[CERT_A]]))
        index = data.index(struct.pack("<I", SCHEME_V2))
        struct.pack_into("<Q", data, index - 8, len(data))
        with self.assertRaisesRegex(ApkFormatError, "entry length"):
            signer_fingerprints(self.write(bytes(data)))

    def test_signer_without_a_certificate_is_an_error(self):
        with self.assertRaisesRegex(ApkFormatError, "no certificate"):
            signer_fingerprints(self.write(build_apk([[]])))


class AuthorizedTest(unittest.TestCase):
    ANDROID = "3F8F3260622BCC744645700AD9A0E802BD0AB222E865D51310B82347D23774F3"

    def test_production_keyring_authorizes_the_existing_android_key(self):
        self.assertEqual(cli.authorized("android", date(2026, 11, 29), env={}), {self.ANDROID})

    def test_test_fingerprints_are_ignored_in_production(self):
        env = {"SIGNING_TEST_FINGERPRINTS_ANDROID": "AB" * 32}
        self.assertEqual(cli.authorized("android", date(2026, 11, 29), env=env), {self.ANDROID})

    def test_test_environment_excludes_production(self):
        env = {"SIGNING_ENVIRONMENT": "test", "SIGNING_TEST_FINGERPRINTS_ANDROID": "ab:cd, " + "12" * 32}
        self.assertEqual(
            cli.authorized("android", date(2026, 11, 29), env=env), {"ABCD", "12" * 32}
        )

    def test_bad_environment_value_is_an_error(self):
        with self.assertRaises(SigningError):
            cli.authorized("android", env={"SIGNING_ENVIRONMENT": "prod"})

    def test_purposes_with_dashes_map_to_underscored_variables(self):
        env = {"SIGNING_ENVIRONMENT": "test", "SIGNING_TEST_FINGERPRINTS_LINUX_RPM": "AB" * 20}
        self.assertEqual(cli.authorized("linux-rpm", date(2026, 11, 29), env=env), {"AB" * 20})

    @patch.object(cli, "load_keyring", return_value={"keys": []})
    def test_purposes_without_keys_yield_nothing_so_require_fails(self, _keyring):
        self.assertEqual(cli.authorized("windows", date(2026, 11, 29), env={}), set())
        self.assertEqual(cli.main(["authorized", "--purpose", "windows", "--require"]), 1)

    def test_the_android_key_is_valid_for_decades(self):
        self.assertTrue(cli.authorized("android", date(2040, 1, 1), env={}))
        self.assertEqual(cli.authorized("android", date(2053, 5, 21), env={}), set())

    def test_the_committed_certificate_matches_the_keyring_fingerprint(self):
        der = (Path(__file__).resolve().parent.parent / "keys" / "otzaria-android-release.cer").read_bytes()
        self.assertEqual(hashlib.sha256(der).hexdigest().upper(), self.ANDROID)


@unittest.skipUnless(os.environ.get("OTZARIA_OFFICIAL_APK"), "set OTZARIA_OFFICIAL_APK to an official release APK")
class OfficialApkTest(unittest.TestCase):
    """Optional: the real signing key of an official release must be the one in the keyring."""

    def test_official_apk_is_signed_by_the_keyring_key(self):
        self.assertEqual(
            set(signer_fingerprints(os.environ["OTZARIA_OFFICIAL_APK"])), cli.authorized("android", env={})
        )


if __name__ == "__main__":
    unittest.main()
