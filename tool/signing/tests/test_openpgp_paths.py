"""GnuPG paths follow the selected executable's runtime, not the caller's shell."""
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from signing.common.provider import SigningError
from signing.providers.openpgp import OpenPgpProvider, _gpg_path


class GpgPathTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.binary = self.root / "gpg.exe"
        self.binary.touch()
        self.converter = self.root / "cygpath.exe"
        self.path = self.root / "ספר עם רווחים" / "data.json"

    def test_unix_paths_do_not_use_a_windows_converter(self):
        self.converter.touch()
        (self.root / "msys-2.0.dll").touch()
        with patch("signing.providers.openpgp.sys.platform", "linux"), \
                patch("signing.providers.openpgp.subprocess.run") as run:
            self.assertEqual(_gpg_path(self.path, str(self.binary)), self.path.absolute().as_posix())
        run.assert_not_called()

    def test_native_windows_gpg_does_not_use_a_converter_from_its_path(self):
        self.converter.touch()
        with patch("signing.providers.openpgp.sys.platform", "win32"), \
                patch("signing.providers.openpgp.subprocess.run") as run:
            self.assertEqual(_gpg_path(self.path, str(self.binary)), self.path.absolute().as_posix())
        run.assert_not_called()

    def test_msys_and_cygwin_use_their_own_converter_without_splitting_paths(self):
        self.converter.touch()
        for runtime, converted in (
            ("msys-2.0.dll", "/c/ספר עם רווחים/data.json"),
            ("cygwin1.dll", "//server/shared folder/data.json"),
        ):
            with self.subTest(runtime=runtime):
                dll = self.root / runtime
                dll.touch()
                self.addCleanup(dll.unlink, missing_ok=True)
                result = subprocess.CompletedProcess([], 0, converted + "\r\n", "")
                with patch("signing.providers.openpgp.sys.platform", "win32"), \
                        patch("signing.providers.openpgp.subprocess.run", return_value=result) as run:
                    self.assertEqual(_gpg_path(self.path, str(self.binary)), converted)
                self.assertEqual(run.call_args.args[0],
                                 [str(self.converter), "--unix", "--", str(self.path.absolute())])
                dll.unlink()

    def test_msys_without_its_converter_fails_clearly(self):
        (self.root / "msys-2.0.dll").touch()
        with patch("signing.providers.openpgp.sys.platform", "win32"), \
                patch("signing.providers.openpgp.subprocess.run") as run:
            with self.assertRaisesRegex(SigningError, "requires cygpath"):
                _gpg_path(self.path, str(self.binary))
        run.assert_not_called()

    def test_failed_or_non_unix_conversion_is_not_used_as_a_path(self):
        self.converter.touch()
        (self.root / "msys-2.0.dll").touch()
        for code, output in ((1, "/c/unused"), (0, ""), (0, "C:/not-unix")):
            with self.subTest(code=code, output=output):
                result = subprocess.CompletedProcess([], code, output, "converter error")
                with patch("signing.providers.openpgp.sys.platform", "win32"), \
                        patch("signing.providers.openpgp.subprocess.run", return_value=result):
                    with self.assertRaisesRegex(SigningError, "could not convert"):
                        _gpg_path(self.path, str(self.binary))

    def test_the_selected_gpg_binary_is_resolved_once(self):
        provider = OpenPgpProvider({"gpg": "chosen-gpg"})
        with patch("signing.providers.openpgp.shutil.which",
                   side_effect=[str(self.binary), str(self.root / "different-gpg.exe")]) as which:
            self.assertEqual(provider._gpg(), str(self.binary.absolute()))
            self.assertEqual(provider._gpg(), str(self.binary.absolute()))
        which.assert_called_once_with("chosen-gpg")

    def _provider(self):
        provider = OpenPgpProvider({})
        home = self.root / "temporary key home"
        home.mkdir()
        provider._home = str(home)
        provider._gpg_executable = str(self.binary.absolute())
        return provider, home

    def test_cleanup_prefers_gpgconf_from_the_selected_installation(self):
        provider, home = self._provider()
        companion = self.root / "gpgconf"
        companion.touch(mode=0o755)
        with patch("signing.providers.openpgp.sys.platform", "linux"), \
                patch("signing.providers.openpgp.shutil.which") as which, \
                patch("signing.providers.openpgp._gpg_path", return_value="/converted/home") as convert, \
                patch("signing.providers.openpgp.subprocess.run") as run:
            provider.cleanup()
        which.assert_not_called()
        convert.assert_called_once_with(str(home), str(companion))
        self.assertEqual(run.call_args.args[0],
                         [str(companion), "--homedir", "/converted/home", "--kill", "all"])
        self.assertFalse(home.exists())

    def test_windows_cleanup_finds_the_companion_without_pathext(self):
        provider, home = self._provider()
        companion = self.root / "gpgconf.exe"
        companion.touch(mode=0o755)
        fallback = str(self.root / "another installation" / "gpgconf.exe")
        # Python 3.11 only applies PATHEXT to commands searched on PATH.
        with patch("signing.providers.openpgp.sys.platform", "win32"), \
                patch("signing.providers.openpgp.shutil.which", side_effect={"gpgconf": fallback}.get) as which, \
                patch("signing.providers.openpgp.subprocess.run") as run:
            provider.cleanup()
        self.assertEqual(run.call_args.args[0],
                         [str(companion), "--homedir", home.as_posix(), "--kill", "all"])
        which.assert_not_called()
        self.assertFalse(home.exists())

    def test_cleanup_fallback_converts_for_the_gpgconf_it_actually_uses(self):
        provider, home = self._provider()
        fallback = str(self.root / "another installation" / "gpgconf.exe")
        with patch("signing.providers.openpgp.shutil.which", return_value=fallback) as which, \
                patch("signing.providers.openpgp._gpg_path", return_value="native-home") as convert, \
                patch("signing.providers.openpgp.subprocess.run") as run:
            provider.cleanup()
        which.assert_called_once_with("gpgconf")
        convert.assert_called_once_with(str(home), fallback)
        self.assertEqual(run.call_args.args[0][0], fallback)
        self.assertFalse(home.exists())

    def test_cleanup_removes_home_and_preserves_the_original_operation_error(self):
        provider, home = self._provider()
        original = SigningError("signing failed first")
        conversion = SigningError("conversion failed during cleanup")
        with patch("signing.providers.openpgp.shutil.which", return_value=str(self.root / "gpgconf.exe")), \
                patch("signing.providers.openpgp._gpg_path", side_effect=conversion):
            with self.assertRaisesRegex(SigningError, "signing failed first") as raised:
                try:
                    raise original
                finally:
                    provider.cleanup()
        self.assertIs(raised.exception, original)
        self.assertIs(raised.exception.__cause__, conversion)
        self.assertFalse(home.exists())

    def test_cleanup_without_an_operation_error_reports_conversion_failure(self):
        provider, home = self._provider()
        with patch("signing.providers.openpgp.shutil.which", return_value=str(self.root / "gpgconf.exe")), \
                patch("signing.providers.openpgp._gpg_path", side_effect=SigningError("conversion failed")):
            with self.assertRaisesRegex(SigningError, "conversion failed"):
                provider.cleanup()
        self.assertFalse(home.exists())

    def test_failed_initialization_removes_the_imported_key_home(self):
        for failure in (SigningError("invalid imported key"), subprocess.TimeoutExpired("gpg", 120),
                        KeyboardInterrupt()):
            with self.subTest(error=type(failure).__name__):
                home = self.root / "failed-initialization"
                home.mkdir()
                provider = OpenPgpProvider({"secretKey": "test fixture"})
                provider._gpg_executable = str(self.binary)

                def run(args, **kwargs):
                    if "--import" in args:
                        (home / "imported-fixture").write_text("fixture")
                        return subprocess.CompletedProcess([], 0, b"", b"")
                    raise failure

                with patch("signing.providers.openpgp.tempfile.mkdtemp", return_value=str(home)), \
                        patch.object(provider, "_run", side_effect=run), \
                        patch("signing.providers.openpgp.subprocess.run"), \
                        self.assertRaises(type(failure)) as raised:
                    provider.initialize()
                self.assertIs(raised.exception, failure)
                self.assertFalse(home.exists())
                self.assertIsNone(provider._home)
                self.assertEqual((provider._primary, provider._signing_subkey), ("", ""))
                provider.cleanup()


if __name__ == "__main__":
    unittest.main()
