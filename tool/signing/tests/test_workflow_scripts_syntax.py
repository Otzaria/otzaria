"""Every script embedded in the release workflows must at least PARSE.

Found by the first real full run in the test repository: a macOS step carried a literal backslash-n
(`done \\n < <(...)`) from a scripted edit, and failed with "syntax error near unexpected token" -- on a runner
hours into the build. No unit test touched that step. This test extracts each `run:` of the release-critical
workflows and parses it with the shell it will run in (`bash -n`, and the PowerShell parser), with the
`${{ }}` expressions replaced by a placeholder."""
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[3]
WORKFLOWS = ROOT / ".github" / "workflows"
FILES = [WORKFLOWS / "build-and-announce.yml"] + sorted(WORKFLOWS.glob("deploy-*.yml")) + sorted(WORKFLOWS.glob("signing_*.yml"))
ACTIONS = sorted((ROOT / ".github" / "actions").glob("*/action.yml"))
BASH = shutil.which("bash")
PWSH = shutil.which("pwsh")
EXPRESSION = re.compile(r"\$\{\{.*?\}\}", re.S)


def scripts():
    """(label, shell, text) for every run step."""
    for path in FILES:
        doc = yaml.safe_load(path.read_text(encoding="utf-8"))
        for job_name, job in (doc.get("jobs") or {}).items():
            runs_on = str(job.get("runs-on", ""))
            default = "pwsh" if "windows" in runs_on else "bash"
            for step in job.get("steps", []) or []:
                if "run" in step:
                    shell = str(step.get("shell") or ((job.get("defaults") or {}).get("run") or {}).get("shell") or default)
                    yield f"{path.name}:{job_name}:{step.get('name', '?')}", shell, str(step["run"])
    for path in ACTIONS:
        doc = yaml.safe_load(path.read_text(encoding="utf-8"))
        for step in doc.get("runs", {}).get("steps", []) or []:
            if "run" in step:
                yield f"{path.parent.name}:{step.get('name', '?')}", str(step.get("shell", "bash")), str(step["run"])


class EmbeddedScriptsParseTest(unittest.TestCase):
    @unittest.skipUnless(BASH, "bash is required")
    def test_bash_scripts_have_valid_syntax(self):
        checked = 0
        for label, shell, text in scripts():
            if not shell.startswith("bash") and shell != "sh":
                continue
            source = EXPRESSION.sub("X", text)
            with tempfile.NamedTemporaryFile("w", suffix=".sh", delete=False, encoding="utf-8", newline="\n") as handle:
                handle.write(source)
            try:
                result = subprocess.run([BASH, "-n", Path(handle.name).as_posix()], capture_output=True, text=True, encoding="utf-8", errors="replace")
            finally:
                Path(handle.name).unlink(missing_ok=True)
            self.assertEqual(result.returncode, 0, f"{label}\n{result.stderr.strip()[:400]}")
            checked += 1
        self.assertGreater(checked, 100, "the extraction found too few scripts: the test is not looking")

    @unittest.skipUnless(PWSH, "pwsh is required")
    def test_powershell_scripts_have_valid_syntax(self):
        checked = 0
        for label, shell, text in scripts():
            if shell not in ("pwsh", "powershell"):
                continue
            source = EXPRESSION.sub("X", text)
            with tempfile.NamedTemporaryFile("w", suffix=".ps1", delete=False, encoding="utf-8", newline="\n") as handle:
                handle.write(source)
            try:
                command = (
                    "$e=$null;$t=$null;[void][System.Management.Automation.Language.Parser]::ParseFile($env:SYNTAX_FILE,[ref]$t,[ref]$e);"
                    "if($e.Count){$e|ForEach-Object{$_.Message};exit 1}"
                )
                result = subprocess.run([PWSH, "-NoProfile", "-NonInteractive", "-Command", command], capture_output=True, text=True, encoding="utf-8", errors="replace", env={**os.environ, "SYNTAX_FILE": handle.name})
            finally:
                Path(handle.name).unlink(missing_ok=True)
            self.assertEqual(result.returncode, 0, f"{label}\n{result.stdout.strip()[:400]}")
            checked += 1
        self.assertGreater(checked, 20)

    def test_no_script_contains_a_literal_backslash_n_before_a_redirect_or_operator(self):
        """The specific corruption: an editing tool turned a line continuation into the two characters \\ and n."""
        bad = re.compile(r"\\n\s*(<|\||&&|\|\|)")
        for label, shell, text in scripts():
            for line in text.splitlines():
                self.assertIsNone(bad.search(line), f"{label}: {line.strip()[:120]}")


if __name__ == "__main__":
    unittest.main()
