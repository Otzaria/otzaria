import copy
import hashlib
import hmac
import json
import tempfile
import unittest
from pathlib import Path

from signing.common import provider as provider_module
from signing.common.policy import load_policy, validate_policy
from signing.common.provider import (
    SignerIdentity,
    SigningError,
    SigningProvider,
    create_provider,
    normalize_fingerprint,
    register_provider,
)


class PolicyTest(unittest.TestCase):
    def test_shipped_policy_is_valid_and_has_no_downgrade(self):
        policy = load_policy()
        self.assertFalse(policy["enforcement"]["allowFallbackToWeakerProvider"])
        self.assertEqual(policy["signing"]["android"]["provider"], "existing_keystore")
        self.assertEqual(policy["publisher"]["commonName"], "otzaria.org")

    def _policy(self):
        return copy.deepcopy(load_policy())

    def test_rejects_unknown_provider(self):
        policy = self._policy()
        policy["signing"]["linux"]["provider"] = "gpgg"
        with self.assertRaisesRegex(SigningError, "signing.linux.provider"):
            validate_policy(policy)

    def test_rejects_missing_platform(self):
        policy = self._policy()
        del policy["signing"]["macos"]
        with self.assertRaisesRegex(SigningError, "signing.macos is missing"):
            validate_policy(policy)

    def test_rejects_silent_fallback(self):
        policy = self._policy()
        policy["enforcement"]["allowFallbackToWeakerProvider"] = True
        with self.assertRaisesRegex(SigningError, "allowFallbackToWeakerProvider"):
            validate_policy(policy)

    def test_rejects_truthy_but_not_false_fallback_value(self):
        policy = self._policy()
        policy["enforcement"]["allowFallbackToWeakerProvider"] = 0  # 0 == False in Python
        with self.assertRaises(SigningError):
            validate_policy(policy)

    def test_rejects_unknown_enforcement_mode_and_extra_platform(self):
        policy = self._policy()
        policy["enforcement"]["mode"] = "off"
        policy["signing"]["freebsd"] = {"provider": "openpgp"}
        with self.assertRaises(SigningError) as ctx:
            validate_policy(policy)
        self.assertIn("enforcement.mode", str(ctx.exception))
        self.assertIn("freebsd", str(ctx.exception))

    def test_commercial_providers_require_a_workflow_implementation(self):
        for platform, provider in (("windows", "trusted_cloud"), ("windows", "trusted_local")):
            policy = self._policy()
            policy["signing"][platform]["provider"] = provider
            with self.assertRaisesRegex(SigningError, f"signing.{platform}.provider"):
                validate_policy(policy)

    def test_the_macos_providers_the_workflow_dispatches_on_are_accepted(self):
        """ad_hoc and apple_developer_id are implemented AND wired into the macOS job (it dispatches on the policy
        provider), so the policy may select them; any other macOS name is still refused."""
        for provider in ("self_signed", "ad_hoc", "apple_developer_id"):
            policy = self._policy()
            policy["signing"]["macos"]["provider"] = provider
            validate_policy(policy)
        policy = self._policy()
        policy["signing"]["macos"]["provider"] = "trusted_cloud"
        with self.assertRaisesRegex(SigningError, "signing.macos.provider"):
            validate_policy(policy)


class FakeProvider(SigningProvider):
    """HMAC 'signature' written next to the file; records its lifecycle."""

    def __init__(self, config):
        super().__init__(config)
        self.events = []
        self.tmp = None

    def initialize(self):
        self.events.append("initialize")
        self.tmp = tempfile.TemporaryDirectory()

    def validate_configuration(self):
        if not self.config.get("key"):
            raise SigningError("key missing")

    def _mac(self, path):
        return hmac.new(str(self.config["key"]).encode(), path.read_bytes(), hashlib.sha256).hexdigest()

    def sign(self, path):
        self.events.append("sign")
        path.with_name(path.name + ".sig").write_text(self._mac(path))

    def verify(self, path):
        sig = path.with_name(path.name + ".sig")
        if not sig.exists():
            raise SigningError("signature missing")
        if not hmac.compare_digest(sig.read_text(), self._mac(path)):
            raise SigningError("signature mismatch")
        return self.get_signer_identity()

    def get_signer_identity(self):
        return SignerIdentity(name="fake", fingerprint="AB12")

    def cleanup(self):
        self.events.append("cleanup")
        if self.tmp:
            self.tmp.cleanup()
            self.tmp = None


class ProviderContractTest(unittest.TestCase):
    def setUp(self):
        self.saved = dict(provider_module._REGISTRY)
        register_provider("fake", FakeProvider)
        self.addCleanup(lambda: (provider_module._REGISTRY.clear(), provider_module._REGISTRY.update(self.saved)))
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.file = Path(self.dir.name) / "a.bin"
        self.file.write_bytes(b"release payload")

    def test_incomplete_provider_cannot_be_instantiated(self):
        class Partial(SigningProvider):
            def initialize(self):
                pass

        with self.assertRaises(TypeError):
            Partial({})

    def test_unknown_provider_is_an_error_not_a_fallback(self):
        with self.assertRaisesRegex(SigningError, "signing provider 'nope' is not implemented"):
            create_provider("nope", {})

    def test_sign_verify_roundtrip_and_one_byte_tamper(self):
        p = create_provider("fake", {"key": "k"})
        p.initialize()
        p.sign(self.file)
        self.assertEqual(p.verify(self.file).name, "fake")
        self.file.write_bytes(b"release payloaD")
        with self.assertRaisesRegex(SigningError, "mismatch"):
            p.verify(self.file)
        p.cleanup()

    def test_deleted_signature_fails_verification(self):
        p = create_provider("fake", {"key": "k"})
        p.sign(self.file)
        self.file.with_name("a.bin.sig").unlink()
        with self.assertRaisesRegex(SigningError, "signature missing"):
            p.verify(self.file)

    def test_validate_configuration_rejects_missing_key(self):
        with self.assertRaises(SigningError):
            create_provider("fake", {}).validate_configuration()

    def test_cleanup_is_safe_twice(self):
        p = create_provider("fake", {"key": "k"})
        p.initialize()
        p.cleanup()
        p.cleanup()

    def test_registering_a_different_factory_under_a_taken_name_fails(self):
        with self.assertRaises(SigningError):
            register_provider("fake", lambda c: FakeProvider(c))


class FingerprintTest(unittest.TestCase):
    def test_normalizes_common_spellings(self):
        self.assertEqual(normalize_fingerprint("ba07 ea93:92cb"), "BA07EA9392CB")
        self.assertEqual(normalize_fingerprint("0xabcd"), "ABCD")

    def test_rejects_non_hex(self):
        for bad in ("", "xyz", "12 3g"):
            with self.assertRaises(SigningError):
                normalize_fingerprint(bad)


if __name__ == "__main__":
    unittest.main()
