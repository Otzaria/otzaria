# פעולות שנדרשות מבעל הארגון (OWNER-ACTIONS)

הקמת תשתית החתימה הרשמית דורשת הרשאות ניהול. ברירת המחדל של השער היא `report`. שחרור
ניסיון נשאר טיוטה כשבוחרים `draft_only`; תהליך בנייה או חתימה שכבר הופעל עדיין חייב להצליח.

> מפתחות production נוצרים **על מחשב אמין, מנותק ככל האפשר, על ידך** — לא בתוך CI, לא בסשן של כלי AI.

## 0. מיזוג ה-PRs (בסדר הזה, כל אחד אחרי אישור ההקודם)

חמשת ה-PRs מוערמים. לכל PR מבצעים rebase על `dev` העדכני ואז ממזגים ב-merge commit.
ל-PR הבא מעבירים רק את ה-commits שמעל קצה הענף המקורי של ה-PR הקודם:

```bash
# אחרי שמוזג PR n לתוך dev (דוגמה אחרי PR 1):
git fetch upstream
git rebase --onto upstream/dev <קצה-PR-1-לפני-rebase> feat/signing-2-native-signing
git push --force-with-lease origin feat/signing-2-native-signing
# ואז לשנות את בסיס ה-PR ל-dev (או GitHub עושה זאת אוטומטית אחרי המיזוג)
```
סדר: #6247 (תשתית) ← #6248 (חתימה טבעית) ← #6253 (מניפסטים + Attestations) ← #6255 (עדכונים באפליקציה) ← #6256 (אכיפה).
אחרי מיזוג PR 2 ו-3 כדאי להריץ ידנית `signing_native_smoke.yml` ו-`signing_real_artifacts_smoke.yml` (workflow_dispatch).

## 1. טקס המפתחות (פעם אחת)

על המחשב האמין, בתיקיות יעד **חדשות מחוץ לכל ריפו**, עם קובצי סיסמה חזקים (שורה אחת) שתשמור גם בגיבוי מוצפן:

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

## 3. GitHub Environment וסודות (הרשאות admin)

```bash
bash tool/signing/scripts/setup_github_environment.sh --reviewer <login-שלך> [--reviewer <login-נוסף>]
WINDOWS_PASSWORD_FILE=C:/secure/pw-win.txt MACOS_PASSWORD_FILE=~/pw-mac.txt \
RPM_PASSPHRASE_FILE=~/pp-rpm.txt RELEASE_PASSPHRASE_FILE=~/pp-release.txt \
bash tool/signing/scripts/set_signing_secrets.sh --windows D:/otzaria-keys/windows --macos ~/otzaria-keys/macos \
    --rpm ~/otzaria-keys/rpm --release ~/otzaria-keys/release
```
(שתי הפקודות תומכות ב-`--dry-run`. הסקריפט מסרב לסט מפתחות שאינו production.)

לאחר יצירת הסביבה והעלאת הסודות, מגדירים Repository variable בשם
`SIGNING_USE_PRODUCTION_ENVIRONMENT` עם הערך `true`. ה-workflow ישתמש ב-`production-signing` בהרצת
שחרור מורשית בריפו הרשמי, לרבות `bump_version` ו-`prepare_release` שקוראים את זמינות הסודות,
וה-jobs שחותמים בפועל. אחרי אימות הזמינות מהסביבה, מסירים את עותקי הסודות ברמת המאגר אם היו כאלה.

משתני Repository לבדיקות בפורק הם `SIGNING_ENVIRONMENT`, `SIGNING_TEST_FINGERPRINTS_*` ו-`ATTESTATIONS`.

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

## 9. אתר ופרסום

* העתק את `docs/security/website-security-page.md` לעמוד `https://otzaria.org/security` (ריפו `Otzaria_Website`, PR נפרד) והוסף
  את הטביעות האמיתיות. פרסם את המפתחות הציבוריים גם שם.
* הפורום/ימות המשיח: ההודעות הרשמיות נשלחות רק על ידי `announce_release` אחרי שהשער עבר; לא שונה.

## 10. אופציונלי: ניסוי מלא בפורק שלך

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

## רשימת בדיקה מרוכזת

- [ ] 0 מיזוג PRs 1–5 בסדר
- [ ] 1 טקס מפתחות + גיבוי אופליין של ראשי + ביטול
- [ ] 2 `add_keyring_entry` + `pin_release_key` + PR
- [ ] 3 Environment + סודות + `SIGNING_USE_PRODUCTION_ENVIRONMENT`
- [ ] 4 CODEOWNERS
- [ ] 5 הגנות ענף/תגיות
- [ ] 6 שחרור ניסיון ב-`report`, קריאת האזהרות
- [ ] 7 אישור טביעת Android
- [ ] 8 `enforce`
- [ ] 9 עמוד האתר
