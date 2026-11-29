"""Thin wrapper over the `gh` CLI for the release gate (kept separate so tests use a fake)."""
from __future__ import annotations

import json
import subprocess
import time
from pathlib import Path
from typing import Sequence

from ..common.provider import SigningError


class GitHub:
    def __init__(self, repository: str, release_id: str, retry_budget: float = 120.0, retry_delay: float = 10.0,
                 sleep=time.sleep):
        self.repository = repository
        self.release_id = release_id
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
        """Return only bundles verified by GitHub CLI against this artifact and signer policy."""
        args = ["attestation", "verify", str(record.resolve()), "--repo", self.repository,
                "--signer-workflow", f"{self.repository}/{workflow}", "--source-digest", source_digest,
                "--source-ref", source_ref, "--predicate-type", predicate_type, "--format", "json"]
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
            if self._retry_left < self._retry_delay or "no attestations found" not in reason.lower():
                raise SigningError(reason)
            self._retry_left -= self._retry_delay
            self._sleep(self._retry_delay)
