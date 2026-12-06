#!/usr/bin/env python3
"""Runs a COMPILED otzaria_verify binary against the signed test fixtures.

    python tool/verify/smoke_test.py <binary> [<fixtures-dir>]

Exit 0 only if every expectation holds. The binary is the real artifact that the download
assistants ship, so this proves the compiled program (not just the Dart sources) accepts the
good release and refuses each bad one with the documented exit code.
"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

binary = sys.argv[1]
fx = Path(sys.argv[2] if len(sys.argv) > 2 else Path(__file__).resolve().parents[2] / "test/update/signature/fixtures/release")
fingerprint = (fx / "key.fingerprint").read_text().strip()
failures = []


def verify(*args, pins=True):
    cmd = [binary, "verify"] + (["--fingerprint", fingerprint] if pins else []) + [str(a) for a in args]
    done = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
    try:
        body = json.loads(done.stdout.strip().splitlines()[-1])
    except Exception:
        body = {"raw": done.stdout}
    return done.returncode, body


def release(sums_sig="SHA256SUMS.asc", key="key.asc", manifest="otzaria-release-assets.json", tag="1.0.0+5", extra=()):
    return ["--sums", fx / "SHA256SUMS", "--sums-sig", fx / sums_sig, "--key", fx / key,
            "--manifest", fx / manifest, "--manifest-sig", fx / (manifest + ".asc"),
            "--legacy-manifest", fx / "otzaria-release-manifest.json", "--tag", tag, *extra]


def expect(label, got, want):
    code, body = got
    ok = code == want
    print(("ok   " if ok else "FAIL ") + f"{label}: exit {code} (wanted {want}) {body.get('code', '')}")
    if not ok:
        failures.append(label)


expect("good release + parts", verify(*release(extra=[fx / "otzaria-windows.exe", fx / "otzaria-library.part-001"])), 0)
expect("no pinned key", verify(*release(), pins=False), 12)
expect("attacker signature", verify(*release(sums_sig="SHA256SUMS.attacker.asc")), 11)
expect("attacker key", verify(*release(key="attacker-key.asc")), 12)
expect("old manifest replayed", verify(*release(manifest="otzaria-release-assets.old.json")), 14)
expect("wrong repository", verify(*release(manifest="otzaria-release-assets.wrongrepo.json")), 14)
expect("wrong project", verify(*release(manifest="otzaria-release-assets.wrongproject.json")), 14)
expect("wrong tag", verify(*release(tag="2.0.0+1")), 14)
expect("disagreeing manifest", verify(*release(manifest="otzaria-release-assets.disagree.json")), 13)
expect("rollback", verify(*release(extra=["--installed-version", "9.0.0"])), 16)
expect("missing signature file", verify(*release(sums_sig="missing.asc")), 3)
expect("wrong architecture", verify(*release(extra=[fx / "otzaria-windows_arm64.exe", "--architecture", "x64"])), 13)
with tempfile.TemporaryDirectory() as tmp:
    part = Path(tmp) / "otzaria-library.part-001"
    part.write_bytes(b"tampered")
    expect("tampered part", verify(*release(extra=[part])), 13)
    legacy = Path(tmp) / "otzaria-release-manifest.json"
    legacy.write_bytes((fx / "otzaria-release-manifest.tampered.json").read_bytes())
    args = [legacy if a == fx / "otzaria-release-manifest.json" else a for a in release()]
    expect("tampered legacy manifest", verify(*args), 13)

print("verifier smoke test:", "FAILED " + ", ".join(failures) if failures else "all expectations held")
sys.exit(1 if failures else 0)
