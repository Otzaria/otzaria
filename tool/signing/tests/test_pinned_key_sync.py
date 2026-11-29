"""The key pinned inside the app must be the key the keyring says is the release key.

Adding the production release key to keyring.json without pinning it in
lib/update/signature/trusted_release_keys.dart (or the reverse) would leave updates
unverified or blocked, so the two lists are compared on every run.
"""
import re
import unittest
from datetime import date
from pathlib import Path

from signing.common.keyring import authorized_fingerprints, load_keyring

DART = Path(__file__).resolve().parents[3] / "lib" / "update" / "signature" / "trusted_release_keys.dart"


def pinned_in_app():
    text = DART.read_text(encoding="utf-8")
    block = re.search(r"kTrustedReleaseKeyFingerprints\s*=\s*<String>\[(.*?)\];", text, re.S)
    assert block, "kTrustedReleaseKeyFingerprints not found"
    return {m.upper() for m in re.findall(r"'([0-9A-Fa-f]{40})'", block.group(1))}


class PinnedKeySyncTest(unittest.TestCase):
    def test_app_pins_exactly_the_active_production_release_keys(self):
        keyring = load_keyring()
        keyring_keys = authorized_fingerprints(keyring, "release-manifest", date.today(), ("production",))
        # Retired keys are not pinned; a migration lists both the old and the new active key.
        self.assertEqual(pinned_in_app(), keyring_keys)

    def test_every_pinned_fingerprint_is_a_v4_fingerprint(self):
        for fingerprint in pinned_in_app():
            self.assertRegex(fingerprint, r"^[0-9A-F]{40}$")

    def test_test_keys_are_never_pinned_in_the_app(self):
        keyring = load_keyring()
        test_keys = authorized_fingerprints(keyring, "release-manifest", date.today(), ("test",))
        self.assertFalse(pinned_in_app() & test_keys)


if __name__ == "__main__":
    unittest.main()
