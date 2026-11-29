"""Cryptographic verification of GitHub Artifact Attestations (Sigstore bundles).

What is verified for every bundle, with the maintained `sigstore` library (never by decoding the
DSSE payload and reading JSON, which proves nothing about who wrote it):

  * the DSSE envelope signature, made with the short-lived Fulcio certificate in the bundle;
  * the certificate chain up to the Sigstore trust root (public-good instance, which is what
    GitHub uses for attestations of public repositories), and its validity at signing time;
  * the transparency-log proof (signed entry timestamp / inclusion proof) of that signing;
  * the certificate's OIDC identity, through the X.509 extensions GitHub Actions puts there:
    issuer, source repository (URI and numeric id), workflow file and ref that signed
    (build signer URI), source commit (repository digest), source ref and the run;
  * only then the in-toto statement it carries: subject name and sha256 equal the release asset,
    SLSA provenance predicate, and the same repository / workflow / ref / commit / run again from
    the signed payload.

`verify_dsse` needs only the bundle, so verification works from the asset's sha256 as recorded
by the build job and re-checked against GitHub's own digest: the (multi-GB) assets are never
downloaded again.
"""
from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Mapping, Sequence

PROVENANCE_TYPE = "https://slsa.dev/provenance/v1"
STATEMENT_TYPE = "https://in-toto.io/Statement/v1"
DSSE_PAYLOAD_TYPE = "application/vnd.in-toto+json"
ISSUER = "https://token.actions.githubusercontent.com"


@dataclass(frozen=True)
class Expected:
    """What a release attestation must say."""

    repository: str  # "Owner/name"
    workflow_path: str  # ".github/workflows/build-and-announce.yml"
    allowed_refs: Sequence[str]  # refs/heads/dev, refs/tags/...
    trigger_commit: str  # GITHUB_SHA of the run
    run_id: str
    repository_id: str = ""  # numeric GITHUB_REPOSITORY_ID; empty = not checked
    runner_environment: str = "github-hosted"  # "" = not checked
    run_attempt: int = 1  # GITHUB_RUN_ATTEMPT: attestations of attempts 1..N of this run are accepted


class AttestationError(Exception):
    """A bundle did not verify; the message is what the gate reports."""


def _load_sigstore():
    try:
        from sigstore.models import Bundle  # noqa: WPS433
        from sigstore.verify import Verifier, policy
    except ImportError as error:  # pragma: no cover - environment problem, reported not hidden
        raise AttestationError(
            "the 'sigstore' package is not installed: pip install -r tool/signing/requirements-attest.txt"
        ) from error
    return Bundle, Verifier, policy


class SigstoreVerifier:
    """The real verifier: Sigstore bundle -> (payload type, payload) or AttestationError.

    `trusted_root` (a trusted_root.json) makes verification fully offline; without it the public-good
    Sigstore root is fetched through TUF. A test double implements the same `verify`."""

    def __init__(self, trusted_root: Path | None = None):
        _, Verifier, _ = _load_sigstore()
        if trusted_root is None:
            self._verifier = Verifier.production()
        else:
            from sigstore.models import TrustedRoot

            self._verifier = Verifier(trusted_root=TrustedRoot.from_file(str(trusted_root)))

    def verify(self, bundle_json: Mapping[str, object], expected: "Expected") -> tuple[str, bytes]:
        Bundle, _, policy = _load_sigstore()
        if not expected.allowed_refs:
            raise AttestationError("no ref is allowed to produce a release")
        try:
            bundle = Bundle.from_json(json.dumps(bundle_json))
        except Exception as error:  # noqa: BLE001 - any parse problem is a failed bundle
            raise AttestationError(f"malformed bundle ({type(error).__name__})") from error
        try:
            return self._verifier.verify_dsse(bundle, build_policy(expected))
        except policy.VerificationError as error:
            raise AttestationError(f"signature/identity check failed: {error}") from error
        except Exception as error:  # noqa: BLE001 - e.g. a bundle that is not a DSSE one
            raise AttestationError(f"cannot verify ({type(error).__name__}: {error})") from error


def make_verifier(trusted_root: Path | None = None) -> SigstoreVerifier:
    return SigstoreVerifier(trusted_root)


def build_policy(expected: Expected):
    """The certificate-identity policy; every part must hold (AllOf)."""
    _, _, policy = _load_sigstore()
    repo_url = f"https://github.com/{expected.repository}"

    parts = [
        policy.OIDCIssuerV2(ISSUER),
        policy.OIDCSourceRepositoryURI(repo_url),
        policy.OIDCSourceRepositoryDigest(expected.trigger_commit),
        policy.AnyOf([policy.OIDCSourceRepositoryRef(ref) for ref in expected.allowed_refs]),
        policy.AnyOf(
            [
                policy.OIDCBuildSignerURI(f"{repo_url}/{expected.workflow_path}@{ref}")
                for ref in expected.allowed_refs
            ]
        ),
        # the attempt changes on "Re-run failed jobs"; the run id does not: any attempt of THIS run
        policy.AnyOf(
            [
                policy.OIDCRunInvocationURI(f"{repo_url}/actions/runs/{expected.run_id}/attempts/{n}")
                for n in range(1, max(1, expected.run_attempt) + 1)
            ]
        ),
    ]
    if expected.repository_id:
        parts.append(policy.OIDCSourceRepositoryIdentifier(str(expected.repository_id)))
    if expected.runner_environment:
        parts.append(policy.OIDCRunnerEnvironment(expected.runner_environment))
    return policy.AllOf(parts)


def _get(mapping: object, *path: str):
    for key in path:
        if not isinstance(mapping, Mapping) or key not in mapping:
            return None
        mapping = mapping[key]
    return mapping


def check_statement(statement: Mapping[str, object], name: str, sha256: str, expected: Expected) -> str | None:
    """The in-toto statement INSIDE a verified envelope. Returns a problem or None."""
    if statement.get("_type") != STATEMENT_TYPE:
        return f"statement type {statement.get('_type')!r}"
    if statement.get("predicateType") != PROVENANCE_TYPE:
        return f"predicate type {statement.get('predicateType')!r}"
    subjects = statement.get("subject") or []
    if not any(
        isinstance(s, Mapping) and _get(s, "digest", "sha256") == sha256 and s.get("name") == name for s in subjects
    ):
        return "subject name/digest does not match the file"
    predicate = statement.get("predicate") or {}
    workflow = _get(predicate, "buildDefinition", "externalParameters", "workflow") or {}
    if workflow.get("repository") != f"https://github.com/{expected.repository}":
        return f"built by repository {workflow.get('repository')}"
    if workflow.get("path") != expected.workflow_path:
        return f"built by workflow {workflow.get('path')}"
    if workflow.get("ref") not in expected.allowed_refs:
        return f"built on ref {workflow.get('ref')}"
    dependencies = _get(predicate, "buildDefinition", "resolvedDependencies") or []
    if not any(_get(d, "digest", "gitCommit") == expected.trigger_commit for d in dependencies):
        return "built from a different commit"
    invocation = str(_get(predicate, "runDetails", "metadata", "invocationId") or "")
    if f"/actions/runs/{expected.run_id}/" not in invocation:
        return "made in a different workflow run"
    return None


def verify_bundle(
    bundle_json: Mapping[str, object],
    name: str,
    sha256: str,
    expected: Expected,
    verifier,
) -> str | None:
    """Verify one Sigstore bundle for one asset. None = verified; otherwise the reason."""
    try:
        payload_type, payload = verifier.verify(bundle_json, expected)
    except AttestationError as error:
        return str(error)
    if payload_type != DSSE_PAYLOAD_TYPE:
        return f"payload type {payload_type!r}"
    try:
        statement = json.loads(payload)
    except ValueError:
        return "payload is not JSON"
    return check_statement(statement, name, sha256, expected)


def verify_attestations(
    name: str,
    sha256: str,
    bundles: Sequence[Mapping[str, object]],
    expected: Expected,
    verifier,
) -> tuple[bool, list[str]]:
    """(ok, reasons): ok when at least one of the file's attestations verifies completely."""
    if not bundles:
        return False, ["no attestation"]
    reasons = []
    for bundle in bundles:
        reason = verify_bundle(bundle, name, sha256, expected, verifier)
        if reason is None:
            return True, []
        reasons.append(reason)
    return False, sorted(set(reasons))


def bundles_from_api_response(response: Mapping[str, object]) -> list[Mapping[str, object]]:
    """The `bundle` of every item of GET /repos/{r}/attestations/{digest}."""
    bundles = []
    for item in response.get("attestations", []) or []:  # type: ignore[union-attr]
        bundle = item.get("bundle") if isinstance(item, Mapping) else None
        if isinstance(bundle, Mapping):
            bundles.append(bundle)
    return bundles


def parse_paginated(text: str) -> list[Mapping[str, object]]:
    """`gh api --paginate` prints one JSON document per page, back to back."""
    decoder = json.JSONDecoder()
    index, pages = 0, []
    text = text.strip()
    while index < len(text):
        page, end = decoder.raw_decode(text, index)
        pages.append(page)
        index = end
        while index < len(text) and text[index].isspace():
            index += 1
    return pages


Lookup = Callable[[str], Sequence[Mapping[str, object]]]
