# דוח ביצועים — עלות החתימה והאימות

**מבנה המסמך.** "מדידות נוכחיות" הן ריצה מלאה אחת אמיתית של `build-and-announce.yml` במאגר האימות (7.12.2026). "מדידות היסטוריות" הן מדידות רכיבים מ-29.11.2026 והערכה מחושבת שנכתבה לפני שהייתה ריצה מלאה.
**מה עדיין לא נמדד:** אין מדידה לפני/אחרי של אותה בנייה בלי חתימה מול עם חתימה (לא הורצה ריצה מקבילה בלי חתימה), ולכן עלות החתימה כתוספת לבנייה כולה היא **לא נמדד**; יש רק משכי השלבים עצמם. הריצות הן במפתחות test ובמאגר האימות; בריפו הרשמי לא הורצה בנייה חתומה.

## מדידות נוכחיות (7.12.2026)

ריצה [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691), commit `f6131c128`, מצב `signing_validation`, מפתחות test בלבד, תוצרים אמיתיים שנבנו ב-CI. משכים: זמן קיר לפי `startedAt`/`completedAt` של GitHub. חתימה והאימות נמדדו בשלב עצמו; ה-job כולל גם את הבנייה.
זמני השלבים תלויים ב-runner ובתעבורה (למשל חותמת זמן של Authenticode ברשת), ולכן ריצה אחת היא נקודת מידע ולא ממוצע.

| commit | OS | job / שלב | run link | result | fixture או תוצר אמיתי | Test / Production | משך |
|---|---|---|---|---|---|---|---|
| `f6131c128` | Windows x64 | שלב `Sign the Windows binaries (x64)` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test | 11 שנ' |
| `f6131c128` | Windows x64 | שלב `Verify the signed FULL installer (x64)` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test | 24 שנ' |
| `f6131c128` | Windows ARM64 | שלב `Sign the Windows binaries (ARM64)` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test | 9 שנ' |
| `f6131c128` | Windows ARM64 | שלב `Verify the signed FULL installer (ARM64)` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test | 22 שנ' |
| `f6131c128` | Windows x64 | `build_windows_installer` כולו (אימות העצים והמתקין הרגיל) | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test | 3 דק' 34 שנ' |
| `f6131c128` | macOS | שלב `Re-sign and verify the app bundle` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test | 16 שנ' |
| `f6131c128` | macOS | שלב `Verify the signed app inside the DMG, the update zip and the FULL bundle` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test | 63 שנ' |
| `f6131c128` | Linux x86_64 / aarch64 | שלב `Sign the RPM package` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test | 2 שנ' / 3 שנ' |
| `f6131c128` | Android | שלב `Verify the APK signature` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test | 1 שנ' |
| `f6131c128` | כל ה-jobs המעלים | שלב `Attest the uploaded release assets` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח בכולם | תוצר אמיתי | Test | 2–5 שנ' לכל job |
| `f6131c128` | Linux | `create_release`: `Verify the draft release` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test | 86 שנ' |
| `f6131c128` | Linux | `create_release`: `Sign the release manifests and publish the verification files` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test | 15 שנ' |
| `f6131c128` | Linux | `create_release`: `Attest the signed manifests and verification files` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test | 2 שנ' |
| `f6131c128` | Linux | `create_release`: `Release verification gate` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | נכשל (20 ממצאי `update-package`, ראו `fix-round-report.md`); זמן השער עד הכישלון | תוצר אמיתי | Test | 80 שנ' |

משכי jobs שלמים באותה ריצה (כוללים בנייה): `build_windows` 24 דק' 26 שנ', `build_windows_arm64` 20 דק' 54 שנ', `build_macos` 50 דק' 17 שנ', `build_android` 11 דק' 22 שנ', `build_library_assets` 30 דק' 25 שנ',
`Linux full x86_64` 37 דק' 4 שנ', `Linux rpm x86_64` 12 דק' 41 שנ', `update_packages_linux` 33 דק' 55 שנ', `update_packages_macos` 14 דק' 29 שנ', `update_packages_windows` 10 דק' 38 שנ', `create_release` 4 דק' 54 שנ'.

**ההערכה שלהלן מול המדידה:** חותמת הזמן והחתימה של Windows נמדדו ב-9–11 שנ' לעץ (ולא "דקה עד שתיים לכל job" כפי שהוערך); ה-Attestation 2–5 שנ' לכל job (ולא 10–20 שנ'). המדידה הזו אינה מראה את עלות הרשת באימות המקוון של השער בנפרד מעבר ל-80 שנ' של השלב כולו.

## מדידות היסטוריות: רכיבים (29.11.2026)

מדדנו את הרכיבים בפועל (מקומית ועל runners של GitHub), לפני שהייתה ריצה מלאה. המספרים מהרצות smoke מ-29.11.2026; מפתחות test. (היסטורי: macOS נמדד אז במסלול ה-ad-hoc, והספק הנוכחי הוא `self_signed`; ראו המדידה הנוכחית למעלה.)

| פעולה | נתון | זמן |
|---|---|---|
| חתימת Authenticode + חותמת זמן RFC 3161 (DigiCert) של עץ Windows אמיתי | 26 קובצי PE נחתמו (מתוך 39; 12 חתימות ספק נשמרו) | ≈ 8 שנ' (`sign_tree.ps1`), אימות מלא 1.3 שנ' |
| אותו עץ, שלב ה-smoke כולו (התקנה של 0.9.98.3 + חתימה + אימות) | 144 קבצים | 13 שנ' התקנה + 12 שנ' חתימה ואימות |
| Inno Setup עם `SignTool` + `SignedUninstaller` (מתקין קטן) | 3 חתימות (stub, מתקין, uninstaller) | 13 שנ' כולל התקנת Inno דרך choco; בדיקת התקנה והסרה |
| macOS: חתימה מבפנים החוצה של bundle אמיתי | 50 קובצי Mach-O, 39 אובייקטי קוד | ≈ 6 שנ' (ad-hoc), אימות 2–3 שנ' |
| `rpmsign` + אימות | RPM של 146MB | שניות בודדות; רשימת הקבצים ללא שינוי |
| `apksigner` + קריאה עצמאית של ה-signing block | APK של 103MB | < 2 שנ' (`published APK verifies…` ≈ 14 שנ' כולל הורדה) |
| בניית `SHA256SUMS` + מניפסט נכסים (`tool/signing/release`) | 300 נכסים מרשומות ה-jobs | **10 מ"ש** (ולא הורדה של אף נכס) |
| אימות חתימת OpenPGP ב-Dart (RSA-4096) | `SHA256SUMS` | **0.7 מ"ש**; פענוח ואימות בלוק מפתח: 2.1 מ"ש |
| גיבוב SHA-256 בזרימה בתוכנה (מצב debug) | קובץ 100MB | ≈ 1.0 שנ' (בגרסת release מהיר יותר) |

## הערכה לשחרור שלם (היסטורי: חישוב, לא מדידה; נכתב לפני הריצה המלאה)

* **Windows (x64 + ARM64 + מתקין רגיל + מסייע):** ≈ 26 קובצי PE × 0.3 שנ' + 15 חתימות מתקין (3 לכל מתקין × 5) ×
  ≈ 4 שנ' ⇒ **~1–2 דק' לכל job**, בעיקר בגלל חותמת הזמן ברשת.
* **macOS:** ≈ 6–10 שנ' חתימה + 3 שנ' אימות ⇒ **< 30 שנ'**.
* **Linux:** `rpmsign` לשתי חבילות ⇒ **< 30 שנ'** ל-job של RPM (הוא ממילא ארוך).
* **Attestation:** קריאה אחת ל-`actions/attest` לכל אחד מ-11 ה-jobs המעלים (≈ 10–20 שנ' כל אחת) — **בנוסף ל-create_release**.
* **create_release:** חתימות קטנות ≈ 2 שנ'; אימות Attestation פעם לכל רשומה שהעלתה נכסים. המחיר בפועל
  של האימות המקוון עדיין לא נמדד. ניסיונות חוזרים עקב אינדוקס חולקים תקציב המתנה של 120 שניות.

## נפח ותעבורה

* **אין הורדה חוזרת של ~20GB.** ה-checksums, המניפסט וה-attestation נבנים מרשומות `uploaded-assets.json` שכל job כבר כותב.
* תעבורה נוספת: קבצי חתימה קטנים (< 1MB) ושאילתות GitHub CLI לפי רשומות. השער משתמש בגיבוב GitHub של ה-APK שכבר אומת בבנייה.
* נפח Artifacts נוסף: אפס (קבצי הרשומה ממילא קיימים). נכסים חדשים ב-Release: 6–7 קבצים קטנים (`SHA256SUMS*`, מניפסט + `.asc`, מפתח, `VERIFY.md`).
* **גודל עדכונים דיפרנציאליים:** חתימת Authenticode מוסיפה כ-1–3KB לכל קובץ PE שנחתם ומשנה אותו מאפס ב-delta בין גרסאות
  (קובץ שמשתנה ממילא — ללא תוספת; קובץ שלא השתנה, כמו DLL של ספק, אינו נחתם מחדש ולכן לא משתנה). **לא נמדד** מול חבילת עדכון אמיתית.
* **זיכרון:** גיבוב בזרימה (`sha256OfFile` ב-Dart, `sha256_file` ב-Python בנתחים של 1MB), בלי טעינת קבצים לזיכרון.

## מה עדיין למדוד

* ריצת טיוטה רשמית (`draft_only=true`, `enforce`, מפתחות production) והשוואת משך ה-jobs לריצה קודמת ב-Actions (`gh run view --json jobs`): **לא נמדד**, עד שתתבצע (OWNER-ACTIONS).
* בנייה זהה בלי חתימה כבסיס להשוואה: **לא נמדד**.
* עלות אימות ה-Attestation המקוון בנפרד, וגודל חבילות העדכון הדיפרנציאלי לפני/אחרי החתימה: **לא נמדד**.
* חריגות זמן שנצפו בריצות (`update_packages_linux` 33 דק' 29 שנ' ב-`ad90b4159`; `build_windows_arm64` שנתקע בהעלאה כ-6 שעות באותה ריצה, ראו `fix-round-report.md`) לא נחקרו, ולכן אין להסיק מהן על עלות החתימה.
