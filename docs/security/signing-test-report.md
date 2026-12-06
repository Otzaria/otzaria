# דוח בדיקות — חתימה דיגיטלית ואבטחת שרשרת ההפצה

תאריך: 29.11.2026. כל הבדיקות עם **מפתחות test שנוצרו בזמן הריצה** (`--test`), אף סוד production לא נוצר או
נגע בו. "✅ בוצע" = הורץ בפועל והתוצאה נבדקה; "⬜ לא בוצע" = לא הורץ, והסיבה כתובה. קישורי הריצות הם של
`Otzaria/otzaria` (PR #6247–#6256).

## 1. בדיקות אוטומטיות

| בדיקה | היקף | תוצאה | איפה |
|---|---|---|---|
| unit tests של כלי החתימה (Python) | 205 בדיקות: ספקים, policy, keyring, secret guard, סקריפטי מפתחות ובעלי הארגון, שער ההפצה, lint | ✅ `Ran 205 tests … OK (skipped=1)` מקומי; ✅ ירוק ב-CI על Linux, Windows, macOS | `Signing Guard` |
| unit tests של האימות באפליקציה (Dart) | 50 חדשות (44 מאמת/מאמת-שחרור + 6 הורדה) + הקיימות של עדכונים | ✅ `+50: All tests passed!`; ✅ `116` יחד עם הקיימות; `flutter analyze` נקי | `flutter test test/update/...` |
| מבנה ה-workflow | סדר שלבים, הרשאות, SHA של attest, בלי `continue-on-error` על חתימה, סודות רק ב-env | ✅ | `test_workflow_wiring.py` |
| lint אבטחה ל-59 workflows | סודות, הזרקה, `pull_request_target`, נתיבי מפתחות | ✅ 0 ממצאים | `lint_workflows.py` |

## 2. בדיקות אמיתיות על runners (smoke עם מפתחות test)

| מערכת | מה בוצע | תוצאה |
|---|---|---|
| Windows x64 (`windows-latest`) | יצירת תעודה, ייבוא לחנות זמנית, חתימת עץ (SignTool + חותמת זמן RFC 3161), אימות לפי טביעה, **Inno Setup אמיתי עם `SignTool` + `SignedUninstaller`**, התקנה שקטה ואימות ה-uninstaller החתום, בנייה בלי חתימה זהה להיום | ✅ |
| Windows ARM64 (`windows-11-arm`) | אותו דבר, SignTool ו-Inno ב-ARM64 | ✅ |
| Windows — **`installer/otzaria.iss` האמיתי** | קומפילציה עם `/DSignInstaller` (+`/DAppArch=arm64`) מול תיקיית Release עם קבצי fixture חתומים וה-art המקובע: `Successfully signed otzaria-0.9.98-windows.exe` ואימות החתימה | ✅ x64 + ARM64 |
| Windows — **עץ התקנה אמיתי** של 0.9.98.3 | 39 קובצי PE: 26 נחתמו, 12 חתימות ספק נשמרו, `flutter_windows.dll` הוחרג; אימות מלא עם אמון זמני; `otzaria.exe` החתום עולה | ✅ |
| macOS | fixture universal (arm64+x86_64) עם framework, dylib, כלי עזר: חתימה מבפנים החוצה, אימות לכל אובייקט, entitlements, DMG, מסלול ad-hoc, שלילי | ✅ |
| macOS — **app אמיתי** של 0.9.98.3 | 50 קובצי Mach-O, 39 אובייקטי קוד: מסלול ad-hoc, זהות עצמאית, entitlements נשמרים, חתימה שורדת zip של עדכון, שינוי בית אחד נדחה | ✅ |
| Linux RPM (bookworm x64 + arm64 — קונטיינר בנייה, ו-Ubuntu) | `rpmsign` עם תת-מפתח בלבד, אימות מול rpmdb זמני, שלילי; **RPM אמיתי** של 0.9.98.3 נחתם, רשימת הקבצים זהה | ✅ ×3 + אמיתי |
| Android (apksigner 37) | APK בדיקה: קבלה, מפתח אחר, לא חתום, v1 בלבד, שינוי תוכן, מפתח test ב-production, חבילת FULL | ✅ |
| Android — **APK אמיתי** שפורסם | אומת מול ה-keyring בלי שום טביעת test (production); ו"מפתח אחר מורשה" נדחה | ✅ |

## 3. בדיקות שליליות (מה שחייב להיכשל — וכשל)

| תרחיש | תוצאה בפועל | איפה |
|---|---|---|
| שינוי בית בקובץ חתום: EXE / DLL / dylib / APK / RPM / app | נדחה | smoke + unit |
| שינוי `SHA256SUMS` | חתימה לא מתאימה | `test_release_signing`, Dart |
| מחיקת חתימה (`SHA256SUMS.asc`, `.json.asc`) | כשל/חסימה — באפליקציה "לא חתום", בשער "קובץ חסר" | Dart, `test_release_gate` |
| מפתח ציבורי מזויף מצורף לגרסה | לא עובר מול הטביעה המקובעת | Dart, Python |
| חתימה במפתח לא מורשה / חתימה של מתקיף על אותם בתים | נדחה | Python, Dart |
| גיבוב חלש (SHA-1) עם המפתח הנכון | נדחה | Dart |
| תת-מפתח מבוטל; מפתח שפג תוקפו; חתימה מהעתיד | נדחה | Dart |
| גרסה ישנה חתומה שמוגשת תחת תג חדש (Replay) | `wrongRelease` | Dart |
| Attestation חסר, כשל אימות, נתוני ריצה אחרים בתעודה או נכסים חסרים | חסימה | `test_release_gate`, עם דימוי של פלט GitHub CLI |
| נכס נוסף בטיוטה שלא דווח / digest שלא תואם ל-GitHub | חסימה | `test_release_gate` |
| ריצה רשמית מענף שאינו dev/main/תג, או בלי סודות | חסימה ב-`enforce` | `test_release_gate` |
| מפתח חסר ב-GitHub; ספק חתימה כושל | אין נסיגה שקטה: `no authorized … key`, `SigningError` | smoke + unit |
| ניסיון PR לגשת לסוד production | אין גישה: ה-workflow של ההפצה רץ רק ב-`workflow_dispatch`; lint חוסם סודות ב-workflow שרץ ל-PR | `lint_workflows` |
| אימות ללא אינטרנט | `cli.py verify` על תיקייה מקומית + המפתח הציבורי המקובע | `test_release_signing` |

## 4. תאימות לאחור

* שמות נכסי ה-Release, המניפסט `otzaria-release-manifest.json` ופורמטו: לא שונו (מקבל `.asc` בלבד).
* בנייה ללא סודות זהה להיום (נבדק: ISCC ללא חתימה → מתקין לא חתום כרגיל; macOS ad-hoc כמו קודם).
* `kTrustedReleaseKeyFingerprints` ריק: אימות העדכונים "לא מוגדר" ולא חוסם אף משתמש עד טקס המפתחות.
* בדיקת הגרסאות הקיימות של העדכונים (`my_update_widget_test`, דיפרנציאלי, ZIP נייד): ✅ עוברות.

## 5. מה לא בוצע או לא הושלם — ומגבלות

| פריט | סטטוס | סיבה / מה נדרש |
|---|---|---|
| `installer/download_assistant.iss` ב-CI | ⚠️ **אינו מתקמפל בסביבת ה-smoke גם בלי חתימה** (`Error on line 545 … Syntax error`, סביב `ZmanenuSize: TInt64Array`) — ממצא קיים בענף `dev`, לא קשור לחתימה. בבדיקה זו מופיעה אזהרה; החתימה של המסייע מכוסה ב-Inno הכללי ובאותו בלוק כמו `otzaria.iss`. **כדאי לבדוק למה בניית המסייע ב-`build_windows` (שהיא `continue-on-error`) נכשלת** | `signing_native_smoke.yml` |
| **שחרור מלא אמיתי** (`build-and-announce` עם חתימה ו-Attestations) | ⬜ לא בוצע | אין הרשאת הרצה בריפו הרשמי; Actions מושבת בפורק ("Actions has been disabled for this repository"). המנגנון נבדק ברכיבים (smoke על תוצרים אמיתיים) ולא כשחרור שלם |
| GitHub Artifact Attestations של אוצריא | ⬜ לא נוצרו | GitHub CLI אימת מקומית fixture חתום מתוך `cli/cli` ודחה שינוי בתוצר. שחרור טיוטה עדיין נדרש כדי לבדוק את הזרימה בריפו של אוצריא (OWNER-ACTIONS שלב 6) |
| התקנה/הסרה של FULL (2.6GB) ושל מתקין ARM64 אמיתי | ⬜ | נבדק Inno אמיתי עם `SignedUninstaller` על מתקין קטן; ה-iss המלא מכיל אותו בלוק |
| macOS: Gatekeeper אמיתי על מחשב משתמש | ⚠️ (סעיף 7) | נמדד על runners של GitHub (arm64 ו-Intel) אחרי quarantine מדומה; ההודעה שרואה משתמש ועקיפות GUI לא נבדקו. תעודה עצמאית אינה מוכרת ל-Gatekeeper (כמו ad-hoc) |
| Linux: התקנת DEB/RPM בפועל על הפצות, עדכון אטומי | ✅ (סעיף 7) | Fedora, Ubuntu, Debian על x86_64 ו-aarch64; החלפה אטומית וגלגול לאחור |
| Android: התקנת עדכון מעל גרסה רשמית על אמולטור/מכשיר | ⚠️ (סעיף 7) | אמולטור (API 34) עם מפתחות test בלבד: אותו מפתח שומר נתונים, מפתח אחר נדחה. **אינו הוכחה לעדכון במפתח הייצור**; מכשיר פיזי לא נבדק |
| מסייעי הורדה (Inno / C / Swift) | ⚠️ ללא אימות חתימת OpenPGP | אין להם ספריית OpenPGP; מתועד ב-`update-verification.md` |
| MSIX / App Store / Google Play (חנויות) | ⬜ לא שונו | החנות חותמת בעצמה; מחוץ להיקף |
| ביצועי build מלאים לפני/אחרי | ⬜ | ראה `performance-report.md` — מדידות רכיבים, לא שחרור שלם |

## 6. ממצאים שנמצאו תוך כדי הבדיקות (ותוקנו)

* סיסמת test של זהות macOS נשמרה עם `CR` ב-Windows (openssl) — נתפס בריצת CI אמיתית.
* פלט `rpmkeys` שונה בין 4.18 (`key ID`) ל-4.19 (`key fingerprint`); `rpmsign` צריך את המאקרו המובנה + `_gpg_sign_cmd_extra_args`.
* `apksigner` 37 מדפיס `V3.0 Signer:` ולא `Signer #1`; דורש `AndroidManifest.xml`.
* `$LASTEXITCODE` הוא `$null` כשלא רץ פקודה נייטיבית, ו-`$null -ne 0` נכון — כל סקריפט אימות ב-PowerShell מסתיים ב-`exit 0` מפורש.
* `Start-Process -Wait` על מתקין ממתין גם לאפליקציה שהוא משגר — נתקע; הוחלף ב-`WaitForExit`.
* אמון זמני ב-Keychain של macOS ב-GUI נתקע ללא הגבלה; הוחלף בבדיקה ישירה ובאמון לא אינטראקטיבי (sudo) רק על runner.
* CRLF ב-checkout של Windows שבר חתימות על fixtures טקסטואליים — `.gitattributes -text` (נתפס מקומית אחרי rebase; היה שובר גם את בדיקות ה-Dart ב-CI של Windows).
* `flutter analyze` ב-CI כשל על `curly_braces_in_flow_control_structures` ב-21 מקומות אחרי `dart format` — תוקן; הניתוח המקומי הורץ לפני הפורמט. (ריצת `Analyze` אחת נוספת נכשלה ב-`Running build hooks failed` — תקלת תשתית קיימת, ראו שרשור ה-CI.)
* `mapfile` אינו קיים ב-bash 3.2 של macOS — הוחלף בלולאת `while read` בשלב ה-macOS ובפעולת ה-attest.
* ביטוי splat של מחרוזת בודדת ב-PowerShell פוצל לתווים (`@archArgs`) — בדיקה בלבד, נתפס ב-ARM64.
* `bump_version` דוחף commit לפני הבנייה: ה-Attestation נושא את `GITHUB_SHA` ולא את מה שנבנה — נרשמים שניהם והשער בודק שההפרש הוא קובצי גרסה בלבד.

## 7. סבב האיחוד של PR 6, אזור ה-Native (29.11.2026, מאגר הניסוי, מפתחות test בלבד)

ההתאמה המלאה מול `upstream/dev`: [`reconciliation/native.md`](reconciliation/native.md). הריצות (ענפי `pr6-native-*` של `mmichaelush/otzaria-signing-validation`):

| Workflow | תוצאה | ריצה |
|---|---|---|
| Signing Native Smoke | ✅ | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285609904 |
| Signing Real Artifacts Smoke | ✅ | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285615209 |
| Signing Install Windows (x64 + ARM64) | ✅ | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285620253 |
| Signing Install macOS (arm64 + Intel) | ✅ | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285626189 |
| Signing Linux Install (ריצה ראשונה: `git` חסר בקונטיינר Fedora, הכשיל את הבדיקות; תוקן) | ❌ | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285631465 |
| Signing Linux Install (אחרי התיקון) | ✅ | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46286437778 |
| Signing Linux Install על חבילות שנבנו מ-`upstream/dev` (RPM שמראה את הפגמים ותיקון הסינון, DEB תקין, FULL) | ✅ | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46287981514 |
| Signing Android Verify | ✅ | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285641557 |

הבדיקות המקומיות של האזור (Python, מ-`tool/`): ראו סעיף "בדיקות מקומיות" ב-`reconciliation/native.md`.

