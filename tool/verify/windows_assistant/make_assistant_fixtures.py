#!/usr/bin/env python3
"""Signed throw-away release fixtures for the Windows download assistant tests (CI only).

    py -3 tool/verify/windows_assistant/make_assistant_fixtures.py <out-dir>

The repository fixtures (test/update/signature/fixtures/release) have a legacy manifest without
component names, which the assistant's ParseManifest rightly refuses. This generator builds the
same kind of fake release with a manifest the assistant can parse and with one split installer
whose joined file has a real sha256, so the "joined whole file" path can pass too. It reuses the
helpers of tool/verify/make_fixtures.py (throw-away keys in a temporary GNUPGHOME deleted at the end;
nothing secret is written to <out-dir>) and the real list builders of tool/signing/release.
Needs gpg and bash (Git Bash on Windows). Nothing generated here is committed.
"""
from __future__ import annotations

import json
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))  # tool/verify

import make_fixtures as M  # noqa: E402
from signing.release import assets as A  # noqa: E402
from signing.release import sums as S  # noqa: E402
from release import library_metadata as LM

TAG, REPOSITORY = M.TAG, M.REPOSITORY
FULL_PARTS = (b"windows full installer, part one....", b"windows full installer, part two....")
FILES = {
    "otzaria-windows.exe": b"windows x64 installer bytes",
    "otzaria-windows-full.part-001": FULL_PARTS[0],
    "otzaria-windows-full.part-002": FULL_PARTS[1],
    "otzaria-windows-full.manifest.json": b'{"parts": 2}',
    "otzaria-library.part-001": b"library part one",
    "otzaria-library.part-002": b"library part two",
    "otzaria-library.manifest.json": b'{"parts": 2}',
}
EXTERNAL_FILES = {
    "zmanenu.zip": b"books",
    "semantic-model-old.bin": b"permanent semantic model",
}
# the assembled files exist only in the legacy manifest, never as release assets
WHOLE = {
    "otzaria-windows-full.exe": FULL_PARTS[0] + FULL_PARTS[1],
    "otzaria-library.bin": FILES["otzaria-library.part-001"] + FILES["otzaria-library.part-002"],
}


def single(component, name, kind, platform, architecture, fmt, data):
    return {
        "id": component, "name": component, "type": kind, "platform": platform, "architecture": architecture,
        "packageFormat": fmt, "required": False, "downloadSize": len(data),
        "assets": [{"kind": "single", "repository": REPOSITORY, "releaseTag": TAG, "name": name,
                    "size": len(data), "sha256": M.sha(data)}],
    }


def split(component, kind, whole, parts, manifest, platform, architecture, fmt):
    data = WHOLE[whole]
    return {
        "id": component, "name": component, "type": kind, "platform": platform, "architecture": architecture,
        "packageFormat": fmt, "required": False, "downloadSize": len(data),
        "assets": [{
            "kind": "split", "repository": REPOSITORY, "releaseTag": TAG, "name": whole, "size": len(data),
            "sha256": M.sha(data), "manifestAsset": manifest,
            "parts": [{"name": p, "size": len(FILES[p]), "sha256": M.sha(FILES[p])} for p in parts]}],
    }


def main():
    out = Path(sys.argv[1])
    work = Path(tempfile.mkdtemp(prefix="a"))
    try:
        main_keys, att_keys = work / "main", work / "attacker"
        primary = M.new_keys(main_keys)
        att_primary = M.new_keys(att_keys)
        M.import_secret(work / "m", main_keys)
        M.import_secret(work / "a", att_keys)

        shutil.rmtree(out, ignore_errors=True)
        out.mkdir(parents=True)
        shutil.copy(main_keys / "otzaria-release-signing-key.asc", out / "key.asc")
        shutil.copy(att_keys / "otzaria-release-signing-key.asc", out / "attacker-key.asc")
        M.wt(out / "key.fingerprint", primary + "\n")
        M.wt(out / "attacker-key.fingerprint", att_primary + "\n")
        for name, data in FILES.items():
            (out / name).write_bytes(data)
        for name, data in EXTERNAL_FILES.items():
            (out / name).write_bytes(data)
        for name, data in WHOLE.items():
            (out / name).write_bytes(data)  # test inputs only: not part of the signed release

        legacy = {
            "schemaVersion": 1, "releaseTag": TAG, "releaseVersion": "1.0.0",
            "libraryReleaseTag": "v42-20261206004418",
            "components": [
                single("otzaria-windows", "otzaria-windows.exe", "application", "windows", "x64", "exe",
                       FILES["otzaria-windows.exe"]),
                split("otzaria-windows-full", "application-bundle", "otzaria-windows-full.exe",
                      ["otzaria-windows-full.part-001", "otzaria-windows-full.part-002"],
                      "otzaria-windows-full.manifest.json", "windows", "x64", "exe"),
                split("otzaria-library", "library", "otzaria-library.bin",
                      ["otzaria-library.part-001", "otzaria-library.part-002"],
                      "otzaria-library.manifest.json", "shared", "any", "data"),
                {"id": "zmanenu", "name": "zmanenu", "type": "library", "platform": "shared",
                 "architecture": "any", "packageFormat": "data", "required": False, "downloadSize": 5,
                 "assets": [{"kind": "single", "repository": "Otzaria/zmanenu", "releaseTag": "9",
                              "name": "zmanenu.zip", "size": 5, "sha256": M.sha(EXTERNAL_FILES["zmanenu.zip"])}]},
                {"id": "semantic-model-old", "name": "old semantic model", "type": "semantic-model",
                 "platform": "shared", "architecture": "any", "required": False,
                 "downloadSize": len(EXTERNAL_FILES["semantic-model-old.bin"]),
                 "assets": [{"kind": "single", "repository": "Otzaria/SeforimLibrary",
                             "releaseTag": "v42-20261206004418", "name": "semantic-model-old.bin",
                             "size": len(EXTERNAL_FILES["semantic-model-old.bin"]),
                             "sha256": M.sha(EXTERNAL_FILES["semantic-model-old.bin"])}]},
            ],
        }
        for index, component in enumerate(legacy["components"]):
            component.update(description=component["id"], origin="built", installOrder=index, dependsOn=[])
            if component["type"] == "library":
                component["installedBy"] = ["otzaria-windows"]
        M.wt(out / "otzaria-release-manifest.json", json.dumps(legacy, indent=2, sort_keys=True) + "\n")

        def assets_of(names):
            return [A.Asset(n, (out / n).stat().st_size, M.sha((out / n).read_bytes())) for n in names]

        def manifest_text(tag=TAG, repository=REPOSITORY, mutate=None):
            text = S.build_assets_manifest(
                assets_of(list(FILES) + ["otzaria-release-manifest.json"]),
                repository=repository, release_tag=tag, source_commit="a" * 40, trigger_commit="b" * 40,
                workflow_run_id="1", workflow_ref="Otzaria/otzaria/.github/workflows/build-and-announce.yml@refs/heads/dev",
                signing_policy="test")
            if mutate:
                document = json.loads(text)
                mutate(document)
                text = json.dumps(document, indent=2, ensure_ascii=False, sort_keys=True) + "\n"
            return text

        M.wt(out / "otzaria-release-assets.json", manifest_text())
        (out / "otzaria-release-signing-key.asc").write_bytes((out / "key.asc").read_bytes())
        everything = list(FILES) + ["otzaria-release-manifest.json", "otzaria-release-assets.json",
                                    "otzaria-release-signing-key.asc"]
        M.wt(out / "SHA256SUMS", S.build_sums(assets_of(everything)))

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
            M.wt(out / name, text)

        for name in ("SHA256SUMS", "otzaria-release-assets.json", *variants):
            M.sign(work / "m", out / name, out / (name + ".asc"))
        M.sign(work / "a", out / "SHA256SUMS", out / "SHA256SUMS.attacker.asc")
        M.sign(work / "m", out / "otzaria-release-manifest.json", out / "otzaria-release-manifest.json.asc")

        now = datetime.now(timezone.utc).replace(microsecond=0)
        for sequence in (4, 5, 6, 7, 8):
            directory = out / "ledger" / f"meta-{sequence}"
            directory.mkdir(parents=True)
            library_tag = legacy["libraryReleaseTag"] if sequence != 8 else "v43-20261207000000"
            payload = f"semantic model revision {sequence}".encode()
            component = {
                "id": "semantic-model", "name": "semantic model", "description": "test model",
                "type": "semantic-model", "origin": "imported", "required": False,
                "installOrder": 10, "downloadSize": len(payload), "dependsOn": [],
                "compatibility": {"libraryReleaseTag": library_tag},
                "assets": [{"kind": "single", "repository": "Otzaria/SeforimLibrary",
                            "releaseTag": library_tag, "name": "semantic-model.bin",
                            "size": len(payload), "sha256": M.sha(payload)}],
            }
            data = LM.build_document(
                app_tag=TAG, sums=(out / A.SUMS_NAME).read_bytes(),
                manifest=(out / A.LEGACY_MANIFEST).read_bytes(), sequence=sequence,
                issued_at=now - timedelta(days=20) if sequence == 7 else now,
                library_release_tag=library_tag, components=[component])
            document = directory / LM.METADATA_NAME
            document.write_bytes(data)
            M.sign(work / "m", document, directory / (LM.METADATA_NAME + ".asc"))
            shutil.copy(out / A.SIGNING_KEY_NAME, directory / A.SIGNING_KEY_NAME)
            (directory / "semantic-model.bin").write_bytes(payload)
            tag = LM.issuance_tag(TAG, library_tag, sequence)
            M.wt(directory / "issuance-tag.txt", tag + "\n")

        tampered = json.loads(json.dumps(legacy))
        tampered["components"][0]["assets"][0]["sha256"] = "2" * 64
        M.wt(out / "otzaria-release-manifest.tampered.json", json.dumps(tampered, indent=2, sort_keys=True) + "\n")
        print("assistant fixtures written to", out)
        print("pinned fingerprint", primary)
    finally:
        for h in ("m", "a"):
            if (work / h).exists():
                subprocess.run(["gpgconf", "--homedir", M.pp(work / h), "--kill", "all"], capture_output=True)
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
