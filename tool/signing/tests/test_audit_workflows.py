"""The workflow inventory: every workflow is classified, and a new way to ship something is caught."""
import tempfile
import unittest
from pathlib import Path

from signing import audit_workflows as A


def with_workflows(files):
    tmp = tempfile.TemporaryDirectory()
    for name, text in files.items():
        (Path(tmp.name) / name).write_text(text, encoding="utf-8")
    saved = A.WORKFLOWS
    A.WORKFLOWS = Path(tmp.name)
    return tmp, saved


class AuditTest(unittest.TestCase):
    def run_audit(self, files):
        tmp, saved = with_workflows(files)
        try:
            return A.problems(A.inventory())
        finally:
            A.WORKFLOWS = saved
            tmp.cleanup()

    def test_the_repository_has_no_unclassified_shipping_workflow(self):
        self.assertEqual(A.problems(A.inventory()), [])

    def test_a_new_workflow_that_uploads_release_assets_or_mints_tokens_is_flagged(self):
        flagged = self.run_audit({"new.yml": "name: n\non: push\npermissions:\n  id-token: write\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: bash tool/release/upload_release_assets.sh 1 r f\n"})
        self.assertEqual(len(flagged), 1)
        self.assertIn("uploads release assets", flagged[0])
        self.assertIn("OIDC", flagged[0])

    def test_a_new_workflow_with_secrets_or_a_store_call_is_flagged(self):
        flagged = self.run_audit({
            "a.yml": "name: a\non: push\njobs:\n  j:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo ${{ secrets.SOME_TOKEN }}\n",
            "b.yml": "name: b\non: push\njobs:\n  j:\n    uses: ./.github/workflows/deploy-google-play.yml\n",
        })
        self.assertEqual(len(flagged), 2)

    def test_a_plain_test_workflow_is_fine(self):
        self.assertEqual(self.run_audit({"t.yml": "name: t\non: push\njobs:\n  j:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo hi\n"}), [])


if __name__ == "__main__":
    unittest.main()
