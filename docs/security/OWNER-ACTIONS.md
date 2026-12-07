# פעולות שנדרשות מבעל הארגון (OWNER-ACTIONS)

חמשת ה-PRs של תשתית החתימה (`#6247`, `#6248`, `#6253`, `#6255`, `#6256`) **כבר מוזגו** ל-`dev`; אין מה למזג ואין restack.
כל מה שאפשר להכין בקוד הוכן ונבדק עם מפתחות test. כאן נשארו **רק** פעולות שדורשות הרשאת מנהל, גישה אנושית למפתחות, או החלטה שלך.

* **אין** כאן עריכת קובצי YAML.
* **אין** שום מצב שבו מבקשים ממך לעצור הרצה ידנית. מסלול הבדיקה (`signing_validation`) אינו יכול לפרסם (נחסם בתנאי ה-workflow
  ובקוד הפרסום עצמו), `draft_only` משאיר טיוטה, והשחרור הרשמי עובר בשער לפני כל פרסום.

> מפתחות production נוצרים **על מחשב אמין, מנותק ככל האפשר, על ידך** — לא בתוך CI, לא בסשן של כלי AI.

## 1. בדיקת חתימה אחת בריפו הרשמי (אופציונלי, דורש הרשאת הרצה)

Actions → "Build, Release and Announce" → Run workflow: `signing_validation` מסומן, **`create_release` ו-`announce_release` כבויים**,
כל הבניות דלוקות, `new_version` ריק. זה בונה, חותם במפתחות test שנוצרים בריצה, יוצר Attestations אמיתיים ומריץ את השער על
טיוטה זמנית שנמחקת בסוף. אינו מפרסם, אינו יוצר תג, אינו דוחף commit, אינו מפעיל חנויות, פורום או ימות המשיח.
(בנוסף: `signing_e2e_validation.yml` — הוכחה קלה על טיוטה זמנית, כולל בדיקה לא-מקוונת מ-bundles מיוצאים.)

**מגבלה ידועה (אינדקס הספרייה):** משימת `build_library_assets` דורשת אינדקס חיפוש מוכן (`SeforimLibrary`) לגרסת הספרייה שנארזת. אם לגרסה האחרונה אין אינדקס תואם לסכמת המנוע,
ריצת בדיקה (`signing_validation`) אורזת קובץ **placeholder מסומן במפורש** במקום אינדקס (הוא אינו אינדקס חיפוש, והריצה מוצהרת ככזו באזהרה), כדי שהשער ובדיקות החתימה יעברו על הרצף המלא.
ריצה רשמית לעולם אינה עושה זאת: היא נכשלת עד שמריצים את `build-library-index.yml` ב-`Otzaria/SeforimLibrary` עם `release_tag` ו-`otzaria_ref` שבהודעת השגיאה.
בריצת בדיקה אפשר לנעוץ גרסת ספרייה אחרת בקלט `library_tag` (נדחה בכל ריצה שאינה `signing_validation`; הפורמט והקיום נבדקים מול ה-API).
`library-release-sync.yml` (רענון מטא-דאטה של הספרייה) מקבל Attestation לכל קובץ שהועלה, ורץ תמיד בהקשר production.

## 2. טקס המפתחות (פעם אחת)

על המחשב האמין, בתיקיות יעד **חדשות מחוץ לכל ריפו**, עם קובצי סיסמה חזקים (שורה אחת) שתשמור גם בגיבוי מוצפן:

```bash
bash tool/signing/scripts/new_openpgp_keys.sh --production --passphrase-file ~/pp-release.txt --out ~/otzaria-keys/release
bash tool/signing/scripts/new_openpgp_keys.sh --production --purpose linux-rpm --passphrase-file ~/pp-rpm.txt --out ~/otzaria-keys/rpm
bash tool/signing/scripts/new_macos_identity.sh --production --password-file ~/pw-mac.txt --out ~/otzaria-keys/macos
pwsh tool/signing/scripts/new_windows_certificate.ps1 -Production -PasswordFile C:\secure\pw-win.txt -OutDir D:\otzaria-keys\windows
```
* **במדיה מוצפנת ונפרדת, לא ב-GitHub:** `primary-key.secret.asc` (שני המפתחות) ו-`revocation-certificate.asc` — בנפרד זה מזה.
* ל-GitHub **רק** `release-signing-subkey.secret.asc` ו-PFX/P12 (שלב 4). אחרי ההעלאה למחוק את קובצי ה-base64.

## 3. פרסום החלק הציבורי בריפו (PR קטן)

```bash
python3 tool/signing/scripts/add_keyring_entry.py ~/otzaria-keys/release/keyring-entry.json \
    --public-file ~/otzaria-keys/release/otzaria-release-signing-key.asc
python3 tool/signing/scripts/add_keyring_entry.py ~/otzaria-keys/rpm/keyring-entry.json \
    --public-file ~/otzaria-keys/rpm/otzaria-linux-rpm-signing-key.asc
python3 tool/signing/scripts/add_keyring_entry.py ~/otzaria-keys/macos/keyring-entry.json \
    --public-file ~/otzaria-keys/macos/otzaria-macos-signing.crt.pem
python3 tool/signing/scripts/add_keyring_entry.py D:\otzaria-keys\windows\keyring-entry.json \
    --public-file D:\otzaria-keys\windows\otzaria-windows-signing.cer
python3 tool/signing/scripts/pin_release_key.py          # מקבע את טביעת מפתח ההפצה באפליקציה
```
* בדוק ש-`keyring.json` מכיל `purpose: release-manifest` (ההפצה), `linux-rpm`, `windows`, `macos` ושה-`environment` הוא `production`.
* `add_keyring_entry.py` מעלה את `keyringVersion` לבד (הגנת rollback; ה-CI מסרב לשינוי בלי העלאה).
* **הקובץ המקובע באפליקציה הוא ההפעלה של אימות העדכונים:** מרגע שנכנס לשם מפתח, גרסה בלי חתימה תקפה לא תותקן אצל המשתמשים
  (`update-verification.md`: סדר ההפעלה והגשר). `pin_release_key.py` מסרב להסיר את מפתח האמון האחרון; החלפת מפתח נעשית לפי
  [`certificate-migration.md`](certificate-migration.md).

## 4. הגדרות GitHub (הרשאת admin) — בלי עריכת קבצים

```bash
python tool/signing/scripts/configure_repository.py plan   --no-reviewers     # קריאה בלבד: מה ישתנה
python tool/signing/scripts/configure_repository.py apply  --no-reviewers     # אידמפוטנטי; אפשר להריץ שוב אחרי כשל חלקי
WINDOWS_PASSWORD_FILE=... MACOS_PASSWORD_FILE=... RPM_PASSPHRASE_FILE=... RELEASE_PASSPHRASE_FILE=... \
bash tool/signing/scripts/set_signing_secrets.sh --windows <dir> --macos <dir> --rpm <dir> --release <dir>   # --dry-run זמין
python tool/signing/scripts/configure_repository.py apply  --no-reviewers     # שוב: מדליק את המתג רק אחרי שהסודות בסביבה
python tool/signing/scripts/configure_repository.py verify --no-reviewers                 # חייב להסתיים ב-VERIFIED
```
הכלי מגדיר את `production-signing` לענף `dev` בלבד ומסיר הרשאות פריסה מענפים ותגים אחרים.
`--no-reviewers` בוחר חתימה אוטומטית. הוא גם מגן על תגי השחרור מפני הזזה או מחיקה ומפעיל את
`SIGNING_USE_PRODUCTION_ENVIRONMENT` אחרי שווידא את הגבלת הענף ואת קיום הסודות בסביבה.
הכלי בודק את הגדרת CODEOWNERS ואת הגנת הענף ומדווח על משתני בדיקה ישנים.

בשחרור רשמי מ־`dev` עבודות החתימה מקבלות את הסודות. גם רענון מטא־דאטה של שחרור חתום יכול
לחתום שוב בריצה מ־`dev`. רענון זה מחליף נכסים לאחר הפרסום, ולכן הקפאת הנכסים בכל המאגר
(`--enable-immutable-releases`) מיועדת רק למאגרים שהפסיקו להשתמש ברענון הזה. הניתוח, התכנון והמשך העבודה: [`library-sync-immutable.md`](library-sync-immutable.md). אם הוא כבר מופעל, הכלי מזהיר ואינו מכבה אותו בעצמו.
אחרי העברת הסודות ל-Environment: למחוק את עותקי ה-repository-level שלהם (סודות Android הקיימים אינם משתנים).

משתני Repository: **לא** מגדירים `SIGNING_ENVIRONMENT`/`SIGNING_TEST_FINGERPRINTS_*` (המצב נגזר מקלט ההרצה בלבד); `ATTESTATIONS=off` אינו נקרא בריפו הרשמי.

בהרצת שחרור עם מספר גרסה חדש (`new_version`), ה־workflow בודק מחדש מי הפעיל את הריצה ומוודא
שתוכן השינוי זהה לפלט של סקריפט הגרסה. הוא פותח PR זמני וממזג אותו לפי כללי ההגנה הרגילים של
`dev`, באמצעות `GITHUB_TOKEN`. נדרשת הרשאת GitHub Actions ליצור PR במאגר. לפני הבנייה נבדקים
הקומיט שממנו יצאה הריצה ותוכן המיזוג. שינוי מקביל ב־`dev` עוצר את השחרור. הענף הזמני נמחק אחרי הצלחה.
הרצה עם `new_version` ריק בונה מהקומיט שנבחר בלי ליצור PR.

## 5. אחריות על קוד החתימה

החשבונות `palmoni5` ו־`Y-PLONI` רשומים ב־[`.github/CODEOWNERS`](../../.github/CODEOWNERS).
כלל סקירת בעלי הקוד על `dev` מגן על שינוי ההגדרות והקוד. החתימה עצמה מתבצעת אוטומטית בכל הרצת שחרור.

## 6. Android (רק אתה יכול)

מפתח ה-Android **לא** מוחלף.
* **Play Console:** להעתיק את ה-SHA-256 של "App signing key certificate" ושל "Upload key certificate". אם שונה מ-`3F8F3260…74F3`, להוסיף ל-`keyring.json` רשומה עם `artifacts: ["play-app-signing"]` (הרשומה הקיימת אינה משתנה).
* **בדיקת עדכון עם מפתח הייצור:** להתקין את ה-APK הרשמי הקודם ועליו את החדש, בלי למחוק נתונים. הבדיקה עם מפתחות test ועם ה-APK הרשמי באמולטור בוצעה; חסרה רק חתימה בפועל במפתח הייצור, שאסור לכלי לגעת בו. בדיקה עם מפתח test **אינה** הוכחה לעדכון עם מפתח הייצור.
* לוודא את הטביעה הקיימת: `keytool -list -v -keystore otzaria-keystore.jks -alias <alias> | grep SHA256` חייבת להיות `3F:8F:32:60:…:74:F3`. אם שונה — לעצור: נקראה תעודה אחרת.

## 7. חתימה ואימות של שחרור רשמי

מדיניות הייצור היא `enforce`. מפעילים את **Build, Release and Announce** מהענף `dev` ובוחרים את ארבע הפלטפורמות ואת `create_release`.
הרשאת ההרצה נבדקת לפי מזהי החשבון הקבועים של `palmoni5` ו־`Y-PLONI`, כולל מי שביקש הרצה חוזרת.
השער מאמת חתימות, גיבובים, הצהרות מקור והוכחות לכל פלטפורמה. כל כשל נדרש עוצר את הפרסום.

לבדיקה עם מפתחות הייצור מפעילים גם `draft_only=true` ומשאירים את `new_version` ריק. גם הטיוטה עוברת את אותו שער.
לבדיקת הצינור במפתחות זמניים משתמשים ב־`signing_validation` לפי סעיף 1.

### המצבים (מופרדים בקוד)

| מצב | איך נכנסים אליו | מה מותר | מה אוכף |
|---|---|---|---|
| **ניסוי** (`signing_validation`) | הרצה ידנית עם `signing_validation=true` | בונה וחותם במפתחות test, מריץ את השער עם `--mode enforce`, מוחק את הטיוטה. **לעולם לא מפרסם**, בכל ערך של `policy.json` | `latest_release_policy.py` (`SIGNING_VALIDATION`, תג `signing-validation-*`, טיוטת prerelease) ותנאי ה-Workflow |
| **טיוטה** (`draft_only=true`) | הרצה ידנית עם מפתחות הייצור | עובר את השער המלא ונשאר טיוטה; שלב הפרסום אינו רץ | תנאי שלב הפרסום (`!inputs.draft_only`) |
| **פרסום רשמי** (`policy.json` = `enforce`) | PR של שורה אחת באישור CODEOWNERS | פרסום רגיל; השער חוסם בכל ממצא | `require_enforced_gate` ב-`tool/release/latest_release_policy.py` + השער |

אין מצב שבו מפרסמים כשהמדיניות אינה `enforce`: אם `policy.json` הוחזר ל-`report`, `latest_release_policy.py --publish` נכשל לפני כל שינוי ב-GitHub, ושום קלט, משתנה או
משתנה סביבה אינו עוקף זאת (חריג המעבר הוסר לגמרי). בשלב `report` מותר רק `draft_only` או `signing_validation`.

כללים: (1) קובץ מדיניות שאינו נקרא או אינו תקין חוסם פרסום (fail closed). (2) אי אפשר לפרסם גרסה לא מאומתת בטעות: או שהשער עבר תחת `enforce`, או שהפרסום נעצר.

**הפצה מלאה ו-Windows ARM64.** שחרור רשמי (המאגר הרשמי, `create_release`, ארבע הפלטפורמות) וכן `signing_validation` עם `validation_full_distribution=true` הם "הפצה מלאה":
`build_windows_arm64` חייב להיות מסומן, ו-job של ARM64 שדולג (לא התבקש, דולג בגלל תנאי, או דולג בגלל תלות שנכשלה) אינו הצלחה: הבדיקה המקדימה והשער נכשלים.
בנייה חלקית (פורק, או בלי `create_release`) ממשיכה לאפשר לדלג על ARM64 כשלא התבקש; job שהתבקש ודולג, נכשל או בוטל חוסם תמיד.

## 8. החלטות והמלצות

* **ביקורת חיצונית של `lib/update/signature/openpgp.dart`** לפני הפעלת האכיפה (הוא מימוש עצמי; תוצאות הבדיקות והחלופות: [`openpgp-audit.md`](openpgp-audit.md)).
* **macOS:** בלי Apple Developer ID המסלול הוא `self_signed` (זהות otzaria.org מ-`new_macos_identity.sh`, כפי ש-`policy.json` קובע) + חתימת ההפצה (מניפסט חתום ו-Attestation). Gatekeeper חוסם אותה כמו ad-hoc (לא מוכרת, בלי notarization); היתרון הנמדד הוא designated requirement יציב בין גרסאות (`code-signing.md`). בלי הסוד `MACOS_SIGNING_P12_BASE64` ה-build חותם ad-hoc כמו קודם.
* **zstd.exe** נשאר ב-v1.5.7 המקובע; שדרוג הוא עדכון pin מכוון ב-`tool/signing/windows/components.json`.

## 9. אתר ופרסום

* להעתיק את `docs/security/website-security-page.md` ל-`https://otzaria.org/security` (ריפו `Otzaria_Website`, PR נפרד) עם הטביעות האמיתיות.
* ההודעות הרשמיות נשלחות רק על ידי `announce_release` אחרי שהשער עבר.

## 10. תעודה מוכרת בעתיד

ראה `certificate-migration.md`: ספק חדש ב-`tool/signing/providers/` (עד היום הוכח עם ספק מרוחק מדומה), טביעה חדשה ב-`keyring.json`, שינוי `provider` ב-`policy.json`.
בלי חזרה אוטומטית לחתימה חלשה יותר כשספק נכשל.

## רשימת בדיקה מרוכזת

- [ ] 1 (אופציונלי) הרצת `signing_validation` אחת בריפו הרשמי
- [ ] 2 טקס מפתחות + גיבוי אופליין של הראשי והביטול
- [ ] 3 `add_keyring_entry` + `pin_release_key` + PR
- [ ] 4 `configure_repository.py apply` + סודות + `apply` שוב + `verify`
- [ ] 5 CODEOWNERS + Require code owners
- [ ] 6 Android: Play Console + בדיקת עדכון עם מפתח הייצור
- [ ] 7 בדיקת שחרור בטיוטה במצב `enforce`
- [ ] 8 ביקורת חיצונית של openpgp.dart
- [ ] 9 עמוד האתר
