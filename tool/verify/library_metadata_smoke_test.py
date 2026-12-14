#!/usr/bin/env python3
"""Exercises the compiled verifier and Python verifier against real signed assistant fixtures."""
import argparse
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verifier", required=True)
    parser.add_argument("--fixtures", required=True)
    args = parser.parse_args()
    fixtures = Path(args.fixtures).resolve()
    verifier = str(Path(args.verifier).resolve())
    pin = (fixtures / "key.fingerprint").read_text().strip()
    permanent = fixtures / "otzaria-release-manifest.json"
    original = permanent.read_bytes()
    manifest = json.loads(original)
    app = manifest["releaseTag"]
    library = manifest["libraryReleaseTag"]
    prefix = f"meta-{hashlib.sha256(app.encode()).hexdigest()}-{hashlib.sha256(library.encode()).hexdigest()}-"
    with tempfile.TemporaryDirectory(prefix="ledger-selection-") as directory:
        work = Path(directory)
        state = work / "state.json"

        def verify(sequence, expected, *, ledger_tag=None, floor=5, state_path=None):
            issuance = fixtures / "ledger" / f"meta-{sequence}"
            output = work / f"selected-{sequence}.json"
            output.unlink(missing_ok=True)
            command = [verifier, "library-metadata", "--fingerprint", pin,
                       "--document", str(issuance / "otzaria-library-metadata.json"),
                       "--document-key", str(issuance / "otzaria-release-signing-key.asc"),
                       "--sums", str(fixtures / "SHA256SUMS"), "--sums-key", str(fixtures / "otzaria-release-signing-key.asc"),
                       "--manifest", str(permanent), "--app-tag", app, "--library-tag", library,
                       "--state", str(state_path or state),
                       "--ledger-tag", ledger_tag or f"{prefix}{sequence}", "--minimum-sequence", str(floor),
                       "--output-manifest", str(output)]
            result = subprocess.run(command, text=True, capture_output=True, timeout=30)
            assert result.returncode == expected, (command, result.returncode, result.stdout, result.stderr)
            if expected:
                assert not output.exists(), "rejected metadata produced download selection"
                if expected == 3:
                    assert "must not be a symbolic link" in json.loads(result.stdout)["detail"]
                return
            report = json.loads(result.stdout)
            assert report["allowAutomaticUpdate"] is True
            selected = json.loads(output.read_text())
            base = [c for c in manifest["components"] if c["type"] not in {"semantic-model", "semantic-vectors"}]
            assert selected["components"][:-1] == base
            component = selected["components"][-1]
            payload = (issuance / "semantic-model.bin").read_bytes()
            assert component["id"] == "semantic-model"
            assert component["assets"][0]["sha256"] == hashlib.sha256(payload).hexdigest()
            assert selected["releaseTag"] == app and selected["libraryReleaseTag"] == manifest["libraryReleaseTag"]

        verify(4, 20)
        assert not state.exists()
        verify(5, 0)
        verify(6, 20, ledger_tag=f"{prefix}5")

        python = Path(__file__).resolve().parents[1] / "release" / "library_metadata.py"
        issuance = fixtures / "ledger" / "meta-6"
        command = [sys.executable, str(python), "verify", "--fingerprint", pin,
                   "--document", str(issuance / "otzaria-library-metadata.json"),
                   "--key-file", str(issuance / "otzaria-release-signing-key.asc"),
                   "--sums", str(fixtures / "SHA256SUMS"), "--sums-key-file", str(fixtures / "otzaria-release-signing-key.asc"),
                   "--manifest", str(permanent), "--app-tag", app, "--library-tag", library,
                   "--state", str(state)]
        result = subprocess.run(command, text=True, capture_output=True, timeout=30)
        assert result.returncode == 0, (result.stdout, result.stderr)
        verify(5, 20)
        verify(6, 0)
        if os.name != "nt":
            before = state.read_bytes()
            linked = work / "state-link.json"
            linked.symlink_to(state)
            verify(6, 3, state_path=linked)
            result = subprocess.run([*command[:-1], str(linked)], text=True, capture_output=True, timeout=30)
            assert result.returncode == 1 and "must not be a symbolic link" in result.stderr
            assert linked.is_symlink() and state.read_bytes() == before
        verify(7, 21)
        verify(8, 20)
        assert json.loads(state.read_text())["releases"][f"{app}/{library}"]["sequence"] == 6
        assert permanent.read_bytes() == original
    print("library metadata selection: signatures, hashes, state sharing, floor, rollback, expiry and compatibility passed")


if __name__ == "__main__":
    main()
