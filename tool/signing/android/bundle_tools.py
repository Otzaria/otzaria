"""Small helpers of the Android verification commands in signing/cli.py (kept here so that cli.py stays thin)."""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import zipfile
from pathlib import Path

from ..common.provider import SigningError


def find_jdk_tool(name: str, explicit: str | None = None) -> str:
    """jarsigner / keytool: --option, then $JARSIGNER/$KEYTOOL, then $JAVA_HOME/bin, then PATH."""
    candidates = [explicit, os.environ.get(name.upper())]
    home = os.environ.get("JAVA_HOME")
    if home:
        candidates += [os.path.join(home, "bin", name), os.path.join(home, "bin", name + ".exe")]
    for candidate in candidates:
        if candidate and os.path.exists(candidate):
            return candidate
    found = shutil.which(name)
    if found:
        return found
    raise SigningError(f"{name} not found: install a JDK, set JAVA_HOME or pass --{name}")


def uploaded_sha256(record_dirs: list[str], name: str) -> list[str]:
    """SHA-256 values the build job recorded for `name` in uploaded-assets.json files."""
    found: list[str] = []
    for directory in record_dirs:
        for record in sorted(Path(directory).rglob("uploaded-assets.json")):
            try:
                entries = json.loads(record.read_text(encoding="utf-8"))
            except ValueError as error:
                raise SigningError(f"{record}: not valid JSON ({error})") from error
            found += [str(e.get("sha256", "")).lower() for e in entries if isinstance(e, dict) and e.get("name") == name]
    return found


def extract_member(archive: zipfile.ZipFile, info: zipfile.ZipInfo, target: Path) -> str:
    """Stream one archive member to `target`; returns its SHA-256."""
    digest = hashlib.sha256()
    with archive.open(info) as source, open(target, "wb") as sink:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
            sink.write(chunk)
    return digest.hexdigest()
