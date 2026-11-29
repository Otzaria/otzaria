"""VERIFY.md: how to verify THIS release, in Hebrew and English, generated per release
with the real key fingerprint and tag filled in (never hand-copied)."""
from __future__ import annotations

from ..common.provider import normalize_fingerprint


def spaced(fingerprint: str) -> str:
    fp = normalize_fingerprint(fingerprint)
    return " ".join(fp[i:i + 4] for i in range(0, len(fp), 4))


def build_verify_doc(*, repository: str, tag: str, fingerprint: str) -> str:
    fp = normalize_fingerprint(fingerprint)
    return f"""# Verifying this Otzaria release / אימות הגרסה

Release / גרסה: `{tag}` · Repository / מאגר: `{repository}`

**Otzaria release signing key, primary fingerprint / טביעת האצבע של מפתח ההפצה:**

```
{spaced(fp)}
```

Compare it with the fingerprint published at https://otzaria.org/security and in
`tool/signing/keys/keyring.json` in the repository. A key file that arrives together with
the files you are checking proves nothing by itself: **the fingerprint is what you trust.**
השוו את טביעת האצבע למקורות המפורסמים (האתר והמאגר). קובץ מפתח שהגיע יחד עם הקבצים אינו
מוכיח דבר בפני עצמו: הטביעה היא מה שסומכים עליו.

> The Windows and macOS signatures are **self-issued** until a certificate recognised by
> Microsoft or Apple is obtained: they identify the publisher but are not trusted
> automatically by the operating system. / חתימות Windows ו-macOS עצמאיות ואינן מוכרות
> אוטומטית למערכת ההפעלה.

## 1. Check the signed checksum list / בדיקת רשימת הגיבובים

```
gpg --import otzaria-release-signing-key.asc
gpg --fingerprint {fp}          # must print the fingerprint above
gpg --verify SHA256SUMS.asc SHA256SUMS
```

The output must say `Good signature` and the primary key fingerprint must match.

## 2. Check your downloaded files / בדיקת הקבצים שהורדתם

Linux / macOS:
```
sha256sum --ignore-missing -c SHA256SUMS      # macOS: shasum -a 256 -c SHA256SUMS
```
Windows (PowerShell):
```
(Get-FileHash .\\FILE -Algorithm SHA256).Hash.ToLower()   # compare with the line in SHA256SUMS
```

## 3. Release manifests / מניפסטים

`otzaria-release-assets.json` and `otzaria-release-manifest.json` are signed too:
```
gpg --verify otzaria-release-assets.json.asc otzaria-release-assets.json
gpg --verify otzaria-release-manifest.json.asc otzaria-release-manifest.json
```

## 4. Build provenance (GitHub Artifact Attestations) / מקור הבנייה

```
gh attestation verify FILE --repo {repository}
```
Strict form / בדיקה מחמירה:
```
gh attestation verify FILE --repo {repository} \\
  --signer-workflow {repository}/.github/workflows/build-and-announce.yml
```
Offline: download the attestation bundle for the file and use `--bundle`
(`gh attestation download FILE --repo {repository}` while online).

## 5. Platform signatures / חתימות מערכת ההפעלה

* Windows: `Get-AuthenticodeSignature .\\otzaria.exe | Format-List` — compare the signer
  certificate's SHA-256 with the one published at otzaria.org/security.
* macOS: `codesign --verify --deep --strict --verbose=2 Otzaria.app`
* Linux RPM: `rpm --import otzaria-release-signing-key.asc` (or the RPM key listed on
  otzaria.org/security), then `rpm --checksig package.rpm`
* Android: `apksigner verify --print-certs otzaria-android.apk` — the certificate SHA-256
  must equal the one published at otzaria.org/security (existing key; unchanged).

## What is not covered by `SHA256SUMS` / מה אינו ברשימה

`SHA256SUMS` and `SHA256SUMS.asc` themselves (the signature cannot sign itself). The key file
and this document are listed in `SHA256SUMS` but are authenticated by the fingerprint above.
"""
