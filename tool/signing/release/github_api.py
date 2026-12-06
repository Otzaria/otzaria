"""Thin wrapper over the `gh` CLI for the release gate (kept separate so tests use a fake)."""
from __future__ import annotations

import json
import subprocess
import time
from pathlib import Path
from typing import Sequence

from ..common.provider import SigningError
from .sums import sha256_file


class GitHub:
    def __init__(self, repository: str, release_id: str, retry_budget: float = 120.0, retry_delay: float = 10.0,
                 sleep=time.sleep, bundle_dir: Path | None = None, trusted_root: Path | None = None):
        self.repository = repository
        self.release_id = release_id
        self.bundle_dir = bundle_dir
        self.trusted_root = trusted_root
        # One shared budget for ALL attestation lookups of a release: a freshly created attestation can
        # take a moment to be listed, but a missing one (or a repository without the feature) must not
        # cost minutes per asset.
        self._retry_left = retry_budget
        self._retry_delay = retry_delay
        self._sleep = sleep

    def _gh(self, args: Sequence[str]) -> subprocess.CompletedProcess:
        try:
            return subprocess.run(["gh", *args], capture_output=True, check=False, timeout=30)
        except (OSError, subprocess.TimeoutExpired) as error:
            raise SigningError(f"gh {' '.join(args[:2])} failed: {error}") from error

    def release(self) -> dict:
        result = self._gh(["api", f"repos/{self.repository}/releases/{self.release_id}"])
        if result.returncode != 0:
            raise SigningError("cannot read the release: " + result.stderr.decode("utf-8", "replace").strip())
        try:
            release = json.loads(result.stdout.decode("utf-8"))
        except ValueError as error:
            raise SigningError(f"invalid release response: {error}") from error
        if not isinstance(release, dict):
            raise SigningError("invalid release response: expected an object")
        return release

    def list_assets(self) -> list[dict]:
        result = self._gh(["api", "--paginate", f"repos/{self.repository}/releases/{self.release_id}/assets?per_page=100", "--jq", ".[]"])
        if result.returncode != 0:
            raise SigningError("cannot list the draft assets: " + result.stderr.decode("utf-8", "replace").strip())
        try:
            assets = [json.loads(line) for line in result.stdout.decode("utf-8").splitlines() if line.strip()]
        except ValueError as error:
            raise SigningError(f"invalid draft asset response: {error}") from error
        if not all(isinstance(asset, dict) and isinstance(asset.get("name"), str) and "id" in asset for asset in assets):
            raise SigningError("invalid draft asset response: missing asset name or ID")
        return assets

    def download_asset(self, asset: dict, destination: Path) -> None:
        result = self._gh(["api", "-H", "Accept: application/octet-stream", f"repos/{self.repository}/releases/assets/{asset['id']}"])
        if result.returncode != 0:
            raise SigningError(f"cannot download {asset['name']}: " + result.stderr.decode("utf-8", "replace").strip())
        destination.write_bytes(result.stdout)

    def verify_attestations(self, record: Path, *, workflow: str, source_digest: str, source_ref: str,
                            predicate_type: str) -> list[dict]:
        """Return only bundles verified by GitHub CLI against this artifact and signer policy.

        Online (the default) gh fetches the attestations of the file's digest from GitHub. With `bundle_dir`
        it verifies the `gh attestation download` bundle stored there (offline audit), and with `trusted_root`
        against that Sigstore trusted root instead of the TUF one."""
        args = ["attestation", "verify", str(record.resolve()), "--repo", self.repository,
                "--signer-workflow", f"{self.repository}/{workflow}", "--source-digest", source_digest,
                "--source-ref", source_ref, "--predicate-type", predicate_type, "--limit", "100", "--format", "json"]
        if self.bundle_dir is not None:
            bundle = self.bundle_dir / bundle_file_name(sha256_file(record))
            if not bundle.is_file() or bundle.stat().st_size == 0:
                # refused here with a clear message (gh itself also fails on an empty bundle, but never falls back to the network)
                raise SigningError(f"no downloaded attestation bundle for {record.name}: {bundle.name} is missing or empty in {self.bundle_dir}")
            args += ["--bundle", str(bundle.resolve())]
        if self.trusted_root is not None:
            args += ["--custom-trusted-root", str(self.trusted_root.resolve())]
        while True:
            result = self._gh(args)
            if result.returncode == 0:
                try:
                    verified = json.loads(result.stdout)
                except ValueError as error:
                    raise SigningError(f"invalid gh attestation verification result: {error}") from error
                if not isinstance(verified, list) or not all(isinstance(item, dict) for item in verified):
                    raise SigningError("invalid gh attestation verification result: expected a list of attestations")
                return verified
            detail = result.stderr.decode("utf-8", "replace").strip().splitlines()
            reason = detail[-1] if detail else f"gh exited {result.returncode}"
            if self._retry_left < self._retry_delay or not is_retryable(reason):
                raise SigningError(reason)
            self._retry_left -= self._retry_delay
            self._sleep(self._retry_delay)

    def export_attestations(self, record: Path, destination: Path) -> Path:
        """`gh attestation download`: the signed bundles of a file, saved for offline verification
        (`verify_attestations` with `bundle_dir`). Returns the file written."""
        destination.mkdir(parents=True, exist_ok=True)
        try:
            result = subprocess.run(
                ["gh", "attestation", "download", str(record.resolve()), "--repo", self.repository],
                capture_output=True, check=False, timeout=60, cwd=destination,
            )
        except (OSError, subprocess.TimeoutExpired) as error:
            raise SigningError(f"gh attestation download failed: {error}") from error
        digest = sha256_file(record)
        target = destination / bundle_file_name(digest)
        if result.returncode == 0 and not target.is_file():
            # gh spells the file name differently between versions and systems (sha256:<hex> / sha256-<hex>)
            written = [path for path in destination.glob("*.jsonl") if digest in path.name and path != target]
            if len(written) == 1:
                written[0].replace(target)
        if result.returncode != 0 or not target.is_file():
            raise SigningError("cannot download the attestations of " + record.name + ": "
                               + (result.stderr + result.stdout).decode("utf-8", "replace").strip()
                               + f" (gh exited {result.returncode}; files: {sorted(p.name for p in destination.iterdir())})")
        return target


def bundle_file_name(sha256: str) -> str:
    """The file name `gh attestation download` writes for a digest."""
    return f"sha256-{sha256}.jsonl"


# What a lookup failure looks like when it is worth asking again: the attestation is not listed yet, or a
# transient network / API problem. A signature or identity failure is never retried.
_RETRYABLE = ("no attestations found", "timed out", "timeout", "connection reset", "connection refused",
              "temporary failure", "unexpected eof", "tls handshake", "http 500", "http 502", "http 503",
              "http 504", "rate limit")


def is_retryable(reason: str) -> bool:
    lowered = reason.lower()
    return any(marker in lowered for marker in _RETRYABLE)
