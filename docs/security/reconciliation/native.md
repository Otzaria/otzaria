# התאמת אזור ה-Native (Windows / macOS / Linux / Android) מול `upstream/dev`

בסיס: `upstream/dev` (678ac7f83) כולל את ההקשחה של ypl. הסנפשוט (`fix/round-snapshot`) נבנה על הגרסאות המקוריות שלי, ללא `95f9cf86e` וללא `87c718821`.
שיטה: לכל קובץ באזור נבדק `git diff upstream/dev integ/base`, ונבדק קומיט-קומיט שההקשחה של ypl לא נשחקה (מיזוג טקסטואלי נקי אינו הוכחה להתנהגות נכונה).
כל הראיות החיות הן של מאגר הניסוי `mmichaelush/otzaria-signing-validation` (מפתחות test בלבד; `Otzaria/otzaria` לא נגעו).
ענפי הניסוי בו: `pr6-native-1`, `pr6-native-2` (עץ האזור + גרסאות ה-snapshot של קבצי האזורים האחרים כדי שיריצו; אינם מיועדים למיזוג) ו-`pr6-native-dev-baseline` (`upstream/dev` + שורת `permissions` אחת).

## 1. מה ypl שינה באזור, ומה עלה על כל אחד

| קובץ | מה ypl הקשיח (95f9cf86e) | מה היה ב-snapshot | החלטה |
|---|---|---|---|
| `windows/sign_tree.ps1` | `NotSupportedFileFormat` הוא כשל ולא "מוחרג" | מדיניות רכיבים: כל קובץ PE (לפי כותרת) מסווג **לפני** שחותמים; קובץ שלא ברשימה, או סיומת הרצה שאינה PE, מבטלים את הריצה ללא חתימה | **שלי** (מכסה את כוונתו של ypl ומרחיבה אותה: גם קובץ PE שלא הוצהר עליו נעצר). `-Exclude` הוסר |
| `windows/verify_signatures.ps1` | אמון זמני: רק ב-CI (`GITHUB_ACTIONS`), רק לתעודה שהטביעה שלה מורשית, ומסירים רק מה שהריצה הוסיפה; `NotSupportedFileFormat` = כשל | אימות לפי מחלקות (otzaria/vendor/pinned/engine), אמון זמני ללא הגנות | **שילוב:** המדיניות שלי + בלוק האמון של ypl מילה במילה בלוגיקה (הועבר לתוך ה-`try` כדי שה-`finally` יסיר רק מה שנוסף). קובץ התנגשות; נפתר |
| `windows/import_certificate.ps1`, `remove_certificate.ps1` | סדר/ניקוי | לא שונו | נשאר של ypl (אומת: `git diff upstream/dev` ריק) |
| `macos/verify_app.sh` | השוואת entitlements ב-`plistlib` (בלי `plutil`) | השוואת JSON קנוני דרך `plutil` עם `\|\| true` שמבליע שגיאות | **של ypl** (מובנה, נכשל בקול). נשארו תוספותיי: `VERIFY_UNIVERSAL`, `VERIFY_HARDENED_RUNTIME`, אזהרת Mach-O שאינו universal |
| `macos/import_identity.sh`, `remove_identity.sh` | סדר, ניקוי זהות | לא שונו | של ypl |
| `macos/sign_app.sh` | סדר פנימי→חיצוני | הוספתי `MACOS_HARDENED_RUNTIME=1` (`--options runtime --timestamp`, מסרב ל-ad-hoc) | ypl + תוספת. ברירת המחדל זהה לשלו (`--timestamp=none`) |
| `linux/sign_rpm.sh` | ניקוי | לא שונה | של ypl |
| `android/apk_signer_certs.py` | קריאה בסטרימינג, בדיקת EOCD+הערה, מונע קריאת קובץ שלם לזיכרון | לא שונה (גם הקוד שלי ב-`aab_verify.py` לא תלוי בפונקציות הפנימיות) | של ypl; `test_android_and_cli` עוברת מעליו |
| `.github/workflows/signing_native_smoke.yml` | `gate` (run-ci), בדיקת "artifact מפורש לא נתמך" | שלבי smoke עם מדיניות הרכיבים, `checkout` מקובע ל-SHA | שניהם. ה-smoke של ypl נשאר כלשונו |
| `.github/workflows/signing_real_artifacts_smoke.yml` | `gate` | הוסר `-Exclude`; `-EngineSha256` | שניהם |

אומת שאף הקשחה של ypl באזור לא נפלה (`git diff upstream/dev HEAD` על `android/apk_signer_certs.py`, `import_*`, `remove_*`, `sign_rpm.sh`: ריק).

## 2. טבלת ההתאמה לפי נושא

| נושא | המקור (dev לפני) | מה ypl תיקן | מה היה ב-snapshot | נדרש עוד? | מה נבחר ולמה | בדיקת רגרסיה |
|---|---|---|---|---|---|---|
| Windows: זהות על רכיב של אוצריא | כל חתימת ספק תקינה התקבלה (`-AllowVendorSignatures`) | — | `components.json`: חתימת ספק על רכיב אוצריא נדחית | לא | **שלי**: המתג הכוללני הוסר; חשבון ברמת קובץ | `EnforcementTest.test_a_vendor_signed_file_is_not_accepted_for_an_otzaria_owned_component`; smoke: `vendor signature on an Otzaria-owned file` |
| Windows: רכיבי צד שלישי | הודרו בשם קובץ | — | שלוש מחלקות: `vendorSigned` (נושאים מורשים מ-allowlist), `pinnedUnsigned` (SHA-256), `engine` (חותם מהבנייה) | לא | **שלי**. החריגים מתועדים בקובץ ומוגנים בגיבוב | `test_a_pinned_third_party_binary_must_be_byte_identical`, `test_the_patched_engine_must_match_its_pinned_hash`, `test_a_vendor_component_that_is_unsigned_or_from_another_subject_fails` |
| Windows: אין דילוג שקט | `NotSupportedFileFormat` דולג | נכשל | גם קובץ עם סיומת הרצה שאינו PE, וקובץ PE שאינו ברשימה | לא | **שלי** (כולל של ypl) | `test_a_corrupt_dll_is_not_silently_skipped`, `test_file_mode_refuses_non_pe_and_unsigned_installers` |
| Windows: zstd | נוסף אחרי החתימה; ב-ARM64 `releases/latest` | — | `stage_third_party.ps1` לפני החתימה; גרסה+SHA-256 מקובעים (גם 7za) | **כן:** הבקשה ל-workflow בלי `continue-on-error` על שלב הקיבוע | **שלי** + בדיקה חדשה שנכשלת כשהשלב ניתן לדילוג | `WorkflowOrderTest.test_a_failed_staging_of_a_pinned_tool_fails_the_job` (נכשלת על ה-workflow של ה-snapshot, עוברת אחרי הסרת `continue-on-error`) |
| Windows: אמון זמני | מייבא כל תעודה ל-LocalMachine\Root | CI בלבד + טביעה מורשית + הסרה של מה שהוסף בלבד | ללא הגנות | **כן** (בדיקות; ההגנה עצמה אצל ypl) | **ypl** | חדשות: `test_temporary_trust_is_refused_outside_a_ci_runner`, `test_temporary_trust_is_refused_for_a_certificate_that_is_not_authorized` (נכשלו על הקוד של ה-snapshot, עוברות אחריו) |
| Windows: סדר חתימה | הבנייה → חתימה → zstd/Stamp אחרי | סדר תוקן | הכל לפני החתימה; אימות חוזר ב-job המתקין | לא | ypl + `WorkflowOrderTest` | `test_no_job_modifies_the_tree_after_the_final_signature` |
| Windows: מתקינים אמיתיים | לא נבדקו | — | `signing_install_windows.yml`: התקנה שקטה (רגיל/FULL/נייד), uninstaller חתום, x64 + ARM64 | — | **שלי** (הורץ: סעיף 3) | ריצה אמיתית |
| macOS: סדר/זהות/entitlements/חתימה מקוננת | ypl: סדר, ניקוי זהות | כן | זהה + אימות לכל עותק (DMG, zip, FULL, מסייע, חבילת עדכון) | לא | ypl + שלי | `test_macos_wiring.py` (13), `VerifyEntitlementsBehaviourTest` (חדש, התנהגותי ולא grep) |
| macOS: Gatekeeper | לא נמדד | — | מדידה על האפליקציה האמיתית, arm64 ו-Intel | לא | ראו סעיף 4 | ריצה אמיתית + `macos_gatekeeper_matrix.sh` |
| macOS: Developer ID | אין | — | `notarize.sh`, `MACOS_HARDENED_RUNTIME` (מומש, **לא נוסה מול Apple**) | — | שלי | `test_apple_developer_id.py` (35, מהם 8 מדולגים ב-Windows: רצים ב-Linux/macOS) |
| Linux: RPM שלא ניתן להתקנה ב-Fedora | — | — | `patch_rpm_spec.sh` + `assert_rpm_private_libs.sh` + `requires` ב-`make_config.yaml` | ראו סעיף 5 | שלי | `test_rpm_spec_filters.py` (10), ריצת Fedora x86_64 + aarch64 |
| Linux: DEB deps | — | dev תיקן ב-9.11 (`021e0eed0`, `aea658eab`) | בדיקת ההתקנה | לא | dev | ריצת Ubuntu/Debian x86_64 + aarch64 |
| Linux: RPM מאומת במפתח ציבורי בלבד | — | — | rpmdb זמני + `--import`; שלילי: בית, מפתח אחר, לא חתום | **כן:** התקנת `git` בקונטיינר (סעיף 5) | שלי | `check_rpm_package.sh` |
| Android: AAB | אין אימות | — | `aab_verify.py`, מפתח העלאה מול מפתח חתימה של Google, Attestation ל-AAB | לא | שלי | `test_android_aab.py` (29), `signing_android_verify` |
| Android: עדכון על אמולטור | לא נבדק | — | אותו מפתח שומר נתונים, מפתח אחר נדחה | — | שלי. **בדיקה עם מפתח test אינה הוכחה לעדכון במפתח הייצור** | ריצה אמיתית |

## 3. הוכחות (ריצות אמיתיות, מאגר הניסוי, ענפים `pr6-native-1..3`)

| Workflow | תוצאה | ריצה |
|---|---|---|
| Signing Native Smoke (Windows x64+ARM64, macOS, RPM ×3, APK) | הצליח | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285609904 |
| Signing Real Artifacts Smoke (APK/RPM/עץ Windows/app macOS של 0.9.98.3) | הצליח | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285615209 |
| Signing Install Windows (`windows-latest` x64, `windows-11-arm`) | הצליח | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285620253 |
| Signing Install macOS (`macos-latest` arm64, `macos-15-intel`, חבילת עדכון) | הצליח | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285626189 |
| Signing Linux Install, ריצה ראשונה | **נכשלה**: `git` חסר בקונטיינר ה-Fedora (`new_openpgp_keys.sh` של dev דורש אותו מאז ההקשחה; ההפקה נכשלה בשקט והכשילה את כל בדיקות החתימה והמשך) | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285631465 |
| Signing Linux Install אחרי התיקון (Fedora, Ubuntu, Debian × x86_64+aarch64, FULL, מסייעים, החלפה אטומית, בדיקות Dart) | הצליח (`ALL CHECKS PASSED`) | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46286437778 |
| Signing Linux Install על חבילות שנבנו מ-`upstream/dev` הנוכחי (`source_run=46285809900`; RPM, DEB, FULL; x86_64 + aarch64) | הצליח; ה-RPM של dev **נושא את הפגמים** (הוכחה בסעיף 5.1) ותיקון הסינון מוכח | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46287981514 |
| Build, Release and Announce של `upstream/dev` (`build_linux` בלבד, ללא שחרור; מקור החבילות) | הצליח (אחרי תיקון `permissions`; ללא התיקון: `startup_failure`, ריצה 46285660791) | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285809900 |
| Signing Android Verify (Python עם JDK, AAB, FULL רב-כרכי, אמולטור API 34) | הצליח | https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285641557 |

פרטים מהרצות (שורות מהלוגים):

* Windows (ARM64): עץ 0.9.98.3 שפורסם נכשל במדיניות: `Windows verification: 39 files; 0 signed by Otzaria, 12 vendor-signed (allow-listed), 1 hash-pinned, 1 pinned engine; 25 problems`;
  אחרי `sign_tree.ps1`: `Windows verification: 39 files; 25 signed by Otzaria, 12 vendor-signed (allow-listed), 1 hash-pinned, 1 pinned engine; 0 problems`; הרצה שנייה: `0 to sign, 25 already signed by Otzaria` (אידמפוטנטי).

## 4. macOS: החלטה על סמך מדידה

הכלל מהסיכום: אם זהות עצמית מחמירה מדידות לעומת ad-hoc, **משחררים ad-hoc** (ועם חתימת הפצה חיצונית עד Developer ID). נמדד מחדש בריצה 46285626189 על האפליקציה האמיתית של 0.9.98.3
(`macos-latest`: macOS 26.7.2, arm64; ו-`macos-15-intel`), אחרי הורדה מדומה (quarantine):

| וריאנט | `spctl` על ה-app | `spctl` על DMG | הרצה ישירה | `open -a` |
|---|---|---|---|---|
| A. ad-hoc (כפי שפורסם) | `rejected` | `rejected (no usable signature)` | רץ | אין תהליך אחרי 20 שניות (חלון Gatekeeper) |
| B. זהות עצמית | `rejected origin=otzaria.org (TEST)` | `rejected (no usable signature)` | רץ | כמו A |
| C. בלי חתימה | `rejected (no usable signature)` | `rejected` | arm64: `Abort trap` (134) | כמו A |

Gatekeeper חוסם את A ואת B באותה צורה, בלי הודעה חמורה יותר. שורת ההכרעה של הסקריפט: `the self-signed identity is NOT measurably worse than ad-hoc on this host`.
המדד היחיד ששונה הוא ה-designated requirement בין גרסאות: ad-hoc `cdhash H"…" or cdhash H"…"` משתנה בכל גרסה (הרשאות Keychain/TCC מתאפסות בעדכון), אצל זהות עצמית
`identifier "com.example.otzaria" and certificate root = H"…"` יציב. **אין טענה ש-self-signed מוכר ל-Gatekeeper או "טוב יותר" בכל מובן אחר**; ההמשכיות הזו מותנית בשימוש באותה תעודה בכל הגרסאות
(החלפת הזהות תאפס אותה פעם אחת). נשארים `self_signed` (`policy.json`); `ad_hoc` נבחר בתצורה בלבד, ללא שינוי בשלבי האריזה (הוא בבעלות סוכן השער ואינו נוגע ב-Gatekeeper). לא הוחלש שום דבר ב-Gatekeeper.

לא נמדד: ההודעה המדויקת שהמשתמש רואה, הנחיות TCC/Keychain בפועל, ו-Developer ID/notarization מול Apple (אין חשבון).

## 5. Linux: אימות מול `dev` הנוכחי

* **DEB:** `dev` כבר תיקן את התלויות ב-`021e0eed0`/`aea658eab` (9.11): `linux/packaging/deb/make_config.yaml` מצהיר `libcurl4`, `libwayland-server0`, `libgles2` ועוד. ה-DEB המפורסם (0.9.98.3, מ-2.11) עדיין חסר אותן (`KNOWN DEFECT` בריצה 46286437778).
* **RPM:** `linux/packaging/rpm/make_config.yaml` של `dev` עדיין `requires: []`, ובשלב `Build and Patch Linux RPM package` של `dev` אין סינון Provides/Requires.
  על ה-RPM של 0.9.98.3: 229 Provides ו-125 Requires של ספריות פרטיות, ו-`libcurl.so.4(CURL_OPENSSL_4)(64bit)` ש-Fedora אינה מספקת: `dnf` מסרב להתקין (`nothing provides libcurl.so.4(CURL_OPENSSL_4)(64bit)`).
  הבדיקה על חבילה שנבנתה מ-`dev` הנוכחי: ראו סעיף 5.1.
* **תיקון `requires`** ב-`linux/packaging/rpm/make_config.yaml` (`libGLESv2.so.2()(64bit)`): בלעדיו האפליקציה קורסת ב-Fedora מינימלי (`Couldn't open libGLESv2.so.2`).
  זה תיקון אריזה טהור ולא קשור לחתימה: **אפשר לפצל ל-PR קטן נפרד** (קובץ אחד + `patch_rpm_spec.sh` אינו תלוי בו).
* **x64 + ARM64**, FULL (מבנה + החלפה אטומית + גלגול לאחור), מסייע ההורדה (בנייה, C test-suite, tarball שפורסם): הצליחו (ריצה 46286437778).
* **שינוי בדרישות הבדיקה:** `new_openpgp_keys.sh` של `dev` דורש `git` (מסרב לכתוב לתוך עץ git). `check_rpm_package.sh` מתקין `git` וכשל ביצירת מפתחות עוצר מיד (`exit 2`) במקום להכשיל עשרות בדיקות בשרשרת.

### 5.1 חבילות שנבנו מ-`upstream/dev` הנוכחי (ולא רק החבילה המפורסמת)

`upstream/dev` המדויק (+ שורת `permissions` אחת, סעיף 7 ב-`workflow-requests-native.md`) הורץ במאגר הניסוי, `build_linux` בלבד, x86_64 ו-aarch64, בלי חתימה ובלי שחרור:
https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46285809900 (`create_release=false`). את הארטיפקטים `otzaria-linux-{deb,rpm}[-arm64]` שלה התקנתי בקונטיינרים נקיים
(קלט `source_run` החדש של `signing_install_linux.yml`): https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46287981514 (הצליח).

| חבילה מ-`dev` | ממצא | מסקנה |
|---|---|---|
| RPM x86_64 ו-aarch64 | `provides its own private libraries (229 capabilities)`, `requires its own private libraries (123 capabilities)`, `libcurl.so.4(CURL_OPENSSL_4)(64bit)`, חסר `libGLESv2.so.2()(64bit)`; ב-Fedora 42: `nothing provides libcurl.so.4(CURL_OPENSSL_4)(64bit) needed by otzaria-0.9.98+99803-99803.x86_64` | **הממצא עדיין קיים ב-`dev` הנוכחי** ו-`dnf` מסרב להתקין. אותו payload אחרי `patch_rpm_spec.sh` (בקונטיינר הבנייה, `rpm 4.18` על `debian:bookworm`): `no private library in Provides or Requires, no CURL_OPENSSL requirement`, `ALL CHECKS PASSED` |
| DEB x86_64 ו-aarch64 (Ubuntu 24.04, Debian bookworm) | `ALL CHECKS PASSED` ללא `KNOWN DEFECT` | **תוקן ב-`dev`** (`021e0eed0`, `aea658eab`); אין צורך בתיקון נוסף |
| FULL (מבנה, החלפה אטומית, גלגול לאחור), x86_64 ו-aarch64 | `ALL CHECKS PASSED` | תקין |

חתימת RPM במפתח test מאומתת עם המפתח הציבורי בלבד ב-rpmdb ריק (`rpm -K`), ובשלילה: מפתח אחר, בית שהשתנה, חבילה לא חתומה ו-`dnf` עם `localpkg_gpgcheck=1`: כולם נדחים.

## 6. Android

אין החלפת מפתח ואין מפתח ייצור בשום מקום. נבדק עם מפתחות test בלבד: AAB (חתום, חבילה שונתה, מפתח אחר, לא חתום, מורחב), הבחנה בין מפתח העלאה (אותו Keystore של ה-APK הישיר) לבין מפתח החתימה של Google Play (לא נמצא אצלנו; Google מחתימה מחדש),
חבילת FULL רב-כרכית שה-APK הסופי בתוכה, אמולטור (API 34): אותו מפתח מתעדכן ושומר נתונים, מפתח אחר נדחה (`INSTALL_FAILED_UPDATE_INCOMPATIBLE`), וה-APK הרשמי שפורסם מותקן, עולה, וטביעת החותם שלו נבדקת מול ה-keyring.
**בדיקת מפתח test אינה הוכחה שעדכון במפתח הייצור יעבוד**; את זה יכול לבדוק רק בעל המפתח (`OWNER-ACTIONS.md`).
שינוי בתוך האזור: `deploy-google-play.yml` קובע `SIGNING_ENVIRONMENT: production` בשלב האימות (משתנה מאגר אינו מחליף זהות מורשית בהפצה ל-Play).

## 7. בדיקות מקומיות (Python, מתוך `tool/`)

הורצו על עץ ניסוי: ענף `pr6/native` + גרסאות ה-snapshot של 20 הקבצים שבבעלות סוכנים אחרים וקיימים בהם סימוני התנגשות (`cli.py`, `policy.py`, ה-workflows וכו'), כי בלעדיהם אי אפשר לייבא את הבדיקות.
**זה אינו עץ הסופי של האיחוד:** הרצה חוזרת נדרשת אחרי שהסוכנים האחרים סיימו.

| מודול | שורת התוצאה |
|---|---|
| `test_windows_components` (עם `continue-on-error` שהוסר משלבי הקיבוע, כבקשה) | `Ran 38 tests in 77.433s` / `OK` |
| `test_windows_components` על ה-workflow של ה-snapshot (עם `continue-on-error` על הקיבוע) | `Ran 38 tests in 45.735s` / `FAILED (failures=1)`: `test_a_failed_staging_of_a_pinned_tool_fails_the_job` (זו הבדיקה שנכשלת לפני ועוברת אחרי) |
| `test_macos_wiring` | `Ran 13 tests in 5.803s` / `OK` |
| `test_apple_developer_id` | `Ran 35 tests in 4.092s` / `OK (skipped=8)` (8 דורשים bash+python3 תקין: לא רצו ב-Windows) |
| `test_android_aab` | `Ran 29 tests in 0.030s` / `OK (skipped=11)` |
| `test_android_full_bundle` | `Ran 15 tests in 0.223s` / `OK (skipped=3)` |
| `test_android_workflows` | `Ran 6 tests in 1.155s` / `OK` |
| `test_android_and_cli` | `Ran 17 tests in 0.095s` / `OK (skipped=1)` |
| `test_linux_android_ci_files` | `Ran 9 tests in 0.142s` / `OK (skipped=1)` |
| `test_linux_release_coverage` | `Ran 11 tests in 0.020s` / `OK` |
| `test_rpm_spec_filters` | `Ran 10 tests in 8.867s` / `OK` |
| `test_workflow_scripts_syntax` | `Ran 3 tests in 118.741s` / `OK` |
| `test_provider_swap` | `Ran 9 tests in 0.021s` / `OK (skipped=4)` |

בדיקות שנכשלו לפני התיקון ועברו אחריו: `VerifyEntitlementsBehaviourTest` (5, חדשות; הבדיקה הישנה שחיפשה `plutil` בטקסט נכשלה על `verify_app.sh` של ypl ולכן הוחלפה בבדיקה התנהגותית, לא הוחלשה),
`test_temporary_trust_is_refused_outside_a_ci_runner` ו-`test_temporary_trust_is_refused_for_a_certificate_that_is_not_authorized` (נכשלו על `verify_signatures.ps1` של ה-snapshot), `test_a_failed_staging_of_a_pinned_tool_fails_the_job`.
`bash -n` על 19 סקריפטי shell של האזור, ו-Parser של PowerShell על 9 סקריפטי `.ps1`: 0 שגיאות.

## 8. מה לא הורץ / לא הושלם

* ריצה מלאה של `build-and-announce.yml` המשולב: ה-workflow עדיין עם סימוני התנגשות (בעלות סוכן השער). הבקשות במסמך `workflow-requests-native.md`.
* Developer ID / notarization מול Apple, מפתחות ייצור, עדכון Android במפתח הייצור: חסם אנושי.
* ספרייה אמיתית במתקין FULL (תוכן ממלא-מקום, הסקריפט אמיתי); אשף התקנה עם ממשק; הרצת האפליקציה המותקנת ב-Windows.
* "מעדכן לפני/אחרי" ב-Windows: בבעלות סוכני זרימת העדכון (`signing_update_e2e.yml`).
