# מפת מאפייני הקבצים (Windows ואריזות)

מקור הזהות היחיד: `tool/identity/product_identity.json`. הקבצים הנגזרים נוצרים ממנו ב-`dart tool/identity/generate_identity.dart` (נבדק בטסט `test/installer/product_identity_test.dart`, ובמצב `--check` ב-CI):
`windows/product_identity.h` (קבצי `.rc`, כולל תיאורי הרכיבים) ו-`installer/product_identity.iss` (מתקיני Inno). מטא-דאטה של Linux ו-macOS נשמר בקבצים שלהם ונאכף מול ה-JSON באותו טסט.

| שדה | ערך |
|---|---|
| CompanyName / Publisher / Vendor / Packager / Maintainer | `Otzaria Project` (פרויקט, לא חברה רשומה) |
| איש קשר של Maintainer ו-Packager | `otzaria.1@gmail.com` |
| ProductName | `Otzaria / אוצריא` |
| אתר | `https://otzaria.org` |
| LegalCopyright | `Copyright (c) 2026 Otzaria Project (אוצריא)`, זהה לשורה ב-`LICENSE` (הטסט משווה) |
| רישיון RPM | `LicenseRef-Otzaria-Personal-Use` |

אין שינוי ב-AppId, ב-Bundle ID וב-applicationId. הנתיב `%APPDATA%\com.example\otzaria` הוא תיקיית נתונים קיימת של משתמשים ונשאר.
קרדיט למפתחים (`about_settings_data.dart`, `README.md`) אינו נוגע.

## כלל הגרסה (מקור אחד, בלי גלישה)

מקור הגרסה הרשמי: `pubspec.yaml` (`major.minor.patch+code`, נכתב על ידי `tool/version/update_version`; `code = major*1000000 + minor*10000 + patch*100 + hotfix` ו-`hotfix` מ-`tool/version/version.json`), ותג ה-release `<version>[.<hotfix>]+<run_number>` (`tool/version/release_tag.*`).

| שדה | ערך | דוגמה (`0.9.98+99803`, תג `0.9.98.3+809`) |
|---|---|---|
| שדות טקסט (FileVersion / ProductVersion של רכיבים, ProductTextVersion של המתקינים) | הגרסה המלאה כפי שהיא, כולל מספר הבנייה | `0.9.98+99803` |
| שדות מספריים (FILEVERSION / PRODUCTVERSION, `VersionInfoVersion` של Inno, FileVersion של המתקין) | `major.minor.patch.hotfix`, כל רכיב עד 65535 | `0.9.98.3` |
| hotfix | הרכיב הרביעי בתג; בגרסת pubspec `code - (major*1000000 + minor*10000 + patch*100)` בטווח 0..99, אחרת 0 עם אזהרה | `3` |
| מסייע ההורדה | טקסט: התג המלא; מספר: `major.minor.patch.hotfix` מהתג (תג בן שלושה חלקים: hotfix 0) | `0.9.98.3+809` / `0.9.98.3` |

מספר הבנייה (`99803`, וכל מספר מעל 65535) לעולם אינו נכנס לשדה מספרי: הוא אינו נכנס ב-16 סיביות, וחיתוך או גלישה (`& 0xFFFF`) היו הופכים את ההשוואה בין גרסאות לשגויה. רכיב מעל 65535 נדחה (שגיאה), לא נחתך.
הכלל ממומש בשני מקומות, והטסט `test/installer/product_identity_version_test.dart` מריץ את שניהם על אותה טבלה (גרסת בנייה מעל 65535, גרסאות עוקבות, hotfix, פורמט תג):
`tool/windows/OtzariaVersion.ps1` (קובצי Dart AOT, מתקיני Inno, הדוח) ו-`windows/product_identity.cmake` (`otzaria.exe`, המפעיל, מודול הקריסות). חוזי הגרסה של המעדכן (תג, `previousVersion`, `minAppVersion`) לא נוגעים.

## קבצי Windows של אוצריא

| קובץ | מקור המאפיינים | מצב קודם | מצב רצוי (אחרי ה-PR) |
|---|---|---|---|
| `otzaria.exe` | `windows/runner/Runner.rc` | Company=`אוצריא`; Description=`אוצריא`; Copyright=`Copyright (C) 2024 com.example...`; Product=`אוצריא`; קידוד 1252 | Company=`Otzaria Project`; Description=`Otzaria · אוצריא`; Product=`Otzaria / אוצריא`; Copyright=`Copyright (c) 2026 Otzaria Project (אוצריא)`; Unicode (1200); FileVersion=הגרסה המלאה, FILEVERSION לפי כלל הגרסה |
| `otzaria_launcher.exe` | `windows/launcher/launcher.rc` | Company=`אוצריא`; אין LegalCopyright; 1252 | כנ"ל + Description=`Otzaria portable launcher · מפעיל נייד של אוצריא`; OriginalFilename=`otzaria_launcher.exe` |
| `otzaria_crash_wer.dll` | אין (`windows/crash_wer/CMakeLists.txt`) | אין VERSIONINFO | חדש: `windows/crash_wer/crash_wer.rc`, Description=`Otzaria crash report module · מודול דיווח קריסות של אוצריא` |
| `otzaria_updater.exe` | `dart compile exe` ב-CI (`tool/updater/otzaria_updater.dart`) | אין VERSIONINFO | `tool/windows/Set-OtzariaVersionInfo.ps1` מיד אחרי הקומפילציה, לפני `sign_tree.ps1` (x64 ו-ARM64) |
| `otzaria_verify.exe` | `dart compile exe` (`tool/verify/`) ב-job של מסייע ההורדה | אין VERSIONINFO | הטמעה מיד אחרי הקומפילציה ולפני בניית מסייע ההורדה שאורז אותו |
| `otzaria-<ver>-windows.exe` / `_arm64.exe` | `installer/otzaria.iss` | Publisher=`sivan22`; אין VersionInfo* (Inno כותב `0.0.0.0` וחברה ריקה) | Publisher=`Otzaria Project`; URL=`https://otzaria.org`; VersionInfoCompany/Copyright/Description=`Otzaria Setup · מתקין אוצריא`/ProductName/Version=`<ver>.0`/ProductTextVersion |
| `otzaria-<ver>-windows-full.exe` / `_arm64-full.exe` | `installer/otzaria_full.iss` | כנ"ל | כנ"ל; Description=`Otzaria Setup (full) · מתקין אוצריא מלא` |
| `Otzaria-Download-Assistant-windows.exe` | `installer/download_assistant.iss` | AppVersion=`1.0` קבוע; Publisher/VersionInfoCompany=`sivan22` | AppVersion/VersionInfoVersion מהתג המוטבע; Publisher/Company=`Otzaria Project`; ProductName נשאר `Otzaria Download Assistant · מסייע הורדה לאוצריא` |
| `unins000.exe` (מסיר) | נוצר על ידי Inno מאותה הגדרת Setup | יורש את ערכי ה-Setup הריקים | אומת ב-CI (Inno 6.7.1) על הקובץ המותקן: Company/Copyright/ProductName/ProductVersion (טקסט) יורשים מהמתקין; FILEVERSION המספרי (`51.1054.0.0`) ו-OriginalFilename ריק הם של ריצת Inno עצמה ואי אפשר לקבוע אותם, ולכן `Get-OtzariaFileProperties.ps1` אינו בודק אותם ב-`unins*.exe`. Inno מרפד ערכי מחרוזת ברווחים בסוף; הסקריפט חותך אותם (כמו חלון המאפיינים). המתקינים מקבלים OriginalFilename דרך `VersionInfoOriginalFileName` |
| רשימת "אפליקציות מותקנות" | `AppPublisher`, `AppPublisherURL`, `AppVersion` | Publisher=`sivan22` | `Otzaria Project`, `https://otzaria.org`; DisplayName ללא שינוי |

## צד שלישי (לא משנים)

`flutter_windows.dll`, `msvcp140*.dll`, `vcruntime140*.dll`, `concrt140.dll`, `vcomp140.dll`, `pdfium.dll`, `sqlite3.dll`, `zstd.exe`, `7za.exe`, `onnxruntime.dll`,
`WebView2Loader.dll`, `MicrosoftEdgeWebview2Setup.exe`, DLL של תוספי pub (`*_plugin.dll`) וקבצי ה-`.dll`/`.exe` שמורדים ל-installer.
הדוח `tool/windows/Get-OtzariaFileProperties.ps1` מסווג אותם כ-`third-party` ולא שופט אותם.
DLL נייטיב שמקורם בריפו אחר (למשל מנוע החיפוש) אינם נבנים כאן ולכן לא משתנים כאן.

## מאפיינים בפלטפורמות אחרות

| קובץ | קודם | אחרי |
|---|---|---|
| `macos/Runner/Configs/AppInfo.xcconfig` PRODUCT_COPYRIGHT | `Copyright © 2024 com.example...` | `Copyright © 2026 Otzaria Project (אוצריא). All rights reserved.` (Bundle ID נשאר) |
| `linux/packaging/deb/make_config.yaml` | Maintainer `Sivan22`, אימייל קיים | `Otzaria Project`, `otzaria.1@gmail.com`; Homepage `https://otzaria.org` מוזרק בשלב ה-patch הקיים |
| `linux/packaging/rpm/make_config.yaml` | vendor/packager `Sivan22` ואימייל קיים; url github/sivan22; license `UNLICENSE` | `Otzaria Project`, `otzaria.1@gmail.com`; `https://otzaria.org`; `LicenseRef-Otzaria-Personal-Use` |
| `.desktop` (deb/rpm) | אין Comment | `Comment` ו-`Comment[he]` נוספים ב-sed הקיים. `StartupWMClass` לא נוסף עד אימות WM_CLASS בפועל |
| Android | `versionName`/`versionCode` מ-`local.properties`; `applicationId` | ללא שינוי (נבדק, תקין) |

## Dart AOT exe

`dart compile exe` אינו יוצר VERSIONINFO. `Set-OtzariaVersionInfo.ps1` מטמיע אותו (UpdateResource) על קובץ לא חתום בלבד, ומסרב לקובץ חתום ולקובץ שאינו ב-`product_identity.json`. נבדק מקומית: הקובץ ממשיך לרוץ אחרי ההטמעה.
הדוח `Get-OtzariaFileProperties.ps1 -Strict` מסמן חוסר מאפיינים ברכיבי אוצריא.

## סדר הפעולות בבנייה

קומפילציה, הטמעת VERSIONINFO (rc בקומפילציה, `Set-OtzariaVersionInfo.ps1` ל-Dart), `sign_tree.ps1`, אריזת ZIP/מתקינים, מניפסט, attestation. אין שינוי של קובץ אחרי החתימה.
