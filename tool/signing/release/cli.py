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

from signing.common.keyring import load_keyring, revoked_subkeys  # noqa: E402
from signing.common.provider import SigningError, normalize_fingerprint  # noqa: E402
from signing.providers.openpgp import OpenPgpProvider  # noqa: E402
from signing.release import assets as assets_mod  # noqa: E402
from signing.release import sums as sums_mod  # noqa: E402

KEYS_DIR = Path(__file__).resolve().parents[1] / "keys"
from signing.release import verify_doc  # noqa: E402
from signing.release.gate import EVIDENCE_FILE  # noqa: E402


def _authorized_release_fingerprints() -> set[str]:
    from signing import cli as root_cli

    return root_cli.authorized("release-manifest")


def _keyring_version() -> int:
    from signing.common.keyring import keyring_version, load_keyring

    return keyring_version(load_keyring())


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
                keyring_version=_keyring_version(),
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
            # the job's native-signature evidence is attested with its record: the gate trusts it only so
            evidence = path.parent / EVIDENCE_FILE
            if evidence.is_file():
                subjects += f"{sums_mod.sha256_file(evidence)}  {evidence.name}\n"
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
            "revokedSubkeys": sorted(revoked_subkeys(load_keyring(), "release-manifest")),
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


def verify_release_folder(
    directory: Path, fingerprint: "str | Iterable[str]", key_file: Path | None = None,
    revoked_subkeys: Iterable[str] = (),
) -> list[str]:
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
        {"authorizedFingerprints": [normalize_fingerprint(f) for f in pinned], "publicKeyFile": str(key),
         "revokedSubkeys": sorted(revoked_subkeys)}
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
    provenance: bool = True,
    repository_id: str = "",
    workflow_path: str | None = None,
    validation: bool = False,
    windows_arm64: bool = True,
    windows_arm64_result: str | None = None,
    windows_arm64_requested: bool | None = None,
    full_distribution: bool = False,
    native_fingerprints: dict[str, set[str]] | None = None,
    reproduce=None,
    repo_dir: Path | None = None,
    verified_out: Path | None = None,
    required_records: list[str] | None = None,
    run_attempt: int = 1,
    update_target_tag: str = "",
) -> tuple[int, list[str]]:
    """Runs every release check; returns (exit code, annotation lines). Pure of `gh` and of the
    network when `github` is a fake (its `list_assets`, `download_asset`, `verify_attestations`), which is how
    it is tested. The attestations themselves are verified by the GitHub CLI inside `github`."""
    from signing.release import gate as G

    findings: list[G.Finding] = []
    records = assets_mod.load_records(record_dirs)
    if windows_arm64_result is not None:
        windows_arm64 = assets_mod.arm64_required(
            windows_arm64_result, requested=windows_arm64_requested, full_distribution=full_distribution)
        findings += G.check_windows_arm64(
            windows_arm64_result, requested=windows_arm64_requested, full_distribution=full_distribution)
    elif full_distribution:
        if not windows_arm64:
            findings += G.check_windows_arm64("skipped", full_distribution=True)
        windows_arm64 = True
    contents = assets_mod.record_contents(record_dirs)
    if not validation and update_target_tag and update_target_tag != tag:
        # Only a validation draft (temporary tag) may target another tag; a real release targets its own.
        findings.append(G.Finding(
            "update-package-tag", f"update target tag {update_target_tag!r} differs from the release tag {tag!r}", "hard"))
    findings += G.check_job_contract(contents, windows_arm64=windows_arm64, release_tag=update_target_tag or tag)
    release_pin: dict[str, object] = {}
    try:
        release = github.release()
        release_pin = {field: release.get(field) for field in G.RELEASE_PIN_FIELDS}
        if not all(release_pin.values()):
            findings.append(G.Finding("release-state", f"the release has no {', '.join(k for k, v in release_pin.items() if not v)} to pin", "hard"))
    except SigningError as error:
        findings.append(G.Finding("release-state", str(error), "hard"))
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
    legacy_manifest = None  # the OpenPGP-signed release manifest, once downloaded and verified: the independent record of the split archives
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
                findings += [G.Finding("signature", p) for p in verify_release_folder(
                    workdir, fingerprints, revoked_subkeys=revoked_subkeys(keyring, "release-manifest"))]
            sums_text = (workdir / assets_mod.SUMS_NAME).read_text(encoding="utf-8")
        except (ValueError, OSError, SigningError) as error:
            findings.append(G.Finding("signature", str(error)))
        else:
            findings += G.check_sums_against_github(sums_text, draft)
            if not any(f.check == "signature" for f in findings):
                try:
                    legacy_manifest = json.loads((workdir / assets_mod.LEGACY_MANIFEST).read_text(encoding="utf-8"))
                except (ValueError, OSError):
                    findings.append(G.Finding("manifest-mismatch", f"unreadable {assets_mod.LEGACY_MANIFEST}"))
            try:
                manifest = json.loads((workdir / assets_mod.ASSETS_MANIFEST).read_text(encoding="utf-8"))
                findings += G.check_manifest(
                    manifest, repository=repository, release_tag=tag, trigger_commit=trigger_commit,
                    source_commit=source_commit, run_id=run_id, ref=ref, sums_text=sums_text,
                    keyring_version=keyring.get("keyringVersion"), workflow_path=workflow_path or G.WORKFLOW_PATH,
                )
            except (ValueError, OSError, SigningError) as error:
                findings.append(G.Finding("manifest-mismatch", f"unreadable signed manifest: {error}"))
    deferred_index = assets_mod.allows_deferred_library_index(legacy_manifest)
    findings += G.check_required_records(
        contents,
        assets_mod.required_records(windows_arm64=windows_arm64) if required_records is None else required_records,
        lambda record: assets_mod.required_artifacts(
            record, windows_arm64=windows_arm64, deferred_library_index=deferred_index),
    )
    findings += G.check_source_commit(trigger_commit, source_commit, reproduce=reproduce, repo=repo_dir)
    findings += G.check_split_archives(
        assets_mod.record_assets(record_dirs), G.load_manifest_copies(record_dirs), legacy_manifest=legacy_manifest)

    # What must be attested is every file of the draft as GitHub itself hashed it (the signature files and
    # SHA256SUMS included), plus every record: a file the records do not know is a finding above and is still
    # looked up here, so it cannot hide.
    draft_assets: dict[str, assets_mod.Asset] = {a.name: a for a in records}
    for name, asset in by_name.items():
        digest = str(asset.get("digest", ""))
        if digest.startswith("sha256:"):
            draft_assets[name] = assets_mod.Asset(name, int(asset.get("size", 0) or 0), digest[len("sha256:"):])
    verified: dict[str, str] = {}
    attested_dirs: set[Path] = set()
    # Build provenance (GitHub attestations) and release signing (native signatures, OpenPGP-signed manifests) are two
    # separate layers. Provenance is verified whenever it is expected, with or without signing keys, so a release
    # can already be proven to come from this workflow before the production keys exist. It is never a substitute
    # for a signature: with signing off the gate still reports `signing-disabled`, which blocks in `enforce` mode.
    if provenance:
        findings += G.check_attestations(
            assets_mod.record_files(record_dirs), github.verify_attestations,
            repository=repository, ref=ref, trigger_commit=trigger_commit, run_id=run_id,
            run_attempt=run_attempt, repository_id=repository_id, validation=validation,
            workflow_path=workflow_path or G.WORKFLOW_PATH,
            draft_assets=sorted(draft_assets.values(), key=lambda a: a.name),
            verified_dirs=attested_dirs, verified=verified,
        )
    else:
        findings.append(G.Finding("attestation-missing", "build-provenance attestations are switched off for this run"))
    if not signing_enabled:
        findings.append(G.Finding(
            "signing-disabled",
            "native and OpenPGP release signing is not active for this draft: provenance attestations alone do not replace signatures",
        ))
    # The native-signature evidence counts only from a build job whose record (evidence file included) was
    # covered by a verified attestation: otherwise anyone able to edit a record could claim a signature.
    trusted_dirs = sorted(attested_dirs)
    findings += G.check_native_signatures(
        records, G.load_evidence(trusted_dirs), native_fingerprints or {},
        require_authorized=True, binding=validation, splits=G.load_split_manifests(trusted_dirs, {a.name: a.sha256 for a in records}),
    )
    findings += G.check_key_validity(keyring, today, warning_days)
    allowed, lines = G.decide(findings, mode)
    if verified_out is not None:
        verified_out.write_text(
            json.dumps({"releaseAssets": {n: by_name[n].get("digest") for n in sorted(by_name)}, "release": release_pin,
                        "attested": verified},
                       indent=2, sort_keys=True) + "\n",
            encoding="utf-8", newline="\n",
        )
    lines.append(
        f"coverage: provenance {'verified for %d of %d assets' % (len(verified), len(draft_assets)) if provenance else 'OFF'}; "
        f"release signing {'active' if signing_enabled else 'NOT active (transition: provenance only)'}"
    )
    lines.append(
        f"release gate ({mode} mode): {len(findings)} finding(s), "
        + ("publication allowed" if allowed else "PUBLICATION BLOCKED")
    )
    return (0 if allowed else 1), lines


def _native_fingerprints() -> dict[str, set[str]]:
    from signing import cli as root_cli

    mapping = {"authenticode": "windows", "rpm": "linux-rpm", "apk-v2-v3": "android", "codesign": "macos"}
    result: dict[str, set[str]] = {}
    for method, purpose in mapping.items():
        try:
            # the APK evidence is the APK signing certificate: only the keyring entries meant for an APK count
            result[method] = root_cli.authorized(purpose, artifact="apk") if method == "apk-v2-v3" else root_cli.authorized(purpose)
        except SigningError:
            result[method] = set()
    return result


def cmd_gate(args: argparse.Namespace) -> int:
    from signing.common.keyring import load_keyring
    from signing.common.policy import load_policy
    from signing.release.github_api import GitHub

    policy = load_policy(require_implemented=False)  # the gate reads the policy, it does not sign
    validation = args.validation == "true"
    with tempfile.TemporaryDirectory(prefix="otzaria-gate-") as workdir:
        code, lines = run_gate(
            github=GitHub(
                args.repository, args.release_id,
                bundle_dir=Path(args.bundle_dir) if args.bundle_dir else None,
                trusted_root=Path(args.trusted_root) if args.trusted_root else None,
            ),
            repository=args.repository,
            tag=args.tag,
            update_target_tag=args.update_target_tag,
            trigger_commit=args.trigger_commit,
            source_commit=args.source_commit,
            run_id=args.run_id,
            ref=args.ref,
            record_dirs=[Path(p) for p in args.records],
            mode="enforce" if validation else args.mode or policy["enforcement"]["mode"],  # a trial run is never relaxed by the policy
            fingerprints=_authorized_release_fingerprints(),
            keyring=load_keyring(),
            warning_days=policy["expiryWarningDays"],
            today=date.today(),
            workdir=Path(workdir),
            signing_enabled=args.signing_enabled == "true",
            provenance=args.provenance == "true",
            repository_id=args.repository_id,
            workflow_path=args.workflow_path,
            validation=validation,
            windows_arm64=args.windows_arm64 == "true",
            windows_arm64_result=args.windows_arm64_result,
            windows_arm64_requested=None if args.windows_arm64_requested is None else args.windows_arm64_requested == "true",
            full_distribution=args.full_distribution == "true",
            native_fingerprints=_native_fingerprints(),  # in a validation run: the per-job throw-away signers (SIGNING_TEST_FINGERPRINTS_*)
            verified_out=Path(args.verified_out) if args.verified_out else None,
            required_records=args.required_records,
            run_attempt=int(args.run_attempt),
        )
    for line in lines:
        print(line)
    return code


def cmd_policy_check(args: argparse.Namespace) -> int:
    from signing.common.policy import load_policy
    from signing.release import gate as G

    mode = "enforce" if args.validation == "true" else args.mode or load_policy(require_implemented=False)["enforcement"]["mode"]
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
        validation=args.validation == "true",
        repository=args.repository,
        signing_environment=args.signing_environment,
        windows_arm64_requested=None if args.windows_arm64_requested is None else args.windows_arm64_requested == "true",
        full_distribution=args.full_distribution == "true",
    )
    allowed, lines = G.decide(findings, mode)
    for line in lines:
        print(line)
    print(f"signing run policy ({mode} mode): {'ok' if allowed else 'BLOCKED'}")
    return 0 if allowed else 1


def cmd_check_source(args: argparse.Namespace) -> int:
    from signing.release import gate as G

    findings = G.check_source_commit(args.trigger_commit, args.source_commit, repo=Path(args.repo))
    for finding in findings:
        print(f"::error::{finding}")
    print("source commit: " + ("is the triggering commit plus the version bump" if not findings else "NOT VERIFIED"))
    return 1 if findings else 0


def cmd_recheck(args: argparse.Namespace) -> int:
    from signing.release import gate as G
    from signing.release.github_api import GitHub

    github = GitHub(args.repository, args.release_id)
    verified = json.loads(Path(args.verified).read_text(encoding="utf-8"))
    findings = G.recheck_release(github.release(), github.list_assets(), verified, expect_draft=args.expect_draft == "true")
    allowed, lines = G.decide(findings, "enforce")
    for line in lines:
        print(line)
    print(f"release re-check ({'draft' if args.expect_draft == 'true' else 'published'}): {'ok' if allowed else 'BLOCKED'}")
    return 0 if allowed else 1


def _identified_signer(args: argparse.Namespace, path: Path) -> dict:
    """The signer of the file. An APK and an RPM are read from the file itself and compared to the authorized
    list; for the other methods the caller passes the fingerprint its verification step proved. Never empty."""
    from signing.release import signer_identity as ident

    if args.method in ("rpm", "apk-v2-v3"):
        if args.signer:
            raise SigningError(f"--signer is not accepted for {args.method}: the signer is read from the file")
        accepted = _native_fingerprints().get(args.method) or set()
        if not accepted:
            raise SigningError(f"no authorized {args.method} signer is configured")
        if args.method == "apk-v2-v3":
            found = ident.identify_apk(path, accepted)
        else:
            keyring = load_keyring()
            files = [Path(p) for p in args.public_key] + [
                KEYS_DIR / k["file"] for k in keyring["keys"] if k["purpose"] == "linux-rpm" and k.get("file")
            ]
            found = ident.identify_rpm(
                path, accepted, ident.rpm_key_ids(path),
                ident.public_key_ids([f for f in files if f.is_file()], args.gpg),
                revoked_subkeys(keyring, "linux-rpm"),
            )
        return {"signer": found.signer, "signers": list(found.signers), "signerKeyIds": list(found.key_ids),
                "identifiedBy": found.identified_by}
    if not args.signer:
        raise SigningError(f"the {args.method} signer is not identified")
    return {"signer": normalize_fingerprint(args.signer), "identifiedBy": "verification-step"}


def cmd_evidence(args: argparse.Namespace) -> int:
    """Record that a build job verified the native signature of the FINAL file it is about to upload.

    Called only after the platform verification passed (a failed verification stops the job first), with the
    exact file that is uploaded next: the gate later requires the recorded sha256 to equal the uploaded one, which
    closes the gap between 'what was signed', 'what was packed' and 'what was published'."""
    from signing.release import gate as G

    path = Path(args.file)
    if not path.is_file():
        print(f"::error::{path} does not exist")
        return 1
    methods = ("authenticode", "rpm", "apk-v2-v3", "codesign")
    if args.method not in methods:
        print(f"::error::method must be one of {methods}")
        return 1
    entry = {
        "name": args.name or path.name,
        "sha256": sums_mod.sha256_file(path),
        "method": args.method,
        "verified": True,
        "signer": "",
        "job": os.environ.get("GITHUB_JOB", ""),
    }
    try:
        entry.update(_identified_signer(args, path))
    except SigningError as error:
        print(f"::error::no evidence recorded: {error}")
        return 1
    directory = Path(args.record_dir)
    directory.mkdir(parents=True, exist_ok=True)
    target = directory / G.EVIDENCE_FILE
    entries = json.loads(target.read_text(encoding="utf-8")) if target.is_file() else []
    entries = [e for e in entries if e.get("name") != entry["name"]] + [entry]
    target.write_text(json.dumps(sorted(entries, key=lambda e: e["name"]), indent=2) + chr(10), encoding="utf-8", newline=chr(10))
    print(f"recorded {entry['method']} evidence for {entry['name']} ({entry['sha256'][:12]}...)")
    return 0


def cmd_required_records(args: argparse.Namespace) -> int:
    for name in assets_mod.required_records(windows_arm64=args.windows_arm64 == "true"):
        print(name)
    return 0


def cmd_fetch_asset(args: argparse.Namespace) -> int:
    from signing.release.github_api import GitHub

    github = GitHub(args.repository, args.release_id)
    matches = [a for a in github.list_assets() if a["name"] == args.name]
    if len(matches) != 1:
        print(f"::error::expected exactly one asset named {args.name}, found {len(matches)}")
        return 1
    github.download_asset(matches[0], Path(args.out))
    print(f"downloaded {args.name} ({matches[0].get('size')} bytes)")
    return 0


def cmd_export_attestations(args: argparse.Namespace) -> int:
    """Save the attestation bundles of every record (`gh attestation download`) so the release can be audited
    OFFLINE later: `gate --bundle-dir <out> --trusted-root <root>`."""
    from signing.release.github_api import GitHub

    github = GitHub(args.repository, args.release_id or "0")
    written = 0
    for path in assets_mod.record_files([Path(p) for p in args.records]):
        if assets_mod.read_record(path):
            print(f"saved {github.export_attestations(path, Path(args.out)).name} for {path.parent.name}")
            written += 1
    print(f"{written} attestation bundle file(s) written to {args.out}")
    return 0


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
    p.add_argument("--update-target-tag", default="",
                   help="the tag the update packages must target when it differs from --tag (a validation draft has a temporary tag)")
    p.add_argument("--trigger-commit", required=True)
    p.add_argument("--source-commit", required=True)
    p.add_argument("--run-id", required=True)
    p.add_argument("--ref", required=True)
    p.add_argument("--records", nargs="+", required=True)
    p.add_argument("--mode", choices=("report", "enforce"), help="default: enforcement.mode of policy.json")
    p.add_argument("--signing-enabled", choices=("true", "false"), default="true",
                   help="are native signatures and the OpenPGP-signed manifests expected? (independent of --provenance)")
    p.add_argument("--provenance", choices=("true", "false"), default="true",
                   help="are build-provenance attestations expected and verified? (independent of --signing-enabled)")
    p.add_argument("--validation", default="false", choices=("true", "false"), help="signing-validation run (any branch/tag, test keys)")
    p.add_argument("--workflow-path", help="default: the release workflow")
    p.add_argument("--repository-id", default="", help="numeric GITHUB_REPOSITORY_ID the attestations must name")
    p.add_argument("--windows-arm64", default="true", choices=("true", "false"), help="was the Windows ARM64 build part of this run?")
    p.add_argument("--windows-arm64-result", choices=("success", "skipped", "failure", "cancelled"),
                   help="result of the ARM64 job: only `skipped` (not requested) may leave it out; overrides --windows-arm64")
    p.add_argument("--windows-arm64-requested", choices=("true", "false"),
                   help="did the dispatcher ask for the ARM64 build (inputs.build_windows_arm64)? GitHub reports a build that was not requested, "
                        "skipped by a condition and skipped by a failed dependency all as `skipped`; unset keeps the partial-build behaviour")
    p.add_argument("--full-distribution", default="false", choices=("true", "false"),
                   help="an official Production release, or a validation run declared as a full distribution check: a skipped ARM64 job is not a success")
    p.add_argument("--bundle-dir", help="verify offline from `gh attestation download` bundles (sha256-<digest>.jsonl) in this directory")
    p.add_argument("--trusted-root", help="Sigstore trusted root (JSON lines) for offline verification: gh --custom-trusted-root")
    p.add_argument("--verified-out", help="write the verified asset digests here (for the publish-time re-check)")
    p.add_argument("--run-attempt", default=os.environ.get("GITHUB_RUN_ATTEMPT", "1"), help="attempts 1..N of the run are accepted")
    p.add_argument("--required-records", nargs="*", help="record names that must exist (default: the official build matrix)")
    p.set_defaults(func=cmd_gate)

    p = sub.add_parser("policy-check", help="may this run sign / create an official release?")
    p.add_argument("--event", required=True)
    p.add_argument("--ref", required=True)
    p.add_argument("--create-release", required=True, choices=("true", "false"))
    for group in ("windows", "macos", "linux", "release"):
        p.add_argument(f"--{group}", default="false", choices=("true", "false"), help=f"is the {group} signing secret configured?")
    p.add_argument("--mode", choices=("report", "enforce"))
    p.add_argument("--validation", default="false", choices=("true", "false"))
    p.add_argument("--repository", default="")
    p.add_argument("--signing-environment", default="production", choices=("production", "test"))
    p.add_argument("--windows-arm64-requested", choices=("true", "false"), help="inputs.build_windows_arm64")
    p.add_argument("--full-distribution", default="false", choices=("true", "false"),
                   help="an official Production release, or a validation run declared as a full distribution check: ARM64 must be requested")
    p.set_defaults(func=cmd_policy_check)

    p = sub.add_parser("check-source", help="is the built commit the triggering commit plus the version bump?")
    p.add_argument("--trigger-commit", required=True)
    p.add_argument("--source-commit", required=True)
    p.add_argument("--repo", default=".")
    p.set_defaults(func=cmd_check_source)

    p = sub.add_parser("recheck", help="the draft/published release holds exactly what the gate verified")
    p.add_argument("--repository", required=True)
    p.add_argument("--release-id", required=True)
    p.add_argument("--verified", required=True, help="verified-assets.json written by `gate --verified-out`")
    p.add_argument("--expect-draft", required=True, choices=("true", "false"))
    p.set_defaults(func=cmd_recheck)

    p = sub.add_parser("evidence", help="record that the native signature of a file about to be uploaded verified")
    p.add_argument("--record-dir", required=True, help="the directory the job's uploaded-assets.json record goes to")
    p.add_argument("--file", required=True)
    p.add_argument("--name", help="asset name (default: the file name; for a split FULL installer, the whole file's name)")
    p.add_argument("--method", required=True, choices=("authenticode", "rpm", "apk-v2-v3", "codesign"))
    p.add_argument("--signer", default="", help="fingerprint of the signer that verified (authenticode, codesign; an APK and an RPM are read from the file)")
    p.add_argument("--public-key", action="append", default=[], help="RPM only: an extra public key file to resolve signing subkeys")
    p.add_argument("--gpg", default="gpg")
    p.set_defaults(func=cmd_evidence)

    p = sub.add_parser("required-records", help="print the build records an official release must have")
    p.add_argument("--windows-arm64", default="true", choices=("true", "false"))
    p.set_defaults(func=cmd_required_records)

    p = sub.add_parser("fetch-asset", help="download one asset of the draft release by name")
    p.add_argument("--repository", required=True)
    p.add_argument("--release-id", required=True)
    p.add_argument("--name", required=True)
    p.add_argument("--out", required=True)
    p.set_defaults(func=cmd_fetch_asset)

    p = sub.add_parser("export-attestations", help="save the attestation bundles of the records for an offline audit")
    p.add_argument("--records", nargs="+", required=True)
    p.add_argument("--repository", required=True)
    p.add_argument("--release-id", default="")
    p.add_argument("--out", required=True)
    p.set_defaults(func=cmd_export_attestations)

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
