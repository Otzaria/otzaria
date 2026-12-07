# מיפוי כיסוי החתימה — תוצרי הבנייה וההפצה של אוצריא

מסמך זה נבנה מקריאת `.github/workflows/build-and-announce.yml` (ה-jobs, השלבים והארטיפקטים בפועל),
`tool/release/*`, `installer/*.iss` ו-workflows ההפצה לחנויות.

**מבנה:** "מצב נוכחי" (הטבלה הבאה, הריצות האמיתיות והכללים שהשער אוכף) מתאר את הענף `fix/signing-7-followup` ב-7.12.2026.
כל מה שמתחת לכותרת "היסטוריה: מיפוי המוצא והיעד" הוא תוצר שלב 1 של התוכנית (**המצב לפני החתימה** והיעד שנקבע אז): הוא נשמר כרקע ואינו מתאר את הקוד הנוכחי.

> מקרא סטטוס: ⬜ לא בוצע / מחוץ להיקף · ⚠️ חלקי · ✅ מיושם (ראה עמודת "נבדק בפועל")

## מצב נוכחי (7.12.2026)

* מדיניות: `policy.json` הוא `enforce`; `keyring.json` (`keyringVersion` 5) כולל חמישה מפתחות production (Android הקיים, הפצה, RPM, macOS, Windows). ספקים: Windows ו-macOS `self_signed`, Linux ו-manifest `openpgp`, Android `existing_keystore`.
* שחרור רשמי חתום לא פורסם עדיין; כל הריצות המלאות הן במפתחות test (הטבלה בהמשך).
* השער אוכף: חוזה תוצרים לכל job (`required` / `optional` / `not-required`, `assets.contract`), רשומות חובה ריקות או חסרות חוסמות, הצמדת זהות ה-Release (`id`, `tag_name`, `target_commitish`), Windows ARM64 חובה בהפצה מלאה, וזהות חותם של APK ו-RPM שנקראת מהתוצר עצמו. פירוט: `release-verification.md`.
* טיוטת `signing_validation` נמחקת תמיד ב-`cleanup_validation_draft` (`always()`).

### כיסוי לפי מערכת בריצות אמיתיות (מאגר האימות, `pr6-final`, `signing_validation`, תוצרים אמיתיים, מפתחות test)

| commit | OS | job | run link | result | fixture או תוצר אמיתי | Test / Production |
|---|---|---|---|---|---|---|
| `f6131c128` | Windows x64 | `build_windows`: חתימה (11 שנ'), אימות מתקין FULL, ראיית חתימה, Attestation | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test |
| `f6131c128` | Windows ARM64 | `build_windows_arm64`: חתימה (9 שנ'), אימות מתקין FULL ARM64, ראיית חתימה, Attestation | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test |
| `f6131c128` | Windows | `build_windows_installer`: אימות העצים והמתקינים הרגילים | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test |
| `f6131c128` | macOS | `build_macos`: ספק `self_signed`, חתימת ה-app מבפנים החוצה, חתימת DMG, אימות ה-app בתוך ה-DMG, ב-zip העדכון וב-FULL | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליח | תוצר אמיתי | Test |
| `f6131c128` | Linux x86_64 + aarch64 | `Linux rpm`: חתימת RPM, ראיית חתימה (תת-מפתח נפתר לראשי), Attestation; `deb`/`raw`/`full`: Attestation | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליחו | תוצר אמיתי | Test |
| `1d08cf6b7` | Linux x86_64 + aarch64 | `Linux rpm`: ראיית חתימה | [47879771084](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47879771084) | נכשל (תת-מפתח לא נפתר לראשי; תוקן ב-`20d8d53a2`) | תוצר אמיתי | Test |
| `f6131c128` | Android | `build_android`, `build_android_full`: אימות חתימת ה-APK, Attestation | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליחו | תוצר אמיתי | Test (APK נחתם במפתח test בריצה זו; מפתח ה-production הקיים של Android לא נגע) |
| `f6131c128` | Linux | `create_release`: חתימת מניפסטים, Attestation, ושער האימות | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | החתימה וה-Attestation הצליחו; **השער נכשל** (20 ממצאי `update-package`; סיבה טרם נחקרה) | תוצר אמיתי | Test |
| `e537ca3d1` | macOS | `build_macos`: העלאת נכסים | [47834681012](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47834681012) | נכשל (חסר GNU `timeout`; תוקן ב-`ae2f31dc1`) | תוצר אמיתי | Test |
| `ad90b4159` | Windows ARM64 | `build_windows_arm64`: העלאת נכסים | [47699826582](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47699826582) | בוטל אחרי 6 שע' (תקיעה) | תוצר אמיתי | Test |
| `ad90b4159` | Linux x86_64 | `update_packages_linux` | [47699826582](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47699826582) | נכשל אחרי 33 דק' 29 שנ' (חריגה מ-30 דק') | תוצר אמיתי | Test |

הפירוט המלא (משכים, כל ה-jobs): `fix-round-report.md`. מה **לא** נבדק: שחרור במפתחות production, ריצה שעוברת את השער, ו-HEAD הנוכחי (`4019f52b0`) בריצה אמיתית.

---

# היסטוריה: מיפוי המוצא והיעד (שלב 1, לפני החתימה)

המשך המסמך נכתב כשהמצב היה "לפני החתימה" ועודכן בסבבים. עמודות ה"חתימה קיימת" ו"ממצאים מבניים" מתארות את המוצא, לא את הקוד הנוכחי.

## סטטוס מימוש (אחרי PR 5; היסטורי, עדכון נוכחי בשורת macOS)

| תוצר / מערכת | חתימה מקומית | כיסוי במניפסט חתום | Attestation | אימות בבנייה | אימות בתוכנה | נבדק בפועל |
|---|---|---|---|---|---|---|
| Windows: `otzaria.exe`, DLL של אוצריא, `otzaria_updater.exe` | ✅ `sign_tree.ps1` לפי `components.json` (לא דורס ספק; המנוע המותאם ו-`zstd.exe` מקובעים בגיבוב ולא נחתמים) | ✅ | ✅ (דרך הארכיון/מתקין) | ✅ `verify_signatures.ps1` לפי מחלקה | ✅ | ✅ עץ אמיתי 0.9.98.3 |
| Windows: מתקינים (FULL/רגיל, x64/ARM64), מסייע הורדה, uninstaller | ✅ Inno `SignTool` + `SignedUninstaller` (`#ifdef SignInstaller`) | ✅ | ✅ | ✅ | ✅ | ✅ Inno אמיתי + uninstaller |
| Windows: ZIP נייד | ✅ הבינאריים לפני הארכוב | ✅ | ✅ | ✅ | ✅ | ✅ |
| Windows: MSIX | ⬜ לא שונה (חתימת החנות) | — | — | — | — | — |
| macOS: `.app` (+ frameworks, `zstd`, atomic-swap, ONNX) | ✅ `sign_app.sh` מבפנים החוצה; הספק הנוכחי `self_signed` (זהות otzaria.org). בנייה בלי סודות (לא שחרור רשמי) נשארת ב-ad-hoc כמו קודם | ✅ | ✅ | ✅ `verify_app.sh` | ✅ | ✅ app אמיתי |
| macOS: DMG, ZIP עדכון, FULL, מסייע | ✅ DMG ומסייע נחתמים; ZIP/FULL מכוסים במניפסט | ✅ | ✅ | ✅ | ✅ | ⚠️ ZIP round-trip ✅; DMG בדיקה סינתטית |
| macOS: Developer ID / Notarization | ⬜ מוכן לעתיד (ממשק ספק) | — | — | — | — | — |
| Linux: RPM | ✅ `sign_rpm.sh` (תת-מפתח) | ✅ | ✅ | ✅ `rpmkeys` | ✅ | ✅ ×3 + RPM אמיתי |
| Linux: DEB, tar.zst (FULL), מסייע | חתימה חיצונית דרך `SHA256SUMS.asc` | ✅ | ✅ | ✅ | ✅ | ✅ (מניפסט) |
| Android: APK | המפתח הקיים (Gradle) — **לא שונה** | ✅ | ✅ | ✅ apksigner + קריאה עצמאית | — | ✅ APK אמיתי מול ה-keyring |
| Android: FULL | ה-APK שבפנים מאומת וזהה | ✅ | ✅ | ✅ `verify-android-zip` | — | ✅ |
| Android: AAB (Play) | המפתח הקיים (מפתח העלאה) — **לא שונה**; Google מחתימה מחדש | — (תוצר חנות, לא נכס Release) | ✅ (`deploy-google-play.yml`) | ✅ `verify-android-aab` לפני ההעלאה | — | ✅ AAB בדיקה (`signing_android_verify.yml`) |
| חלקי ספרייה/אינדקס, חלקי FULL מפוצלים, חבילות עדכון, סמלים | — | ✅ (`SHA256SUMS` + מניפסט נכסים) | ✅ (על החלק הסופי) | ✅ `check-draft` | ✅ (עדכונים) | ✅ (רכיבים) |
| `otzaria-release-manifest.json` | — (נשאר כפי שהיה) | `.asc` | ✅ | ✅ | ✅ | ✅ |
| `SHA256SUMS`, `*.asc`, מפתח, `VERIFY.md`, מניפסט נכסים | OpenPGP | (SHA256SUMS עצמו מוחרג) | ✅ | ✅ שער | ✅ | ✅ |

"נבדק בפועל" = רכיב הורץ על runner/תוצר אמיתי (ראה `signing-test-report.md`). (היסטורי: "שחרור שלם אחד מקצה לקצה טרם הורץ".) **עדכון:** ריצות מלאות הורצו במאגר האימות במפתחות test, ועדיין אין ריצה שעוברת את השער (ראו "מצב נוכחי").

## ממצאים מבניים שמשפיעים על התכנון (היסטורי: מצב המוצא לפני החתימה)

1. **`otzaria-release-manifest.json` כבר קיים** (נוצר ב-`create_release` על ידי
   `tool/release/generate_release_manifest.dart`, סכימה ב-
   `tool/release/release_manifest.schema.json`) והוא חוזה פעיל של מסייעי ההורדה.
   המניפסט החתום **לא יחליף אותו**: חותמים על הבתים המדויקים שלו (`.asc`) ומוסיפים
   `SHA256SUMS` חדש. הוספת שדות למניפסט הקיים רק בתאימות לאחור לפי הסכימה.
2. **(היסטורי, תוקן)** ה-job `create_release` ייצר את המניפסט עם `continue-on-error: true`; כישלון
   הוביל לשחרור ללא מניפסט. היום המניפסט וחתימתו חובה בשחרור חתום והשער דורש אותם.
3. **ההעלאה לטיוטה כבר מבוזרת:** כל job קורא ל-`tool/release/upload_release_assets.sh`
   שכותב `uploaded-assets.json` (שם, גודל, SHA-256) כ-artifact בשם
   `otzaria-release-record-*`. זו נקודת ההרחבה לחתימות ול-attestations (PR 3) — בלי
   הורדה חוזרת של ~20GB.
4. **הרשאות ה-workflow:** `permissions: contents: write` ברמת הקובץ (שורה 3).
   `id-token`/`attestations` יתווספו ברמת ה-job בלבד.
5. **Secrets קיימים:** `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`,
   `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` (Android בלבד). אין היום שום סוד חתימה
   ל-Windows, macOS או Linux, ואין שימוש ב-`id-token`/`attestations`. (היסטורי. היום `keyring.json` כולל מפתחות production, והסביבה `production-signing` אמורה להחזיק שמונה סודות חתימה; האימות מול GitHub נעשה על ידי הבעלים, ראו `OWNER-ACTIONS.md`.)
6. **macOS (מצב המוצא בלבד; הספק הנוכחי הוא `self_signed`, ראו `code-signing.md`):** חתימת ad-hoc (`codesign --force --sign -`) רק ב-`build_macos`, בשלב
   `Re-sign and verify the app bundle`, על `zstd`, `otzaria-atomic-swap`, ספריות ONNX
   ועל ה-bundle. אין חתימה על ה-DMG.
7. **שינוי בינארי אחרי הקומפילציה:** `Stamp installed release` (כל הפלטפורמות) כותב
   `otzaria-release.json` לתיקיית הבנייה לפני האריזה; `Stage pinned third-party tools` מוסיף `zstd.exe` מקובע (**לפני** החתימה, אחרי תיקון הסדר);
   ל-ZIP מתווסף `portable.marker`. **כל חתימה חייבת לבוא אחרי השלבים האלה**, והמניפסט
   של קובצי האפליקציה (`generate_app_file_manifest.dart`) נגזר מתיקיית הבנייה — לכן
   חתימת Authenticode משנה את ה-SHA-256 שלו ויש להפיק אותו אחרי החתימה.
8. **מנוע Flutter מותאם:** `flutter_windows.dll` נבדק מול `PATCHED_FLUTTER_DLL_SHA256`
   ב-`build_windows`. הוא בינארי שונה של צד שלישי: לא חותמים עליו מחדש (חתימה משנה את
   ה-SHA הצפוי); הוא מכוסה במניפסט החתום וב-attestation של התוצר שהוא נארז בו.
9. **שני מקורות AAB/MSIX מחוץ ל-`build-and-announce.yml`:**
   `deploy-google-play.yml` (`flutter build appbundle --flavor play`),
   `deploy-microsoft-store.yml` (MSIX → `msstore publish`) ו-`deploy-app-store.yml`.
   אלה מסלולי חנות; החנות חותמת בעצמה (Play App Signing / חתימת Microsoft Store).
   הם לא משתנים, פרט להוספת attestation וחתימה מקומית כשזה לא פוגע בחנות.

## טבלת תוצרים

עמודות: **Job** = ה-job ב-`build-and-announce.yml` · **חתימה קיימת** · **חתימה נדרשת**
· **נקודת חתימה** · **Att.** = Artifact Attestation · **אימות** = הכלי.
"מניפסט חתום" = כיסוי ב-`SHA256SUMS(.asc)` ובמניפסט ההפצה.

### Windows x64 (`build_windows`) ו-ARM64 (`build_windows_arm64`)

| תוצר | סוג / מקור | חתימה קיימת | חתימה נדרשת | נקודת חתימה | Att. | אימות |
|---|---|---|---|---|---|---|
| `otzaria.exe` | בינארי, מקורי | אין | Authenticode | אחרי כל שינוי בעץ (בנייה, `Stamp`, zstd מקובע), לפני `Zip`; מאומת מול `components.json` | דרך התוצר שנארז | `signtool verify`, `Get-AuthenticodeSignature` |
| `otzaria_updater.exe` | בינארי, מקורי (`dart compile exe`, `continue-on-error`) | אין | Authenticode (אם נבנה) | אחרי `Build differential updater helper` | דרך התוצר | כנ"ל |
| DLL של התוספים (`*_plugin.dll`, wpe וכו') | בינארי; חלקם צד שלישי | לפי הספק | רק DLL מקוריים של אוצריא; לא לדרוס חתימות קיימות | לפני האריזה | דרך התוצר | כנ"ל |
| `flutter_windows.dll` (מנוע מותאם) | בינארי מותאם | אין | **לא** נחתם; ה-SHA-256 נאכף ב-`verify_signatures.ps1 -EngineSha256` | — | דרך התוצר | `PATCHED_FLUTTER_DLL_SHA256` + מניפסט |
| VC++ runtime DLLs | Microsoft | Microsoft | לא נוגעים | — | — | חתימת Microsoft |
| `zstd.exe`, `7za.exe` | צד שלישי, מוכן | אין | לא חותמים: גרסה ו-SHA-256 מקובעים (`components.json`, `stage_third_party.ps1`), המאמת אוכף | — | דרך התוצר | SHA-256 מקובע + מניפסט |
| `otzaria-*-windows-full.exe` (x64) | מתקין FULL (`otzaria_full.iss`, נבנה ב-`build_windows`) | אין | Authenticode: המתקין **ו-uninstaller** (`SignTool`+`SignedUninstaller`) | בתוך `ISCC` | חובה | `signtool verify` |
| `otzaria-*-windows.exe` (x64 רגיל) | מתקין (`otzaria.iss`, `build_windows_installer`) | אין | Authenticode + uninstaller | בתוך `ISCC` | חובה | כנ"ל |
| `otzaria-*-windows_arm64.exe`, `...-windows_arm64-full.exe` | מתקינים ARM64 | אין | Authenticode + uninstaller | בתוך `ISCC` | חובה | כנ"ל |
| `otzaria-windows.zip`, `otzaria-windows_arm64.zip` | ארכיון נייד (+`portable.marker`) | אין | בינאריים פנימיים נחתמים; הארכיון — מניפסט חתום | חתימת הבינאריים לפני `Zip` | חובה | מניפסט + `gh attestation verify` |
| `Otzaria-Download-Assistant-windows.exe` | מסייע הורדה (`download_assistant.iss`, `continue-on-error`) | אין | Authenticode | בתוך `ISCC` | חובה | `signtool verify` |
| `otzaria-app-files-windows-{x64,arm64}.json` | מניפסט קובצי התקנה (קלט לעדכון דיפרנציאלי) | אין | מניפסט חתום | **אחרי** חתימת הבינאריים (ה-SHA משתנה) | חובה | מניפסט |
| `otzaria-dart-symbols-*.debug`, `otzaria-native-symbols-*.zip` | סמלים, מופצים ב-Release | אין | מניפסט חתום | — | חובה | מניפסט |
| חלקי FULL מפוצלים + `assemble_split_asset.{sh,ps1}` | פיצול ב-`split_oversized_assets.sh` | אין | חתימה לפני פיצול; גיבוב לכל חלק | בתוך `upload_release_assets.sh` | חובה לחלקים | מניפסט |
| `otzaria.msix` | חנות Microsoft (`deploy-microsoft-store.yml`) | חתימת החנות | לא משנים | — | יוערך ב-PR 2 | חנות |

### Linux (`build_linux`, x64 + arm64)

| תוצר | חתימה קיימת | חתימה נדרשת | נקודת חתימה | Att. | אימות |
|---|---|---|---|---|---|
| `*.deb` (`otzaria-linux-deb[-arm64]`) | אין | מניפסט חתום + `.asc` חיצוני | אחרי `Build and Patch Linux DEB package` ו-`Bundle WPE runtime` | חובה | `gpg --verify` |
| `*.rpm` | אין | חתימת RPM מובנית (`rpmsign`) | **אחרי** כל שינוי בחבילה | חובה | `rpmkeys --checksig` |
| `otzaria-linux-raw*` (תיקיית build, artifact פנימי) | — | שימוש פנימי | — | — | — |
| `otzaria-linux-full[-arm64].tar.zst` | אין | מניפסט חתום (+`.asc` חיצוני) | אחרי `Create Linux FULL portable bundle`, לפני פיצול | חובה | `gpg --verify` |
| `otzaria-app-files-linux-{x64,arm64}.json` | אין | מניפסט חתום | — | חובה | מניפסט |
| `Otzaria-Download-Assistant-linux-*.tar.gz` | אין | חתימה חיצונית | — | חובה | `gpg --verify` |
| ELF / SO פנימיים, atomic updater | אין | כיסוי במניפסט חתום (אין Authenticode מקביל) | — | דרך התוצר | מניפסט |

### macOS (`build_macos`)

| תוצר | חתימה קיימת | חתימה נדרשת | נקודת חתימה | Att. | אימות |
|---|---|---|---|---|---|
| `Otzaria.app` (+ Frameworks, plug-ins, dylib, `zstd`, `otzaria-atomic-swap`, ONNX) | **ad-hoc** (`--sign -`) | שדרוג מנגנון קיים: Mach-O מבפנים החוצה, ואז ה-APP; נבחר `self_signed` (נמדד שאינו גרוע מ-ad-hoc ויציב בעדכון); `ad_hoc` זמין כספק בתצורה. ראו `code-signing.md` | `Re-sign and verify the app bundle` | דרך התוצר | `codesign --verify --deep --strict` |
| `otzaria-macos.dmg` | אין | מניפסט חתום; חתימת DMG (נעשית), וה-app שבתוכו מאומת | אחרי `Create DMG installer` | חובה | `gpg`, `codesign` |
| `otzaria-macos.zip` (update zip) | אין | מניפסט חתום | אחרי `Create macOS update zip` | חובה | מניפסט |
| `otzaria-macos-full.tar.zst` | אין | מניפסט חתום, חתימה לפני פיצול | אחרי `Create macOS FULL portable bundle` | חובה | מניפסט |
| `Otzaria-Download-Assistant-macos.zip` | לא ידוע (לבדוק ב-PR 2) | חתימה כמו ה-APP | — | חובה | `codesign` |
| `otzaria-app-files-macos-universal.json` | אין | מניפסט חתום | **אחרי** החתימה | חובה | מניפסט |

### Android (`build_android`, `build_android_full`)

| תוצר | חתימה קיימת | חתימה נדרשת | נקודת חתימה | Att. | אימות |
|---|---|---|---|---|---|
| `otzaria-android.apk` (flavor direct) | **Keystore קיים** (Gradle `signingConfigs`, סודות `ANDROID_*`) | **לא משנים.** אימות טביעת אצבע מורשית | אחרי `Build Android APK` | חובה | `apksigner verify --print-certs` + `existing_keystore` provider |
| `otzaria-android.json` (מטא-דאטה) | — | מניפסט חתום | — | חובה | מניפסט |
| `otzaria-android-full*.zip` | — | חייב להכיל את ה-APK החתום והמאומת; מניפסט חתום | אחרי `Create Android FULL bundle` | חובה | מניפסט |
| `otzaria-dart-symbols-android-*.debug` (סמלי Dart, best-effort) | אין | מניפסט חתום | — | חובה | מניפסט |
| `otzaria-dart-symbols-android-play-*.debug` | אין | ארטיפקט בלבד, לא ב-Release (Play רץ אחרי חתימת ה-SHA256SUMS) | — | — | — |
| `app-play-release.aab` (Google Play) | מפתח Upload (אותו Keystore של ה-APK הישיר) + Play App Signing | לא משנים; אימות upload-key לפני ההעלאה | `deploy-google-play.yml`, אחרי `Build Android App Bundle` | חובה (בוצע, ל-AAB שמועלה ל-Google Play) | `cli.py verify-android-aab` (`jarsigner` + `keytool` + קריאה עצמאית, ראו code-signing.md) |

### משותף / ספרייה / שחרור

| תוצר | מקור | חתימה נדרשת | Att. | הערות |
|---|---|---|---|---|
| חלקי ספרייה ואינדקסים (`otzaria-library-parts`, `*.manifest.json`) | `build_library_assets` | מניפסט חתום; SHA לכל חלק | חובה לתוצר הסופי | לא תוצר קוד מקור של אוצריא — לתעד כתוצר נארז |
| חבילות עדכון דיפרנציאלי | `update_packages_{windows,linux,macos}` (`generate_update_package.dart`) | חתימה על החבילות והמניפסטים | חובה | מושפע מהחתימה הבינארית (גודל ה-delta) |
| `otzaria-release-manifest.json` | `create_release` | `.asc` על הבתים המדויקים | חובה | **קיים** — ראו ממצא 1 |
| `SHA256SUMS`, `*.asc`, מפתח ציבורי, `VERIFY.md`, `otzaria-attestations.zip` | חדש (PR 3) | — | `SHA256SUMS` חובה | ההגדרה המדויקת של הקבצים המוחרגים מהמניפסט ב-`release-verification.md` |

## תוצרי CI זמניים מול תוצרי שחרור רשמיים

* **נכסי Release רשמיים** (מועלים לטיוטה ב-`upload_release_assets.sh`, מכוסים ב-`SHA256SUMS`, במניפסט החתום וב-Attestation): מתקיני Windows (רגיל/FULL, x64/ARM64), ZIP נייד, מסייע ההורדה של Windows/Linux/macOS,
  DMG ו-ZIP של macOS, FULL של macOS/Linux/Android, `*.deb`, `*.rpm`, APK, מניפסטי קובצי ההתקנה, חבילות עדכון דיפרנציאלי, חלקי ספרייה ואינדקס, סמלים, מניפסט הנכסים ו-`SHA256SUMS`.
* **תוצרי חנות** (נבנים ב-workflows נפרדים, מחוץ לנכסי ה-Release): `app-play-release.aab` (`deploy-google-play.yml`; עותק לביקורת: `otzaria-play-aab`), MSIX (`deploy-microsoft-store.yml`), iOS (`deploy-app-store.yml`). החנות חותמת בעצמה; ה-AAB מאומת ומקבל Attestation.
* **ארטיפקטים זמניים של Actions** (אינם מופצים, אין לסמוך עליהם): `otzaria-linux-raw*` (מצבי קבצים וקישורים סימבוליים אינם שורדים את `upload-artifact`; נמדד ב-`signing_install_linux.yml`), `otzaria-engine-pin-*`,
  `otzaria-windows-zip`/`-installer-tools` (קלט ל-job הבא), `otzaria-release-record-*` (רשומות העלאה), `otzaria-verify-macos`, דוחות ה-CI (`rpm-report-*`, `deb-report-*`). ארטיפקט כזה אינו נכס Release גם כשהוא נושא קובץ בעל שם דומה.

## זיהוי ה-commit של כל תוצר (היסטורי; היום השער בודק ש-`sourceCommit` שונה מ-`triggerCommit` רק בקובצי גרסה, ראו `security-report.md`)

`bump_version` מעדכן את גרסת ה-pubspec לפני הבנייה, ו-`prepare_release` יוצר את טיוטת
ה-Release. כל job בונה מ-`actions/checkout` של אותו `ref`. ה-commit הבונה נרשם גם ב-
`--dart-define=OTZARIA_BUILD_COMMIT` (Windows) וב-`otzaria-release.json`. ב-PR 3 הערך
`sourceCommit` של המניפסט החתום ייגזר מ-`GITHUB_SHA` של ההרצה ויושווה ל-commit שאליו
מצביע ה-checkout ב-`create_release`; **טרם אומת** כיצד שלב `bump_version` משפיע על כך
(בדיקה פתוחה ל-PR 3, מתועדת כאן ולא כהנחה).

## מגבלות המיפוי (היסטורי: נכון לשלב 1; המסמכים והקוד הרלוונטיים נסקרו מאז בסבבי PR 2–6)

נסרקו לעומק ה-jobs של Windows, מסלול ההעלאה והמניפסט, וברמת שמות ארטיפקטים/שלבים
ה-jobs של Linux, macOS ו-Android. **טרם נבדקו לעומק:** קוד העדכון באפליקציה
(`lib/`, `tool/updater/updater_swap.dart`), `download_assistant_selection.dart`,
`installer/*.iss` (קיום `SignTool`/`SignedUninstaller`: לא נמצא אף אחד), ו-
`otzaria-marker-plugin` וריפואים אחרים בארגון. אלה נדרשים לפני PR 2 ו-PR 4.

## מצב מיושם אחרי סבב ההקשחה ואיחוד PR 6 (Windows, macOS, Linux, Android)

מה הוכח בהרצות אמיתיות (ריפו האימות הזמני, מפתחות בדיקה בלבד). ההתאמה מול `upstream/dev`, הריצות והקישורים: [`reconciliation/native.md`](reconciliation/native.md).

| נושא | הוכחה |
|---|---|
| סדר החתימה ב-Windows (x64 ו-ARM64) | כל שינוי בעץ (כולל zstd מקובע) לפני החתימה; בדיקה סטטית (`test_windows_components.py`, `WorkflowOrderTest`) נכשלת על סדר ישן או על שלב קיבוע שניתן לדילוג |
| מדיניות רכיבים | העץ האמיתי של 0.9.98.3 (39 PE בכל ארכיטקטורה): לפני החתימה 25 בעיות, אחריה `25 signed by Otzaria, 12 vendor-signed, 1 hash-pinned, 1 pinned engine; 0 problems`; חתימת ספק על רכיב אוצריא, קובץ PE לא מוכר, DLL פגום, ומנוע שונה נדחים |
| מתקינים אמיתיים | `otzaria.iss`, `otzaria_full.iss`, `download_assistant.iss` מתקמפלים בחתימה; התקנה שקטה (רגיל, FULL, נייד), אימות הקבצים שעל הדיסק, uninstaller חתום שמסיר את התיקייה: `windows-latest` ו-`windows-11-arm` |
| macOS | אימות כל עותק (DMG, zip, FULL, מסייע, חבילת עדכון מוחלת) על `macos-latest` (arm64) ו-`macos-15-intel`; מטריצת Gatekeeper מדודה (ad-hoc, זהות עצמית, בלי חתימה) והחלטה: `self_signed` אינו גרוע מ-ad-hoc, ואין טענה שהיא מוכרת ל-Gatekeeper |
| Linux (RPM, DEB; x86_64 ו-aarch64) | התקנה אמיתית בקונטיינרים נקיים של Fedora, Ubuntu ו-Debian; חתימת RPM מאומתת עם המפתח הציבורי בלבד ב-rpmdb ריק; FULL והחלפה אטומית; מסייע ההורדה |
| Android | AAB (מפתח העלאה מול מפתח החתימה של Google Play), חבילת FULL רב-כרכית, עדכון על אמולטור (אותו מפתח שומר נתונים, מפתח אחר נדחה), וה-APK הרשמי שפורסם; Attestation ל-AAB שמועלה ל-Play |

מה **לא** הוכח: ספרייה אמיתית במתקין ה-FULL (רק תוכן ממלא-מקום, הסקריפט אמיתי), אשף התקנה עם ממשק, הרצת Otzaria המותקנת ב-Windows, הודעת
Gatekeeper בפועל למשתמש, הנחיות TCC/Keychain בפועל, נתיב Developer ID מול Apple (מומש בלבד), ועדכון Android במפתח הייצור (בדיקת מפתח test אינה הוכחה לכך).

## מיפוי תוצרי ההפצה על `dev` הנוכחי: רשמי מול זמני (אזור gate)

**תוצר רשמי** = קובץ שעולה לטיוטת השחרור דרך `tool/release/upload_release_assets.sh`, מופיע ברשומה (`otzaria-release-record-*`), ב-`SHA256SUMS` ובמניפסט החתום, ומכוסה ב-Attestation
(השער דורש זאת לכל קובץ בטיוטה, ראו `release-verification.md`). **תוצר CI זמני** = artifact של GitHub Actions שמועבר בין jobs ואינו ב-Release.

| תוצר רשמי (תבנית שם) | job שמעלה | חתימה טבעית (`assets.classify`) | ראיה בשער |
|---|---|---|---|
| `otzaria-*-windows.exe`, `…-windows_arm64.exe` (מתקין רגיל) | `build_windows_installer` | Authenticode | כן, sha256 של הקובץ שהועלה |
| `otzaria-*-windows-full.exe`, `…-windows_arm64-full.exe` (+ `.part-NNN`, `.manifest.json`) | `build_windows`, `build_windows_arm64` | Authenticode על המקור | כן; חלקי הפיצול נקשרים למניפסט הפיצול |
| `otzaria-windows.zip`, `otzaria-windows_arm64.zip` (נייד) | `build_windows`, `build_windows_arm64` | הבינאריים שבפנים נחתמו ואומתו לפני הארכוב | מכוסה ב-Attestation ובמניפסט |
| `Otzaria-Download-Assistant-windows.exe` | `build_windows` | Authenticode | כן |
| `otzaria-macos.dmg`, `otzaria-macos.zip`, `otzaria-macos-full.tar.zst`, מסייע macOS | `build_macos` | codesign (DMG, מסייע) | כן |
| `otzaria-linux-*.rpm` (x86_64, aarch64) | `build_linux` (RPM) | חתימת RPM | כן (רק ה-RPM) |
| `.deb`, `raw`, `full` (+ חלקים), מסייע Linux | `build_linux` | חתימה חיצונית דרך `SHA256SUMS.asc` | מכוסה ב-Attestation |
| `otzaria-android.apk`; `otzaria-android-full*.zip` | `build_android`, `build_android_full` | APK v2/v3 (המפתח הקיים, לא שונה) | כן (APK); ה-APK שבתוך FULL נבדק מול ה-sha של זה שאומת |
| חלקי ספרייה/אינדקס, מניפסטי חלקים, סקריפטי הרכבה | `build_library_assets` | — | מכוסים ב-`SHA256SUMS` וב-Attestation |
| חבילות עדכון דיפרנציאליות והמניפסטים שלהן (`otzaria-update-*`) | `update_packages_{windows,linux,macos}` | — (העץ שמהם נבנו נחתם) | **רשומה אופציונלית** (נוצרת רק כשיש שחרור קודם) אך אם הועלתה חייבת Attestation; בשחרור חתום כשל ב-job חוסם |
| סמלים (`*symbols*`), `otzaria-app-files-*.json` | jobs הבנייה (best-effort) | — | מכוסים אם הועלו |
| `SHA256SUMS(.asc)`, `otzaria-release-assets.json(.asc)`, `otzaria-release-manifest.json(.asc)`, מפתח ציבורי, `VERIFY.md` | `create_release` | OpenPGP | רשומות `signing-record-1/2`, `manifest-record`: Attestation נפרד |

| תוצר CI זמני (לא ב-Release) | תפקיד | הערה |
|---|---|---|
| `otzaria-engine-pin-{x64,arm64}` | חותם המנוע המותאם, מועבר ל-`build_windows_installer` | לא נחתם; אינו מופץ |
| `otzaria-windows-installer*`, `otzaria-windows-zip`, `otzaria-linux-*`, `otzaria-macos*`, `otzaria-android*` | העברה בין jobs | התוכן הסופי עולה לטיוטה ונרשם ברשומה |
| `otzaria-release-record-*` | רשומות (שם, גודל, sha256) + קובץ ראיות | הקלט של השער; נחתם ב-Attestation, לא מופץ |
| `otzaria-library-*`, `otzaria-index-inputs`, `otzaria-*-symbols-*`, `otzaria-app-file-manifest-*` | ביניים | — |

**מסלולי חנות שנבנים ב-workflows נפרדים** (מחוץ לשער הזה, אינם מפורסמים ב-Release): `deploy-google-play.yml` (AAB; Play חותם מחדש במפתח החתימה שלו, וה-AAB מקבל Attestation),
`deploy-app-store.yml` (Apple חותמת), `deploy-microsoft-store.yml` (Microsoft חותמת). הם מוגנים ב-`inputs.signing_validation != true` ובכך שרצים רק אחרי `create_release` שפורסם ושהוא ה-Latest;
`python tool/signing/audit_workflows.py --check` נכשל כשנוסף workflow שמפרסם/חותם/קורא לחנות ואינו מסווג.
