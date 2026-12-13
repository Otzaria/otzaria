# מעבר עתידי לתעודת חתימה מוכרת

המטרה: לעבור לספק מסחרי (או לחסות) **בלי לשכתב את צינור הבנייה**.

## מה משתנה ומה לא

| רכיב | אחרי המעבר |
|---|---|
| Windows | `provider: trusted_cloud` / `trusted_local` במקום `self_signed` |
| macOS | `provider: apple_developer_id` + `notarization: true` |
| חתימת הפצה (OpenPGP) | **ללא שינוי** |
| GitHub Attestations | **ללא שינוי** |
| Android | **ללא שינוי** (גם תעודת Windows מסחרית אינה סיבה לשנות אותו) |

## צעדים

1. מממשים את הספק כקובץ ב-`tool/signing/providers/` שקורא ל-`register_provider(שם, מפעל, [פלטפורמות])` (ספק שירות מרוחק: מרחיבים את `RemoteSigningClient`
   ב-`providers/remote.py`; ראו `test_provider_swap.py`), ומחברים אותו לשלב החתימה ב-workflow (`tool/signing/sign.py` בוחר ספק לפי ה-policy). הרישום הוא המקור
   היחיד: `validate_policy` מקבלת רק ספק שרשום בפועל לפלטפורמה, ושם שמתוכנן בלבד נדחה בלי נסיגה לספק אחר. אין עוד רשימה לעדכן.
2. שומרים את הטביעה החדשה ב-`keyring.json` (`tool/signing/scripts/add_keyring_entry.py`) ומוסיפים אותה לרשימת התעודות המורשות
   **לצד** הישנה לתקופת המעבר (אימות מקבל כל טביעה `active`). מפתח הפצה חדש: `pin_release_key.py` מקבע את שתי הטביעות באפליקציה
   (גרסה שמכילה את החדש חייבת לצאת **לפני** שחותמים בו).
3. מעדכנים את `policy.json` לספק החדש; `allowFallbackToWeakerProvider` נשאר `false`.
4. מעבר מפתח OpenPGP: מפרסמים תחילה גרסה חתומה במפתח הישן, כשהאפליקציה בגרסה מקבעת את שתי הטביעות.
   לאחר פריסת הגרסה מחליפים את תת-מפתח החתימה ואת המפתח הציבורי המצורף. הגרסה הבאה נחתמת במפתח החדש.
5. לבדוק: MSIX ושם המפרסם, מזהי חבילות, macOS Keychain והרשאות האפליקציה.

## שיקולים

- ספקים מסחריים דורשים בדרך כלל חומרה מאובטחת או חתימה מרחוק, **לא קובץ PFX**: הממשק
  לא מניח PFX.
- Developer ID מאפשר Hardened Runtime, Secure Timestamp, `xcrun notarytool`,
  Stapling ו-`spctl`. גיבובים ו-Attestations מחושבים **אחרי** Stapling.
- אין נסיגה שקטה לחתימה עצמאית אם הספק המוכר לא זמין: גרסה שהוגדרה כמחייבת חתימה
  מוכרת נכשלת.
- ביטול תעודה שנפגעה והחלפת מפתח ההפצה: [`incident-response.md`](incident-response.md).
