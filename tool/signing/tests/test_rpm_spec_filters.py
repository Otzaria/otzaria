"""patch_rpm_spec.sh: the dependency filters written into the RPM spec.

Runs the real script on a fake application tree and evaluates the generated regular expressions with
Python's re (they are written in the ERE subset that means the same in rpm's POSIX regex engine).
The CI scenario signing_install_linux.yml proves the result with real rpmbuild and dnf on Fedora."""
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "linux" / "patch_rpm_spec.sh"
BASH = shutil.which("bash")
SPEC = "Name: otzaria\nVersion: 1\n%description\nx\n%files\n/usr/share/otzaria\n"
GLES = "libGLESv2.so.2()(64bit)"


def gnu_find():
    if not BASH:
        return False
    probe = subprocess.run([BASH, "-c", "find . -maxdepth 0 -printf x"], capture_output=True, text=True)
    return probe.returncode == 0 and probe.stdout == "x"


@unittest.skipUnless(BASH and gnu_find(), "needs bash and GNU find")
class PatchRpmSpecTest(unittest.TestCase):
    PRIVATE = ["libWPEWebKit-2.0.so.1", "libatomic.so.1", "libstdc++.so.6", "libxml2.so.2", "libapp.so", "libsqlite3.so"]

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name) / "app"
        (self.root / "lib").mkdir(parents=True)
        for name in self.PRIVATE:
            (self.root / "lib" / name).write_bytes(b"\x7fELF")
        (self.root / "otzaria.bin").write_bytes(b"\x7fELF")
        self.spec = Path(self.tmp.name) / "otzaria.spec"
        self.spec.write_text(SPEC, encoding="utf-8", newline="\n")
        self.config = Path(self.tmp.name) / "make_config.yaml"
        self.config.write_text("display_name: Otzaria\nrequires: []\nkeywords:\n  - Hebrew\n", encoding="utf-8", newline="\n")

    def run_script(self, *extra):
        env = {**os.environ, "RPM_MAKE_CONFIG": str(self.config)}
        return subprocess.run([BASH, str(SCRIPT), str(self.spec), str(self.root), *extra], capture_output=True, text=True, env=env)

    def macros(self):
        lines = self.spec.read_text(encoding="utf-8").splitlines()
        return lines[0], lines[1], "\n".join(lines[2:])

    def test_writes_two_macros_in_front_and_keeps_the_spec(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        provides, requires, rest = self.macros()
        self.assertTrue(provides.startswith("%global __provides_exclude_from "))
        self.assertTrue(requires.startswith("%global __requires_exclude "))
        self.assertEqual(rest, SPEC.rstrip("\n"))

    def test_no_backslash_anywhere_because_rpm_macros_eat_one_level_of_them(self):
        self.run_script()
        provides, requires, _ = self.macros()
        self.assertNotIn("\\", provides + requires)

    def test_requires_filter_drops_private_libraries_and_the_debian_libcurl_version_only(self):
        self.run_script()
        pattern = re.compile(self.macros()[1].split(" ", 2)[2])
        for dropped in ("libcurl.so.4(CURL_OPENSSL_4)(64bit)", "libWPEWebKit-2.0.so.1()(64bit)",
                        "libatomic.so.1(LIBATOMIC_1.0)(64bit)", "libstdc++.so.6()(64bit)", "libxml2.so.2()(64bit)",
                        "libapp.so()(64bit)"):
            self.assertRegex(dropped, pattern, dropped)
        for kept in ("libcurl.so.4()(64bit)", "libgtk-3.so.0()(64bit)", "libc.so.6(GLIBC_2.34)(64bit)", GLES,
                     "libxml2.so.20()(64bit)", "libxml2-extra.so.2()(64bit)", "libstdc++.so.6x()(64bit)",
                     "libgomp.so.1(GOMP_4.0)(64bit)",
                     "libcurl.so.4(CURL_OPENSSL_3)(64bit)", "rtld(GNU_HASH)", "/bin/sh", "libsqlite3.so.0()(64bit)"):
            self.assertNotRegex(kept, pattern, kept)

    def test_provides_filter_is_the_private_prefix_only(self):
        self.run_script("/usr/share/otzaria")
        pattern = re.compile(self.macros()[0].split(" ", 2)[2])
        self.assertRegex("/usr/share/otzaria/lib/libxml2.so.2", pattern)
        self.assertNotRegex("/usr/lib64/libxml2.so.2", pattern)
        self.assertNotRegex("/usr/share/otzaria-other/libx.so", pattern)

    def test_an_app_root_without_libraries_is_refused_not_written_as_an_empty_filter(self):
        for lib in (self.root / "lib").iterdir():
            lib.unlink()
        before = self.spec.read_text(encoding="utf-8")
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.spec.read_text(encoding="utf-8"), before)

    def test_explicit_requires_of_the_packaging_config_go_before_the_description(self):
        self.config.write_text(f"requires:\n  - {GLES}\n  - libfoo.so.1()(64bit)\nkeywords:\n  - x\n", encoding="utf-8")
        self.assertEqual(self.run_script().returncode, 0)
        lines = self.spec.read_text(encoding="utf-8").splitlines()
        self.assertEqual(lines.count(f"Requires: {GLES}"), 1)
        self.assertEqual(lines.count("Requires: libfoo.so.1()(64bit)"), 1)
        self.assertLess(lines.index(f"Requires: {GLES}"), lines.index("%description"))

    def test_an_explicit_requires_the_spec_already_has_is_not_added_twice(self):
        self.spec.write_text(SPEC.replace("Version: 1\n", f"Version: 1\nRequires: {GLES}\n"), encoding="utf-8")
        self.config.write_text(f"requires:\n  - {GLES}\n", encoding="utf-8")
        self.assertEqual(self.run_script().returncode, 0)
        self.assertEqual(self.spec.read_text(encoding="utf-8").count(GLES), 1)

    def test_the_real_packaging_config_declares_the_dlopened_gles_library(self):
        real = Path(__file__).resolve().parents[3] / "linux" / "packaging" / "rpm" / "make_config.yaml"
        self.assertIn(f"  - {GLES}", real.read_text(encoding="utf-8"))

    def test_explicit_requires_without_a_description_section_are_an_error(self):
        self.spec.write_text("Name: otzaria\n%files\n/x\n", encoding="utf-8")
        self.config.write_text(f"requires:\n  - {GLES}\n", encoding="utf-8")
        self.assertNotEqual(self.run_script().returncode, 0)

    def test_missing_arguments_and_files_fail(self):
        self.assertNotEqual(subprocess.run([BASH, str(SCRIPT)], capture_output=True).returncode, 0)
        self.spec.unlink()
        self.assertNotEqual(self.run_script().returncode, 0)


if __name__ == "__main__":
    unittest.main()


STRIP = Path(__file__).resolve().parents[1] / "linux" / "strip_rpm_requires.sh"
WORKFLOW = Path(__file__).resolve().parents[3] / ".github" / "workflows" / "build-and-announce.yml"
REAL_CONFIG = Path(__file__).resolve().parents[3] / "linux" / "packaging" / "rpm" / "make_config.yaml"


@unittest.skipUnless(BASH, "needs bash")
class StripRpmRequiresTest(unittest.TestCase):
    """The RPM job relies on flutter_distributor failing once so that the broken spec stays in dist/.
    That failure comes from an EMPTY requires list; a non-empty one (libGLESv2) makes the x86_64 run
    succeed, leaves no spec and the job dies with 'Could not find the .spec file to patch' (found by the
    signing validation run). The distributor therefore sees a config without requires, and
    patch_rpm_spec.sh puts the real list back from the untouched original."""

    def run_script(self, text):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "make_config.yaml"
            src.write_text(text, encoding="utf-8", newline="\n")
            out = subprocess.run([BASH, str(STRIP), str(src)], capture_output=True, text=True, encoding="utf-8")
            self.assertEqual(out.returncode, 0, out.stderr)
            return out.stdout

    def test_the_requires_list_is_emptied_and_nothing_else_changes(self):
        text = "build_arch: x86_64\n\n# note\nrequires:\n  - libGLESv2.so.2()(64bit)\n  - other\n\nkeywords:\n  - Hebrew\n"
        out = self.run_script(text)
        self.assertEqual(out, "build_arch: x86_64\n\n# note\nrequires: []\n\nkeywords:\n  - Hebrew\n")

    def test_the_real_config_loses_its_requires_but_keeps_its_keywords(self):
        out = self.run_script(REAL_CONFIG.read_text(encoding="utf-8"))
        self.assertIn("requires: []", out)
        self.assertNotIn(GLES, out)
        self.assertIn("keywords:", out)
        self.assertIn("  - Hebrew", out)

    def test_an_already_empty_list_stays_empty(self):
        out = self.run_script("requires: []\nkeywords:\n  - a\n")
        self.assertEqual(out, "requires: []\nkeywords:\n  - a\n")

    def test_the_workflow_hides_the_requires_from_the_distributor_and_restores_them_for_the_patch(self):
        text = WORKFLOW.read_text(encoding="utf-8")
        step = text[text.index("- name: Build and Patch Linux RPM package"):]
        step = step[: step.index("\n      - name:", 10)]
        distributor = step.index("flutter_distributor package --platform linux --targets rpm")
        strip = step.index("strip_rpm_requires.sh")
        patch = step.index('bash tool/signing/linux/patch_rpm_spec.sh "$SPEC_FILE"')
        self.assertLess(strip, distributor)
        self.assertLess(distributor, patch)
        self.assertIn('RPM_MAKE_CONFIG="$RPM_MAKE_CONFIG_ORIGINAL"', step[patch - 60:patch])
