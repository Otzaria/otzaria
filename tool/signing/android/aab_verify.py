"""Verification of an Android App Bundle (.aab), the file uploaded to Google Play.

An AAB carries only the v1 (JAR) signature: META-INF/MANIFEST.MF + *.SF + a PKCS#7 block. There is
no APK signing block, so `apksigner` does not apply. Three independent checks must all agree:

  1. `jarsigner -verify -certs`: the signature really covers the entries (any changed byte is
     "digest error"); an unsigned entry or a jar without a signature is refused;
  2. a pure-Python read of the signer certificate out of META-INF/*.RSA|DSA|EC, and a check that
     EVERY entry of the bundle is listed in the signed manifest (so nothing rides along unsigned);
  3. `keytool -printcert -jarfile`: its SHA-256 must equal the Python one;
  optionally `bundletool validate` (structure of the bundle).

The signer's SHA-256 must be one the keyring authorizes for "aab-upload" (see artifacts.py). This
does NOT verify what Google Play delivers: Play re-signs with its own key.
"""
from __future__ import annotations

import hashlib
import re
import subprocess
import zipfile
from pathlib import Path
from typing import Callable, Sequence

from ..common.provider import SigningError, normalize_fingerprint

Runner = Callable[[Sequence[str]], "subprocess.CompletedProcess[str]"]

_BLOCK = re.compile(r"^META-INF/[^/]+\.(RSA|DSA|EC)$", re.I)
_SF = re.compile(r"^META-INF/[^/]+\.SF$", re.I)
_MANIFEST_NAME = re.compile(r"^Name: (.*)$")


def _run(command: Sequence[str]) -> "subprocess.CompletedProcess[str]":
    return subprocess.run(command, capture_output=True, text=True, check=False)


# --- minimal DER reader: enough for PKCS#7 SignedData and an X.509 certificate -------------
def _tlv(data: bytes, pos: int) -> tuple[int, int, int, int]:
    """(tag, content start, content end, next position) of the element at `pos`."""
    if pos + 2 > len(data):
        raise SigningError("truncated DER data")
    tag = data[pos]
    length = data[pos + 1]
    cursor = pos + 2
    if length == 0x80:
        raise SigningError("indefinite-length BER is not supported")
    if length & 0x80:
        count = length & 0x7F
        if count == 0 or count > 4 or cursor + count > len(data):
            raise SigningError("bad DER length")
        length = int.from_bytes(data[cursor:cursor + count], "big")
        cursor += count
    end = cursor + length
    if end > len(data):
        raise SigningError("DER element runs past the end of the data")
    return tag, cursor, end, end


def _certificate_issuer_serial(cert: bytes) -> tuple[bytes, bytes]:
    _tag, start, _end, _ = _tlv(cert, 0)  # Certificate
    _tag, start, end, _ = _tlv(cert, start)  # tbsCertificate
    pos = start
    tag, _s, _e, nxt = _tlv(cert, pos)
    if tag == 0xA0:  # [0] version
        pos = nxt
    _tag, s, e, pos = _tlv(cert, pos)  # serialNumber
    serial = cert[s:e]
    _tag, _s, _e, pos = _tlv(cert, pos)  # signature algorithm
    _tag, _s, _e, nxt = _tlv(cert, pos)  # issuer
    return cert[pos:nxt], serial


def signer_certificates_from_pkcs7(blob: bytes) -> list[bytes]:
    """DER certificate of every signer of a PKCS#7 SignedData block (public data only)."""
    _t, start, _e, _ = _tlv(blob, 0)  # ContentInfo
    _t, _s, _e, pos = _tlv(blob, start)  # contentType
    tag, s, _e, _ = _tlv(blob, pos)  # [0] EXPLICIT content
    if tag != 0xA0:
        raise SigningError("not a PKCS#7 SignedData block")
    _t, sd_start, _e, _ = _tlv(blob, s)  # SignedData
    pos = sd_start
    for _ in range(3):  # version, digestAlgorithms, contentInfo
        _t, _s, _e, pos = _tlv(blob, pos)
    certificates: list[bytes] = []
    tag, s, e, nxt = _tlv(blob, pos)
    if tag == 0xA0:  # [0] certificates
        cursor = s
        while cursor < e:
            _t, _cs, _ce, after = _tlv(blob, cursor)
            certificates.append(blob[cursor:after])
            cursor = after
        pos = nxt
        tag, s, e, nxt = _tlv(blob, pos)
    if tag == 0xA1:  # [1] crls
        pos = nxt
        tag, s, e, nxt = _tlv(blob, pos)
    if tag != 0x31:
        raise SigningError("SignedData has no signerInfos")
    by_identity = {_certificate_issuer_serial(c): c for c in certificates}
    signers: list[bytes] = []
    cursor = s
    while cursor < e:
        _t, info_start, _e, after = _tlv(blob, cursor)
        _t, _s, _e, pos = _tlv(blob, info_start)  # version
        _t, sid_s, _e, _ = _tlv(blob, pos)  # IssuerAndSerialNumber
        _t, _s, _e, issuer_end = _tlv(blob, sid_s)
        issuer = blob[sid_s:issuer_end]
        _t, ns, ne, _ = _tlv(blob, issuer_end)
        signer = by_identity.get((issuer, blob[ns:ne]))
        if signer is None:
            raise SigningError("a signer's certificate is not included in the signature block")
        signers.append(signer)
        cursor = after
    if not signers:
        raise SigningError("the signature block has no signer")
    return signers


# --- the bundle itself ----------------------------------------------------------------------
def _manifest_names(manifest: bytes) -> set[str]:
    """Entry names listed in META-INF/MANIFEST.MF (continuation lines start with one space)."""
    text = manifest.decode("utf-8", "replace").replace("\r\n", "\n").replace("\n ", "")
    return {m.group(1) for line in text.split("\n") if (m := _MANIFEST_NAME.match(line))}


def read_signers(aab: Path) -> list[str]:
    """SHA-256 (upper hex) of the certificate of each signer, and a check that every entry is
    covered by the signed manifest. Raises SigningError for an unsigned or partly unsigned bundle."""
    try:
        archive = zipfile.ZipFile(aab)
    except (zipfile.BadZipFile, OSError) as error:
        raise SigningError(f"{aab.name}: not a readable zip/AAB ({error})") from error
    with archive:
        names = [i.filename for i in archive.infolist() if not i.is_dir()]
        blocks = sorted(n for n in names if _BLOCK.match(n))
        if not blocks or "META-INF/MANIFEST.MF" not in names:
            raise SigningError(f"{aab.name}: no JAR signature (META-INF/MANIFEST.MF + signature block)")
        sf_bases = {n.rsplit(".", 1)[0].upper() for n in names if _SF.match(n)}
        fingerprints: list[str] = []
        for block in blocks:
            if block.rsplit(".", 1)[0].upper() not in sf_bases:
                raise SigningError(f"{aab.name}: {block} has no matching .SF signature file")
            for cert in signer_certificates_from_pkcs7(archive.read(block)):
                fp = hashlib.sha256(cert).hexdigest().upper()
                if fp not in fingerprints:
                    fingerprints.append(fp)
        listed = _manifest_names(archive.read("META-INF/MANIFEST.MF"))
        uncovered = [n for n in names if not n.upper().startswith("META-INF/") and n not in listed]
        if uncovered:
            raise SigningError(
                f"{aab.name}: {len(uncovered)} entr{'y' if len(uncovered) == 1 else 'ies'} not covered by the "
                f"signed manifest, for example {uncovered[0]}"
            )
    return fingerprints


_KEYTOOL_SHA256 = re.compile(r"SHA-?256:\s*([0-9A-Fa-f:]{95})")


def keytool_fingerprints(aab: Path, keytool: str, runner: Runner = _run) -> list[str]:
    result = runner([keytool, "-printcert", "-jarfile", str(aab)])
    if result.returncode != 0:
        raise SigningError(f"keytool could not read {aab.name}: {(result.stderr or result.stdout).strip()[-300:]}")
    found: list[str] = []
    for raw in _KEYTOOL_SHA256.findall(result.stdout):
        fp = normalize_fingerprint(raw)
        if fp not in found:
            found.append(fp)
    if not found:
        raise SigningError("keytool printed no SHA-256 certificate fingerprint")
    return found


def check_jarsigner(aab: Path, jarsigner: str, runner: Runner = _run) -> None:
    result = runner([jarsigner, "-verify", "-verbose", "-certs", str(aab)])
    text = (result.stdout or "") + "\n" + (result.stderr or "")
    if result.returncode != 0:
        raise SigningError(f"jarsigner rejected {aab.name}: {text.strip()[-400:]}")
    if "jar is unsigned" in text:
        raise SigningError(f"{aab.name}: jar is unsigned")
    if "jar verified" not in text:
        raise SigningError(f"jarsigner did not report 'jar verified' for {aab.name}: {text.strip()[-300:]}")
    if "signer errors" in text:
        raise SigningError(f"{aab.name}: jarsigner reported signer errors")
    if "unsigned entries" in text:
        raise SigningError(f"{aab.name}: the bundle contains unsigned entries")


def check_bundletool(aab: Path, bundletool_jar: str, java: str = "java", runner: Runner = _run) -> None:
    result = runner([java, "-jar", bundletool_jar, "validate", f"--bundle={aab}"])
    if result.returncode != 0:
        raise SigningError(f"bundletool validate rejected {aab.name}: {(result.stderr or result.stdout).strip()[-400:]}")


def verify_aab(
    aab: Path,
    accepted: set[str],
    jarsigner: str = "jarsigner",
    keytool: str = "keytool",
    bundletool_jar: str | None = None,
    java: str = "java",
    runner: Runner = _run,
) -> str:
    """Full verification; returns the signer's SHA-256. Raises SigningError on any problem."""
    if not accepted:
        raise SigningError("no authorized Android upload fingerprint: refusing to accept an unspecified key")
    check_jarsigner(aab, jarsigner, runner)
    signers = read_signers(aab)
    if len(signers) != 1:
        raise SigningError(f"{aab.name}: expected exactly one signer, found {len(signers)}")
    tool = keytool_fingerprints(aab, keytool, runner)
    if set(tool) != set(signers):
        raise SigningError(f"{aab.name}: keytool and the signature block disagree ({tool} vs {signers})")
    if signers[0] not in accepted:
        raise SigningError(f"{aab.name} is signed by an unauthorized key: {signers[0]}")
    if bundletool_jar:
        check_bundletool(aab, bundletool_jar, java, runner)
    return signers[0]
