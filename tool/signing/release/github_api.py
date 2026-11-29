"""Thin wrapper over the `gh` CLI for the release gate (kept separate so tests use a fake)."""
from __future__ import annotations

import json
import subprocess
import time
from pathlib import Path
from typing import Sequence

from ..common.provider import SigningError


class GitHub:
    def __init__(self, repository: str, release_id: str):
        self.repository = repository
        self.release_id = release_id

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

    def attestations(self, sha256: str, attempts: int = 6, delay: float = 10.0) -> list[dict]:
        """Bundles for a digest. A just-created attestation can take a moment to be listed."""
        from .gate import statements_from_api_response

        for attempt in range(attempts):
            result = self._gh(["api", f"repos/{self.repository}/attestations/sha256:{sha256}"])
            if result.returncode == 0:
                statements = statements_from_api_response(json.loads(result.stdout or b"{}"))
                if statements:
                    return statements
            if attempt + 1 < attempts:
                time.sleep(delay)
        return []
