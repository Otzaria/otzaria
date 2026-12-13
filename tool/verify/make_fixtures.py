#!/usr/bin/env python3
"""Regenerates the signed release fixtures used by the verifier tests.

    py -3 tool/verify/make_fixtures.py [<out-dir>]

Writes test/update/signature/fixtures/release/ (default): a THROW-AWAY test key (public part
only), a second "attacker" key, a tiny fake release made with the real list builders of
tool/signing/release (SHA256SUMS, otzaria-release-assets.json, a legacy
otzaria-release-manifest.json) and detached signatures of the good lists and of deliberately
wrong variants (old tag, wrong repository, wrong project, disagreeing digest, attacker
signature). Every secret key lives in a temporary GNUPGHOME that is deleted at the end.
Needs gpg and bash (Git Bash on Windows). The keys last 20 years, so the fixtures do not rot.
"""
from __future__ import annotations

import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "tool"))

from signing.release import assets as A  # noqa: E402
from signing.release import sums as S  # noqa: E402

TAG = "1.0.0+5"
REPOSITORY = "Otzaria/otzaria"

FILES = {
    "otzaria-windows.exe": b"windows x64 installer bytes",
    "otzaria-windows_arm64.exe": b"windows arm64 installer bytes",
    "otzaria-linux-arm64.deb": b"linux arm64 deb bytes",
    "otzaria-update-windows-x64-0_9_0-to-1_0_0-5.zip": b"windows x64 delta package bytes",
    "otzaria-library.part-001": b"library part one",
    "otzaria-library.part-002": b"library part two",
    "otzaria-library.manifest.json": b'{"parts": 2}',
}


def wt(path: Path, text: str) -> None:
    """Write text with LF endings on every platform: signed bytes must be exact."""
    path.write_bytes(text.encode("utf-8"))


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def pp(path) -> str:
    """Path as msys gpg wants it (/c/Users/...) on Windows; unchanged elsewhere."""
    text = str(path)
    if sys.platform == "win32" and len(text) > 1 and text[1] == ":":
        return "/" + text[0].lower() + text[2:].replace("\\", "/")
    return text


def run(*cmd, **kw):
    return subprocess.run(cmd, check=True, capture_output=True, text=True, **kw)


def gpg(home, *args):
    return run("gpg", "--homedir", pp(home), "--batch", "--yes", "--pinentry-mode", "loopback",
               "--passphrase", "", *args)


def new_keys(out: Path):
    run("bash", pp(REPO / "tool/signing/scripts/new_openpgp_keys.sh"), "--test", "--out", pp(out),
        "--primary-expiry", "30y", "--subkey-expiry", "20y")
    fingerprints = (out / "fingerprints.txt").read_text().splitlines()
    primary = next(l.split()[-1] for l in fingerprints if l.startswith("primary key"))
    return primary


def import_secret(home: Path, keydir: Path):
    home.mkdir(parents=True)
    home.chmod(0o700)
    run("gpg", "--homedir", pp(home), "--batch", "--quiet", "--import",
        pp(keydir / "release-signing-subkey.secret.asc"))


def sign(home, path: Path, output: Path):
    gpg(home, "--armor", "--detach-sign", "--output", pp(output), pp(path))


def main():
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else REPO / "test/update/signature/fixtures/release"
    work = Path(tempfile.mkdtemp(prefix="otzaria-fixtures-"))
    try:
        main_keys, att_keys = work / "main", work / "attacker"
        primary = new_keys(main_keys)
        att_primary = new_keys(att_keys)
        import_secret(work / "h-main", main_keys)
        import_secret(work / "h-att", att_keys)

        shutil.rmtree(out, ignore_errors=True)
        out.mkdir(parents=True)
        shutil.copy(main_keys / "otzaria-release-signing-key.asc", out / "key.asc")
        shutil.copy(att_keys / "otzaria-release-signing-key.asc", out / "attacker-key.asc")
        wt(out / "key.fingerprint", primary + "\n")
        wt(out / "attacker-key.fingerprint", att_primary + "\n")
        for name, data in FILES.items():
            (out / name).write_bytes(data)

        # the legacy manifest the download assistants read: one built, one split, one external asset
        legacy = {
            "schemaVersion": 1, "releaseTag": TAG, "releaseVersion": "1.0.0",
            "components": [
                {"id": "otzaria-windows", "assets": [{
                    "kind": "single", "repository": REPOSITORY, "releaseTag": TAG,
                    "name": "otzaria-windows.exe", "size": len(FILES["otzaria-windows.exe"]),
                    "sha256": sha(FILES["otzaria-windows.exe"])}]},
                {"id": "otzaria-library", "assets": [{
                    "kind": "split", "repository": REPOSITORY, "releaseTag": TAG,
                    "name": "otzaria-library.bin", "size": 32, "sha256": "e" * 64,
                    "manifestAsset": "otzaria-library.manifest.json",
                    "parts": [
                        {"name": "otzaria-library.part-001", "size": 16, "sha256": sha(FILES["otzaria-library.part-001"])},
                        {"name": "otzaria-library.part-002", "size": 16, "sha256": sha(FILES["otzaria-library.part-002"])}]}]},
                {"id": "zmanenu", "assets": [{
                    "kind": "single", "repository": "Otzaria/zmanenu", "releaseTag": "9",
                    "name": "zmanenu.zip", "size": 5, "sha256": "d" * 64}]},
            ],
        }
        wt(out / "otzaria-release-manifest.json", json.dumps(legacy, indent=2, sort_keys=True) + "\n")

        def assets_of(directory: Path, names):
            return [A.Asset(n, (directory / n).stat().st_size, sha((directory / n).read_bytes())) for n in names]

        def manifest_text(tag=TAG, repository=REPOSITORY, mutate=None):
            text = S.build_assets_manifest(
                assets_of(out, list(FILES) + ["otzaria-release-manifest.json"]),
                repository=repository, release_tag=tag, source_commit="a" * 40, trigger_commit="b" * 40,
                workflow_run_id="1", workflow_ref="Otzaria/otzaria/.github/workflows/build-and-announce.yml@refs/heads/dev",
                signing_policy="test")
            if mutate:
                document = json.loads(text)
                mutate(document)
                text = json.dumps(document, indent=2, ensure_ascii=False, sort_keys=True) + "\n"
            return text

        wt(out / "otzaria-release-assets.json", manifest_text())
        (out / "otzaria-release-signing-key.asc").write_bytes((out / "key.asc").read_bytes())
        everything = list(FILES) + ["otzaria-release-manifest.json", "otzaria-release-assets.json",
                                    "otzaria-release-signing-key.asc"]
        wt(out / "SHA256SUMS", S.build_sums(assets_of(out, everything)))

        variants = {
            "otzaria-release-assets.old.json": manifest_text(tag="0.9.0+1"),
            "otzaria-release-assets.wrongrepo.json": manifest_text(repository="evil/otzaria"),
            "otzaria-release-assets.wrongproject.json": manifest_text(
                mutate=lambda d: d.update(project="SomethingElse")),
            "otzaria-release-assets.disagree.json": manifest_text(
                mutate=lambda d: d["assets"][0].update(sha256="0" * 64)),
            "otzaria-release-assets.notlisted.json": manifest_text(
                mutate=lambda d: d["assets"].append(
                    {"name": "ghost.exe", "sha256": "1" * 64, "size": 3, "platform": "windows",
                     "architecture": "x64", "kind": "installer", "nativeSignature": "none",
                     "signatureType": "signed-manifest"})),
        }
        for name, text in variants.items():
            wt(out / name, text)

        # good signatures by the real key, bad one by the attacker over the same bytes
        for name in ("SHA256SUMS", "otzaria-release-assets.json", *variants):
            sign(work / "h-main", out / name, out / (name + ".asc"))
        sign(work / "h-att", out / "SHA256SUMS", out / "SHA256SUMS.attacker.asc")
        sign(work / "h-main", out / "otzaria-release-manifest.json", out / "otzaria-release-manifest.json.asc")

        # a second, tampered legacy manifest (digest differs from the signed sums)
        tampered = json.loads(json.dumps(legacy))
        tampered["components"][0]["assets"][0]["sha256"] = "2" * 64
        wt(out / "otzaria-release-manifest.tampered.json", json.dumps(tampered, indent=2, sort_keys=True) + "\n")

        print("fixtures written to", out)
        print("pinned fingerprint", primary)
    finally:
        for h in ("h-main", "h-att"):
            if (work / h).exists():
                subprocess.run(["gpgconf", "--homedir", pp(work / h), "--kill", "all"], capture_output=True)
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
