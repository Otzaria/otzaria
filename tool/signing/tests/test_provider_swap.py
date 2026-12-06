"""The provider registry is what the build calls, and swapping the provider changes nothing else.

Proves: the policy picks the provider through the registry; a provider named by the policy but not implemented is
refused (no silent fallback); and a remote signing service (a stand-in for SignPath, DigiCert, SSL.com...) is added by
registering one client, with the SAME dispatcher invocation and no change to the packaging step."""
import json
import shutil
import tempfile
import unittest
from pathlib import Path

from signing import sign as S
from signing.common import policy as P
from signing.common import provider as PR
from signing.common.provider import SignerIdentity, SigningError, SigningProvider

try:
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import padding, rsa
    from cryptography.hazmat.primitives.asymmetric.utils import Prehashed
    from cryptography.x509.oid import NameOID
    import datetime

    HAVE_CRYPTO = True
except ImportError:  # pragma: no cover
    HAVE_CRYPTO = False

from signing.providers import remote as R


class RecordingProvider(SigningProvider):
    """Records the calls it gets, in order, in a shared list."""

    calls: list = []

    def initialize(self):
        self.calls.append("initialize")

    def validate_configuration(self):
        self.calls.append("validate")
        if not self.config.get("authorizedFingerprints"):
            raise SigningError("no authorized fingerprints")

    def sign(self, path):
        self.calls.append(f"sign:{Path(path).name}")

    def verify(self, path):
        self.calls.append(f"verify:{Path(path).name}")
        return SignerIdentity("rec", "AB" * 16)

    def get_signer_identity(self):
        return SignerIdentity("rec", "AB" * 16)

    def cleanup(self):
        self.calls.append("cleanup")


def policy_with(provider, platform="windows"):
    document = json.loads(P.POLICY_PATH.read_text(encoding="utf-8"))
    document["signing"][platform]["provider"] = provider
    return document


class RegistryTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.saved = (dict(PR._REGISTRY), dict(PR._BY_PLATFORM))
        self.addCleanup(self.restore)
        RecordingProvider.calls = []

    def restore(self):
        PR._REGISTRY.clear(); PR._REGISTRY.update(self.saved[0])
        PR._BY_PLATFORM.clear(); PR._BY_PLATFORM.update(self.saved[1])

    def write_policy(self, document):
        path = self.tmp / "policy.json"
        path.write_text(json.dumps(document), encoding="utf-8")
        return path

    def test_a_platform_specific_registration_does_not_leak_to_other_platforms(self):
        PR.register_provider("custom", RecordingProvider, ["windows"])
        self.assertIn("custom", PR.registered_providers("windows"))
        self.assertNotIn("custom", PR.registered_providers("macos"))
        with self.assertRaisesRegex(SigningError, "not implemented for macos"):
            PR.create_provider("custom", {}, "macos")
        with self.assertRaises(SigningError):
            PR.register_provider("custom", lambda c: None, ["windows"])  # a different factory for the same slot

    def test_a_planned_but_unimplemented_provider_is_refused_with_no_fallback(self):
        for planned, platform in (("trusted_cloud", "windows"), ("trusted_local", "windows")):
            path = self.write_policy(policy_with(planned, platform))
            with self.assertRaisesRegex(SigningError, "planned but not implemented"):
                P.load_policy(path)
            with self.assertRaisesRegex(SigningError, "planned but not implemented"):
                P.validate_policy(policy_with(planned, platform))
        # readers that only need non-signing fields (the key-expiry check, the release gate) are not blocked
        P.load_policy(self.write_policy(policy_with("trusted_cloud")), require_implemented=False)

    def test_the_dispatcher_uses_the_provider_the_policy_names_and_always_cleans_up(self):
        PR._BY_PLATFORM[("windows", "self_signed")] = RecordingProvider
        PR._BY_PLATFORM[("macos", "self_signed")] = RecordingProvider
        PR._REGISTRY["existing_keystore"] = RecordingProvider
        PR._REGISTRY["openpgp"] = RecordingProvider
        target = self.tmp / "app.exe"
        target.write_bytes(b"x")
        lines = []
        code = S.run("windows", "sign", [str(target)], env={}, authorized={"AB" * 16}, out=lines.append)
        self.assertEqual(code, 0, lines)
        self.assertEqual(RecordingProvider.calls, ["validate", "initialize", "sign:app.exe", "cleanup"])

    def test_cleanup_runs_after_a_failure_and_a_kept_session_is_not_cleaned(self):
        class Failing(RecordingProvider):
            def sign(self, path):
                super().sign(path)
                raise SigningError("boom")

        for name, platform in (("self_signed", "windows"), ("self_signed", "macos"), ("existing_keystore", "android"), ("openpgp", "linux"), ("openpgp", "release_manifest")):
            PR._BY_PLATFORM[(platform, name)] = Failing
        target = self.tmp / "a.bin"
        target.write_bytes(b"x")
        with self.assertRaises(SigningError):
            S.run("windows", "sign", [str(target)], env={}, authorized={"AB" * 16}, out=lambda m: None)
        self.assertEqual(RecordingProvider.calls[-1], "cleanup")
        RecordingProvider.calls = []
        with self.assertRaises(SigningError):
            S.run("windows", "sign", [str(target)], env={}, authorized={"AB" * 16}, keep_session=True, out=lambda m: None)
        self.assertNotIn("cleanup", RecordingProvider.calls)

    def test_no_authorized_signer_is_an_error_not_a_pass(self):
        for name, platform in (("self_signed", "windows"), ("self_signed", "macos"), ("existing_keystore", "android"), ("openpgp", "linux"), ("openpgp", "release_manifest")):
            PR._BY_PLATFORM[(platform, name)] = RecordingProvider
        target = self.tmp / "a.bin"
        target.write_bytes(b"x")
        with self.assertRaisesRegex(SigningError, "no authorized"):
            S.run("windows", "sign", [str(target)], env={}, authorized=set(), out=lambda m: None)


@unittest.skipUnless(HAVE_CRYPTO, "the 'cryptography' package is required for the remote-signing stand-in")
class RemoteProviderSwapTest(unittest.TestCase):
    """A stand-in remote service replaces the self-signed Windows provider by policy alone."""

    class FakeService(R.RemoteSigningClient):
        def __init__(self, config=None):
            self.key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
            name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Remote HSM (TEST)")])
            now = datetime.datetime.now(datetime.timezone.utc)
            self.cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(self.key.public_key())
                         .serial_number(x509.random_serial_number()).not_valid_before(now - datetime.timedelta(days=1))
                         .not_valid_after(now + datetime.timedelta(days=30)).sign(self.key, hashes.SHA256()))
            self.connected = self.closed = 0
            self.digests_received = []

        def connect(self):
            self.connected += 1

        def certificate_der(self):
            return self.cert.public_bytes(serialization.Encoding.DER)

        def sign_digest(self, digest, algorithm):
            assert algorithm == "sha256" and len(digest) == 32, "only a digest may leave the machine"
            self.digests_received.append(digest)
            return self.key.sign(digest, padding.PKCS1v15(), Prehashed(hashes.SHA256()))

        def close(self):
            self.closed += 1

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.saved = (dict(PR._REGISTRY), dict(PR._BY_PLATFORM))
        self.addCleanup(self.restore)
        self.service = self.FakeService()
        # the ONLY thing a new service needs: a registration (this is the whole 'integration')
        PR.register_provider("trusted_cloud", lambda cfg: R.RemoteSigningProvider(cfg, self.service), ["windows"])
        for name, platform in (("self_signed", "windows"), ("self_signed", "macos"), ("existing_keystore", "android"), ("openpgp", "linux"), ("openpgp", "release_manifest")):
            PR._BY_PLATFORM[(platform, name)] = RecordingProvider
        document = policy_with("trusted_cloud")
        self.policy = self.tmp / "policy.json"
        self.policy.write_text(json.dumps(document), encoding="utf-8")
        self.fingerprint = R.certificate_fingerprint(self.service.certificate_der())
        self.package = self.tmp / "otzaria-windows.zip"
        self.package.write_bytes(b"the packaged release")

    def restore(self):
        PR._REGISTRY.clear(); PR._REGISTRY.update(self.saved[0])
        PR._BY_PLATFORM.clear(); PR._BY_PLATFORM.update(self.saved[1])

    def dispatch(self, action, **kw):
        lines = []
        code = S.run("windows", action, [str(self.package)], policy_path=self.policy, env={}, authorized=kw.pop("authorized", {self.fingerprint}), out=lines.append, **kw)
        return code, lines

    def test_the_same_dispatcher_call_signs_through_the_remote_service(self):
        code, lines = self.dispatch("sign")
        self.assertEqual(code, 0, lines)
        self.assertTrue((self.tmp / "otzaria-windows.zip.remote-sig.json").is_file())
        self.assertEqual(self.service.digests_received and len(self.service.digests_received[0]), 32, "only the 32-byte digest was sent")
        self.assertEqual((self.service.connected, self.service.closed), (1, 1), "connected once, closed in cleanup")
        code, lines = self.dispatch("verify")
        self.assertEqual(code, 0, lines)
        self.assertIn(self.fingerprint, lines[0])

    def test_the_packaged_file_itself_is_never_touched(self):
        before = self.package.read_bytes()
        self.dispatch("sign")
        self.assertEqual(self.package.read_bytes(), before)

    def test_a_tampered_file_or_signature_fails(self):
        self.dispatch("sign")
        self.package.write_bytes(b"tampered")
        with self.assertRaisesRegex(SigningError, "changed after it was signed"):
            self.dispatch("verify")
        self.package.write_bytes(b"the packaged release")
        sidecar = self.tmp / "otzaria-windows.zip.remote-sig.json"
        document = json.loads(sidecar.read_text())
        import base64
        sig = bytearray(base64.b64decode(document["signature"]))
        sig[5] ^= 1
        document["signature"] = base64.b64encode(bytes(sig)).decode()
        sidecar.write_text(json.dumps(document))
        with self.assertRaisesRegex(SigningError, "does not verify"):
            self.dispatch("verify")

    def test_a_key_that_is_not_authorized_is_refused_and_nothing_falls_back(self):
        with self.assertRaisesRegex(SigningError, "not an authorized"):
            self.dispatch("sign", authorized={"CD" * 32})
        self.assertFalse((self.tmp / "otzaria-windows.zip.remote-sig.json").exists())
        self.assertEqual(self.service.closed, 1, "the session is closed even though signing was refused")
        with self.assertRaisesRegex(SigningError, "authorizedFingerprints is empty"):
            self.dispatch("sign", authorized=set())


if __name__ == "__main__":
    unittest.main()
