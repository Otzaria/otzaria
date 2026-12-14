import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
import unittest

SCRIPT = Path(__file__).with_name("apt_get_update.sh")
KEYRINGS = ("/usr/share/keyrings/ubuntu-archive-keyring.gpg",
            "/usr/share/keyrings/ubuntu-archive-keyring.pgp")


class AptGetUpdateTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.log = self.root / "apt.log"
        self.sources = self.root / "ubuntu.sources"
        self.os_release = self.root / "os-release"
        self.mirrors = self.root / "apt-mirrors.txt"
        # The fake apt sees an Ubuntu index only while ubuntu.sources has content.
        self.fake("apt-get", f'echo "apt-get $*" >>"{self.log}"')
        self.fake("apt-cache", f"""
            if [ -s "{self.sources}" ]; then
              echo ' release v=26.04,o=Ubuntu,a=resolute,n=resolute,l=Ubuntu,c=main,b=amd64'
            fi
            echo ' release o=microsoft-ubuntu-resolute-prod resolute,a=resolute,n=resolute,c=main,b=amd64'
        """)
        self.fake("dpkg", 'echo "$FAKE_ARCH"')

    def fake(self, name, body):
        path = self.bin / name
        path.write_text("#!/usr/bin/env bash\n" + textwrap.dedent(body))
        path.chmod(0o755)

    def run_update(self, distro="ubuntu", arch="amd64", sources="", mirrors=None):
        self.os_release.write_text(f"ID={distro}\nVERSION_CODENAME=resolute\n")
        self.sources.write_text(sources)
        if mirrors is not None:
            self.mirrors.write_text(mirrors)
        env = dict(os.environ, PATH=f"{self.bin}:{os.environ['PATH']}", FAKE_ARCH=arch,
                   APT_UPDATE_OS_RELEASE=str(self.os_release),
                   APT_UPDATE_MIRRORS=str(self.mirrors), APT_UPDATE_SOURCES=str(self.sources))
        result = subprocess.run(["bash", str(SCRIPT), "-qq"], env=env, capture_output=True,
                                text=True, check=True)
        return result.stdout, self.log.read_text().splitlines(), self.sources.read_text()

    def test_healthy_image_is_untouched(self):
        healthy = "Types: deb\nURIs: mirror+file:/etc/apt/apt-mirrors.txt\n"
        out, calls, sources = self.run_update(sources=healthy)
        self.assertEqual(calls, ["apt-get update -qq"])
        self.assertEqual(sources, healthy)
        self.assertNotIn("::warning::", out)

    def test_empty_sources_are_restored_from_the_runner_mirror_list(self):
        out, calls, sources = self.run_update(mirrors="http://mirror.example/ubuntu/\n")
        self.assertEqual(calls, ["apt-get update -qq", "apt-get update -qq"])
        self.assertIn(f"URIs: mirror+file:{self.mirrors}\n", sources)
        self.assertIn("Suites: resolute resolute-updates resolute-backports resolute-security\n",
                      sources)
        self.assertIn("Components: main universe restricted multiverse\n", sources)
        self.assertEqual("Signed-By:" in sources, any(Path(k).is_file() for k in KEYRINGS))
        self.assertIn("::warning::", out)

    def test_arm64_ignores_the_mirror_list_of_amd64_archives(self):
        _, _, sources = self.run_update(arch="arm64", mirrors="https://archive.ubuntu.com/ubuntu/\n")
        self.assertIn("URIs: http://ports.ubuntu.com/ubuntu-ports/\n", sources)

    def test_without_a_mirror_list_the_archive_matches_the_architecture(self):
        for arch, uri in [("amd64", "http://archive.ubuntu.com/ubuntu/"),
                          ("arm64", "http://ports.ubuntu.com/ubuntu-ports/")]:
            with self.subTest(arch=arch):
                self.log.unlink(missing_ok=True)
                _, calls, sources = self.run_update(arch=arch)
                self.assertEqual(len(calls), 2)
                self.assertIn(f"URIs: {uri}\n", sources)

    def test_other_distributions_are_left_alone(self):
        _, calls, sources = self.run_update(distro="debian")
        self.assertEqual(calls, ["apt-get update -qq"])
        self.assertEqual(sources, "")


if __name__ == "__main__":
    unittest.main()
