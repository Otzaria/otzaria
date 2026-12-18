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


LIBRARY_SYNC_OK = r"""
name: Reconcile released library data
on:
  schedule:
    - cron: '17,47 * * * *'
  workflow_dispatch:
    inputs:
      legacy_app_tag:
        type: string
  release:
    types: [published, edited]
jobs:
  reconcile:
    if: github.repository == 'Otzaria/otzaria'
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          ref: dev
          persist-credentials: false
  plan_refresh:
    needs: reconcile
    if: needs.reconcile.outputs.refresh == 'true' || needs.reconcile.outputs.repair == 'true'
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          ref: dev
          persist-credentials: false
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          ref: ${{ needs.reconcile.outputs.app_sha }}
          path: released-app
          sparse-checkout: assets/semantic
          persist-credentials: false
      - name: Decide
        run: python3 tool/release/refresh_release_metadata.py --plan release.json work
  refresh_assistant:
    needs: [reconcile, plan_refresh]
    if: (needs.reconcile.outputs.refresh == 'true' || needs.reconcile.outputs.repair == 'true') && needs.plan_refresh.outputs.needed == 'true' && (needs.reconcile.outputs.signed == 'false' || (needs.reconcile.outputs.signed == 'true' && github.ref == 'refs/heads/dev' && vars.SIGNING_USE_PRODUCTION_ENVIRONMENT == 'true'))
    environment: ${{ needs.reconcile.outputs.signed == 'true' && 'production-signing' || '' }}
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          ref: dev
          persist-credentials: false
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          ref: ${{ needs.reconcile.outputs.app_sha }}
          path: released-app
          sparse-checkout: assets/semantic
          persist-credentials: false
      - name: Publish refreshed metadata
        env:
          RELEASE_GPG_PRIVATE_SUBKEY: ${{ needs.reconcile.outputs.signed == 'true' && secrets.RELEASE_GPG_PRIVATE_SUBKEY || '' }}
          RELEASE_GPG_PASSPHRASE: ${{ needs.reconcile.outputs.signed == 'true' && secrets.RELEASE_GPG_PASSPHRASE || '' }}
          # The released metadata uses the production signer.
          SIGNING_ENVIRONMENT: production
        run: |
          python3 tool/release/refresh_release_metadata.py \
            "$RUNNER_TEMP/assistant-refresh/release.json" "$RUNNER_TEMP/assistant-refresh"

      # Later steps can attest the refreshed files.
      - name: List refreshed files
        run: echo done
"""


class LibrarySyncSecretsTest(unittest.TestCase):
    def with_index_append(self):
        step = """
      - name: Prepare the signed deferred index append
        id: index_append
        if: needs.reconcile.outputs.index_append == 'true' || needs.reconcile.outputs.append_pending == 'true'
        env:
          RELEASE_GPG_PRIVATE_SUBKEY: ${{ needs.reconcile.outputs.signed == 'true' && secrets.RELEASE_GPG_PRIVATE_SUBKEY || '' }}
          RELEASE_GPG_PASSPHRASE: ${{ needs.reconcile.outputs.signed == 'true' && secrets.RELEASE_GPG_PASSPHRASE || '' }}
          SIGNING_ENVIRONMENT: production
        run: |
          python3 tool/release/publish_deferred_library_index.py prepare \\
            "$APP_TAG" "$LIBRARY_TAG" "$RUNNER_TEMP/index-append"
"""
        return LIBRARY_SYNC_OK.replace("      - name: Publish refreshed metadata",
                                       step + "      - name: Publish refreshed metadata")

    def test_exact_append_signer_and_conditional_semantic_signer_are_allowed(self):
        text = self.with_index_append().replace(
            "      - name: Publish refreshed metadata\n",
            "      - name: Publish refreshed metadata\n"
            "        if: needs.reconcile.outputs.semantic_refresh == 'true'\n")
        self.assertEqual(wf(L.LIBRARY_SYNC, text), [])

    def test_append_signer_requires_the_reviewed_command_condition_and_scope(self):
        text = self.with_index_append()
        for original, replacement in (
            ("publish_deferred_library_index.py prepare", "publish_deferred_library_index.py publish"),
            ("publish_deferred_library_index.py prepare", "other.py prepare"),
            ("        id: index_append", "        id: other"),
            ("needs.reconcile.outputs.append_pending == 'true'", "true"),
            ('"$APP_TAG" "$LIBRARY_TAG" "$RUNNER_TEMP/index-append"',
             '"$APP_TAG" "$LIBRARY_TAG" "$RUNNER_TEMP/other"'),
        ):
            with self.subTest(replacement=replacement):
                self.assertIn("secret-use", rules(wf(L.LIBRARY_SYNC, text.replace(original, replacement))))

    def test_duplicate_append_signers_are_rejected(self):
        text = self.with_index_append()
        start = text.index("      - name: Prepare the signed deferred index append")
        end = text.index("      - name: Publish refreshed metadata")
        text = text[:end] + text[start:end] + text[end:]
        self.assertIn("secret-use", rules(wf(L.LIBRARY_SYNC, text)))

    def test_the_reviewed_step_can_use_manifest_secrets(self):
        self.assertEqual(wf(L.LIBRARY_SYNC, LIBRARY_SYNC_OK), [])
        self.assertIn("secret-scope", rules(wf("other.yml", LIBRARY_SYNC_OK)))

    def test_repair_signing_is_scoped_to_its_exact_condition_and_directory(self):
        repair = r"""
      - name: Repair metadata
        if: needs.reconcile.outputs.repair == 'true'
        env:
          RELEASE_GPG_PRIVATE_SUBKEY: ${{ needs.reconcile.outputs.signed == 'true' && secrets.RELEASE_GPG_PRIVATE_SUBKEY || '' }}
          RELEASE_GPG_PASSPHRASE: ${{ needs.reconcile.outputs.signed == 'true' && secrets.RELEASE_GPG_PASSPHRASE || '' }}
          SIGNING_ENVIRONMENT: production
        run: |
          python3 tool/release/refresh_release_metadata.py \
            "$RUNNER_TEMP/assistant-repair/release.json" "$RUNNER_TEMP/assistant-repair"
"""
        text = self.with_index_append().replace("      - name: Publish refreshed metadata",
                                                repair + "      - name: Publish refreshed metadata")
        self.assertEqual(wf(L.LIBRARY_SYNC, text), [])
        for original, replacement in (
            ("assistant-repair", "other-directory"),
            ("        if: needs.reconcile.outputs.repair == 'true'", "        if: always()"),
        ):
            with self.subTest(replacement=replacement):
                self.assertIn("secret-use", rules(wf(L.LIBRARY_SYNC, text.replace(original, replacement))))

    def test_append_signing_cannot_move_into_the_read_only_plan(self):
        text = self.with_index_append()
        start = text.index("      - name: Prepare the signed deferred index append")
        end = text.index("      - name: Publish refreshed metadata")
        step = text[start:end]
        text = text[:start] + text[end:]
        text = text.replace("      - name: Decide", step + "      - name: Decide")
        self.assertIn("secret-scope", rules(wf(L.LIBRARY_SYNC, text)))

    def test_library_sync_still_requires_pinned_actions(self):
        text = LIBRARY_SYNC_OK.replace(
            "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1",
            "actions/checkout@v7.0.1",
        )
        self.assertIn("pin", rules(wf(L.LIBRARY_SYNC, text)))

    def test_unreviewed_triggers_are_rejected(self):
        for event in ("pull_request", "pull_request_target", "workflow_run", "push", "'pull_request'"):
            with self.subTest(event=event):
                text = LIBRARY_SYNC_OK.replace("  release:", f"  {event}:\n  release:")
                self.assertIn("secret-scope", rules(wf(L.LIBRARY_SYNC, text)))
        text = "on: [schedule, pull_request]\njobs:\n" + LIBRARY_SYNC_OK.split("jobs:\n", 1)[1]
        self.assertIn("secret-scope", rules(wf(L.LIBRARY_SYNC, text)))

    def test_unreviewed_event_after_a_comment_is_rejected(self):
        text = LIBRARY_SYNC_OK.replace("  release:", "# Another event\n  push:\n  release:")
        self.assertIn("secret-scope", rules(wf(L.LIBRARY_SYNC, text)))

    def test_checkout_or_repository_scope_changes_are_rejected(self):
        for original, replacement in (
            ("github.ref == 'refs/heads/dev'", "true"),
            ("vars.SIGNING_USE_PRODUCTION_ENVIRONMENT == 'true'", "true"),
            ("'production-signing' || ''", "''"),
            ("  refresh_assistant:", "  other_job:"),
            ("persist-credentials: false", "persist-credentials: true"),
            ("ref: dev", "ref: branch"),
            ("path: released-app", "path: ."),
            ("needs: reconcile", "needs: alternate"),
            ("github.repository == 'Otzaria/otzaria'", "true"),
        ):
            with self.subTest(original=original):
                text = LIBRARY_SYNC_OK.replace(original, replacement)
                self.assertIn("secret-scope", rules(wf(L.LIBRARY_SYNC, text)))

    def test_the_repair_of_an_interrupted_refresh_must_reach_the_planning_and_signing_jobs(self):
        both = "needs.reconcile.outputs.refresh == 'true' || needs.reconcile.outputs.repair == 'true'"
        for original, replacement in (
            ("    if: " + both + "\n    permissions", "    if: needs.reconcile.outputs.refresh == 'true'\n    permissions"),
            ("(" + both + ") && needs.plan_refresh", "needs.reconcile.outputs.refresh == 'true' && needs.plan_refresh"),
        ):
            with self.subTest(original=original):
                self.assertIn(original, LIBRARY_SYNC_OK)
                text = LIBRARY_SYNC_OK.replace(original, replacement)
                self.assertIn("secret-scope", rules(wf(L.LIBRARY_SYNC, text)))

    def test_the_planning_job_cannot_gain_the_environment_secrets_or_write_access(self):
        plan = "  plan_refresh:\n    needs: reconcile\n"
        for replacement in (
            plan + "    environment: production-signing\n",
            plan + "    env:\n      K: ${{ secrets.RELEASE_GPG_PASSPHRASE }}\n",
            plan.replace("needs: reconcile", "needs: [reconcile]"),
        ):
            with self.subTest(replacement=replacement):
                text = LIBRARY_SYNC_OK.replace(plan, replacement)
                self.assertTrue({"secret-scope", "secret-use"} & set(rules(wf(L.LIBRARY_SYNC, text))))
        for original, replacement in (("      contents: read", "      contents: write"),
                                      ("needs.plan_refresh.outputs.needed == 'true' && ", "")):
            with self.subTest(original=original):
                text = LIBRARY_SYNC_OK.replace(original, replacement)
                self.assertIn("secret-scope", rules(wf(L.LIBRARY_SYNC, text)))

    def test_only_the_reviewed_step_and_secret_assignments_are_allowed(self):
        for original, replacement in (
            ("        env:", "        with:"),
            ("python3 tool/release/refresh_release_metadata.py", "python3 tool/signing/cli.py"),
            ("SIGNING_ENVIRONMENT: production", "SIGNING_ENVIRONMENT: other"),
            ("SIGNING_ENVIRONMENT: production", "SIGNING_ENVIRONMENT: production\n          SIGNING_TEST_FINGERPRINTS_RELEASE_MANIFEST: other"),
            ("SIGNING_ENVIRONMENT: production", "BASH_ENV: unreviewed-script.sh"),
            ("        run: |", "        shell: custom-shell {0}\n        run: |"),
            ("refresh_release_metadata.py", "other.py"),
            ("secrets.RELEASE_GPG_PRIVATE_SUBKEY", "secrets.RELEASE_GPG_PASSPHRASE"),
            ("          RELEASE_GPG_PASSPHRASE: ${{ needs.reconcile.outputs.signed == 'true' && secrets.RELEASE_GPG_PASSPHRASE || '' }}\n", ""),
            ("          SIGNING_ENVIRONMENT: production", "          THIRD_KEY: ${{ secrets.RELEASE_GPG_OTHER }}"),
        ):
            with self.subTest(replacement=replacement):
                text = LIBRARY_SYNC_OK.replace(original, replacement)
                self.assertIn("secret-use", rules(wf(L.LIBRARY_SYNC, text)))

    def test_a_second_secret_reference_is_rejected_outside_the_signer(self):
        for line in (
            "          RELEASE_GPG_PASSPHRASE: ${{ needs.reconcile.outputs.signed == 'true' && secrets.RELEASE_GPG_PASSPHRASE || '' }}",
            "          HAVE_LINUX: ${{ secrets.LINUX_RPM_SIGNING_KEY != '' }}",
        ):
            with self.subTest(line=line):
                text = LIBRARY_SYNC_OK.replace("        run: echo done", f"        env:\n{line}\n        run: echo done")
                self.assertIn("secret-use", rules(wf(L.LIBRARY_SYNC, text)))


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
