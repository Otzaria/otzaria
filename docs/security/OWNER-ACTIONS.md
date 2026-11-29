# פעולות שנדרשות מבעל הארגון (OWNER-ACTIONS)

כל מה שאפשר להכין בקוד הוכן ונבדק עם מפתחות test. מה שנשאר כאן דורש **הרשאות ניהול** או **החלטה
שלך** ולכן לא בוצע ולא יבוצע בלי אישור מפורש. הסדר חשוב. אפשר לבצע כל סעיף בנפרד; שום דבר מהם
אינו שובר את הבנייה הקיימת (עד שלב 8 כל המנגנונים עובדים במצב `report` או מושבתים בלי סודות).

> מפתחות production נוצרים **על מחשב אמין, מנותק ככל האפשר, על ידך** — לא בתוך CI, לא בסשן של כלי AI.

## 0. מיזוג ה-PRs (בסדר הזה, כל אחד אחרי אישור ההקודם)

חמשת ה-PRs מוערמים. מיזג **Squash** של PR n משנה את ה-commits ולכן ה-PR הבא צריך rebase:

```bash
# אחרי שמוזג PR n לתוך dev (דוגמה אחרי PR 1):
git fetch upstream
git rebase --onto upstream/dev <הקומיט האחרון של PR 1 בענף> feat/signing-2-native-signing
git push --force-with-lease origin feat/signing-2-native-signing
# ואז לשנות את בסיס ה-PR ל-dev (או GitHub עושה זאת אוטומטית אחרי המיזוג)
```
סדר: #6247 (תשתית) ← #6248 (חתימה טבעית) ← #6253 (מניפסטים + Attestations) ← #6255 (עדכונים באפליקציה) ← #6256 (אכיפה).
אחרי מיזוג PR 2 ו-3 כדאי להריץ ידנית `signing_native_smoke.yml` ו-`signing_real_artifacts_smoke.yml` (workflow_dispatch).

## 1. טקס המפתחות (פעם אחת)

על המחשב האמין, בתיקייה **מחוץ** לכל ריפו, עם קובצי סיסמה חזקים (שורה אחת) שתשמור גם בגיבוי מוצפן:

```bash
# מפתח ההפצה (OpenPGP): מפתח ראשי certify-only + תת-מפתח חתימה + תעודת ביטול
bash tool/signing/scripts/new_openpgp_keys.sh --production --passphrase-file ~/pp-release.txt --out ~/otzaria-keys/release
# מפתח חבילות RPM (נפרד!)
bash tool/signing/scripts/new_openpgp_keys.sh --production --purpose linux-rpm --passphrase-file ~/pp-rpm.txt --out ~/otzaria-keys/rpm
# macOS (זהות מקומית)
bash tool/signing/scripts/new_macos_identity.sh --production --password-file ~/pw-mac.txt --out ~/otzaria-keys/macos
# Windows (PowerShell, במחשב Windows)
pwsh tool/signing/scripts/new_windows_certificate.ps1 -Production -PasswordFile C:\secure\pw-win.txt -OutDir D:\otzaria-keys\windows
```
* **במדיה מוצפנת ונפרדת, לא ב-GitHub:** `primary-key.secret.asc` (שני המפתחות) ו-`revocation-certificate.asc` — בנפרד זה מזה.
* להעביר ל-GitHub **רק** את `release-signing-subkey.secret.asc` ואת ה-PFX/P12 (שלב 3). אחרי ההעלאה למחוק את קובצי ה-base64 מהמחשב.
* לשמור את `fingerprints.txt` ואת `keyring-entry.json` של כל סט.

## 2. פרסום החלק הציבורי בריפו (PR קטן נוסף)

```bash
python3 tool/signing/scripts/add_keyring_entry.py ~/otzaria-keys/release/keyring-entry.json \
    --public-file ~/otzaria-keys/release/otzaria-release-signing-key.asc
python3 tool/signing/scripts/add_keyring_entry.py ~/otzaria-keys/rpm/keyring-entry.json \
    --public-file ~/otzaria-keys/rpm/otzaria-release-signing-key.asc   # שנה שם קובץ לפני כדי לא לדרוס (למשל otzaria-rpm-signing-key.asc)
python3 tool/signing/scripts/add_keyring_entry.py ~/otzaria-keys/macos/keyring-entry.json \
    --public-file ~/otzaria-keys/macos/otzaria-macos-signing.crt.pem
python3 tool/signing/scripts/add_keyring_entry.py D:\otzaria-keys\windows\keyring-entry.json \
    --public-file D:\otzaria-keys\windows\otzaria-windows-signing.cer
python3 tool/signing/scripts/pin_release_key.py          # מקבע את טביעת מפתח ההפצה באפליקציה
```
בדוק ש-`keyring.json` מכיל `purpose: release-manifest` (ההפצה), `linux-rpm` (ה-RPM), `windows`, `macos` ושה-`environment`
הוא `production`. **הקובץ המקובע באפליקציה הוא ההפעלה
של אימות העדכונים** — מרגע שנכנס לשם מפתח, גרסה בלי חתימה תקפה לא תותקן אצל המשתמשים (ראה `update-verification.md`).

## 3. GitHub Environment וסודות (הרשאות admin)

```bash
bash tool/signing/scripts/setup_github_environment.sh --reviewer <login-שלך> [--reviewer <login-נוסף>]
WINDOWS_PASSWORD_FILE=C:/secure/pw-win.txt MACOS_PASSWORD_FILE=~/pw-mac.txt \
RPM_PASSPHRASE_FILE=~/pp-rpm.txt RELEASE_PASSPHRASE_FILE=~/pp-release.txt \
bash tool/signing/scripts/set_signing_secrets.sh --windows D:/otzaria-keys/windows --macos ~/otzaria-keys/macos \
    --rpm ~/otzaria-keys/rpm --release ~/otzaria-keys/release
```
(שתי הפקודות תומכות ב-`--dry-run`. הסקריפט מסרב לסט מפתחות שאינו production.)

ה-jobs של החתימה מוכנים לעבוד גם מול Environment: כדי שיעברו אישור מאשרים לפני שימוש במפתחות, מוסיפים
לכל job שמשתמש בסודות (`build_windows`, `build_windows_arm64`, `build_windows_installer`, `build_macos`, `build_linux`,
`create_release`) את השורה:
```yaml
    environment: ${{ github.event_name == 'workflow_dispatch' && inputs.create_release && 'production-signing' || '' }}
```
(נבדק: ביטוי שמחזיר מחרוזת ריקה תקף ב-GitHub Actions והג'וב רץ בלי Environment.) אחרי שהסודות הועברו ל-Environment יש למחוק
את גרסאות ה-repository-level שלהם.

משתני Repository (לא סודיים) — **לא** מגדירים ב-production: `SIGNING_ENVIRONMENT`, `SIGNING_TEST_FINGERPRINTS_*`, `ATTESTATIONS`.

## 4. CODEOWNERS (המלצה — לא נוצר כי אין בריפו בעלי תפקידים מוגדרים)

בארגון קיים רק צוות `contributors`. מומלץ ליצור צוות מצומצם (למשל `release-security`) ולהוסיף `.github/CODEOWNERS`:
```
/tool/signing/                                @Otzaria/<צוות-או-משתמש>
/docs/security/                               @Otzaria/<צוות-או-משתמש>
/.github/workflows/build-and-announce.yml     @Otzaria/<צוות-או-משתמש>
/.github/workflows/signing_*.yml              @Otzaria/<צוות-או-משתמש>
/.github/actions/attest-release-record/       @Otzaria/<צוות-או-משתמש>
/lib/update/signature/                        @Otzaria/<צוות-או-משתמש>
/CODE_SIGNING_POLICY.md                       @Otzaria/<צוות-או-משתמש>
```
ובהגדרות הענף `dev`/`main`: Require review from Code Owners.

## 5. הגדרות נוספות מומלצות ב-GitHub

* Branch protection על `dev` ו-`main`: דרוש PR ו-checks `Signing Guard` / `Signing Native Smoke`.
* Actions → General → "Require approval for first-time contributors" ו-Fork PR workflows ללא סודות (ברירת המחדל).
* Tag protection / ruleset לתגי שחרור (`*`): רק admins יוצרים.
* ב-Actions → General: Workflow permissions = "Read repository contents" כברירת מחדל (ה-workflow מצהיר בעצמו).

## 6. ריצה ראשונה — במצב `report`

`tool/signing/policy.json` → `"enforcement": {"mode": "report"}` (כך נמסר). הרץ שחרור **ניסיון ידני** (`create_release=true`)
מענף `dev` והסתכל בלוג של שלב `Release verification gate` ושל `Check the signing policy for this run`:
* כל ההערות `::warning::` הן מה שהיה נחסם ב-`enforce`. תקן עד שאין.
* בדוק במיוחד את בדיקת ה-Attestations (השדות של ה-provenance שנבדקים מופיעים ב-`tool/signing/release/gate.py`,
  `_statement_problem`) — הם נבדקו מול מבנה SLSA המתועד ולא מול שחרור אמיתי של הריפו, כי הרצת שחרור אמיתית
  אינה אפשרית בפורק (Actions מושבת בו).
* אל תפרסם את הטיוטה הניסיונית כגרסה רשמית; מחק אותה.

## 7. אימות Android (קריאה בלבד)

מפתח ה-Android **לא** מוחלף. טביעת האצבע ב-`keyring.json` נקראה מ-APK שפורסמו (0.9.98.2 ו-0.9.98.3). אשר מול ה-keystore שלך:
```bash
keytool -list -v -keystore otzaria-keystore.jks -alias <alias> | grep "SHA256:"
```
הערך חייב להיות `3F:8F:32:60:…:74:F3`. אם שונה — עצור והתקשר אלי: זה אומר שנקראה תעודה אחרת.

## 8. הפעלת אכיפה

רק אחרי ששחרור ניסיון נקי: ב-`tool/signing/policy.json` לשנות `"mode": "report"` ל-`"enforce"` (PR של שורה אחת, באישור CODEOWNERS).
מאותו רגע: `policy-check` חוסם שחרור מענף לא מורשה או בלי סודות; ה-gate חוסם פרסום בכל כשל מהטבלה ב-`release-verification.md`.

## 9. אתר ופרסום

* העתק את `docs/security/website-security-page.md` לעמוד `https://otzaria.org/security` (ריפו `Otzaria_Website`, PR נפרד) והוסף
  את הטביעות האמיתיות. פרסם את המפתחות הציבוריים גם שם.
* הפורום/ימות המשיח: ההודעות הרשמיות נשלחות רק על ידי `announce_release` אחרי שהשער עבר; לא שונה.

## 10. אופציונלי: ניסוי מלא בפורק שלך

הפעל Actions בפורק (כרגע מושבת: "Actions has been disabled for this repository") ואז:
```bash
bash tool/signing/scripts/setup_fork_test_secrets.sh --repo <שם-המשתמש>/otzaria
```
הסקריפט מסרב לרוץ על `Otzaria/otzaria`, יוצר מפתחות test, מגדיר סודות ו-`SIGNING_ENVIRONMENT=test`. Attestations בפורק מוכיחים את המנגנון בלבד.

## 11. תעודה מוכרת בעתיד

ראה `certificate-migration.md`. בקצרה: ספק חדש ב-`tool/signing/providers/`, טביעה חדשה ב-`keyring.json`, שינוי `provider` ב-`policy.json`;
חתימת ההפצה (OpenPGP) ו-Attestations נשארים.

## רשימת בדיקה מרוכזת

- [ ] 0 מיזוג PRs 1–5 בסדר
- [ ] 1 טקס מפתחות + גיבוי אופליין של ראשי + ביטול
- [ ] 2 `add_keyring_entry` + `pin_release_key` + PR
- [ ] 3 Environment + סודות + שורת `environment:`
- [ ] 4 CODEOWNERS
- [ ] 5 הגנות ענף/תגיות
- [ ] 6 שחרור ניסיון ב-`report`, קריאת האזהרות
- [ ] 7 אישור טביעת Android
- [ ] 8 `enforce`
- [ ] 9 עמוד האתר
