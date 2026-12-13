"""Wiring of the Android verification in the official build workflows (text based, like test_workflow_wiring).

Every route that builds an official Android artifact must verify its signature before the artifact
leaves the job: the GitHub APK (build_android), the FULL bundle (build_android_full) and the Google Play
bundle (deploy-google-play.yml). Only these three upload an official artifact; the other Android
workflows are PR audits and probes with debug or throw-away keys."""
import re
import unittest
from pathlib import Path

WORKFLOWS = Path(__file__).resolve().parents[3] / ".github" / "workflows"
BUILD = (WORKFLOWS / "build-and-announce.yml").read_text(encoding="utf-8")
PLAY = (WORKFLOWS / "deploy-google-play.yml").read_text(encoding="utf-8")


def job(text, name, following):
    start = text.index(f"\n  {name}:")
    return text[start:text.index(f"\n  {following}:", start)]


def position(block, needle):
    index = block.find(needle)
    if index < 0:
        raise AssertionError(f"{needle!r} not found")
    return index


class AndroidWorkflowWiringTest(unittest.TestCase):
    def test_build_android_verifies_before_upload_and_checks_the_upload_record_after(self):
        block = job(BUILD, "build_android", "build_android_full")
        self.assertLess(position(block, "cli.py verify-android --apk"), position(block, "- name: Upload apk"))
        self.assertLess(position(block, "- name: Upload release assets"), position(block, "--uploaded-record release-record"))
        self.assertIn("build/android-release/otzaria-android.apk --uploaded-record release-record", re.sub(r"\s+", " ", block))

    def test_android_full_verifies_the_download_and_the_final_zip_against_the_same_apk(self):
        block = job(BUILD, "build_android_full", "build_macos")
        self.assertLess(position(block, "verify-android --apk android-apk/otzaria-android.apk"), position(block, "pack_android_full.sh"))
        self.assertLess(position(block, "pack_android_full.sh"), position(block, "verify-android-zip"))
        self.assertIn('--apk-sha256 "$apk_sha256" --apk-name otzaria-android.apk', block)
        self.assertLess(position(block, "verify-android-zip"), position(block, "- name: Upload Android FULL bundle"))

    def test_the_play_bundle_is_verified_attested_and_only_then_published(self):
        verify = position(PLAY, "verify-android-aab --aab build/app/outputs/bundle/playRelease/app-play-release.aab")
        attest = position(PLAY, "uses: actions/attest@")
        publish = position(PLAY, "r0adkll/upload-google-play")
        self.assertLess(position(PLAY, "flutter build appbundle"), verify)
        self.assertLess(verify, attest)
        self.assertLess(attest, publish)
        self.assertIn("subject-path: build/app/outputs/bundle/playRelease/app-play-release.aab", PLAY)

    def test_the_attest_action_is_pinned_to_a_commit_and_the_job_may_request_a_token(self):
        self.assertRegex(PLAY, r"uses: actions/attest@[0-9a-f]{40}")
        self.assertRegex(PLAY, r"permissions:\n      contents: read\n      id-token: write\n      attestations: write")

    def test_no_signing_step_is_allowed_to_continue_on_error(self):
        for text in (BUILD, PLAY):
            for match in re.finditer(r"- name: (.*verif.*|.*attest.*)\n((?:        .*\n|\n)*)", text, re.I):
                self.assertNotIn("continue-on-error", match.group(2), match.group(1))

    def test_the_other_android_workflows_publish_no_release_artifact(self):
        """PR audits and probes: debug or throw-away keys, no release upload, no store upload."""
        official = {"build-and-announce.yml", "deploy-google-play.yml"}
        for path in sorted(WORKFLOWS.glob("*.yml")):
            text = path.read_text(encoding="utf-8")
            builds_android = re.search(r"flutter build (apk|appbundle)|assembleRelease|bundleRelease", text)
            if not builds_android or path.name in official:
                continue
            self.assertNotIn("upload_release_assets.sh", text, path.name)
            self.assertNotIn("upload-google-play", text, path.name)
            self.assertNotIn("gh release upload", text, path.name)
            self.assertNotIn("secrets.ANDROID_KEYSTORE", text, path.name)


if __name__ == "__main__":
    unittest.main()
