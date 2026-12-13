# ניהול מפתחות, תעודות וסודות

> מפתחות production נוצרים ומועברים ל-GitHub **רק** על ידי בעל הרשאות מתאים, במחשב
> אמין. לא בתוך CI, לא בסשן של כלי AI. סקריפטי היצירה כאן נבדקו עם מפתחות `--test`
> בלבד.

## מפתחות

| מפתח | שימוש | איפה חי | הערות |
|---|---|---|---|
| Windows Code Signing | Authenticode | GitHub Secret (PFX) | RSA-3072, SHA-256, EKU חתימת קוד, 3 שנים |
| macOS Code Signing | `codesign` | GitHub Secret (P12) | זהות מקומית, לא Developer ID |
| Release Signing (OpenPGP) | `SHA256SUMS`, מניפסט | **מפתח משנה בלבד** ב-GitHub | המפתח הראשי אופליין |
| Linux RPM | `rpmsign` | GitHub Secret | נפרד ממפתח ההפצה |
| Android Release / Play Upload | חתימת APK/AAB | הסודות הקיימים | **לא משנים ולא מחליפים** |
| GitHub Attestations | מקור בנייה | אין מפתח קבוע | OIDC זמני |

## יצירה (פעם אחת, מחשב אמין)

כל הסקריפטים דורשים תיקיית פלט חדשה מחוץ ל־git work tree. במצב `--production`
הם דורשים קובץ סיסמה, וקוראים את הסיסמה מהשורה הראשונה שלו.

```bash
# OpenPGP: מפתח ראשי certify-only + תת-מפתח חתימה, תעודת ביטול, טביעות אצבע
bash tool/signing/scripts/new_openpgp_keys.sh --production --passphrase-file ~/pp.txt --out /secure/otzaria-pgp
# מפתח נפרד לחבילות RPM
bash tool/signing/scripts/new_openpgp_keys.sh --production --purpose linux-rpm --passphrase-file ~/pp2.txt --out /secure/otzaria-rpm
# Windows
pwsh tool/signing/scripts/new_windows_certificate.ps1 -Production -PasswordFile C:\secure\pw.txt -OutDir D:\secure\otzaria-win
# macOS (זהות מקומית; כל מחשב עם OpenSSL)
bash tool/signing/scripts/new_macos_identity.sh --production --password-file ~/pw.txt --out /secure/otzaria-mac
```

לבדיקות: `--test` / `-Test` (מפתח זרוק, סיסמה אקראית, שם עם `(TEST)`).
**מפתח test לעולם לא נכנס לסביבת production.**

## מה הולך לאן

1. **ל-GitHub (Environment `production-signing`):**

   | Secret | מקור |
   |---|---|
   | `WINDOWS_SIGNING_PFX_BASE64`, `WINDOWS_SIGNING_PFX_PASSWORD` | קובץ `WINDOWS_SIGNING_PFX_BASE64.txt` + הסיסמה |
   | `MACOS_SIGNING_P12_BASE64`, `MACOS_SIGNING_P12_PASSWORD` | `MACOS_SIGNING_P12_BASE64.txt` + הסיסמה |
   | `RELEASE_GPG_PRIVATE_SUBKEY`, `RELEASE_GPG_PASSPHRASE` | `release-signing-subkey.secret.asc` + הסיסמה |
   | `LINUX_RPM_SIGNING_KEY`, `LINUX_RPM_SIGNING_PASSPHRASE` | מפתח RPM נפרד |

   Base64 אינו הצפנה: הקובץ נמחק מהמחשב אחרי ההעלאה.
2. **אופליין, מוצפן, במדיה נפרדת:** המפתח הראשי (`primary-key.secret.asc`), תעודת
   הביטול (`revocation-certificate.asc`, **בנפרד** מהמפתח הראשי), ה-PFX/P12 וסיסמאותיהם.
3. **לריפו:** רק הקבצים הציבוריים ורשומת `keyring-entry.json` שמתווספת ל-
   [`tool/signing/keys/keyring.json`](../../tool/signing/keys/keyring.json), כולל טביעת
   האצבע המלאה ותאריך התפוגה. טביעות האצבע מתפרסמות גם באתר ובמסמכי האימות.

טביעות אצבע, מזהי מפתחות והגדרות לא-סודיות: ב-`keyring.json` או ב-GitHub Variables.

## כללים

- לעולם לא להעלות מפתח פרטי ל-git, לא להדפיס אותו או סיסמתו, לא לשמור ב-Artifact,
  Cache או Release. **נאכף:** `secret_guard.py` (CI) נכשל על בלוק מפתח פרטי ועל
  `.pfx/.p12/.jks/.keystore`.
- מפתחות נטענים לתיקיות/Keychain/מאגרי תעודות **זמניים** ומנוקים בסוף, גם בכישלון.
- לא מייצרים מפתחות בכל build. לא משתמשים בתעודת HTTPS של האתר לחתימת קוד.
- שמות הסודות הקיימים של Android נשמרים.

## תפוגה

בכל יום ב־06:17 UTC, קובץ ה־workflow `signing_key_expiry.yml` בודק את המטא־דאטה הציבורי של מפתחות הייצור.
כאשר נותרו 90 ימים או פחות, הוא פותח או מעדכן issue אחד המשויך ל־`palmoni5` ול־`Y-PLONI`. הבדיקה מתחילה
להיכשל 30 ימים לפני התפוגה. אחרי חידוש כל המפתחות המתקרבים לתפוגה ה־issue נסגר. תאריכי תפוגה מוצעים: ראשי OpenPGP 5 שנים, תת-מפתח
שנה, Windows/macOS 3 שנים.

## בדיקות שבוצעו (מפתחות test בלבד)

ראו `tool/signing/tests/test_key_scripts.py`: חתימה בתת-המפתח ואימות עם המפתח הציבורי
בלבד, כישלון אחרי שינוי בית אחד, הוכחה שהסוד ל-CI אינו כולל את המפתח הראשי, סירוב
לכתוב בתוך הריפו, סירוב לדרוס, EKU של macOS וסיסמת ה-P12. ייבוא ה-P12 ל-Keychain של
macOS טרם נבדק על macOS אמיתי: ייבדק ב-PR 2.
