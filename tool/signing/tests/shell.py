"""A bash the tests can run scripts with.

On a GitHub Windows runner `bash` resolves to the WSL launcher (System32), which has no distribution
installed; Git for Windows ships the real one next to git.
"""
import shutil
import sys
from pathlib import Path


def usable_bash():
    found = shutil.which("bash")
    if sys.platform != "win32" or (found and "system32" not in found.lower()):
        return found
    git = shutil.which("git")
    if git:
        candidate = Path(git).resolve().parents[1] / "bin" / "bash.exe"
        if candidate.exists():
            return str(candidate)
    return None
