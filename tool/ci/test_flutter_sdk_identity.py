import json
from pathlib import Path
import tempfile
import unittest

from tool.ci import flutter_sdk_identity as identity


def measured_sdk_fixture():
    pin = identity.load_pin()
    return {"frameworkVersion": "3.50.2-0.0.pre-7", "frameworkRevision": pin["revision"],
            "engineRevision": pin["engineRevision"], "dartSdkVersion": pin["dartSdkVersion"]}


def copy_sdk_inputs(repo):
    for name in identity.SDK_INPUTS:
        path = Path(repo) / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes((identity.ROOT / name).read_bytes())


class FlutterSdkIdentityTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.path = self.root / identity.SDK_INPUTS[0]
        self.path.parent.mkdir()
        self.pin = identity.load_pin()
        self.path.write_text(json.dumps(self.pin))
        self.sdk = {
            "frameworkVersion": "3.50.2-0.0.pre-7",
            "frameworkRevision": self.pin["revision"],
            "engineRevision": self.pin["engineRevision"],
            "dartSdkVersion": self.pin["dartSdkVersion"],
        }

    def test_custom_version_label_keeps_the_exact_reviewed_identity(self):
        self.assertEqual(identity.verify_sdk(self.sdk, self.root), self.sdk)
        observation = self.root / "flutter.json"
        observation.write_text(json.dumps(self.sdk), encoding="utf-8-sig")
        self.assertEqual(identity.read_sdk(observation, self.root), self.sdk)

    def test_same_label_does_not_accept_another_framework_engine_or_dart(self):
        for key in ("frameworkRevision", "engineRevision", "dartSdkVersion"):
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, key):
                identity.verify_sdk({**self.sdk, key: "wrong"}, self.root)

    def test_old_official_sdk_and_missing_fields_are_rejected(self):
        old = {"frameworkVersion": "3.47.9", "frameworkRevision": "c197ca5199e9ee5661e865596c9c07294dfab51c",
               "engineRevision": "89c39edfdfae2949f6806e4a315c0c08522238b7", "dartSdkVersion": "3.13.7"}
        for metadata in (None, {}, old):
            with self.subTest(metadata=metadata), self.assertRaises(ValueError):
                identity.verify_sdk(metadata, self.root)

    def test_unverified_foreign_and_mutable_pins_are_rejected(self):
        for key, value in (("status", "provisional"), ("repository", "https://github.com/flutter/flutter.git"),
                           ("revision", "main"), ("engineRevision", "0" * 39),
                           ("dartSdkVersion", "3.14"), ("schemaVersion", True)):
            self.path.write_text(json.dumps({**self.pin, key: value}))
            with self.subTest(key=key), self.assertRaises(ValueError):
                identity.verify_sdk(self.sdk, self.root)

    def test_version_label_is_required_and_cannot_inject_commands(self):
        for value in (None, "", "unknown", "3.50.1\n--other-option"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                identity.verify_sdk({**self.sdk, "frameworkVersion": value}, self.root)

    def test_dart_output_requires_the_exact_version_boundary(self):
        version = self.pin["dartSdkVersion"]
        identity.verify_dart_version(f'Dart SDK version: {version} (stable) on "linux_x64"', self.root)
        for value in (f"Dart SDK version: {version}0 (stable)", "Dart SDK version: 3.13.7 (stable)"):
            with self.subTest(value=value), self.assertRaisesRegex(ValueError, "Dart SDK"):
                identity.verify_dart_version(value, self.root)

    def test_receipt_hashes_include_both_policy_and_manifest(self):
        helper = self.root / identity.SDK_INPUTS[1]
        helper.parent.mkdir(parents=True)
        helper.write_text("identity fixture\n")
        before = identity.input_hashes(self.root)
        self.assertEqual(set(before), set(identity.SDK_INPUTS))
        for path in (helper, self.path):
            previous = path.read_bytes()
            path.write_bytes(previous + b"\n")
            self.assertNotEqual(before, identity.input_hashes(self.root))
            path.write_bytes(previous)
        helper.unlink()
        with self.assertRaises(ValueError):
            identity.input_hashes(self.root)


if __name__ == "__main__":
    unittest.main()
