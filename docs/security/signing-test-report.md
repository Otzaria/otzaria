# דוח בדיקות — חתימה דיגיטלית ואבטחת שרשרת ההפצה

**מבנה המסמך:** "מצב נוכחי" (7.12.2026, ענף `fix/signing-7-followup`) ואחריו **היסטוריה**: דוח הבדיקות של 29.11.2026 וסבב האיחוד, כפי שנרשמו אז.
"✅ בוצע" = הורץ בפועל והתוצאה נבדקה; "⬜ לא בוצע" = לא הורץ, והסיבה כתובה. כל הבדיקות והריצות כאן הן עם **מפתחות test שנוצרו בזמן הריצה**; אף סוד production לא נגע בהן.

## מצב נוכחי (7.12.2026)

* מדיניות: `policy.json` הוא `enforce`; `keyring.json` (`keyringVersion` 5) כולל חמישה מפתחות production (Android, הפצה, RPM, macOS, Windows); ספק macOS הוא `self_signed`. לכן בדיקות שמדמות מצב `report` או keyring ריק אינן משקפות את המצב בייצור: הן מריצות קובץ מדיניות או keyring זמני בכוונה.
* השער: חוזה תוצרים לכל job, הצמדת זהות ה-Release (`id`, `tag_name`, `target_commitish`), מדיניות ARM64 להפצה מלאה, זהות חותם RPM ו-APK הנקראת מהתוצר, וניקוי טיוטת אימות ב-`always()`. פירוט: `release-verification.md`, `fix-round-report.md`.
* מספרי בדיקות היחידה (Python ו-Dart) לא נמדדו מחדש במסמך זה; המספרים בסעיף 1 שלהלן הם של 29.11.2026 (היסטוריים).
* ריצות מלאות של `build-and-announce.yml` (מאגר האימות `mmichaelush/otzaria-signing-validation`, ענף `pr6-final`, `signing_validation`; תוצרים אמיתיים, מפתחות test):

| commit | OS | job | run link | result | fixture או תוצר אמיתי | Test / Production |
|---|---|---|---|---|---|---|
| `ad90b4159` | Linux x86_64 | `update_packages_linux` | [47699826582](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47699826582) | נכשל: שלב ההפצה חרג מ-30 דק' (33 דק' 29 שנ') | תוצר אמיתי | Test |
| `ad90b4159` | Windows ARM64 | `build_windows_arm64` | [47699826582](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47699826582) | בוטל אחרי 6 שע' (תקיעה בשלב `Upload release assets`) | תוצר אמיתי | Test |
| `e537ca3d1` | macOS | `build_macos` | [47834681012](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47834681012) | נכשל בהעלאה: חסר GNU `timeout`; תוקן ב-`ae2f31dc1` (כבר ב-upstream) | תוצר אמיתי | Test |
| `1d08cf6b7` | Linux x86_64, aarch64 | `Linux rpm x86_64`, `Linux rpm aarch64` | [47879771084](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47879771084) | נכשלו בראיית חתימת RPM: תת-מפתח לא נפתר לראשי; תוקן ב-`20d8d53a2` | תוצר אמיתי | Test |
| `f6131c128` | Linux, Windows (x64+ARM64), macOS, Android | כל jobs הבנייה והאריזה, כולל שני jobs של RPM | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליחו | תוצר אמיתי | Test |
| `f6131c128` | Linux | `create_release` (שלב `Release verification gate`) | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | נכשל: `20 finding(s)`, כולם `update-package` (חבילות עדכון שמצביעות על `0.9.98.3_22` ולא על ה-Release של הריצה); הסיבה טרם נחקרה. (הריצה הייתה בתהליך בעת פתיחת העדכון; בעת הכתיבה הסתיימה ב-`failure`) | תוצר אמיתי | Test |

הפירוט המלא של כל השורות (משכים, jobs שהצליחו באותן ריצות): [`fix-round-report.md`](fix-round-report.md), סעיף "מצב נוכחי".
* **לא הורץ:** ריצה על ה-HEAD הנוכחי של הענף (`4019f52b0`, אחרי `f6131c128`); ריצה שעוברת את השער; כל בדיקה במפתחות production.

---

# היסטוריה

## 1. בדיקות אוטומטיות (היסטורי, 29.11.2026)

| בדיקה | היקף | תוצאה | איפה |
|---|---|---|---|
| unit tests של כלי החתימה (Python) | 205 בדיקות: ספקים, policy, keyring, secret guard, סקריפטי מפתחות ובעלי הארגון, שער ההפצה, lint | ✅ `Ran 205 tests … OK (skipped=1)` מקומי; ✅ ירוק ב-CI על Linux, Windows, macOS | `Signing Guard` |
| unit tests של האימות באפליקציה (Dart) | 50 חדשות (44 מאמת/מאמת-שחרור + 6 הורדה) + הקיימות של עדכונים | ✅ `+50: All tests passed!`; ✅ `116` יחד עם הקיימות; `flutter analyze` נקי | `flutter test test/update/...` |
| מבנה ה-workflow | סדר שלבים, הרשאות, SHA של attest, בלי `continue-on-error` על חתימה, סודות רק ב-env | ✅ | `test_workflow_wiring.py` |
| lint אבטחה ל-59 workflows | סודות, הזרקה, `pull_request_target`, נתיבי מפתחות | ✅ 0 ממצאים | `lint_workflows.py` |

## 2. בדיקות אמיתיות על runners (smoke עם מפתחות test)

הטבלה מתארת את בדיקות ה-smoke של 29.11.2026. הקישורים הם לריצות החוצות של סבב האיחוד (סעיף 7, ענף `pr6-native-1`, commit `fe999a499`) של אותם workflows; לא נשמרו כאן קישורים לריצות ה-smoke הראשונות (**לא נמדד**).
"Test / Production": בכל הבדיקות מפתח החתימה הוא test שנוצר בריצה. השורה "APK אמיתי שפורסם" מאמתת את ה-APK הציבורי מול טביעת ה-production של Android שב-keyring (קריאה בלבד, בלי חתימה).

| commit | OS | job | run link | result | fixture או תוצר אמיתי | Test / Production |
|---|---|---|---|---|---|---|
| `fe999a499` | Windows x64 (`windows-latest`) | `Signing Native Smoke` / `windows`: יצירת תעודה, חתימת עץ (SignTool + חותמת זמן RFC 3161), אימות לפי טביעה, Inno Setup עם `SignTool` + `SignedUninstaller`, התקנה שקטה ואימות ה-uninstaller | [46285609904](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285609904) | ✅ | fixture | Test |
| `fe999a499` | Windows ARM64 (`windows-11-arm`) | `Signing Native Smoke` / `windows`: אותו דבר ב-ARM64 | [46285609904](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285609904) | ✅ | fixture | Test |
| `fe999a499` | Windows x64 + ARM64 | `installer/otzaria.iss` האמיתי: קומפילציה עם `/DSignInstaller` (+`/DAppArch=arm64`) מול fixture חתום והמנוע המקובע | [46285609904](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285609904) | ✅ | מקור אמיתי של ה-iss, תוכן fixture | Test |
| `fe999a499` | Windows (`windows-latest`) | `Signing Real Artifacts Smoke` / `windows`: עץ ההתקנה של 0.9.98.3, 39 קובצי PE: 26 נחתמו, 12 חתימות ספק נשמרו, `flutter_windows.dll` הוחרג; `otzaria.exe` החתום עולה | [46285615209](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285615209) | ✅ | תוצר אמיתי (0.9.98.3) | Test |
| `fe999a499` | macOS (`macos-latest`) | `Signing Native Smoke` / `macos`: fixture universal (arm64+x86_64), חתימה מבפנים החוצה, entitlements, DMG, מסלול ad-hoc, שלילי | [46285609904](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285609904) | ✅ | fixture | Test |
| `fe999a499` | macOS (`macos-latest`) | `Signing Real Artifacts Smoke` / `macos`: app של 0.9.98.3 (50 קובצי Mach-O, 39 אובייקטי קוד), זהות עצמאית, entitlements, חתימה שורדת zip עדכון, שינוי בית נדחה | [46285615209](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285615209) | ✅ | תוצר אמיתי (0.9.98.3) | Test |
| `fe999a499` | Linux (bookworm x64 + arm64, Ubuntu) | `Signing Native Smoke` / `linux`: `rpmsign` עם תת-מפתח בלבד, אימות מול rpmdb זמני, שלילי | [46285609904](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285609904) | ✅ ×3 | fixture | Test |
| `fe999a499` | Linux (`ubuntu-latest`) | `Signing Real Artifacts Smoke` / `linux`: RPM אמיתי של 0.9.98.3 נחתם, רשימת הקבצים זהה | [46285615209](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285615209) | ✅ | תוצר אמיתי (0.9.98.3) | Test |
| `fe999a499` | Android (`ubuntu-latest`) | `Signing Native Smoke` / `android` (apksigner 37): APK בדיקה: קבלה, מפתח אחר, לא חתום, v1 בלבד, שינוי תוכן, מפתח test ב-production, חבילת FULL | [46285609904](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285609904) | ✅ | fixture | Test |
| `fe999a499` | Android (`ubuntu-latest`) | `Signing Real Artifacts Smoke` / `android`: ה-APK הציבורי מאומת מול ה-keyring; "מפתח אחר מורשה" נדחה | [46285615209](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285615209) | ✅ | תוצר אמיתי (פורסם) | אימות מול טביעת Production, בלי חתימה; מפתחות החתימה בבדיקה: Test |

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
* בנייה ללא סודות זהה להיום (נבדק: ISCC ללא חתימה → מתקין לא חתום כרגיל; ב-macOS בנייה בלי סודות חוזרת לחתימת ad-hoc כמו קודם).
  (היסטורי/נוכחי: זו בנייה לא רשמית. הספק של macOS הוא `self_signed`, ושחרור רשמי חתום דורש ראיית `codesign` בשער.)
* (היסטורי) `kTrustedReleaseKeyFingerprints` היה ריק: אימות העדכונים "לא מוגדר". **היום** מקובעת בו טביעת ההפצה של ה-production (`9C7D57DB…47A1`), ו-`keyring.json` כולל חמישה מפתחות production; המשמעות לאימות עדכונים: `update-verification.md`.
* בדיקת הגרסאות הקיימות של העדכונים (`my_update_widget_test`, דיפרנציאלי, ZIP נייד): ✅ עוברות.

## 5. מה לא בוצע או לא הושלם — ומגבלות

| פריט | סטטוס | סיבה / מה נדרש |
|---|---|---|
| `installer/download_assistant.iss` ב-CI | (היסטורי, **תוקן**: ממצא 7b ב-`fix-round-report.md`, תיקון הערה בשורה 545, מכוסה ב-`inno_code_comments_test.dart`) | היה: `Error on line 545 … Syntax error` בסביבת ה-smoke גם בלי חתימה |
| **שחרור מלא אמיתי** (`build-and-announce` עם חתימה ו-Attestations) | (היסטורי: ⬜ לא בוצע, "Actions מושבת בפורק") **עדכון:** ריצות מלאות במפתחות test הורצו במאגר האימות (סעיף "מצב נוכחי"); שחרור רשמי במפתחות production לא בוצע, וריצה שעוברת את השער טרם הושגה | ראו הטבלה ב"מצב נוכחי" |
| GitHub Artifact Attestations של אוצריא | (היסטורי: ⬜ לא נוצרו) **עדכון:** Attestations נוצרו ואומתו בריצות במאגר האימות (`Attest the uploaded release assets` הצליח בכל ה-jobs המעלים ב-`47897509691`); בריפו `Otzaria/otzaria` לא נוצרו | ריצות במאגר האימות; לא בריפו הרשמי |
| התקנה/הסרה של FULL (2.6GB) ושל מתקין ARM64 אמיתי | ⬜ | נבדק Inno אמיתי עם `SignedUninstaller` על מתקין קטן; ה-iss המלא מכיל אותו בלוק |
| macOS: Gatekeeper אמיתי על מחשב משתמש | ⚠️ (סעיף 7) | נמדד על runners של GitHub (arm64 ו-Intel) אחרי quarantine מדומה; ההודעה שרואה משתמש ועקיפות GUI לא נבדקו. תעודה עצמאית אינה מוכרת ל-Gatekeeper (כמו ad-hoc) |
| Linux: התקנת DEB/RPM בפועל על הפצות, עדכון אטומי | ✅ (סעיף 7) | Fedora, Ubuntu, Debian על x86_64 ו-aarch64; החלפה אטומית וגלגול לאחור |
| Android: התקנת עדכון מעל גרסה רשמית על אמולטור/מכשיר | ⚠️ (סעיף 7) | אמולטור (API 34) עם מפתחות test בלבד: אותו מפתח שומר נתונים, מפתח אחר נדחה. **אינו הוכחה לעדכון במפתח הייצור**; מכשיר פיזי לא נבדק |
| מסייעי הורדה (Inno / C / Swift) | ⚠️ ללא אימות חתימת OpenPGP | אין להם ספריית OpenPGP; מתועד ב-`update-verification.md` |
| MSIX / App Store / Google Play (חנויות) | ⬜ לא שונו | החנות חותמת בעצמה; מחוץ להיקף |
| ביצועי build מלאים לפני/אחרי | ⬜ | ראה `performance-report.md`: נמדדו משכי שלבים בריצה מלאה אחת; בסיס בלי חתימה לא נמדד |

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

משך הריצה הוא זמן קיר של כל ה-workflow (`createdAt` עד `updatedAt`); משכי jobs בודדים לא נמדדו כאן (**לא נמדד**).

| commit | OS | job (workflow) | run link | result | fixture או תוצר אמיתי | Test / Production | משך |
|---|---|---|---|---|---|---|---|
| `fe999a499` | Windows, macOS, Linux, Android | `Signing Native Smoke` | [46285609904](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285609904) | ✅ | fixture | Test | 1 דק' 35 שנ' |
| `fe999a499` | Windows, macOS, Linux, Android | `Signing Real Artifacts Smoke` | [46285615209](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285615209) | ✅ | תוצר אמיתי (0.9.98.3) | Test | 58 שנ' |
| `fe999a499` | Windows x64 + ARM64 | `Signing Install Windows` | [46285620253](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285620253) | ✅ | מתקינים שנבנו מ-`.iss` אמיתי, תוכן ממלא-מקום | Test | 4 דק' 38 שנ' |
| `fe999a499` | macOS arm64 + Intel | `Signing Install macOS` | [46285626189](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285626189) | ✅ | תוצר אמיתי (0.9.98.3) | Test | 9 דק' 20 שנ' |
| `fe999a499` | Linux (Fedora, Ubuntu, Debian; x86_64 + aarch64) | `Signing Linux Install` (ריצה ראשונה: `git` חסר בקונטיינר Fedora, הכשיל את הבדיקות; תוקן) | [46285631465](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285631465) | ❌ | תוצר אמיתי | Test | 4 דק' 46 שנ' |
| `bdd0374e6` | Linux | `Signing Linux Install` (אחרי התיקון) | [46286437778](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46286437778) | ✅ | תוצר אמיתי | Test | 4 דק' 30 שנ' |
| `f49b9f7e5` | Linux | `Signing Linux Install` על חבילות שנבנו מ-`upstream/dev` (RPM שמראה את הפגמים ותיקון הסינון, DEB תקין, FULL) | [46287981514](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46287981514) | ✅ | תוצר אמיתי | Test | 5 דק' 7 שנ' |
| `fe999a499` | Android (אמולטור) | `Signing Android Verify` | [46285641557](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285641557) | ✅ | AAB בדיקה, APK אמיתי | Test | 2 דק' 39 שנ' |

הבדיקות המקומיות של האזור (Python, מ-`tool/`): ראו סעיף "בדיקות מקומיות" ב-`reconciliation/native.md`.

