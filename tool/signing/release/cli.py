#!/usr/bin/env python3
"""Release-level signing commands, used by the create_release job and by users.

  build           SHA256SUMS and otzaria-release-assets.json
                  from the build jobs' records
  sign            detached OpenPGP signatures (.asc) with the release subkey
  verify          offline check of a downloaded release folder against a pinned key
  check-draft     compare the records with GitHub's own list of the draft's assets
  attest-subjects the `subject-checksums` file for actions/attest (one job's record)

From the repository root:  python3 tool/signing/release/cli.py <command> ...
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import tempfile
from datetime import date
from pathlib import Path
from typing import Iterable

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from signing.common.provider import SigningError, normalize_fingerprint  # noqa: E402
from signing.providers.openpgp import OpenPgpProvider  # noqa: E402
from signing.release import assets as assets_mod  # noqa: E402
from signing.release import sums as sums_mod  # noqa: E402
from signing.release import verify_doc  # noqa: E402


def _authorized_release_fingerprints() -> set[str]:
    from signing import cli as root_cli

    return root_cli.authorized("release-manifest")


def cmd_build(args: argparse.Namespace) -> int:
    records = assets_mod.load_records([Path(p) for p in args.records])
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    if args.only in ("both", "sums"):
        (out / assets_mod.SUMS_NAME).write_text(sums_mod.build_sums(records), encoding="utf-8", newline="\n")
    if args.only in ("both", "manifest"):
        (out / assets_mod.ASSETS_MANIFEST).write_text(
            sums_mod.build_assets_manifest(
                records,
                repository=args.repository,
                release_tag=args.tag,
                source_commit=args.source_commit,
                trigger_commit=args.trigger_commit,
                workflow_run_id=args.run_id,
                workflow_ref=args.workflow_ref,
                signing_policy=args.policy,
            ),
            encoding="utf-8",
            newline="\n",
        )
    print(f"{len(records)} assets recorded; wrote {args.only} to {out}")
    return 0


def cmd_verify_doc(args: argparse.Namespace) -> int:
    fingerprint = args.fingerprint
    if not fingerprint:
        authorized = _authorized_release_fingerprints()
        if len(authorized) != 1:
            print("::error::pass --fingerprint (the keyring has no single release key)")
            return 1
        fingerprint = next(iter(authorized))
    Path(args.out).write_text(
        verify_doc.build_verify_doc(repository=args.repository, tag=args.tag, fingerprint=fingerprint),
        encoding="utf-8", newline="\n",
    )
    return 0


def cmd_attest_subjects(args: argparse.Namespace) -> int:
    record_dirs = [Path(p) for p in args.records]
    records = assets_mod.load_records(record_dirs)
    subjects = sums_mod.build_attest_subjects(records) if records else ""
    for path in assets_mod.record_files(record_dirs):
        if assets_mod.read_record(path):
            subjects += f"{sums_mod.sha256_file(path)}  {path.name}\n"
    Path(args.out).write_text(subjects, encoding="utf-8", newline="\n")
    print(f"{len(subjects.splitlines())} attestation subjects")
    return 0


def cmd_sign(args: argparse.Namespace) -> int:
    key = os.environ.get("RELEASE_GPG_PRIVATE_SUBKEY", "")
    if not key.strip():
        print("::error::RELEASE_GPG_PRIVATE_SUBKEY is not set")
        return 1
    authorized = _authorized_release_fingerprints()
    if not authorized:
        print("::error::no authorized release-manifest key in the keyring")
        return 1
    provider = OpenPgpProvider(
        {
            "authorizedFingerprints": sorted(authorized),
            "secretKey": key,
            "passphrase": os.environ.get("RELEASE_GPG_PASSPHRASE", ""),
        }
    )
    try:
        provider.initialize()
        fingerprint = provider.get_signer_identity().fingerprint
        for name in args.files:
            provider.sign(Path(name))
            print(f"signed {name} -> {name}.asc (key {fingerprint})")
        if args.fingerprint_out:
            Path(args.fingerprint_out).write_text(fingerprint + "\n", encoding="utf-8")
    finally:
        provider.cleanup()
    return 0


def verify_release_folder(directory: Path, fingerprint: "str | Iterable[str]", key_file: Path | None = None) -> list[str]:
    """Problems found in a downloaded release folder; empty list = everything verifies.

    `fingerprint` is the pinned primary-key fingerprint, or several during a key migration."""
    problems: list[str] = []
    pinned = [fingerprint] if isinstance(fingerprint, str) else list(fingerprint)
    sums_path = directory / assets_mod.SUMS_NAME
    key = key_file or directory / assets_mod.SIGNING_KEY_NAME
    if not sums_path.is_file():
        return [f"{assets_mod.SUMS_NAME} not found in {directory}"]
    if not key.is_file():
        return [f"public key {key.name} not found: download it, or pass --key-file"]
    provider = OpenPgpProvider(
        {"authorizedFingerprints": [normalize_fingerprint(f) for f in pinned], "publicKeyFile": str(key)}
    )
    try:
        identity = provider.verify(sums_path)
        print(f"{assets_mod.SUMS_NAME} is signed by key {identity.fingerprint}")
        for companion in (assets_mod.ASSETS_MANIFEST, assets_mod.LEGACY_MANIFEST):
            if (directory / companion).is_file():
                if (directory / (companion + ".asc")).is_file():
                    signer = provider.verify(directory / companion)
                    if signer.fingerprint != identity.fingerprint:
                        problems.append(f"{companion} and {assets_mod.SUMS_NAME} were signed by different release keys")
                    else:
                        print(f"{companion} is signed by key {signer.fingerprint}")
                else:
                    problems.append(f"{companion} is present but its signature {companion}.asc is missing")
    except SigningError as error:
        problems.append(str(error))
    finally:
        provider.cleanup()
    if problems:
        return problems
    sums = sums_mod.parse_sums(sums_path.read_text(encoding="utf-8"))
    exempt = assets_mod.EXCLUDED_FROM_SUMS
    if key_file is not None and key.parent.absolute() == directory.absolute() and key.name not in sums:
        exempt = exempt | {key.name}
    present = sorted(path.name for path in directory.iterdir() if path.is_file() and path.name not in exempt)
    problems += sums_mod.check_files_against_sums(sums, directory, present)
    checked = len(sums.keys() & set(present))
    print(f"{checked} file(s) checked against {assets_mod.SUMS_NAME}; {len(sums) - checked} listed file(s) not in this folder")
    return problems


def cmd_verify(args: argparse.Namespace) -> int:
    fingerprint = args.fingerprint
    if not fingerprint:
        authorized = _authorized_release_fingerprints()
        if len(authorized) != 1:
            print("::error::pass --fingerprint (the keyring has no single release key)")
            return 1
        fingerprint = next(iter(authorized))
    problems = verify_release_folder(Path(args.dir), fingerprint, Path(args.key_file) if args.key_file else None)
    for problem in problems:
        print(f"::error::{problem}")
    print("VERIFIED" if not problems else "NOT VERIFIED")
    return 1 if problems else 0


SMALL_SIGNED_FILES = (
    assets_mod.SUMS_NAME,
    assets_mod.SUMS_SIGNATURE,
    assets_mod.SIGNING_KEY_NAME,
    assets_mod.ASSETS_MANIFEST,
    assets_mod.ASSETS_MANIFEST + ".asc",
    assets_mod.LEGACY_MANIFEST,
    assets_mod.LEGACY_MANIFEST + ".asc",
)


def run_gate(
    *,
    github,
    repository: str,
    tag: str,
    trigger_commit: str,
    source_commit: str,
    run_id: str,
    ref: str,
    record_dirs: list[Path],
    mode: str,
    fingerprints: set[str],
    keyring: dict,
    warning_days: list[int],
    today: date,
    workdir: Path,
    signing_enabled: bool = True,
    changed_files=None,
) -> tuple[int, list[str]]:
    """Runs every release check; returns (exit code, annotation lines). Pure of `gh` when
    `github` is a fake, which is how it is tested."""
    from signing.release import gate as G

    findings: list[G.Finding] = []
    records = assets_mod.load_records(record_dirs)
    try:
        draft = github.list_assets()
    except SigningError as error:
        findings.append(G.Finding("draft-assets", str(error)))
        draft = []
    else:
        findings += G.check_signature_files(draft)
        findings += [G.Finding("record-mismatch", p) for p in sums_mod.compare_with_github(records, draft)]

    by_name = {str(a["name"]): a for a in draft}
    workdir.mkdir(parents=True, exist_ok=True)
    if all(name in by_name for name in SMALL_SIGNED_FILES[:5]):
        try:
            for name in SMALL_SIGNED_FILES:
                if name in by_name:
                    path = workdir / name
                    github.download_asset(by_name[name], path)
                    if by_name[name].get("digest") != f"sha256:{sums_mod.sha256_file(path)}":
                        findings.append(G.Finding("sha256-mismatch", f"downloaded {name} differs from the draft digest"))
            if not fingerprints:
                findings.append(G.Finding("signature", "no authorized release key in the keyring"))
            else:
                findings += [G.Finding("signature", p) for p in verify_release_folder(workdir, fingerprints)]
            sums_text = (workdir / assets_mod.SUMS_NAME).read_text(encoding="utf-8")
        except (ValueError, OSError, SigningError) as error:
            findings.append(G.Finding("signature", str(error)))
        else:
            findings += G.check_sums_against_github(sums_text, draft)
            try:
                manifest = json.loads((workdir / assets_mod.ASSETS_MANIFEST).read_text(encoding="utf-8"))
                findings += G.check_manifest(
                    manifest, repository=repository, release_tag=tag, trigger_commit=trigger_commit,
                    source_commit=source_commit, run_id=run_id, ref=ref, sums_text=sums_text,
                )
            except (ValueError, OSError, SigningError) as error:
                findings.append(G.Finding("manifest-mismatch", f"unreadable signed manifest: {error}"))
    findings += G.check_source_commit(trigger_commit, source_commit, changed_files=changed_files)
    if signing_enabled:
        findings += G.check_attestations(
            assets_mod.record_files(record_dirs), github.verify_attestations,
            repository=repository, ref=ref, trigger_commit=trigger_commit, run_id=run_id,
        )
    else:
        findings.append(G.Finding("attestation-missing", "release signing was disabled for this draft"))
    findings += G.check_key_validity(keyring, today, warning_days)
    allowed, lines = G.decide(findings, mode)
    lines.append(
        f"release gate ({mode} mode): {len(findings)} finding(s), "
        + ("publication allowed" if allowed else "PUBLICATION BLOCKED")
    )
    return (0 if allowed else 1), lines


def cmd_gate(args: argparse.Namespace) -> int:
    from signing.common.keyring import load_keyring
    from signing.common.policy import load_policy
    from signing.release.github_api import GitHub

    policy = load_policy()
    with tempfile.TemporaryDirectory(prefix="otzaria-gate-") as workdir:
        code, lines = run_gate(
            github=GitHub(args.repository, args.release_id),
            repository=args.repository,
            tag=args.tag,
            trigger_commit=args.trigger_commit,
            source_commit=args.source_commit,
            run_id=args.run_id,
            ref=args.ref,
            record_dirs=[Path(p) for p in args.records],
            mode=args.mode or policy["enforcement"]["mode"],
            fingerprints=_authorized_release_fingerprints(),
            keyring=load_keyring(),
            warning_days=policy["expiryWarningDays"],
            today=date.today(),
            workdir=Path(workdir),
            signing_enabled=args.signing_enabled == "true",
        )
    for line in lines:
        print(line)
    return code


def cmd_policy_check(args: argparse.Namespace) -> int:
    from signing.common.policy import load_policy
    from signing.release import gate as G

    mode = args.mode or load_policy()["enforcement"]["mode"]
    findings = G.check_run_policy(
        event=args.event,
        ref=args.ref,
        create_release=args.create_release == "true",
        secrets_present={
            "windows": args.windows == "true",
            "macos": args.macos == "true",
            "linux-rpm": args.linux == "true",
            "release-manifest": args.release == "true",
        },
    )
    allowed, lines = G.decide(findings, mode)
    for line in lines:
        print(line)
    print(f"signing run policy ({mode} mode): {'ok' if allowed else 'BLOCKED'}")
    return 0 if allowed else 1


def cmd_check_draft(args: argparse.Namespace) -> int:
    records = assets_mod.load_records([Path(p) for p in args.records])
    github = json.loads(Path(args.github_assets).read_text(encoding="utf-8"))
    problems = sums_mod.compare_with_github(records, github)
    for problem in problems:
        print(f"::error::{problem}")
    print(f"{len(records)} recorded assets compared with {len(github)} in the draft: {len(problems)} problem(s)")
    return 1 if problems else 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("build")
    p.add_argument("--records", nargs="+", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--repository", required=True)
    p.add_argument("--tag", required=True)
    p.add_argument("--source-commit", required=True, help="the commit that was actually built")
    p.add_argument("--trigger-commit", required=True, help="GITHUB_SHA of the run (what attestations name)")
    p.add_argument("--run-id", required=True)
    p.add_argument("--workflow-ref", required=True)
    p.add_argument("--policy", default="self-signed")
    p.add_argument("--only", choices=("both", "sums", "manifest"), default="both")
    p.set_defaults(func=cmd_build)

    p = sub.add_parser("verify-doc")
    p.add_argument("--repository", required=True)
    p.add_argument("--tag", required=True)
    p.add_argument("--fingerprint")
    p.add_argument("--out", required=True)
    p.set_defaults(func=cmd_verify_doc)

    p = sub.add_parser("attest-subjects")
    p.add_argument("--records", nargs="+", required=True)
    p.add_argument("--out", required=True)
    p.set_defaults(func=cmd_attest_subjects)

    p = sub.add_parser("sign")
    p.add_argument("--fingerprint-out", help="write the primary fingerprint actually used to sign")
    p.add_argument("files", nargs="+")
    p.set_defaults(func=cmd_sign)

    p = sub.add_parser("verify")
    p.add_argument("--dir", default=".")
    p.add_argument("--fingerprint", help="the pinned primary-key fingerprint (default: the keyring)")
    p.add_argument("--key-file")
    p.set_defaults(func=cmd_verify)

    p = sub.add_parser("gate", help="all checks that must pass before a draft is published")
    p.add_argument("--repository", required=True)
    p.add_argument("--release-id", required=True)
    p.add_argument("--tag", required=True)
    p.add_argument("--trigger-commit", required=True)
    p.add_argument("--source-commit", required=True)
    p.add_argument("--run-id", required=True)
    p.add_argument("--ref", required=True)
    p.add_argument("--records", nargs="+", required=True)
    p.add_argument("--mode", choices=("report", "enforce"), help="default: enforcement.mode of policy.json")
    p.add_argument("--signing-enabled", choices=("true", "false"), default="true")
    p.set_defaults(func=cmd_gate)

    p = sub.add_parser("policy-check", help="may this run sign / create an official release?")
    p.add_argument("--event", required=True)
    p.add_argument("--ref", required=True)
    p.add_argument("--create-release", required=True, choices=("true", "false"))
    for group in ("windows", "macos", "linux", "release"):
        p.add_argument(f"--{group}", default="false", choices=("true", "false"), help=f"is the {group} signing secret configured?")
    p.add_argument("--mode", choices=("report", "enforce"))
    p.set_defaults(func=cmd_policy_check)

    p = sub.add_parser("check-draft")
    p.add_argument("--records", nargs="+", required=True)
    p.add_argument("--github-assets", required=True, help="JSON list from the releases/<id>/assets API")
    p.set_defaults(func=cmd_check_draft)

    args = parser.parse_args(argv)
    try:
        return args.func(args)
    except SigningError as error:
        print(f"::error::{error}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
