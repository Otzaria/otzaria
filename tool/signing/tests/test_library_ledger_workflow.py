"""Guard the new signing entry point with rejected configuration mutations."""
import copy
import unittest

import yaml

from signing import lint_workflows as L


class LibraryLedgerWorkflowTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.text = (L.WORKFLOWS / L.LIBRARY_LEDGER).read_text(encoding="utf-8")
        cls.workflow = yaml.load(cls.text, Loader=L._WorkflowLoader)

    def reject(self, change, rule):
        workflow = copy.deepcopy(self.workflow)
        change(workflow)
        findings = L.lint_text(L.LIBRARY_LEDGER, yaml.safe_dump(workflow, sort_keys=False))
        self.assertIn(rule, {finding.rule for finding in findings}, findings)

    def test_checked_in_workflow_has_no_findings(self):
        self.assertEqual(L.lint_text(L.LIBRARY_LEDGER, self.text), [])

    def test_pull_requests_and_caller_controlled_inputs_cannot_reach_signing(self):
        for event in ("pull_request", "pull_request_target", "workflow_run"):
            with self.subTest(event=event):
                self.reject(lambda w: w["on"].update({event: ""}), "secret-scope")
        self.reject(lambda w: w["on"].update({"workflow_call": {"inputs": {"ref": {"type": "string"}}}}), "secret-scope")

    def test_production_and_repository_guards_are_mandatory(self):
        for job in ("plan", "publish"):
            for replacement in ("true", "github.repository == 'Otzaria/otzaria'"):
                with self.subTest(job=job, replacement=replacement):
                    self.reject(lambda w: w["jobs"][job].update({"if": replacement}), "secret-scope")
        self.reject(lambda w: w["jobs"]["publish"].update({"environment": ""}), "secret-scope")
        self.reject(lambda w: w["jobs"]["plan"].update({"environment": "production-signing"}), "secret-scope")

    def test_only_dev_code_runs_and_checkout_never_persists_credentials(self):
        for job in ("plan", "dispatch", "publish"):
            with self.subTest(job=job):
                self.reject(lambda w: w["jobs"][job]["steps"][0]["with"].update({"ref": "${{ github.sha }}"}), "secret-scope")
                self.reject(lambda w: w["jobs"][job]["steps"][0]["with"].update({"persist-credentials": "true"}), "secret-scope")

    def test_plan_is_read_only_and_writer_uses_the_shared_serialization_group(self):
        self.reject(lambda w: w["permissions"].update({"contents": "write"}), "secret-scope")
        self.reject(lambda w: w["jobs"]["plan"].update({"permissions": {"contents": "write"}}), "secret-scope")
        for key, value in (("group", "another-writer"), ("cancel-in-progress", "true")):
            with self.subTest(key=key):
                self.reject(lambda w: w["jobs"]["publish"]["concurrency"].update({key: value}), "secret-scope")
        self.reject(lambda w: w["jobs"]["publish"].update({"continue-on-error": "true"}), "secret-scope")

    def test_another_run_cannot_supply_the_plan_and_digest_checks_cannot_be_disabled(self):
        for job in ("dispatch", "publish"):
            with self.subTest(job=job):
                self.reject(lambda w: w["jobs"][job]["steps"][1]["with"].update({"run-id": "123"}), "secret-scope")
                self.reject(lambda w: w["jobs"][job]["steps"][1]["with"].update({"digest-mismatch": "warn"}), "secret-scope")

    def test_signing_and_dispatch_credentials_stay_in_exact_reviewed_commands(self):
        self.reject(lambda w: w["jobs"]["plan"]["env"].update({"KEY": "${{ secrets.RELEASE_GPG_PRIVATE_SUBKEY }}"}), "secret-use")
        for job in ("dispatch", "publish"):
            with self.subTest(job=job):
                self.reject(lambda w: w["jobs"][job]["steps"][-1].update({"run": "python3 another.py"}), "secret-use")
                self.reject(lambda w: w["jobs"][job]["steps"].append(copy.deepcopy(w["jobs"][job]["steps"][-1])), "secret-use")

    def test_external_actions_must_remain_pinned(self):
        changed = self.text.replace("actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1", "actions/checkout@dev", 1)
        self.assertIn("pin", {f.rule for f in L.lint_text(L.LIBRARY_LEDGER, changed)})


if __name__ == "__main__":
    unittest.main()
