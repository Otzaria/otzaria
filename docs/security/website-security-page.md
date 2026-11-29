# תוכן לעמוד `https://otzaria.org/security`

> טיוטה מוכנה להעתקה לריפו האתר (`Otzaria_Website`, PR נפרד). את הטביעות יש להשלים מ-`fingerprints.txt`
> של טקס המפתחות ו-`tool/signing/keys/keyring.json`. עד אז העמוד אינו מתפרסם.

---

## חתימת התוכנה של אוצריא

אוצריא נבנית אוטומטית ב-GitHub Actions מקוד פתוח, וכל גרסה רשמית מוגנת בשלוש שכבות:

1. **חתימות של מערכת ההפעלה** — Authenticode (Windows), חתימת קוד (macOS), RPM (Linux), ומפתח ה-Android הקיים.
2. **רשימת גיבובים חתומה** של `otzaria.org` — `SHA256SUMS` ומניפסט ההפצה חתומים ב-OpenPGP וכוללים כל קובץ בגרסה.
3. **GitHub Artifact Attestations** — הוכחה קריפטוגרפית איזה workflow ו-commit בנו כל קובץ.

> **שימו לב:** כל עוד לא התקבלה תעודה שמוכרת על ידי Microsoft או Apple, חתימות Windows ו-macOS הן **עצמאיות**. הן מזהות את
> המפרסם מול טביעת אצבע ידועה, אך **אינן מוכרות אוטומטית** למערכת ההפעלה — ייתכן שתופיע אזהרת SmartScreen / Gatekeeper.
> אל תשנו הגדרות אבטחה בשביל זה; אמתו את הקובץ כמתואר למטה.

## מפתחות וטביעות אצבע

| שימוש | טביעת אצבע מלאה | הונפק | תוקף | סטטוס |
|---|---|---|---|---|
| מפתח הפצה (OpenPGP, ראשי) | `<יושלם>` | `<יושלם>` | `<יושלם>` | פעיל |
| מפתח חבילות RPM | `<יושלם>` | | | פעיל |
| Windows (SHA-256 של התעודה) | `<יושלם>` | | | פעיל |
| macOS (SHA-256 של התעודה) | `<יושלם>` | | | פעיל |
| Android (SHA-256, **ללא שינוי**) | `3F8F3260622BCC744645700AD9A0E802BD0AB222E865D51310B82347D23774F3` | 2026-01-02 | 2053-05-20 | פעיל |

הורדה: מפתחות ציבוריים ב-[`tool/signing/keys/`](https://github.com/Otzaria/otzaria/tree/dev/tool/signing/keys) ובכל גרסה (`otzaria-release-signing-key.asc`).
מפתחות שפרשו או בוטלו יופיעו כאן עם תאריך וסיבה.

## איך מאמתים

ראו `VERIFY.md` שמצורף לכל גרסה (עברית ואנגלית). בקצרה:

```
gpg --import otzaria-release-signing-key.asc
gpg --fingerprint <הטביעה לעיל>          # חייבת להתאים לעמוד הזה
gpg --verify SHA256SUMS.asc SHA256SUMS
sha256sum --ignore-missing -c SHA256SUMS
gh attestation verify <קובץ> --repo Otzaria/otzaria
```
Windows: `Get-AuthenticodeSignature .\otzaria.exe | Format-List` — השוו את טביעת ה-SHA-256 של התעודה.
Android: `apksigner verify --print-certs otzaria-android.apk`.
מצב לא מקוון: הורידו מראש את המפתח והגרסה; `python3 tool/signing/release/cli.py verify --dir <תיקייה> --fingerprint <טביעה>` בודק הכול בלי רשת.

עדכונים בתוך התוכנה נבדקים אוטומטית מול המפתח המקובע, לפני ההתקנה.

## דיווח על בעיית אבטחה

otzaria.1@gmail.com — נושא `SECURITY`. נא לא לפרסם פרטים בפומבי לפני תגובה.

---

# English

Otzaria is built by GitHub Actions from open source. Every official release carries (1) operating-system signatures,
(2) a signed checksum list for every release file, and (3) GitHub Artifact Attestations.

**Until a Microsoft/Apple-recognised certificate is obtained, the Windows and macOS signatures are self-issued:** they identify the
publisher against the fingerprints above but are not trusted automatically by the OS. Verify instead of lowering security settings.

Verification steps are in `VERIFY.md` shipped with each release. Report security issues to otzaria.1@gmail.com (subject `SECURITY`).
