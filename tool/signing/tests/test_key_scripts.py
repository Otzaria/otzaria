"""Runs the one-off key-generation scripts in --test mode, for real.

Skipped where gpg/openssl/bash are missing. Only throw-away TEST keys are made,
always in a temp directory outside the repository.
"""
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent.parent / "scripts"
BASH = shutil.which("bash")


def gpg_path(path):
    """Git-for-Windows gpg is an MSYS binary: it needs /c/Users/x style paths, not drive-letter ones."""
    posix = Path(path).as_posix()
    if len(posix) > 1 and posix[1] == ":":
        return "/" + posix[0].lower() + posix[2:]
    return posix


def run(args, **kw):
    return subprocess.run(args, capture_output=True, text=True, **kw)


@unittest.skipUnless(BASH and shutil.which("gpg"), "bash and gpg are required")
class OpenPgpScriptTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.out = Path(cls.tmp.name) / "pgp"
        cls.result = run([BASH, str(SCRIPTS / "new_openpgp_keys.sh"), "--test", "--out", str(cls.out)])

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_generation_succeeds_and_prints_no_secret(self):
        self.assertEqual(self.result.returncode, 0, self.result.stderr)
        secret = (self.out / "release-signing-subkey.secret.asc").read_text()
        for line in secret.splitlines()[3:6]:
            self.assertNotIn(line, self.result.stdout + self.result.stderr)

    def test_keyring_entry_is_marked_test(self):
        entry = json.loads((self.out / "keyring-entry.json").read_text())
        self.assertEqual(entry["environment"], "test")
        self.assertEqual(len(entry["fingerprint"]), 40)

    def _home(self):
        home = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, home)
        posix = gpg_path(home)
        if shutil.which("gpgconf"):
            self.addCleanup(run, ["gpgconf", "--homedir", posix, "--kill", "all"])
        return posix

    def test_subkey_signs_and_public_key_verifies_and_tamper_fails(self):
        signer, verifier = self._home(), self._home()
        work = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, work, ignore_errors=True)
        data = work / "SHA256SUMS"
        data.write_text("abc  file\n")
        base = ["gpg", "--batch", "--pinentry-mode", "loopback", "--passphrase", ""]
        run(base[:1] + ["--homedir", signer, "--batch", "-q", "--import", str(self.out / "release-signing-subkey.secret.asc")])
        signed = run(base[:1] + ["--homedir", signer] + base[1:] + ["--armor", "--detach-sign", str(data)])
        self.assertEqual(signed.returncode, 0, signed.stderr)
        run(["gpg", "--homedir", verifier, "--batch", "-q", "--import", str(self.out / "otzaria-release-signing-key.asc")])
        ok = run(["gpg", "--homedir", verifier, "--batch", "--verify", str(data) + ".asc", str(data)])
        self.assertEqual(ok.returncode, 0, ok.stderr)
        data.write_text("abc  fiLe\n")
        bad = run(["gpg", "--homedir", verifier, "--batch", "--verify", str(data) + ".asc", str(data)])
        self.assertNotEqual(bad.returncode, 0)

    def test_primary_secret_key_is_not_in_the_ci_secret(self):
        home = self._home()
        run(["gpg", "--homedir", home, "--batch", "-q", "--import", str(self.out / "release-signing-subkey.secret.asc")])
        listing = run(["gpg", "--homedir", home, "--list-secret-keys", "--with-colons"]).stdout
        self.assertTrue(any(l.startswith("sec:") and l.split(":")[14] == "#" for l in listing.splitlines()), listing)

    def test_secret_guard_detects_the_real_secret_exports_but_not_the_public_key(self):
        from signing.common import secret_guard
        names = ["release-signing-subkey.secret.asc", "primary-key.secret.asc"]
        for name in names:
            self.assertTrue(secret_guard.scan(self.out, [name]), name)
        for name in ("otzaria-release-signing-key.asc", "fingerprints.txt", "keyring-entry.json"):
            self.assertEqual(secret_guard.scan(self.out, [name]), [], name)

    def test_refuses_to_overwrite_and_to_write_inside_the_repo(self):
        again = run([BASH, str(SCRIPTS / "new_openpgp_keys.sh"), "--test", "--out", str(self.out)])
        self.assertNotEqual(again.returncode, 0)
        repo = Path(__file__).resolve().parents[3]
        inside = repo / "tmp-signing-test-should-not-exist"
        refused = run([BASH, str(SCRIPTS / "new_openpgp_keys.sh"), "--test", "--out", str(inside)])
        self.assertNotEqual(refused.returncode, 0)
        self.assertFalse(inside.exists())

    def test_production_mode_requires_a_passphrase(self):
        r = run([BASH, str(SCRIPTS / "new_openpgp_keys.sh"), "--production", "--out", str(Path(self.tmp.name) / "p")])
        self.assertEqual(r.returncode, 2)


@unittest.skipUnless(BASH and shutil.which("openssl"), "bash and openssl are required")
class MacosScriptTest(unittest.TestCase):
    def test_identity_has_code_signing_eku_and_loads_with_its_password(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "mac"
            r = run([BASH, str(SCRIPTS / "new_macos_identity.sh"), "--test", "--out", str(out)])
            self.assertEqual(r.returncode, 0, r.stderr)
            # -text instead of -ext: macOS ships LibreSSL, which has no `x509 -ext`.
            cert = run(["openssl", "x509", "-in", str(out / "otzaria-macos-signing.crt.pem"), "-noout", "-text"])
            self.assertIn("Code Signing", cert.stdout)
            password = (out / "test.password").read_bytes().decode()  # bytes: no newline translation
            good = run(["openssl", "pkcs12", "-in", str(out / "otzaria-macos-signing.p12"), "-passin", "env:P", "-nokeys"], env={"P": password, "PATH": __import__("os").environ["PATH"]})
            self.assertEqual(good.returncode, 0, good.stderr)
            bad = run(["openssl", "pkcs12", "-in", str(out / "otzaria-macos-signing.p12"), "-passin", "pass:wrong", "-nokeys"])
            self.assertNotEqual(bad.returncode, 0)
            # Nothing secret on stdout/stderr.
            self.assertNotIn(password, r.stdout + r.stderr)
            # The secret guard recognises the real container by content, under any name.
            renamed = Path(tmp) / "logo.png"
            renamed.write_bytes((out / "otzaria-macos-signing.p12").read_bytes())
            from signing.common import secret_guard
            self.assertTrue(secret_guard.scan(Path(tmp), ["logo.png"]), "real PKCS#12 must be detected by content")
            b64 = (out / "MACOS_SIGNING_P12_BASE64.txt")
            self.assertTrue(secret_guard.scan(Path(tmp), ["mac/MACOS_SIGNING_P12_BASE64.txt"]), "base64 P12 must be detected")
            self.assertEqual(secret_guard.scan(Path(tmp), ["mac/otzaria-macos-signing.crt.pem"]), [], "the public certificate is fine")


@unittest.skipUnless(BASH, "bash is required")
class BashScriptSafetyTest(unittest.TestCase):
    def test_existing_output_is_refused_even_if_the_anchor_file_is_missing(self):
        for script, tool in (("new_macos_identity.sh", "openssl"), ("new_openpgp_keys.sh", "gpg")):
            if not shutil.which(tool):
                continue
            with self.subTest(script=script), tempfile.TemporaryDirectory() as tmp:
                out = Path(tmp) / "keys"
                out.mkdir()
                sentinel = out / "fingerprints.txt"
                sentinel.write_text("existing data")
                refused = run([BASH, str(SCRIPTS / script), "--test", "--out", str(out)])
                self.assertIn("new directory", refused.stderr)
                self.assertNotEqual(refused.returncode, 0)
                self.assertEqual(sentinel.read_text(), "existing data")
                self.assertEqual(list(out.iterdir()), [sentinel])

    def test_empty_first_password_line_is_refused_before_writing(self):
        for script, arg in (("new_macos_identity.sh", "--password-file"), ("new_openpgp_keys.sh", "--passphrase-file")):
            with self.subTest(script=script), tempfile.TemporaryDirectory() as tmp:
                out = Path(tmp) / "keys"
                password_file = Path(tmp) / "input.txt"
                password_file.write_bytes(b"\r\nunused second line\n")
                refused = run([BASH, str(SCRIPTS / script), "--production", "--out", str(out), arg, str(password_file)])
                self.assertEqual(refused.returncode, 2)
                self.assertFalse(out.exists())


@unittest.skipUnless(sys.platform == "win32" and shutil.which("pwsh") or shutil.which("powershell"), "Windows PowerShell is required")
@unittest.skipUnless(sys.platform == "win32", "New-SelfSignedCertificate exists on Windows only")
class WindowsScriptTest(unittest.TestCase):
    def test_certificate_is_code_signing_rsa3072_and_leaves_no_key_in_the_store(self):
        shell = shutil.which("pwsh") or shutil.which("powershell")
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "win"
            r = run([shell, "-NoProfile", "-File", str(SCRIPTS / "new_windows_certificate.ps1"), "-OutDir", str(out), "-Test"])
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            password = (out / "test.password").read_bytes().decode()  # bytes: no newline translation
            self.assertNotIn(password, r.stdout + r.stderr)
            check = run([shell, "-NoProfile", "-Command", (
                "$c = New-Object Security.Cryptography.X509Certificates.X509Certificate2('%s');"
                "$p = New-Object Security.Cryptography.X509Certificates.X509Certificate2('%s', '%s');"
                "($c.Extensions | ? { $_.Oid.Value -eq '2.5.29.37' } | %% { $_.EnhancedKeyUsages.Value }) -join ',';"
                "$c.PublicKey.Key.KeySize; $c.Subject; $p.HasPrivateKey;"
                "(Get-ChildItem Cert:/CurrentUser/My | ? Thumbprint -eq $c.Thumbprint | Measure-Object).Count"
            ) % (out / "otzaria-windows-signing.cer", out / "otzaria-windows-signing.pfx", password)])
            lines = check.stdout.split()
            self.assertIn("1.3.6.1.5.5.7.3.3", check.stdout)
            self.assertIn("3072", check.stdout)
            self.assertIn("TEST", check.stdout)
            self.assertEqual(lines[-1], "0", "the key must not stay in the certificate store")
            from signing.common import secret_guard
            self.assertTrue(secret_guard.scan(Path(tmp), ["win/otzaria-windows-signing.pfx"]))
            self.assertEqual(secret_guard.scan(Path(tmp), ["win/otzaria-windows-signing.cer"]), [])


if __name__ == "__main__":
    unittest.main()
