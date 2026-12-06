# בקשות ל-`build-and-announce.yml` מאזור ה-Native

הסוכן של שער השחרור הוא הבעלים של `build-and-announce.yml` ו-`signing_guard.yml`. כאן מה שאזור ה-Native (Windows / macOS / Linux / Android)
צריך שיהיה בקובץ אחרי המיזוג. הנוסח המלא של כל שלב כבר קיים ב-`fix/round-snapshot` (`git show fix/round-snapshot:.github/workflows/build-and-announce.yml`);
כאן המיקום, הארגומנטים, והסיבה. כל סעיף מכוסה בבדיקה ב-`tool/signing/tests` (מצוין בסוגריים), כך שסטייה תיתפס ב-`signing_guard`.

**עיקרון:** בכל מקום ששני הצדדים שינו את אותו שלב, נשמר הסדר/הניקוי/ה-fail-fast של ypl (95f9cf86e, 87c718821) והתוספת שלי מונחת עליו. שום `continue-on-error` על חתימה או אימות.

## Windows (x64 וגם ARM64: אותו דבר בשני ה-jobs)

1. **קיבוע כלי צד שלישי לפני החתימה.** אחרי `Stamp installed release (...)` ולפני `Import the Windows signing certificate` להוסיף
   `Stage pinned third-party tools (x64)` / `(ARM64)` עם
   `./tool/signing/windows/stage_third_party.ps1 -Destination "build\windows\<arch>\runner\Release" -Tool zstd.exe`.
   **למחוק** את `Stage zstd for small updates (x64)` ו-`(ARM64)` של dev: הם מושכים `releases/latest` ללא אימות, והשלב של ARM64 רץ *אחרי* החתימה.
   **בלי `continue-on-error`** על השלב החדש: הסקריפט מוחק הורדה שלא תואמת את הקיבוע וזורק; `continue-on-error` הופך נכס מוחלף לדילוג שקט.
   (`WorkflowOrderTest.test_a_failed_staging_of_a_pinned_tool_fails_the_job`, `test_no_job_modifies_the_tree_after_the_final_signature`).
   ב-dev (ypl) השלב הישן הוא `continue-on-error: true`; בשחרור חתום זה לא מתקבל.
2. **החתימה והאימות לפי מדיניות הרכיבים.** בשלב `Sign the Windows binaries (x64|ARM64)`:
   `./tool/signing/windows/sign_tree.ps1 -Root "build\windows\<arch>\runner\Release"` (בלי `-Exclude`) ואחריו
   `./tool/signing/windows/verify_signatures.ps1 -Root "build\windows\<arch>\runner\Release" -ExpectedSha256 $env:WINDOWS_SIGNING_SHA256 -EngineSha256 $env:PATCHED_FLUTTER_DLL_SHA256`
   (בלי `-AllowUnsigned` ובלי `-AllowVendorSignatures`: הם **הוסרו** מהסקריפט, והשארתם תכשיל את הריצה).
   הסדר בתוך ה-job נשאר כמו אצל ypl: בנייה, מעדכן, Stamp, כלי מקובע, ייבוא תעודה, חתימה, אימות, ZIP, מתקינים, מניפסט
   (`test_the_final_verification_runs_on_what_is_packed`).
3. **חותם המנוע עובר ל-job המתקין.** אחרי השלב הקודם: `Record the pinned engine hash (x64|ARM64)` (כותב `$env:PATCHED_FLUTTER_DLL_SHA256` ל-`engine-pin/engine-sha256-<arch>.txt`)
   ו-`Upload the engine pin (x64|ARM64)` (`otzaria-engine-pin-<arch>`). ב-`build_windows_installer`: `Download the engine pins`, ואז
   `Verify the signed trees the installers are built from` (`verify_signatures.ps1 -Root <tree>` לכל ארכיטקטורה עם `-EngineSha256` מהקובץ שירד)
   **לפני** כל `ISCC`. כך העץ שהמתקינים אורזים הוא העץ שנחתם ואומת, גם אחרי הפריסה מה-ZIP.
4. `installer/download_full_installer_assets.ps1` כבר קורא ל-`stage_third_party.ps1 -Tool zstd.exe, 7za.exe`; ב-job של המתקין
   `stage_third_party.ps1 -VerifyOnly -Destination installer -Tool zstd.exe,7za.exe` מאמת כלים שהועברו כארטיפקט.
5. `trigger_microsoft_store_deploy` חסר `permissions:` ולכן **ה-workflow של dev עצמו נכשל בהפעלה** (`startup_failure`): `deploy-microsoft-store.yml` מבקש
   `actions: read` ואילו ה-workflow הקורא מעניק `contents: write` בלבד. ראיה: ריצה [46285660791](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285660791)
   (`upstream/dev` מדויק: `startup_failure`) מול ריצה [46285809900](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285809900) (אותו קובץ + `permissions: {contents: read, actions: read}` על ה-job הקורא: רץ).
   לפי הנוסח שב-snapshot. (לא קשור לחתימה, אבל חוסם כל שחרור; נמצא בזמן אימות ה-Linux.)

## macOS

6. `Re-sign and verify the app bundle`: להוסיף ל-`verify_app.sh` את `VERIFY_UNIVERSAL=1` ו-`VERIFY_HARDENED_RUNTIME="${MACOS_HARDENED_RUNTIME:-0}"` (בנוסף ל-`VERIFY_ENTITLEMENTS_FILE` הקיים).
   `verify_app.sh` עצמו נשאר עם בדיקת ה-entitlements של ypl (`plistlib`, השוואת plist שלמה) ועם ה-`VERIFY_*` שלי.
7. אחרי יצירת ה-DMG, ה-zip של העדכון וחבילת ה-FULL: `Verify the signed app inside the DMG, the update zip and the FULL bundle` (`hdiutil attach`, `ditto -x -k`, `bsdtar -xf`, `zstd -dc --long=27`;
   על כל עותק `verify_app.sh` עם `VERIFY_UNIVERSAL=1 VERIFY_ENTITLEMENTS_FILE=macos/Runner/Release.entitlements`) לפני `Upload`. (`test_macos_wiring.py`).
8. נתיב Developer ID (לא נוסה מול Apple): `Resolve the macOS signing provider`, `Notarize and staple the app` ו-`Notarize and staple the DMG` רצים רק כש-`signing.macos.provider == apple_developer_id`;
   אין נסיגה לספק חלש יותר בכישלון. `notarize.sh <artifact> [<app>]` נקרא עם הסודות מהסביבה בלבד.

## Linux

9. `Build and Patch Linux RPM package`: אחרי `RPM_LIB_SO=...`/`bundle_wpe.sh` ולפני `rpmbuild`: `bash tool/signing/linux/patch_rpm_spec.sh "$SPEC_FILE" "$(dirname "$RPM_LIB_SO")/.."`;
   אחרי `rpmbuild`: `bash tool/signing/linux/assert_rpm_private_libs.sh "$RPM_TOP_DIR_ABS"/RPMS/*/*.rpm`. הערך `matrix.arch` עובר דרך `env: OTZARIA_MATRIX_ARCH` (לא ביטוי בתוך `run`).
   **הראיה שהבעיה קיימת גם ב-dev הנוכחי:** ראו `native.md` (בנייה של `upstream/dev` ב-CI והתקנתה ב-Fedora).
10. `Sign the RPM package`: **להשאיר את הנוסח של dev** (`fingerprints=$(... --require)` ו-`package_paths=$(find ...)`). הנוסח שב-snapshot (`< <(python3 ...)`) מסתיר את קוד היציאה של `cli.py authorized`.
    בלי שינוי חוץ מהסוד של ריצת `signing_validation`.

## Android

11. `build_android`: `The uploaded APK is the verified file` (אחרי `Verify APK`) ו-`Record the native signature evidence (build_android)` כמו ב-snapshot.
12. `deploy-google-play.yml` (קובץ של האזור הזה, כבר מעודכן ב-PR הזה): שלבי `Verify the AAB signature (upload key)`, `Attest the AAB ...`, `Keep the uploaded AAB for audit`, וההרשאות
    `id-token: write` ו-`attestations: write` ל-job. **ה-job הקורא `trigger_google_play_deploy` ב-`build-and-announce.yml` חייב להעניק אותן** (`contents: read`, `id-token: write`, `attestations: write`),
    אחרת GitHub דוחה את ה-workflow בהפעלה כמו בסעיף 5.
    שלב האימות קובע `SIGNING_ENVIRONMENT: production` במפורש: משתנה מאגר אינו יכול להחליף את זהות המפתח המורשית בהפצה ל-Play.

## ראיות native לשער

13. כל job (`build_windows`, `build_windows_arm64`, `build_windows_installer`, `build_macos`, `build_linux`, `build_android`) מסיים ב-`Record the native signature evidence (<job>)`
    (כבר נכתב ב-snapshot): ה-sha256 של הקובץ הסופי שמועלה + טביעת החותם. זו הקלט של `check_native_signatures` של השער; הוא באחריות סוכן השער.
