# פעולות שנדרשות מבעל הארגון (OWNER-ACTIONS)

<<<<<<< upstream/dev
הקמת תשתית החתימה הרשמית דורשת הרשאות ניהול. ברירת המחדל של השער היא `report`. שחרור
ניסיון נשאר טיוטה כשבוחרים `draft_only`; תהליך בנייה או חתימה שכבר הופעל עדיין חייב להצליח.
=======
כל מה שאפשר להכין בקוד הוכן ונבדק עם מפתחות test. כאן נשארו **רק** פעולות שדורשות הרשאת מנהל, גישה אנושית למפתחות, או החלטה שלך.
**אין** כאן עריכת קובצי YAML, ואין עצירה ידנית של הרצה לפני פרסום: מסלול הבדיקה (`signing_validation`) אינו יכול לפרסם, והשחרור הרשמי עובר בשער לפני כל פרסום.
>>>>>>> f259ec1fc

> מפתחות production נוצרים **על מחשב אמין, מנותק ככל האפשר, על ידך** — לא בתוך CI, לא בסשן של כלי AI.

## 0. מיזוג ה-PRs (באישור שלך בלבד; לא בוצע)

<<<<<<< upstream/dev
חמשת ה-PRs מוערמים. לכל PR מבצעים rebase על `dev` העדכני ואז ממזגים ב-merge commit.
ל-PR הבא מעבירים רק את ה-commits שמעל קצה הענף המקורי של ה-PR הקודם:
=======
חמשת ה-PRs מוערמים (`#6247` ← `#6248` ← `#6253` ← `#6255` ← `#6256`). מיזוג **Squash** משנה commits, ולכן אחרי כל מיזוג מבצעים restack לשאר:
>>>>>>> f259ec1fc

```bash
git fetch upstream
<<<<<<< upstream/dev
git rebase --onto upstream/dev <קצה-PR-1-לפני-rebase> feat/signing-2-native-signing
git push --force-with-lease origin feat/signing-2-native-signing
# ואז לשנות את בסיס ה-PR ל-dev (או GitHub עושה זאת אוטומטית אחרי המיזוג)
=======
git rebase --onto upstream/dev <הקומיט האחרון של ה-PR שמוזג> feat/signing-<n+1>-...
git push --force-with-lease origin feat/signing-<n+1>-...
>>>>>>> f259ec1fc
```
(או מיזוג Rebase/Merge commit: אז אין restack). אחרי PR 2 ו-3 כדאי להריץ ידנית `signing_install_*.yml`, `signing_native_smoke.yml`, `signing_e2e_validation.yml`.
כל ה-PRs נבדקו על ענף עדכני של `upstream/dev` ללא התנגשויות.

## 1. הרצת בדיקת חתימה אחת בריפו הרשמי (דורש הרשאת הרצה)

<<<<<<< upstream/dev
על המחשב האמין, בתיקיות יעד **חדשות מחוץ לכל ריפו**, עם קובצי סיסמה חזקים (שורה אחת) שתשמור גם בגיבוי מוצפן:
=======
Actions → "Build, Release and Announce" → Run workflow: `signing_validation` מסומן, **`create_release` ו-`announce_release` כבויים**, כל הבניות דלוקות, `new_version` ריק.
זה בונה, חותם במפתחות test שנוצרים בריצה, יוצר Attestations אמיתיים ומריץ את השער על טיוטה זמנית שנמחקת בסוף. אינו מפרסם, אינו דוחף commit, אינו מפעיל חנויות או פורום.
(בנוסף: `signing_e2e_validation.yml` — הוכחה קלה על טיוטה זמנית.) זו גם הבדיקה ש-`build_linux` החדש (תיקון ה-RPM) עובר במערכת האמיתית.

## 2. טקס המפתחות (פעם אחת)

על המחשב האמין, בתיקייה **מחוץ** לכל ריפו, עם קובצי סיסמה חזקים (שורה אחת):
>>>>>>> f259ec1fc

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
<<<<<<< upstream/dev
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
בדוק ש-`keyring.json` מכיל `purpose: release-manifest` (ההפצה), `linux-rpm` (ה-RPM), `windows`, `macos` ושה-`environment`
הוא `production`. **הקובץ המקובע באפליקציה הוא ההפעלה
של אימות העדכונים** — מרגע שנכנס לשם מפתח, גרסה בלי חתימה תקפה לא תותקן אצל המשתמשים (ראה `update-verification.md`).
אחרי הקיבוע הראשון, `pin_release_key.py` ו־`--check` נכשלים כשאין מפתח הפצה תקף. מוסיפים לקובץ המפתחות
מפתח הפצה תקף כחלק מתהליך ההחלפה המתואר ב־[`certificate-migration.md`](certificate-migration.md).
=======
python tool/signing/scripts/add_keyring_entry.py ~/otzaria-keys/release/keyring-entry.json --public-file ~/otzaria-keys/release/otzaria-release-signing-key.asc
python tool/signing/scripts/add_keyring_entry.py ~/otzaria-keys/rpm/keyring-entry.json --public-file <קובץ-ציבורי-של-ה-RPM-בשם-ייחודי>
python tool/signing/scripts/add_keyring_entry.py ~/otzaria-keys/macos/keyring-entry.json --public-file ~/otzaria-keys/macos/otzaria-macos-signing.crt.pem
python tool/signing/scripts/add_keyring_entry.py D:\otzaria-keys\windows\keyring-entry.json --public-file D:\otzaria-keys\windows\otzaria-windows-signing.cer
python tool/signing/scripts/pin_release_key.py     # מקבע את טביעת מפתח ההפצה באפליקציה
```
`add_keyring_entry.py` מעלה את `keyringVersion` לבד (הגנת rollback; ה-CI מסרב לשינוי בלי העלאה). **מרגע שהטביעה מקובעת באפליקציה, עדכון בלי חתימה תקפה לא יותקן** (`update-verification.md`: סדר ההפעלה והגשר).
>>>>>>> f259ec1fc

## 4. הגדרות GitHub (הרשאת admin) — בלי עריכת קבצים

```bash
python tool/signing/scripts/configure_repository.py plan   --reviewer <login-שלך>     # קריאה בלבד: מה ישתנה
python tool/signing/scripts/configure_repository.py apply  --reviewer <login-שלך>     # אידמפוטנטי; אפשר להריץ שוב אחרי כשל חלקי
WINDOWS_PASSWORD_FILE=... MACOS_PASSWORD_FILE=... RPM_PASSPHRASE_FILE=... RELEASE_PASSPHRASE_FILE=... \
bash tool/signing/scripts/set_signing_secrets.sh --windows <dir> --macos <dir> --rpm <dir> --release <dir>   # --dry-run זמין
python tool/signing/scripts/configure_repository.py verify                                # חייב להסתיים ב-VERIFIED
```
יוצר/מעדכן: Environment `production-signing` (רק מ-`dev`/`main`/תגים; מאשר חובה אם ניתנו `--reviewer`), חוק תגים (אי אפשר להזיז/למחוק תג שפורסם), **Immutable releases**, ובודק שהסודות קיימים ושה-CODEOWNERS ומגן הענפים מוגדרים.
ה-workflow כבר מחובר ל-Environment (בשחרור רשמי בלבד) ולא דורש עריכה. אחרי העברת הסודות ל-Environment: למחוק את גרסאות ה-repository-level (סודות Android הקיימים אינם משתנים).
משתני Repository: **לא** מגדירים `SIGNING_ENVIRONMENT`/`SIGNING_TEST_FINGERPRINTS_*` (המצב נגזר מקלט ההרצה בלבד); `ATTESTATIONS=off` אינו נקרא בריפו הרשמי.

<<<<<<< upstream/dev
לאחר יצירת הסביבה והעלאת הסודות, מגדירים Repository variable בשם
`SIGNING_USE_PRODUCTION_ENVIRONMENT` עם הערך `true`. ה-workflow ישתמש ב-`production-signing` בהרצת
שחרור מורשית בריפו הרשמי, לרבות `bump_version` ו-`prepare_release` שקוראים את זמינות הסודות,
וה-jobs שחותמים בפועל. אחרי אימות הזמינות מהסביבה, מסירים את עותקי הסודות ברמת המאגר אם היו כאלה.

משתני Repository לבדיקות בפורק הם `SIGNING_ENVIRONMENT`, `SIGNING_TEST_FINGERPRINTS_*` ו-`ATTESTATIONS`.
=======
## 5. CODEOWNERS (נדרשים שמות; לא נוצר כי אין בריפו בעלי תפקידים מוגדרים)

התבנית: [`CODEOWNERS.proposed`](CODEOWNERS.proposed). ממלאים את הצוות/המשתמש, שומרים כ-`.github/CODEOWNERS`, ומפעילים בהגדרות `dev`/`main` "Require review from Code Owners".
`configure_repository.py verify` מדווח אם נתיב חסר.
>>>>>>> f259ec1fc

## 6. Android (רק אתה יכול)

* **Play Console:** להעתיק את ה-SHA-256 של "App signing key certificate" ושל "Upload key certificate". אם שונה מ-`3F8F3260…74F3`, להוסיף ל-`keyring.json` רשומה עם `artifacts: ["play-app-signing"]` (הרשומה הקיימת אינה משתנה).
* **בדיקת עדכון עם מפתח הייצור:** להתקין את ה-APK הרשמי הקודם ועליו את החדש, בלי למחוק נתונים (הבדיקה עם מפתחות test ועם ה-APK הרשמי באמולטור כבר בוצעה; חסרה רק חתימה בפועל במפתח הייצור, שאסור לי לגעת בו).
* לוודא את טביעת הקיימת: `keytool -list -v -keystore otzaria-keystore.jks -alias <alias> | grep SHA256` חייבת להיות `3F:8F:32:60:…:74:F3`.

## 7. שחרור ניסיון במצב `report`, ואז `enforce`

`tool/signing/policy.json` → `"mode": "report"` (כך נמסר). מבצעים שחרור **רשמי** ראשון מ-`dev`, קוראים את שלב `Release verification gate` (כל `::warning::` הוא מה שהיה נחסם ב-`enforce`), מתקנים, ואז PR של שורה אחת ל-`"enforce"`.
כללי "מי ומאיפה" (חתימה ב-production מענף לא מורשה, מפתח test בריפו הרשמי, החלפת נכס אחרי האימות) נחסמים כבר ב-`report`.

## 8. החלטות והמלצות

<<<<<<< upstream/dev
`tool/signing/policy.json` → `"enforcement": {"mode": "report"}`. הרץ שחרור **ניסיון ידני**
מענף `dev` עם `create_release=true` ו-`draft_only=true`. בדוק את הלוג של `Release verification gate`
ושל `Check the signing policy for this run`.

* כל ההערות `::warning::` הן מה שהיה נחסם ב-`enforce`. תקן עד שאין.
* בדוק שבוצע אימות Attestation על הרשומות מכל ה-jobs שהעלו נכסים. השער משתמש ב-`gh attestation verify`
  ובודק את זהות הריצה מתעודת החתימה. אימות זה עדיין דורש ריצת ניסיון בריפו הרשמי.
* הטיוטה נשארת ללא פרסום, הכרזה או שליחה לחנויות. מחק אותה אחרי הבדיקה.

## 7. אימות Android (קריאה בלבד)

מפתח ה-Android **לא** מוחלף. טביעת האצבע ב-`keyring.json` נקראה מ-APK שפורסמו (0.9.98.2 ו-0.9.98.3). אשר מול ה-keystore שלך:
```bash
keytool -list -v -keystore otzaria-keystore.jks -alias <alias> | grep "SHA256:"
```
הערך חייב להיות `3F:8F:32:60:…:74:F3`. אם שונה — עצור והתקשר אלי: זה אומר שנקראה תעודה אחרת.

## 8. הפעלת אכיפה

רק אחרי ששחרור ניסיון נקי: ב-`tool/signing/policy.json` לשנות `"mode": "report"` ל-`"enforce"` (PR של שורה אחת, באישור CODEOWNERS).
מאותו רגע: `policy-check` חוסם שחרור מענף לא מורשה או בלי סודות; ה-gate חוסם פרסום בכל כשל מהטבלה ב-`release-verification.md`.
=======
* **ביקורת חיצונית של `lib/update/signature/openpgp.dart`** לפני הפעלת האכיפה (הוא מימוש עצמי; תוצאות הבדיקות והחלופות: [`openpgp-audit.md`](openpgp-audit.md)).
* **macOS:** `libonnxruntime.dylib` באפליקציה הוא arm64 בלבד: ב-Mac עם Intel הוא לא ייטען (נמצא בבדיקת החתימה; מוצר, לא חתימה).
* **ה-RPM שפורסם אינו ניתן להתקנה ב-Fedora** (נמצא בבדיקת ההתקנה; תוקן בבנייה, `code-signing.md`).
* **`bundle_size_audit.yml`** מחפש נכס `app-release.apk` ואילו `build_android` מעלה `otzaria-android.apk`: ייכשל בשחרור הבא (לא קשור לחתימה).
* **zstd.exe** נשאר ב-v1.5.7 המקובע (כמו ב-0.9.98.3); שדרוג הוא עדכון pin מכוון ב-`tool/signing/windows/components.json`.
>>>>>>> f259ec1fc

## 9. אתר ופרסום

* להעתיק את `docs/security/website-security-page.md` ל-`https://otzaria.org/security` (ריפו `Otzaria_Website`, PR נפרד) עם הטביעות האמיתיות.
* ההודעות הרשמיות נשלחות רק על ידי `announce_release` אחרי שהשער עבר.

## 10. תעודה מוכרת בעתיד

<<<<<<< upstream/dev
הפעל Actions בפורק (כרגע מושבת: "Actions has been disabled for this repository") ואז:
```bash
bash tool/signing/scripts/setup_fork_test_secrets.sh --repo <שם-המשתמש>/otzaria \
  --public-key-out tool/signing/keys/otzaria-release-signing-key.asc
```
הסקריפט יוצר מפתחות test, מגדיר סודות ו-`SIGNING_ENVIRONMENT=test` ושומר את המפתח הציבורי ל-commit בענף הפורק.
הרץ עם `draft_only=true` מהענף `dev` של הפורק. ה-Attestations בפורק מזוהים עם ריפו הפורק.

## 11. תעודה מוכרת בעתיד

ראה `certificate-migration.md`. בקצרה: ספק חדש ב-`tool/signing/providers/`, טביעה חדשה ב-`keyring.json`, שינוי `provider` ב-`policy.json`;
חתימת ההפצה (OpenPGP) ו-Attestations נשארים.
=======
ראה `certificate-migration.md`: ספק חדש ב-`tool/signing/providers/` (עד היום הוכח עם ספק מרוחק מדומה), טביעה חדשה ב-`keyring.json`, שינוי `provider` ב-`policy.json`.
>>>>>>> f259ec1fc

## רשימת בדיקה מרוכזת

- [ ] 0 מיזוג PRs 1–5 בסדר
<<<<<<< upstream/dev
- [ ] 1 טקס מפתחות + גיבוי אופליין של ראשי + ביטול
- [ ] 2 `add_keyring_entry` + `pin_release_key` + PR
- [ ] 3 Environment + סודות + `SIGNING_USE_PRODUCTION_ENVIRONMENT`
- [ ] 4 CODEOWNERS
- [ ] 5 הגנות ענף/תגיות
- [ ] 6 שחרור ניסיון ב-`report`, קריאת האזהרות
- [ ] 7 אישור טביעת Android
- [ ] 8 `enforce`
=======
- [ ] 1 הרצת `signing_validation` אחת בריפו הרשמי
- [ ] 2 טקס מפתחות + גיבוי אופליין
- [ ] 3 `add_keyring_entry` + `pin_release_key` + PR
- [ ] 4 `configure_repository.py apply` + סודות + `verify`
- [ ] 5 CODEOWNERS + Require code owners
- [ ] 6 Android: Play Console + בדיקת עדכון עם מפתח הייצור
- [ ] 7 שחרור ראשון ב-`report`, אז `enforce`
- [ ] 8 ביקורת חיצונית של openpgp.dart
>>>>>>> f259ec1fc
- [ ] 9 עמוד האתר
