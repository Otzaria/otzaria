import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
import unittest

SCRIPT = Path(__file__).with_name("apt_get_install.sh")
FIRST = "http://first.example/ubuntu/\tpriority:1\n"
SECOND = "https://second.example/ubuntu/\tpriority:2\n"


class AptGetInstallTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.log = self.root / "apt.log"
        self.mirrors = self.root / "apt-mirrors.txt"
        # While the first mirror is in the list, the calls named in $SLOW take longer than the limit.
        crawl = f"""
            if [[ " $SLOW " == *" $name "* ]] && grep -qs first "{self.mirrors}"; then
              echo "$name crawls" >>"{self.log}"; sleep 30
            fi
            echo "$name" >>"{self.log}"
        """
        self.fake("update.sh", "name=update" + crawl)
        self.fake("apt-get", """
            case "$*" in
              'install -y --download-only one two') name=download ;;
              'install -y one two') name=install ;;
              *) exit 9 ;;
            esac""" + crawl + """
            [ "$name" != "${FAIL:-}" ]
        """)

    def fake(self, name, body):
        path = self.root / name
        path.write_text("#!/usr/bin/env bash\n" + textwrap.dedent(body))
        path.chmod(0o755)

    def run_install(self, slow="", fail="", mirrors=FIRST + SECOND):
        if mirrors is not None:
            self.mirrors.write_text(mirrors)
        env = dict(os.environ, PATH=f"{self.root}:{os.environ['PATH']}", SLOW=slow, FAIL=fail,
                   APT_INSTALL_MIRRORS=str(self.mirrors), APT_INSTALL_LIMIT="1",
                   APT_INSTALL_UPDATE=str(self.root / "update.sh"))
        result = subprocess.run(["bash", str(SCRIPT), "one", "two"], env=env,
                                capture_output=True, text=True, timeout=20)
        return result, self.log.read_text().splitlines()

    def test_fast_mirror_is_kept(self):
        result, calls = self.run_install()
        self.assertEqual(result.returncode, 0)
        self.assertEqual(calls, ["update", "download", "install"])
        self.assertEqual(self.mirrors.read_text(), FIRST + SECOND)
        self.assertNotIn("::warning::", result.stdout)

    def test_crawling_download_goes_on_from_the_next_mirror(self):
        result, calls = self.run_install(slow="download install")
        self.assertEqual(result.returncode, 0)
        self.assertEqual(calls, ["update", "download crawls", "install"])
        self.assertEqual(self.mirrors.read_text(), SECOND)
        self.assertIn("::warning::The package download took over 1 seconds", result.stdout)

    def test_crawling_update_goes_on_from_the_next_mirror(self):
        result, calls = self.run_install(slow="update download install")
        self.assertEqual(result.returncode, 0)
        self.assertEqual(calls, ["update crawls", "update", "download", "install"])
        self.assertEqual(self.mirrors.read_text(), SECOND)

    def test_without_another_mirror_the_install_still_runs_unlimited(self):
        for mirrors in (FIRST, None):
            with self.subTest(mirrors=mirrors):
                self.mirrors.unlink(missing_ok=True)
                self.log.unlink(missing_ok=True)
                result, calls = self.run_install(fail="download", mirrors=mirrors)
                self.assertEqual(result.returncode, 0)
                self.assertEqual(calls, ["update", "download", "install"])
                self.assertNotIn("::warning::", result.stdout)

    def test_a_real_install_failure_still_fails(self):
        result, _ = self.run_install(fail="install")
        self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
