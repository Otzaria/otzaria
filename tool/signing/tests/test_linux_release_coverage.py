"""Every Linux package of a release is covered by the signed manifest.

Builds upload records with the REAL asset names of the published 0.9.98.3 release (DEB, RPM, FULL
parts + manifests, the assemble scripts, the download assistants, differential update packages, the
application file manifests and the legacy release manifest, x86_64 and aarch64) and asserts that
tool/signing/release lists and classifies every one of them in SHA256SUMS and in the signed assets
manifest, that a changed DEB is caught by the user-side check, and that the build workflow still
produces exactly the package kinds this test knows about.

Skipped while tool/signing/release is absent (it arrives with the manifests PR)."""
import hashlib
import json
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

try:
    from signing.release import assets as A
    from signing.release import sums as S
except ImportError:  # the manifests PR is not in this checkout
    A = S = None

WORKFLOW = Path(__file__).resolve().parents[3] / ".github" / "workflows" / "build-and-announce.yml"
BASH = shutil.which("bash")
VERSION = "0.9.98"
BUILD = "0.9.98+99803"

# name -> (architecture, kind, nativeSignature) as the signed assets manifest must say it
LINUX_ASSETS = {
    f"otzaria-{BUILD}-linux.deb": ("x64", "installer", "none"),
    f"otzaria-{BUILD}-linux-arm64.deb": ("arm64", "installer", "none"),
    f"otzaria-{BUILD}-99803.x86_64.rpm": ("x64", "installer", "rpm"),
    f"otzaria-{BUILD}-99803.aarch64.rpm": ("arm64", "installer", "rpm"),
    "otzaria-linux-full.tar.zst.part-000": ("x64", "split-part", "none"),
    "otzaria-linux-full.tar.zst.part-001": ("x64", "split-part", "none"),
    "otzaria-linux-full.tar.zst.manifest.json": ("x64", "manifest", "none"),
    "otzaria-linux-full-arm64.tar.zst.part-000": ("arm64", "split-part", "none"),
    "otzaria-linux-full-arm64.tar.zst.part-001": ("arm64", "split-part", "none"),
    "otzaria-linux-full-arm64.tar.zst.manifest.json": ("arm64", "manifest", "none"),
    "Otzaria-Download-Assistant-linux-x64.tar.gz": ("x64", "download-assistant", "none"),
    "Otzaria-Download-Assistant-linux-arm64.tar.gz": ("arm64", "download-assistant", "none"),
    "otzaria-app-files-linux-x64.json": ("x64", "manifest", "none"),
    "otzaria-app-files-linux-arm64.json": ("arm64", "manifest", "none"),
    "otzaria-update-linux-x64-0.9.98.2_807-to-0.9.98.3_809.zip": ("x64", "update-package", "none"),
    "otzaria-update-linux-x64-0.9.98.2_807-to-0.9.98.3_809-files.zip": ("x64", "update-package", "none"),
    "otzaria-update-linux-arm64-0.9.98_801-to-0.9.98.3_809.zip": ("arm64", "update-package", "none"),
    "otzaria-update-linux-arm64-0.9.98_801-to-0.9.98.3_809-files.zip": ("arm64", "update-package", "none"),
}
# not Linux-specific, but Linux users download them (the FULL packages need the assemble scripts)
SHARED_ASSETS = ["assemble_split_asset.sh", "assemble_split_asset.ps1", "otzaria-release-manifest.json"]


def sha(name):
    return hashlib.sha256(name.encode()).hexdigest()


def records(names):
    return [A.Asset(name, 1000 + i, sha(name)) for i, name in enumerate(names)]


@unittest.skipIf(A is None, "tool/signing/release is not part of this checkout")
class LinuxReleaseCoverageTest(unittest.TestCase):
    def setUp(self):
        self.names = list(LINUX_ASSETS) + SHARED_ASSETS
        self.assets = records(self.names)

    def test_every_linux_asset_is_in_sha256sums_with_its_digest(self):
        listed = S.parse_sums(S.build_sums(self.assets))
        for name in self.names:
            self.assertEqual(listed.get(name), sha(name), name)
        self.assertEqual(set(listed), set(self.names))

    def test_every_linux_asset_is_in_the_signed_assets_manifest_and_classified(self):
        document = json.loads(S.build_assets_manifest(
            self.assets, repository="Otzaria/otzaria", release_tag="0.9.98.3+809", source_commit="a" * 40,
            trigger_commit="b" * 40, workflow_run_id="1", workflow_ref="refs/heads/dev", signing_policy="report"))
        rows = {row["name"]: row for row in document["assets"]}
        self.assertEqual(set(rows), set(self.names))
        for name, (arch, kind, native) in LINUX_ASSETS.items():
            row = rows[name]
            self.assertEqual((row["platform"], row["architecture"], row["kind"], row["nativeSignature"]),
                             ("linux", arch, kind, native), name)
            self.assertEqual(row["sha256"], sha(name), name)
        for name in ("assemble_split_asset.sh", "assemble_split_asset.ps1"):
            self.assertEqual(rows[name]["platform"], "shared")

    def test_every_asset_name_passes_the_safe_name_rule(self):
        # '+' of the DEB/RPM build number and '.' are legal; a rule that rejected them would drop packages
        for name in self.names:
            self.assertRegex(name, A.SAFE_NAME, name)

    def test_attestation_subjects_cover_the_same_files(self):
        lines = S.build_attest_subjects(self.assets).splitlines()
        self.assertEqual({line.split("  ", 1)[1] for line in lines}, set(self.names))

    def test_an_asset_missing_from_the_records_is_reported_against_github(self):
        github = [{"name": a.name, "size": a.size, "state": "uploaded", "digest": f"sha256:{a.sha256}"} for a in self.assets]
        self.assertEqual(S.compare_with_github(self.assets, github), [])
        github.append({"name": f"otzaria-{BUILD}-99804.x86_64.rpm", "size": 5, "state": "uploaded", "digest": "sha256:" + "0" * 64})
        problems = S.compare_with_github(self.assets, github)
        self.assertTrue(any("would go out unsigned" in p for p in problems), problems)

    def test_a_changed_deb_is_caught_by_the_user_side_check(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            deb = directory / f"otzaria-{BUILD}-linux.deb"
            deb.write_bytes(b"!<arch>\ndebian-binary   " + bytes(range(200)))
            record = [A.Asset(deb.name, deb.stat().st_size, hashlib.sha256(deb.read_bytes()).hexdigest())]
            sums = S.parse_sums(S.build_sums(record))
            self.assertEqual(S.check_files_against_sums(sums, directory), [])
            deb.write_bytes(deb.read_bytes()[:-1] + b"\x00")
            problems = S.check_files_against_sums(sums, directory)
            self.assertEqual(len(problems), 1)
            self.assertIn("does not match", problems[0])
            self.assertEqual(S.check_files_against_sums(sums, directory, ["other.deb"]), ["other.deb is not listed in SHA256SUMS"])

    def test_classification_of_a_deb_never_falls_back_to_shared(self):
        for name in (f"otzaria-{BUILD}-linux.deb", f"otzaria-{BUILD}-linux-arm64.deb"):
            self.assertEqual(A.classify(name)["platform"], "linux")


class BuildMatrixTest(unittest.TestCase):
    """The set of Linux packages the workflow builds is the set this suite covers."""

    @classmethod
    def setUpClass(cls):
        text = WORKFLOW.read_text(encoding="utf-8")
        start = text.index("\n  build_linux:")
        cls.block = text[start:text.index("\n  build_android:", start)]

    def test_matrix_is_four_package_kinds_on_two_architectures(self):
        self.assertRegex(self.block, r"target: \[deb, rpm, raw, full\]")
        self.assertRegex(self.block, r"arch: \[x86_64, aarch64\]")
        self.assertIn("ubuntu-24.04-arm", self.block)

    def test_the_release_upload_step_publishes_deb_rpm_full_and_the_assistant_and_not_raw(self):
        step = self.block[self.block.index("- name: Upload release assets"):]
        for needle in ("DEB_FILE", "RPM_FILE", "otzaria-linux-full.tar.zst", "Otzaria-Download-Assistant-linux-",
                       "otzaria-app-files-linux-"):
            self.assertIn(needle, step)
        # raw is an internal artifact (the DEB covers it): nothing in the release depends on it
        self.assertRegex(step, r"raw\)\s*\n\s*\[ \"\$ASSISTANT\"")

    def test_the_rpm_is_signed_after_it_is_built_and_before_it_is_uploaded(self):
        order = [self.block.index(m) for m in (
            "- name: Build and Patch Linux RPM package", "- name: Sign the RPM package",
            "- name: Upload Linux RPM package", "- name: Upload release assets")]
        self.assertEqual(order, sorted(order))

    @unittest.skipUnless(BASH, "needs bash")
    def test_packaged_linux_builds_keep_the_commit_and_distribution_defines(self):
        for target in ("deb", "rpm"):
            step = self.block.split(f"- name: Build and Patch Linux {target.upper()} package", 1)[1]
            step = step.split("\n      - name:", 1)[0].replace("\\\n", "")
            command = re.search(r"^ +flutter_distributor .+$", step, re.MULTILINE).group()
            for distribution in ("true", "false"):
                with self.subTest(target=target, distribution=distribution):
                    args = subprocess.check_output(
                        [BASH, "-ec",
                         'OFFICIAL_PRODUCTION="$1"\n'
                         'git() { printf "%s" abcdef012345; }\n'
                         'flutter_distributor() { printf "%s\\n" "$@"; }\n' + command,
                         "packaging-test", distribution],
                        text=True,
                    ).splitlines()
                    self.assertEqual(args[args.index("--targets") + 1], target)
                    self.assertEqual(
                        {value for flag, value in zip(args, args[1:]) if flag == "--build-dart-define"},
                        {"OTZARIA_BUILD_COMMIT=abcdef012345", f"OTZARIA_DISTRIBUTION_BUILD={distribution}"},
                    )

    def test_rpm_spec_gets_the_dependency_filters_after_the_bundling_and_before_rpmbuild(self):
        # found by installing the published RPM in clean Fedora: dnf refused it (nothing provides
        # libcurl.so.4(CURL_OPENSSL_4)) and the bundled libraries were published as system-wide Provides.
        step = self.block[self.block.index("- name: Build and Patch Linux RPM package"):]
        step = step[:step.index("- name: Sign the RPM package")]
        bundling = step.index("bash /tmp/bundle_wpe.sh")
        patch = step.index('tool/signing/linux/patch_rpm_spec.sh "$SPEC_FILE"')
        build = step.index("rpmbuild --define")
        check = step.index("tool/signing/linux/assert_rpm_private_libs.sh")
        self.assertLess(bundling, patch)  # the WPE libraries are private libraries too
        self.assertLess(patch, build)
        self.assertLess(build, check)


if __name__ == "__main__":
    unittest.main()
