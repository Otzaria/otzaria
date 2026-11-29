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

    def _gh(self, args: Sequence[str], check: bool = True) -> subprocess.CompletedProcess:
        return subprocess.run(["gh", *args], capture_output=True, check=False)

    def list_assets(self) -> list[dict]:
        result = self._gh(["api", "--paginate", f"repos/{self.repository}/releases/{self.release_id}/assets?per_page=100", "--jq", ".[]"])
        if result.returncode != 0:
            raise SigningError("cannot list the draft assets: " + result.stderr.decode("utf-8", "replace").strip())
        return [json.loads(line) for line in result.stdout.decode("utf-8").splitlines() if line.strip()]

    def download_asset(self, asset: dict, destination: Path) -> None:
        result = self._gh(["api", "-H", "Accept: application/octet-stream", f"repos/{self.repository}/releases/assets/{asset['id']}"])
        if result.returncode != 0:
            raise SigningError(f"cannot download {asset['name']}: " + result.stderr.decode("utf-8", "replace").strip())
        destination.write_bytes(result.stdout)

    def attestations(self, sha256: str) -> list[dict]:
        """In-toto statements for a digest, retrying only while the shared budget lasts."""
        from .gate import statements_from_api_response

        while True:
            result = self._gh(["api", f"repos/{self.repository}/attestations/sha256:{sha256}"])
            if result.returncode == 0:
                statements = statements_from_api_response(json.loads(result.stdout or b"{}"))
                if statements:
                    return statements
            if self._retry_left < self._retry_delay:
                return []
            self._retry_left -= self._retry_delay
            self._sleep(self._retry_delay)
