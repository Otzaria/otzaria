import importlib.util
from pathlib import Path
import tempfile
import unittest
import zipfile


spec = importlib.util.spec_from_file_location("renderer_ab", Path(__file__).with_name("renderer_ab.py"))
probe = importlib.util.module_from_spec(spec)
spec.loader.exec_module(probe)


class RendererPairTest(unittest.TestCase):
    def test_only_renderer_is_removed_from_manifest_comparison(self):
        text = '<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="org.otzaria.otzaria"><application></application></manifest>'
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "manifest.xml"
            versions = []
            for enabled in (True, False):
                path.write_text(text)
                probe.set_renderer(path, enabled)
                versions.append(path.read_text())
                with self.assertRaises(ValueError):
                    probe.set_renderer(path, enabled)
            self.assertEqual(probe.normalized_manifest(versions[0], "true"), probe.normalized_manifest(versions[1], "false"))
            self.assertNotEqual(probe.normalized_manifest(versions[0], "true"), probe.normalized_manifest(versions[1].replace('<application>', '<application android:label="different">'), "false"))
            with self.assertRaises(ValueError):
                probe.normalized_manifest(versions[1], "true")

    def test_payload_comparison_rejects_different_dart_or_assets(self):
        with tempfile.TemporaryDirectory() as tmp:
            a, b = [Path(tmp) / name for name in ("a.apk", "b.apk")]
            def write(path, dart=b"same", asset=b"same", signature=b"a"):
                with zipfile.ZipFile(path, "w") as apk:
                    apk.writestr("lib/arm64-v8a/libapp.so", dart)
                    apk.writestr("assets/library", asset)
                    apk.writestr("AndroidManifest.xml", path.name)
                    apk.writestr("META-INF/CERT.RSA", signature)
            write(a)
            write(b, signature=b"b")
            self.assertEqual(probe.compare_payloads(a, b), 2)
            for kwargs in ({"dart": b"changed"}, {"asset": b"changed"}):
                write(b, **kwargs)
                with self.assertRaises(ValueError):
                    probe.compare_payloads(a, b)


if __name__ == "__main__":
    unittest.main()
