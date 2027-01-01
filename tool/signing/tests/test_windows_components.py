"""The Windows component policy (tool/signing/windows/components.json) and its enforcement.

Static checks run everywhere. The enforcement tests drive the real PowerShell scripts
(verify_signatures.ps1, sign_tree.ps1) on tiny fixture trees and run on Windows only
(Get-AuthenticodeSignature does not exist elsewhere); they need no certificate, so every
case is a NEGATIVE one: the verifier must refuse, with the reason named. The positive
paths (a really signed tree, installed and uninstalled) are exercised by the
signing_install_windows.yml workflow on real runners.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
WIN = ROOT / "tool" / "signing" / "windows"
POLICY = WIN / "components.json"
PUBLISHED = Path(__file__).parent / "fixtures" / "windows_published_pe_files.json"
WORKFLOW = ROOT / ".github" / "workflows" / "build-and-announce.yml"
STAGE_VC_RUNTIME = ROOT / "tool" / "windows" / "stage_vc_runtime.ps1"
# In the published trees, but no longer built: seforim_search_native.dll took the place of
# search_engine.dll, and cnativeapi.dll that of the two window plugins.
REMOVED_SINCE_PUBLISHED = {"search_engine.dll", "window_manager_plugin.dll", "screen_retriever_windows_plugin.dll"}
PWSH = shutil.which("pwsh")
FAKE_FINGERPRINT = "AB" * 32
VENDOR_EXE = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32" / "whoami.exe"


def load_policy():
    return json.loads(POLICY.read_text(encoding="utf-8"))


def all_entries(policy):
    for entry in policy["otzariaOwned"]:
        yield "otzaria", entry
    for entry in policy["thirdParty"]["vendorSigned"]:
        yield "vendor", entry
    for entry in policy["thirdParty"]["pinnedUnsigned"]:
        yield "pinned", entry
    yield "engine", policy["engine"]


class PolicyFileTest(unittest.TestCase):
    def test_paths_are_unique_relative_and_case_insensitive_unique(self):
        seen = {}
        for cls, entry in all_entries(load_policy()):
            path = entry["path"]
            self.assertNotIn("\\", path, path)
            self.assertFalse(path.startswith("/"), path)
            self.assertNotIn(path.lower(), seen, f"{path} listed as {cls} and {seen.get(path.lower())}")
            seen[path.lower()] = cls

    def test_pins_are_sha256_hex(self):
        policy = load_policy()
        for entry in policy["thirdParty"]["pinnedUnsigned"]:
            self.assertRegex(entry["sha256"], r"^[0-9a-f]{64}$", entry["path"])
        for payload in policy["thirdParty"]["installerPayload"]:
            self.assertRegex(payload["sha256"], r"^[0-9a-f]{64}$", payload["name"])
            for key in ("archive", "bootstrap"):
                if key in payload:
                    self.assertRegex(payload[key]["sha256"], r"^[0-9a-f]{64}$", f"{payload['name']} {key}")
                    self.assertTrue(payload[key]["url"].startswith("https://github.com/"), payload[key]["url"])
                    # an exact version in the URL: never "latest"
                    self.assertNotIn("latest", payload[key]["url"])
                    self.assertIn(payload["version"], payload[key]["url"])

    def test_the_zstd_staged_into_the_tree_is_the_one_the_installer_carries(self):
        policy = load_policy()
        pinned = {e["path"]: e for e in policy["thirdParty"]["pinnedUnsigned"]}
        payload = {p["name"]: p for p in policy["thirdParty"]["installerPayload"]}
        self.assertEqual(pinned["zstd.exe"]["sha256"], payload["zstd.exe"]["sha256"])
        self.assertEqual(pinned["zstd.exe"]["version"], payload["zstd.exe"]["version"])

    def test_vendor_entries_name_known_subjects(self):
        policy = load_policy()
        subjects = policy["thirdParty"]["subjects"]
        for entry in policy["thirdParty"]["vendorSigned"]:
            self.assertTrue(entry["allowedSubjects"], entry["path"])
            for subject in entry["allowedSubjects"]:
                self.assertIn(subject, subjects, entry["path"])
        for subject in subjects.values():
            self.assertEqual(subject["organization"], "Microsoft Corporation")  # the only vendor shipped today

    def test_the_engine_hash_comes_from_the_build_not_from_the_policy(self):
        engine = load_policy()["engine"]
        self.assertEqual(engine["path"], "flutter_windows.dll")
        self.assertEqual(engine["sha256FromEnv"], "PATCHED_FLUTTER_DLL_SHA256")
        self.assertNotIn("sha256", engine)
        self.assertTrue(engine["required"])

    def test_extension_list_covers_the_loadable_formats(self):
        extensions = set(load_policy()["peExtensions"])
        for needed in (".exe", ".dll", ".sys", ".ocx", ".pyd", ".node", ".scr", ".cpl", ".drv"):
            self.assertIn(needed, extensions)

    def test_every_pe_of_the_real_0_9_98_3_trees_is_classified(self):
        published = json.loads(PUBLISHED.read_text(encoding="utf-8"))
        classes = {e["path"].lower(): cls for cls, e in all_entries(load_policy())}
        for arch in ("x64", "arm64"):
            for name, info in published[arch].items():
                if name in REMOVED_SINCE_PUBLISHED:
                    self.assertNotIn(name, classes, f"{name} is still listed")
                    continue
                self.assertIn(name.lower(), classes, f"{arch}: published PE file {name} is in no list")
                if info["status"] == "Valid":
                    self.assertEqual(classes[name.lower()], "vendor", f"{arch}: {name} is vendor-signed upstream")
                elif name != "zstd.exe" and name != "flutter_windows.dll":
                    self.assertEqual(classes[name.lower()], "otzaria", f"{arch}: {name} ships unsigned, so Otzaria must sign it")
        # and nothing is listed that the real release never contained, except installer-only files
        for cls, entry in all_entries(load_policy()):
            if entry.get("installedOnly"):
                continue
            if entry.get("addedAfterPublished"):
                # a file that a later dependency update added; see the dedicated test below
                continue
            for arch in ("x64", "arm64"):
                self.assertIn(entry["path"], published[arch], f"{entry['path']} ({cls}) is not in the published {arch} tree")

    def test_files_added_after_the_published_release_are_explicit_and_not_in_the_old_trees(self):
        # The published 0.9.98.3 trees are the evidence for every other entry. A file a later dependency update
        # added is allowed only with the explicit flag and a note, must be Otzaria-owned (a new vendor-signed or
        # pinned file needs its own evidence) and must not be in the old trees (otherwise the flag is stale).
        # vcomp140.dll's evidence is the runtime DLLs it is staged with: see the test below.
        published = json.loads(PUBLISHED.read_text(encoding="utf-8"))
        flagged = []
        for cls, entry in all_entries(load_policy()):
            if not entry.get("addedAfterPublished"):
                continue
            flagged.append(entry["path"])
            self.assertEqual(cls, "vendor" if entry["path"] == "vcomp140.dll" else "otzaria", entry["path"])
            self.assertTrue(entry.get("note"), entry["path"])
            for arch in ("x64", "arm64"):
                self.assertNotIn(entry["path"], published[arch], f"{entry['path']} is in the published tree: drop the flag")
        self.assertEqual(
            sorted(flagged),
            ["cnativeapi.dll", "otzaria_crash_wer.dll", "seforim_search_native.dll", "share_plus_plugin.dll",
             "super_native_extensions_native.dll", "vcomp140.dll"],
        )

    def test_every_vc_runtime_dll_the_build_stages_is_vendor_signed_like_the_others(self):
        listed = {entry["path"]: entry["allowedSubjects"] for entry in load_policy()["thirdParty"]["vendorSigned"]
                  if entry["vendor"] == "microsoft-vc-runtime"}
        staged = set(re.findall(r"'(\w+\.dll)'", STAGE_VC_RUNTIME.read_text(encoding="utf-8")))
        self.assertIn("vcomp140.dll", staged)
        self.assertEqual(staged, set(listed))
        for name, subjects in listed.items():
            self.assertEqual(subjects, listed["vcruntime140.dll"], name)


class WorkflowOrderTest(unittest.TestCase):
    """The tree that is signed and verified must be the tree that is packed (both architectures)."""

    @classmethod
    def setUpClass(cls):
        sys.path.insert(0, str(Path(__file__).parent))
        from test_workflow_wiring import jobs, steps  # reuse the text parsers
        text = WORKFLOW.read_text(encoding="utf-8")
        cls.jobs = jobs(text)
        cls.steps = staticmethod(steps)
        cls.text = text

    def order(self, job):
        return [name for name, _ in self.steps(self.jobs[job])]

    def body(self, job, name):
        return dict(self.steps(self.jobs[job]))[name]

    def test_no_job_modifies_the_tree_after_the_final_signature(self):
        # Every step that writes into build\windows\<arch>\runner\Release must come before the sign step.
        writers = {
            "build_windows": [
                "Build Flutter Windows app", "Build differential updater helper (x64)",
                "Stamp installed release (x64)", "Stage pinned third-party tools (x64)",
            ],
            "build_windows_arm64": [
                "Build Flutter Windows app (ARM64)", "Build differential updater helper (ARM64)",
                "Stamp installed release (ARM64)", "Stage pinned third-party tools (ARM64)",
            ],
        }
        sign = {"build_windows": "Sign the Windows binaries (x64)", "build_windows_arm64": "Sign the Windows binaries (ARM64)"}
        zips = {"build_windows": "Zip Windows build", "build_windows_arm64": "Zip Windows ARM64 build"}
        for job, names in writers.items():
            order = self.order(job)
            for name in names:
                self.assertIn(name, order, f"{job}: step {name!r} is missing")
                self.assertLess(order.index(name), order.index(sign[job]), f"{job}: {name} runs after signing")
            self.assertLess(order.index(sign[job]), order.index(zips[job]), job)

    def test_a_failed_staging_of_a_pinned_tool_fails_the_job(self):
        # stage_third_party.ps1 deletes a download that does not match its pin and throws; a
        # continue-on-error here would turn a swapped or tampered release asset into a silent skip.
        for job, name in (("build_windows", "Stage pinned third-party tools (x64)"), ("build_windows_arm64", "Stage pinned third-party tools (ARM64)")):
            self.assertNotIn("continue-on-error", self.body(job, name), f"{job}: {name} must not be skippable")
            self.assertIn("stage_third_party.ps1", self.body(job, name))

    def test_no_step_after_signing_writes_into_the_release_tree(self):
        for job, sign in (("build_windows", "Sign the Windows binaries (x64)"), ("build_windows_arm64", "Sign the Windows binaries (ARM64)")):
            order = self.order(job)
            for name in order[order.index(sign) + 1:]:
                body = self.body(job, name)
                if "--stamp" in body:
                    self.fail(f"{job}: {name} stamps the tree after signing")
                # a Copy-Item or Compress-Archive -Update into the tree or the zip after the final signature
                if re.search(r"Copy-Item[^\n]*runner\\Release", body):
                    self.fail(f"{job}: {name} copies a file into the signed tree")
                for line in body.splitlines():
                    # portable.marker is the one file that goes into the ZIP only (never the tree)
                    if "Compress-Archive" in line and "-Update" in line and "$marker" not in line:
                        self.fail(f"{job}: {name} appends to the zip after signing: {line.strip()}")

    def test_the_final_verification_runs_on_what_is_packed(self):
        for job, sign, release in (
            ("build_windows", "Sign the Windows binaries (x64)", r"build\windows\x64\runner\Release"),
            ("build_windows_arm64", "Sign the Windows binaries (ARM64)", r"build\windows\arm64\runner\Release"),
        ):
            body = self.body(job, sign)
            self.assertIn("sign_tree.ps1", body)
            self.assertIn("verify_signatures.ps1", body)
            self.assertIn(release, body)
            self.assertIn("-EngineSha256 $env:PATCHED_FLUTTER_DLL_SHA256", body)
            self.assertNotIn("-AllowVendorSignatures", body)
            self.assertNotIn("-AllowUnsigned", body)
            self.assertNotIn("-Exclude", body)

    def test_zip_is_built_from_the_verified_tree_and_nothing_is_appended_to_it(self):
        for job, name in (("build_windows", "Zip Windows build"), ("build_windows_arm64", "Zip Windows ARM64 build")):
            body = self.body(job, name)
            self.assertEqual(len(re.findall(r"Compress-Archive", body)), 2, "tree + portable.marker only")
        self.assertFalse("Stage zstd for small updates" in self.text, "the old post-signing zstd steps are back")

    def test_third_party_tools_come_from_the_pinned_script_never_from_latest(self):
        for path in (ROOT / "installer" / "download_full_installer_assets.ps1", ROOT / ".github" / "workflows" / "build-and-announce.yml"):
            text = path.read_text(encoding="utf-8")
            self.assertIsNone(re.search(r"facebook/zstd/releases/latest", text), f"{path.name} resolves zstd from 'latest'")
            self.assertIsNone(re.search(r"ip7z/7zip/releases/latest", text), f"{path.name} resolves 7-Zip from 'latest'")
        assets = (ROOT / "installer" / "download_full_installer_assets.ps1").read_text(encoding="utf-8")
        self.assertIn(r"tool\signing\windows\stage_third_party.ps1", assets)
        self.assertIn("-Tool zstd.exe, 7za.exe", assets)
        stage = (WIN / "stage_third_party.ps1").read_text(encoding="utf-8")
        self.assertIn("components.json", stage)
        self.assertIn("Get-FileHash", stage)


@unittest.skipUnless(PWSH and sys.platform == "win32", "needs PowerShell 7 on Windows (Authenticode cmdlets)")
class EnforcementTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="components-test-"))
        self.addCleanup(shutil.rmtree, self.tmp, True)

    # --- helpers -------------------------------------------------------------------
    @staticmethod
    def tiny_pe():
        data = bytearray(0x200)
        data[0:2] = b"MZ"
        data[60] = 0x40
        data[0x40:0x44] = b"PE\0\0"
        return bytes(data)

    def tree(self, files):
        root = self.tmp / "tree"
        shutil.rmtree(root, True)
        for name, content in files.items():
            target = root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            if isinstance(content, Path):
                shutil.copyfile(content, target)
            else:
                target.write_bytes(content)
        return root

    def run_ps(self, script, *args, env=None):
        environment = dict(os.environ)
        environment.pop("PATCHED_FLUTTER_DLL_SHA256", None)
        environment.pop("WINDOWS_SIGNING_THUMBPRINT", None)
        environment.update(env or {})
        done = subprocess.run(
            [PWSH, "-NoProfile", "-NonInteractive", "-File", str(WIN / script), *map(str, args)],
            capture_output=True, text=True, encoding="utf-8", errors="replace", env=environment, timeout=300,
        )
        return done.returncode, done.stdout + done.stderr

    def verify(self, root, *extra, env=None):
        return self.run_ps("verify_signatures.ps1", "-Root", root, "-ExpectedSha256", FAKE_FINGERPRINT, *extra, env=env)

    def policy_variant(self, mutate):
        policy = load_policy()
        mutate(policy)
        path = self.tmp / "components.variant.json"
        path.write_text(json.dumps(policy), encoding="utf-8")
        return path

    # --- the negative cases ----------------------------------------------------------
    def test_an_unlisted_pe_file_fails(self):
        root = self.tree({"rogue.dll": self.tiny_pe()})
        code, out = self.verify(root)
        self.assertEqual(code, 1, out)
        self.assertIn("rogue.dll is a PE file that is in neither the Otzaria-owned nor the third-party list", out)

    def test_an_unlisted_pe_without_an_executable_extension_is_found_by_its_header(self):
        root = self.tree({"payload.bin": self.tiny_pe(), "data/readme.txt": b"hello"})
        code, out = self.verify(root)
        self.assertEqual(code, 1, out)
        self.assertIn("payload.bin is a PE file", out)
        self.assertNotIn("readme.txt", out)

    def test_a_corrupt_dll_is_not_silently_skipped(self):
        root = self.tree({"plugin.dll": b"this is not a PE file at all", "tool.exe": b"MZ" + b"\0" * 10})
        code, out = self.verify(root)
        self.assertEqual(code, 1, out)
        self.assertIn("plugin.dll has the executable extension '.dll' but is not a valid PE file", out)
        self.assertIn("tool.exe has the executable extension '.exe' but is not a valid PE file", out)

    def test_a_listed_component_replaced_by_junk_is_rejected(self):
        root = self.tree({"otzaria.exe": b"junk"})
        code, out = self.verify(root)
        self.assertEqual(code, 1, out)
        self.assertIn("otzaria.exe has the executable extension '.exe' but is not a valid PE file", out)

    def test_a_vendor_signed_file_is_not_accepted_for_an_otzaria_owned_component(self):
        self.assertTrue(VENDOR_EXE.exists(), VENDOR_EXE)
        root = self.tree({"otzaria.exe": VENDOR_EXE})
        code, out = self.verify(root)
        self.assertEqual(code, 1, out)
        self.assertRegex(out, r"otzaria\.exe is signed by CN=Microsoft Windows.*not by the Otzaria identity")

    def test_an_unsigned_otzaria_owned_component_fails(self):
        root = self.tree({"otzaria.exe": self.tiny_pe()})
        code, out = self.verify(root)
        self.assertEqual(code, 1, out)
        self.assertIn("otzaria.exe is not signed (it must carry the Otzaria signature)", out)

    def test_the_patched_engine_must_match_its_pinned_hash(self):
        root = self.tree({"flutter_windows.dll": self.tiny_pe()})
        wrong = "0" * 64
        code, out = self.verify(root, "-EngineSha256", wrong)
        self.assertEqual(code, 1, out)
        self.assertIn("flutter_windows.dll is not the pinned patched engine", out)
        # no pinned hash at all is not a free pass either
        code, out = self.verify(root)
        self.assertEqual(code, 1, out)
        self.assertIn("flutter_windows.dll is present but no pinned engine SHA-256 was given", out)

    def test_the_engine_with_the_right_hash_is_accepted_via_parameter_or_environment(self):
        root = self.tree({"flutter_windows.dll": self.tiny_pe()})
        right = __import__("hashlib").sha256(self.tiny_pe()).hexdigest()
        for extra, env in ((("-EngineSha256", right.upper()), None), ((), {"PATCHED_FLUTTER_DLL_SHA256": right})):
            _, out = self.verify(root, *extra, env=env)
            self.assertNotIn("flutter_windows.dll", out, out)  # no engine complaint (other rules still fail the tree)
            self.assertIn("1 pinned engine", out)

    def test_a_tampered_engine_in_a_copied_tree_is_caught(self):
        root = self.tree({"flutter_windows.dll": self.tiny_pe()})
        pin = __import__("hashlib").sha256(self.tiny_pe()).hexdigest()
        data = bytearray((root / "flutter_windows.dll").read_bytes())
        data[0x100] ^= 0xFF
        (root / "flutter_windows.dll").write_bytes(bytes(data))
        code, out = self.verify(root, "-EngineSha256", pin)
        self.assertEqual(code, 1, out)
        self.assertIn("is not the pinned patched engine", out)

    def test_a_vendor_component_that_is_unsigned_or_from_another_subject_fails(self):
        root = self.tree({"msvcp140.dll": self.tiny_pe()})
        code, out = self.verify(root)
        self.assertEqual(code, 1, out)
        self.assertIn("msvcp140.dll is a vendor component but is not signed", out)
        # a valid Microsoft signature is refused when the policy does not allow that subject
        root = self.tree({"msvcp140.dll": VENDOR_EXE})
        variant = self.policy_variant(lambda p: p["thirdParty"]["subjects"].update({"microsoft-windows": {"commonName": "Somebody Else", "organization": "Else Inc"}}))
        code, out = self.verify(root, "-PolicyFile", variant)
        self.assertEqual(code, 1, out)
        self.assertIn("msvcp140.dll is signed by 'CN=Microsoft Windows", out)
        self.assertIn("not an allow-listed subject", out)
        # and the real policy accepts that very file as a vendor component
        _, out = self.verify(root)
        self.assertNotIn("msvcp140.dll", out, out)

    def test_a_pinned_third_party_binary_must_be_byte_identical(self):
        root = self.tree({"zstd.exe": self.tiny_pe()})
        code, out = self.verify(root)
        self.assertEqual(code, 1, out)
        self.assertIn("zstd.exe differs from its pinned SHA-256", out)

    def test_a_required_component_that_is_missing_fails(self):
        root = self.tree({"zstd.exe": self.tiny_pe()})
        code, out = self.verify(root)
        self.assertIn("otzaria.exe is a required component but is missing from the tree", out)
        self.assertIn("flutter_windows.dll is a required component but is missing from the tree", out)

    def test_a_pe_in_a_subfolder_is_judged_by_its_relative_path(self):
        root = self.tree({"onnxruntime/otzaria.exe": self.tiny_pe(), "onnxruntime/onnxruntime.dll": VENDOR_EXE})
        code, out = self.verify(root)
        self.assertEqual(code, 1, out)
        self.assertIn("onnxruntime/otzaria.exe is a PE file that is in neither", out)

    def test_a_root_spelled_with_a_short_8_3_name_is_classified_by_relative_path(self):
        # On a CI runner the temp folder is C:\Users\RUNNER~1\...: the root and the enumerated files
        # can be spelled differently, and cutting the root off a full path then leaves part of the folder
        # name in front of the file ("ree/otzaria.exe") so nothing matched the policy.
        import ctypes
        root = self.tree({"otzaria.exe": self.tiny_pe()})
        buf = ctypes.create_unicode_buffer(1024)
        ctypes.windll.kernel32.GetShortPathNameW(str(root), buf, 1024)
        short = buf.value or str(root)
        code, out = self.verify(short)
        self.assertEqual(code, 1, out)
        self.assertIn("otzaria.exe is not signed (it must carry the Otzaria signature)", out)
        self.assertNotIn("is a PE file that is in neither", out)

    def test_the_removed_blanket_switches_no_longer_exist(self):
        root = self.tree({"x.dll": self.tiny_pe()})
        code, out = self.verify(root, "-AllowVendorSignatures")
        self.assertNotEqual(code, 0, out)
        code, out = self.verify(root, "-AllowUnsigned", "x.dll")
        self.assertNotEqual(code, 0, out)

    def test_file_mode_refuses_non_pe_and_unsigned_installers(self):
        junk = self.tmp / "setup.exe"
        junk.write_bytes(b"not an installer")
        code, out = self.run_ps("verify_signatures.ps1", "-Path", junk, "-ExpectedSha256", FAKE_FINGERPRINT)
        self.assertEqual(code, 1, out)
        self.assertIn("setup.exe is not a valid PE file", out)
        unsigned = self.tmp / "setup2.exe"
        unsigned.write_bytes(self.tiny_pe())
        code, out = self.run_ps("verify_signatures.ps1", "-Path", unsigned, "-ExpectedSha256", FAKE_FINGERPRINT)
        self.assertEqual(code, 1, out)
        self.assertIn("setup2.exe is not signed", out)
        code, out = self.run_ps("verify_signatures.ps1", "-Path", self.tmp / "no-such-*.exe", "-ExpectedSha256", FAKE_FINGERPRINT)
        self.assertNotEqual(code, 0, out)

    def test_verification_without_an_expected_key_fails(self):
        root = self.tree({"otzaria.exe": self.tiny_pe()})
        code, out = self.run_ps("verify_signatures.ps1", "-Root", root, "-ExpectedSha256", "")
        self.assertNotEqual(code, 0, out)

    # --- the temporary machine-wide trust (-TrustCertificate) is a CI-runner-only convenience ------
    def public_certificate(self):
        openssl = shutil.which("openssl")
        if openssl is None:
            self.skipTest("needs openssl to make a throw-away certificate")
        key, pem, der = self.tmp / "t.key", self.tmp / "t.pem", self.tmp / "t.cer"
        made = subprocess.run([openssl, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=Throwaway Trust Test",
                               "-keyout", str(key), "-out", str(pem), "-days", "1"], capture_output=True, text=True)
        if made.returncode != 0:
            self.skipTest(f"openssl could not make a certificate: {made.stderr[-200:]}")
        subprocess.run([openssl, "x509", "-in", str(pem), "-outform", "der", "-out", str(der)], check=True, capture_output=True)
        return der

    def test_temporary_trust_is_refused_outside_a_ci_runner(self):
        root = self.tree({"otzaria.exe": self.tiny_pe()})
        code, out = self.verify(root, "-TrustCertificate", self.public_certificate(), env={"GITHUB_ACTIONS": ""})
        self.assertNotEqual(code, 0, out)
        self.assertIn("only supported on a CI runner", out)

    def test_temporary_trust_is_refused_for_a_certificate_that_is_not_authorized(self):
        root = self.tree({"otzaria.exe": self.tiny_pe()})
        cert = self.public_certificate()
        code, out = self.verify(root, "-TrustCertificate", cert, env={"GITHUB_ACTIONS": "true"})
        self.assertNotEqual(code, 0, out)
        self.assertIn("not authorized", out)

    # --- sign_tree: the Otzaria key never signs something nobody declared -----------------
    def test_sign_tree_refuses_an_unlisted_pe_and_signs_nothing(self):
        root = self.tree({"otzaria.exe": self.tiny_pe(), "rogue.dll": self.tiny_pe()})
        code, out = self.run_ps("sign_tree.ps1", "-Root", root)
        self.assertNotEqual(code, 0, out)
        self.assertIn("rogue.dll is a PE file that is not listed in components.json; refusing to sign it", out)
        self.assertIn("nothing was signed", out)

    def test_sign_tree_refuses_a_corrupt_dll(self):
        root = self.tree({"otzaria.exe": self.tiny_pe(), "plugin.dll": b"garbage"})
        code, out = self.run_ps("sign_tree.ps1", "-Root", root)
        self.assertNotEqual(code, 0, out)
        self.assertIn("plugin.dll has the executable extension '.dll' but is not a valid PE file", out)

    def test_sign_tree_refuses_an_otzaria_owned_file_that_carries_a_vendor_signature(self):
        root = self.tree({"otzaria.exe": VENDOR_EXE})
        code, out = self.run_ps("sign_tree.ps1", "-Root", root)
        self.assertNotEqual(code, 0, out)
        self.assertIn("otzaria.exe is Otzaria-owned but already carries another signature", out)

    # --- stage_third_party.ps1: the pinned third-party tools (no network in these cases) ----------
    def test_the_stager_refuses_a_latest_url_an_unknown_tool_and_a_foreign_host(self):
        def mutate(url):
            def change(policy):
                policy["thirdParty"]["installerPayload"][0]["archive"]["url"] = url
            return change
        for url, text in (
            ("https://github.com/facebook/zstd/releases/latest/download/zstd-win64.zip", "unpinned URL"),
            ("https://example.org/zstd-v1.5.7-win64.zip", "Unexpected download source"),
        ):
            variant = self.policy_variant(mutate(url))
            code, out = self.run_ps("stage_third_party.ps1", "-Destination", self.tmp / "out", "-Tool", "zstd.exe", "-PolicyFile", variant, "-Work", self.tmp)
            self.assertNotEqual(code, 0, out)
            self.assertIn(text, out)
        code, out = self.run_ps("stage_third_party.ps1", "-Destination", self.tmp / "out", "-Tool", "gzip.exe", "-Work", self.tmp)
        self.assertNotEqual(code, 0, out)
        self.assertIn("no installerPayload entry for 'gzip.exe'", out)

    def test_verify_only_compares_staged_files_with_the_pins(self):
        import hashlib
        staged = self.tmp / "installer"
        staged.mkdir()
        (staged / "zstd.exe").write_bytes(b"not the pinned zstd")
        code, out = self.run_ps("stage_third_party.ps1", "-Destination", staged, "-Tool", "zstd.exe", "-VerifyOnly", "-Work", self.tmp)
        self.assertNotEqual(code, 0, out)
        self.assertIn("is pinned", out)
        right = hashlib.sha256(b"not the pinned zstd").hexdigest()
        variant = self.policy_variant(lambda p: p["thirdParty"]["installerPayload"][0].update({"sha256": right}))
        code, out = self.run_ps("stage_third_party.ps1", "-Destination", staged, "-Tool", "zstd.exe", "-VerifyOnly", "-PolicyFile", variant, "-Work", self.tmp)
        self.assertEqual(code, 0, out)
        self.assertIn("matches its pin", out)
        code, out = self.run_ps("stage_third_party.ps1", "-Destination", self.tmp / "nothing-here", "-Tool", "zstd.exe", "-VerifyOnly", "-Work", self.tmp)
        self.assertNotEqual(code, 0, out)

    def test_policy_with_a_duplicate_path_is_rejected(self):
        variant = self.policy_variant(lambda p: p["otzariaOwned"].append({"path": "OTZARIA.exe"}))
        root = self.tree({"otzaria.exe": self.tiny_pe()})
        code, out = self.verify(root, "-PolicyFile", variant)
        self.assertNotEqual(code, 0, out)
        self.assertIn("listed twice", out)


if __name__ == "__main__":
    unittest.main()
