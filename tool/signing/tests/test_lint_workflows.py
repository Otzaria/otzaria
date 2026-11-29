import unittest

from signing import lint_workflows as L


def wf(name, text):
    return L.lint_text(name, text)


def rules(findings):
    return sorted({f.rule for f in findings})


RELEASE_STEP_OK = """
name: x
on:
  workflow_dispatch:
jobs:
  j:
    runs-on: ubuntu-latest
    steps:
      - name: Sign
        shell: bash
        env:
          WINDOWS_SIGNING_PFX_BASE64: ${{ secrets.WINDOWS_SIGNING_PFX_BASE64 }}
        run: |
          python3 tool/signing/cli.py authorized --purpose windows
"""


class RepositoryLintTest(unittest.TestCase):
    def test_every_workflow_of_the_repository_passes(self):
        findings = L.lint()
        self.assertEqual([str(f) for f in findings], [])

    def test_the_reviewed_pull_request_target_workflows_are_the_known_three(self):
        found = {p.name for p in L.WORKFLOWS.glob("*.yml") if "pull_request_target:" in p.read_text(encoding="utf-8")}
        self.assertEqual(found, L.PR_TARGET_ALLOWLIST)

    def test_signing_secrets_appear_only_in_the_release_workflow(self):
        found = {p.name for p in L.WORKFLOWS.glob("*.yml") if L.SIGNING_SECRET.search(p.read_text(encoding="utf-8"))}
        self.assertEqual(found, L.SECRET_FILES)


class LintRulesTest(unittest.TestCase):
    def test_the_good_shape_is_clean(self):
        self.assertEqual(wf("build-and-announce.yml", RELEASE_STEP_OK), [])

    def test_secret_in_an_unapproved_workflow(self):
        self.assertIn("secret-scope", rules(wf("other.yml", RELEASE_STEP_OK)))

    def test_secret_in_a_workflow_that_runs_for_pull_requests(self):
        text = RELEASE_STEP_OK.replace("  workflow_dispatch:", "  workflow_dispatch:\n  pull_request:")
        self.assertIn("secret-scope", rules(wf("build-and-announce.yml", text)))
        text = RELEASE_STEP_OK.replace("  workflow_dispatch:", "  workflow_run:\n    workflows: [x]")
        self.assertIn("secret-scope", rules(wf("build-and-announce.yml", text)))

    def test_secret_given_to_a_third_party_action(self):
        text = RELEASE_STEP_OK.replace("        run: |\n          python3 tool/signing/cli.py authorized --purpose windows\n",
                                       "        uses: someone/action@v1\n")
        self.assertIn("secret-use", rules(wf("build-and-announce.yml", text)))

    def test_secret_inline_in_a_script(self):
        text = RELEASE_STEP_OK.replace("python3 tool/signing/cli.py authorized --purpose windows",
                                       'echo "${{ secrets.WINDOWS_SIGNING_PFX_BASE64 }}" | base64 -d')
        self.assertIn("secret-use", rules(wf("build-and-announce.yml", text)))

    def test_job_environment_can_only_check_secret_presence(self):
        def with_job_env(value):
            return RELEASE_STEP_OK.replace("    steps:", f"    env:\n      SIGN_WINDOWS: {value}\n    steps:")

        self.assertEqual(wf("build-and-announce.yml", with_job_env("${{ secrets.WINDOWS_SIGNING_PFX_BASE64 != '' }}")), [])
        for value in ("${{ secrets.WINDOWS_SIGNING_PFX_BASE64 }}", "${{ secrets['WINDOWS_SIGNING_PFX_BASE64'] }}"):
            self.assertIn("secret-use", rules(wf("build-and-announce.yml", with_job_env(value))))

    def test_expression_inside_a_signing_script(self):
        for expression in ("github.event.inputs.x", "github.ref"):
            text = RELEASE_STEP_OK.replace("authorized --purpose windows", f'authorized --purpose "${{{{ {expression} }}}}"')
            self.assertIn("injection", rules(wf("build-and-announce.yml", text)))

    def test_safe_expressions_are_allowed(self):
        text = RELEASE_STEP_OK.replace("python3 tool/signing/cli.py authorized --purpose windows",
                                       "echo '${{ needs.build.result }} ${{ github.run_number }}'; python3 tool/signing/cli.py authorized")
        self.assertEqual(wf("build-and-announce.yml", text), [])

    def test_continue_on_error_on_a_signing_step(self):
        text = RELEASE_STEP_OK.replace("        shell: bash\n", "        shell: bash\n        continue-on-error: true\n")
        self.assertIn("continue", rules(wf("build-and-announce.yml", text)))

    def test_an_optional_artifact_step_with_an_id_may_continue(self):
        text = RELEASE_STEP_OK.replace("      - name: Sign\n", "      - name: Sign\n        id: optional\n").replace(
            "        shell: bash\n", "        shell: bash\n        continue-on-error: true\n")
        self.assertNotIn("continue", rules(wf("build-and-announce.yml", text)))

    def test_shell_tracing_and_secret_echo(self):
        for body in ("set -x\n          python3 tool/signing/cli.py x",
                     "python3 tool/signing/cli.py x\n          echo $WINDOWS_SIGNING_PFX_PASSWORD"):
            text = RELEASE_STEP_OK.replace("python3 tool/signing/cli.py authorized --purpose windows", body)
            self.assertIn("trace", rules(wf("build-and-announce.yml", text)), body)

    def test_pull_request_target_outside_the_allowlist_or_with_a_head_checkout(self):
        text = "on:\n  pull_request_target:\njobs:\n  j:\n    runs-on: ubuntu-latest\n    steps:\n      - name: a\n        run: echo hi\n"
        self.assertIn("pr-target", rules(wf("new.yml", text)))
        unsafe = text + "      - uses: actions/checkout@v4\n        with:\n          ref: ${{ github.event.pull_request.head.sha }}\n"
        self.assertIn("pr-target", rules(wf("automerge.yml", unsafe)))
        self.assertEqual(wf("automerge.yml", text), [])

    def test_key_material_in_an_artifact_path(self):
        text = RELEASE_STEP_OK + """      - uses: actions/upload-artifact@v7
        with:
          name: oops
          path: ~/.gnupg
"""
        self.assertIn("key-artifact", rules(wf("build-and-announce.yml", text)))

    def test_a_step_ends_at_the_next_job_so_job_level_text_is_not_misattributed(self):
        text = RELEASE_STEP_OK + """  other:
    name: ${{ matrix.name }}
    runs-on: ubuntu-latest
    steps:
      - name: Plain
        run: echo hi
"""
        self.assertEqual(wf("build-and-announce.yml", text), [])


if __name__ == "__main__":
    unittest.main()
