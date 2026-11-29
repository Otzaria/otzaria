# Code Signing Policy / מדיניות חתימת קוד

**Publisher / מפרסם:** Otzaria Project — `otzaria.org` · https://otzaria.org
**Security contact / דיווח אבטחה:** otzaria.1@gmail.com

## English

Official Otzaria releases are built by GitHub Actions from this repository and are
protected by three independent layers:

1. **Operating-system signatures** — Authenticode (Windows), Apple code signing
   (macOS), OpenPGP/RPM signatures (Linux), and the existing Android release key.
2. **A signed release manifest** — `SHA256SUMS` and the release manifest are signed
   with the Otzaria OpenPGP release key, covering every release asset.
3. **GitHub Artifact Attestations** — cryptographic proof of the workflow and commit
   that built each file.

Honest limits: until a certificate recognised by Microsoft or Apple is obtained,
Windows and macOS signatures are **self-issued**. They identify the publisher against
a published fingerprint but are **not trusted automatically** by the operating system
and do not remove SmartScreen or Gatekeeper warnings. Users should verify releases as
described in `docs/security/release-verification.md`.

Rules we hold ourselves to: private keys never enter the repository, logs or artifacts;
production keys are available only to official release runs from authorised branches
and tags; pull requests and forks never see signing secrets; a release that fails
signing or verification is not published; the Android signing key is never replaced.

## עברית

גרסאות אוצריא הרשמיות נבנות ב-GitHub Actions מהמאגר הזה ומוגנות בשלוש שכבות
עצמאיות: חתימות מערכת ההפעלה, מניפסט הפצה חתום (OpenPGP) ו-GitHub Artifact
Attestations. כל עוד לא התקבלה תעודה שמוכרת על ידי Microsoft או Apple, חתימות
Windows ו-macOS הן **עצמאיות**: הן מזהות את המפרסם מול טביעת אצבע מפורסמת, אך
**אינן מוכרות אוטומטית** למערכת ההפעלה ולא מסירות אזהרות SmartScreen/Gatekeeper.

פרטים: [`docs/security/code-signing.md`](docs/security/code-signing.md) ·
[`docs/security/key-management.md`](docs/security/key-management.md) ·
[`docs/security/release-verification.md`](docs/security/release-verification.md).

> **Status:** the signing infrastructure, verification gate and in-app update verification are implemented.
> Production keys have not been created yet, so releases are **not yet signed by this scheme**; the pipeline
> runs in report-only mode until then (`docs/security/OWNER-ACTIONS.md`).
