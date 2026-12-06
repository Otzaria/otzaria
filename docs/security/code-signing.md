# חתימת קוד והפצה מאובטחת — ארכיטקטורה

## שלוש שכבות משלימות

| שכבה | מטרה | מנגנון |
|---|---|---|
| חתימה טבעית של מערכת ההפעלה | EXE, DLL, APP, APK, RPM | Authenticode, `codesign`, `rpmsign`, חתימת APK |
| חתימת הפצה עצמאית של `otzaria.org` | כל קובץ הפצה (ZIP, JSON, DB, ארכיונים) | OpenPGP על `SHA256SUMS` ועל מניפסט ההפצה |
| GitHub Artifact Attestations | מקור הבנייה והתוצר הסופי | `actions/attest`, זהות OIDC זמנית |

חתימת ההפצה העצמאית נשארת לצמיתות, גם אחרי קבלת תעודה מסחרית: היא אינה תלויה בספק.

> **תעודה עצמאית אינה מוכרת** ל-Windows ול-Apple. היא מזהה את המפרסם ומאפשרת אימות
> מול טביעת אצבע ידועה; היא לא נותנת אמון אוטומטי ולא מסירה אזהרות SmartScreen/Gatekeeper.
> אין להציג אותה כמוכרת.

## זהות

`CN=otzaria.org`, `O=Otzaria Project`, `C=IL`, גיבוב SHA-256, EKU חתימת קוד.
המקור היחיד לערכים: [`tool/signing/policy.json`](../../tool/signing/policy.json).

## מפתחות נפרדים לכל פלטפורמה

Windows, macOS, חתימת ההפצה (OpenPGP), RPM ו-Android הם מפתחות שונים. אין מפתח אחד
לכולם. Attestations משתמשים בזהות OIDC זמנית ולכן אין להם מפתח קבוע.
פירוט ושמות הסודות: [`key-management.md`](key-management.md).

## ממשק ספקים

כל מנגנון חתימה הוא `SigningProvider` ([`tool/signing/common/provider.py`](../../tool/signing/common/provider.py)):
`initialize`, `validate_configuration`, `sign`, `verify`, `get_signer_identity`, `cleanup`.
הצינור בוחר ספק לפי `policy.json`:

```json
"signing": {
  "windows": { "provider": "self_signed", "identity": "otzaria.org" },
  "macos":   { "provider": "self_signed", "identity": "otzaria.org" },
  "linux":   { "provider": "openpgp" },
  "android": { "provider": "existing_keystore" },
  "release_manifest": { "provider": "openpgp" }
}
```

כללים מחייבים:

- **אין נסיגה שקטה** לחתימה חלשה יותר: `allowFallbackToWeakerProvider` חייב להיות `false`
  (נאכף בבדיקות) וספק לא מוכר הוא שגיאה.
- `cleanup` נקרא תמיד, גם בכישלון, ומוחק מאגרי מפתחות זמניים.
- `verify` דורש שהחותם מורשה לפי טביעת אצבע, לא רק שהחתימה תקינה.

מה קיים כיום: הממשק, מאמת ה-policy, ספק `existing_keystore` (Android, אימות בלבד) וספק `openpgp`
(חתימת ההפצה); Windows/macOS/RPM ממומשים כסקריפטים ייעודיים ב-`tool/signing/{windows,macos,linux}`
שה-workflow מפעיל ישירות. תוספת ספק מסחרי: ראו [`certificate-migration.md`](certificate-migration.md).

## מצב אכיפה

`policy.json` → `enforcement.mode`: `report` מדווח על ממצאי השער כאזהרות ו-`enforce` חוסם פרסום בממצא חוסם.
המעבר מתואר בשלב 8 של [`OWNER-ACTIONS.md`](OWNER-ACTIONS.md). טבלת הבדיקות והתגובות מופיעה ב-
[`release-verification.md`](release-verification.md).

## סביבות הרצה

| הרצה | חתימה |
|---|---|
| PR רגיל / ממזלג | `signing_guard.yml` סורק את הקבצים וההיסטוריה לאיתור סודות. בדיקות כלי החתימה רצות בשינויים רלוונטיים עם `run-ci`. |
| CI רגיל | בלי חתימה או מפתח בדיקות |
| Release רשמי | חתימת production, בסביבת GitHub Environment `production-signing` עם מאשרים |

## כלים ומבנה

```
tool/signing/
  policy.json          # מקור האמת לתצורה (JSON ולא YAML: stdlib בלבד, בלי תלות ב-PyYAML)
  common/              # provider, policy, secret_guard, key_expiry
  providers/           # existing_keystore (נוכחי); self_signed/openpgp (PR 2-3)
  keys/                # מפתחות ציבוריים ו-keyring.json בלבד
  scripts/             # יצירת מפתחות חד-פעמית: new_openpgp_keys.sh, new_windows_certificate.ps1, new_macos_identity.sh
  tests/               # unittest
```

בדיקת ה-workflows דורשת PyYAML. התקינו אותו בסביבת ה-Python שבה תריצו את הבדיקות באמצעות `python3 -m pip install PyYAML==6.0.2`.

הרצת הבדיקות מהשורש: `python3 -m unittest discover -s tool/signing/tests -t tool -v`.
