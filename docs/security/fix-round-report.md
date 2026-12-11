# דוח סבב התיקונים, ה-QA והכיסוי

> **מבנה המסמך:** סעיף "מצב נוכחי" מתאר את הקוד בענף `fix/signing-7-followup`. כל מה שאחריו (סעיפים 1–7) הוא **היסטוריה**: מה נמצא ותוקן בכל סבב, כפי שנרשם בזמנו.
> תיאור היסטורי שנבדל מהמצב הנוכחי מסומן "(היסטורי)". באינטגרציה על `upstream/dev` אימות ה-Attestations הוחלף ל-`gh attestation verify` בלבד
> (בלי `attestation.py`/`sigstore`; `test_attestation_crypto.py` הפך ל-`test_attestation_gh.py`); מה נבחר בכל נושא ולמה: [`reconciliation/gate.md`](reconciliation/gate.md).

## מצב נוכחי (7.12.2026)

> **המערכת עדיין אינה מוכנה לפרסום רשמי.** לא פורסם שחרור חתום, והצינור המלא לא עבר מקצה לקצה בריצה אחת (הריצה האחרונה במאגר האימות נעצרה בשער, ראו להלן). הפעולות שנותרו לבעל הארגון: [`OWNER-ACTIONS.md`](OWNER-ACTIONS.md).

| נושא | מצב בקוד |
|---|---|
| מצב השער | `tool/signing/policy.json`: `enforcement.mode` = `enforce`, `allowFallbackToWeakerProvider` = `false`. אין "חריג מעבר": פרסום רשמי נדחה אם המדיניות אינה `enforce` (`72760527c`); הבדיקות שמדמות `report` עושות זאת בקובץ מדיניות זמני (`f8abff11b`) |
| Keyring | `tool/signing/keys/keyring.json`, `keyringVersion` 5, חמישה מפתחות production פעילים: `android-release-2026` (הקיים, ללא שינוי), `release-manifest-2026-production`, `linux-rpm-2026-production`, `macos-signing-2026-production`, `windows-signing-2026-production`. באפליקציה מקובעת טביעה אחת (`kTrustedReleaseKeyFingerprints`: ההפצה) |
| ספק macOS | `self_signed` (זהות `otzaria.org`). חתימת ה-ad-hoc היא רק חזרה של בנייה בלי סודות (לא שחרור רשמי) וספק שנבחר בתצורה בלבד; היא אינה הספק הנוכחי. ראו `code-signing.md` |
| חוזה תוצרים לכל job | `assets.contract` / `check_job_contract`: לכל job רשימת קבצים `required` / `optional` / `not-required`; רשומה חסרה, ריקה, או בלי תוצר חובה חוסמת (`missing-record`, `empty-record`, `missing-artifact`). ראו `release-verification.md` |
| הצמדת זהות ה-Release | `verified-assets.json` מקבע `id`, `tag_name`, `target_commitish`; שינוי באחד חוסם בכל מצב (`release-identity`) |
| Windows ARM64 | בהפצה מלאה חובה: `policy-check` נכשל מוקדם אם `build_windows_arm64` כבוי, והשער נכשל (`windows-arm64`) גם על `skipped`; כש-ARM64 אינו חלק מהשחרור, התוצרים שלו `not-required` |
| זהות חותם | `signer_identity` קורא את החותם מהתוצר עצמו. ב-RPM: מזהי המפתח בכותרת, ותת-מפתח נפתר לטביעה הראשית; `20d8d53a2` מעביר את המפתח הציבורי הזמני של RPM לשלב הראיות כדי שהפתרון יצליח |
| ניקוי טיוטת אימות | ה-job `cleanup_validation_draft` רץ ב-`always()` גם כש-`create_release` נכשל או מדולג (`abef35e8e`) |
| Immutable releases | כבוי בכוונה, בגלל סנכרון הספרייה: [`library-sync-immutable.md`](library-sync-immutable.md) |

### ריצות מלאות של `build-and-announce.yml` במאגר האימות (מפתחות test בלבד)

מאגר: `mmichaelush/otzaria-signing-validation`, ענף `pr6-final`, מצב `signing_validation`, `workflow_dispatch`. ה-jobs בונים תוצרים **אמיתיים** מקוד המאגר (לא fixtures). המפתחות הם מפתחות test שנוצרים בריצה; אף סוד production לא נגע בריצות האלה.
משכי ה-jobs הם זמן קיר מ-`startedAt` עד `completedAt` ש-GitHub דיווח.

| commit | OS | job | run link | result | fixture או תוצר אמיתי | Test / Production |
|---|---|---|---|---|---|---|
| `ad90b4159` | Linux x86_64 | `update_packages_linux` (שלב `Publish differential update packages (Linux)`) | [47699826582](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47699826582) | נכשל אחרי 33 דק' 29 שנ' (שלב שחרג מ-30 דק') | תוצר אמיתי | Test |
| `ad90b4159` | Windows ARM64 | `build_windows_arm64` (שלב `Upload release assets`) | [47699826582](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47699826582) | בוטל אחרי 6 שע' 0 דק' 16 שנ' (תקיעה בהעלאה); `build_windows_installer` ו-`update_packages_windows` רצו רק אחרי הביטול | תוצר אמיתי | Test |
| `ad90b4159` | Windows x64, macOS, Linux, Android | `build_windows` (19 דק' 45 שנ'), `build_macos` (45 דק' 4 שנ'), כל 8 ה-jobs של `build_linux`, `build_android`, `build_android_full`, `update_packages_macos` | [47699826582](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47699826582) | הצליחו; `create_release` דולג בגלל הכשלים | תוצר אמיתי | Test |
| `e537ca3d1` | macOS | `build_macos` (שלב `Upload release assets`) | [47834681012](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47834681012) | נכשל אחרי 46 דק' 30 שנ': חסר GNU `timeout` ב-runner של macOS בהעלאה; תוקן ב-`ae2f31dc1` (כבר ב-upstream); `update_packages_macos` ו-`create_release` דולגו | תוצר אמיתי | Test |
| `e537ca3d1` | Windows ARM64, Linux, Android, Windows x64 | `build_windows_arm64` (21 דק' 10 שנ'), `update_packages_linux` (26 דק' 20 שנ'), `build_windows`, `build_android`, `build_android_full`, `build_windows_installer`, `update_packages_windows`, כל jobs של Linux | [47834681012](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47834681012) | הצליחו | תוצר אמיתי | Test |
| `1d08cf6b7` | Linux x86_64 ו-aarch64 | `Linux rpm x86_64` (14 דק' 11 שנ'), `Linux rpm aarch64` (13 דק' 22 שנ'), שלב `Record the native signature evidence (build_linux)` | [47879771084](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47879771084) | נכשלו: ראיית חתימת ה-RPM לא פתרה תת-מפתח למפתח הראשי; תוקן ב-`20d8d53a2`; `update_packages_linux` ו-`create_release` דולגו, `build_macos_verifier` בוטל | תוצר אמיתי | Test |
| `1d08cf6b7` | Windows, macOS, Android | `build_windows`, `build_windows_arm64` (24 דק' 33 שנ'), `build_macos` (47 דק' 7 שנ'), `build_android`, `build_windows_installer`, `update_packages_windows`, `update_packages_macos`; `cleanup_validation_draft` (3 שנ') | [47879771084](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47879771084) | הצליחו | תוצר אמיתי | Test |
| `f6131c128` | Linux, Windows, macOS, Android | כל jobs הבנייה והאריזה, כולל שני jobs של RPM (ראיית החתימה עברה אחרי התיקון) ו-`update_packages_*` | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | הצליחו | תוצר אמיתי | Test |
| `f6131c128` | Linux (runner של `create_release`) | `create_release`, שלב `Release verification gate` (80 שנ'; ה-job כולו 4 דק' 54 שנ') | [47897509691](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/47897509691) | נכשל: `20 finding(s), PUBLICATION BLOCKED`. כל 20 הממצאים מסוג `update-package`: חבילות העדכון (`otzaria-update-{windows,linux,macos}-*`) מצביעות על `0.9.98.3_22` ולא על ה-Release של הריצה (`signing-validation-47897509691-1`). `cleanup_validation_draft` הצליח (5 שנ'). **הסיבה: פגם בשער. כלל חבילות העדכון השווה את היעד לתג הטיוטה, וטיוטת ניסוי נושאת תג זמני. תוקן ב-`21161bc6b` (`--update-target-tag`); ריצה חוזרת: 47912326672** | תוצר אמיתי | Test |

הערה: הריצה `47897509691` הייתה בתהליך כשנתבקש העדכון הזה. בזמן הכתיבה GitHub מדווח שהיא הסתיימה ב-`failure`, ולכן השורה האחרונה מתעדת את התוצאה בפועל ולא "בתהליך". ה-HEAD של הענף (`4019f52b0`) מאוחר מ-`f6131c128` (אחריו רק מסמכים ובדיקות עדכון ב-Dart), ולכן אף ריצה אמיתית עדיין לא רצה על ה-HEAD עצמו.

### מה עדיין לא הוכח (מצב נוכחי)

* שחרור רשמי חתום במפתחות production, והשער על שחרור כזה. כל הריצות לעיל הן במפתחות test בלבד.
* ריצה אחת של `build-and-announce.yml` שמגיעה ל-`create_release` ועוברת את השער (הריצה האחרונה נעצרה ב-20 ממצאי `update-package`).
* סיבת התקלות של `update_packages_linux` (חריגה מ-30 דק' ב-`ad90b4159`) ושל `build_windows_arm64` (תקיעה בהעלאה): בריצות הבאות שניהם עברו, אבל הסיבה לא נחקרה ולא תועדה.
* ספרייה אמיתית (20 GB), Gatekeeper בפועל, Developer ID מול Apple, מכשיר Android פיזי: כפי שבסעיף 5.

---

# היסטוריה

הסעיפים שלהלן נכתבו בסבבים קודמים (29.11.2026 עד 6.12.2026). הם מתעדים מה נמצא ותוקן, ולא את הקוד הנוכחי.

## 1. איך נבדק (היסטורי, 29.11.2026)

* **סביבת ניסוי אמיתית:** מאגר ציבורי זמני `mmichaelush/otzaria-signing-validation` (Actions פעיל, בלי סודות; המפתחות נוצרים בריצה). בו הורצו ה-workflows, כולל ריצת `build-and-announce.yml`
  במצב `signing_validation`. אין בו פרסום, חנויות או פורום.
* **Attestations אמיתיים:** `signing_e2e_validation.yml` יוצר Attestations של GitHub על טיוטה זמנית, מריץ את השער ב-`enforce` ומכשיל במכוון ארבעה תרחישים. הוכחה: ריצה
  [46262619428](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46262619428) (שער: `0 finding(s), publication allowed`; סירוב בשלושה תרחישי שלילה; `gh attestation verify` עצמאי עבר; הטיוטה נשארה טיוטה וללא תג).
  ה-Attestation האמיתי נשמר כ-fixture ומאומת **אופליין** ב-`test_attestation_crypto.py`.
* **תוצרים אמיתיים** (0.9.98.3): APK, RPM, DEB, עץ ההתקנה של Windows, ה-app של macOS: בדיקות `signing_real_artifacts_smoke.yml` וההתקנות האמיתיות שבסעיף 4.
* **ריצה מלאה של `build-and-announce.yml` במצב בדיקה** ([46264445552](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46264445552)): preflight, bump, draft, ספרייה, Windows x64 ו-ARM64, מתקין Windows, Android, כל 8 עבודות Linux (כולל חתימת RPM במפתח test) — **הצליחו**.
  נכשלו: `build_macos` (באג אמיתי שנמצא בריצה ותוקן: `\n` מילולי בשלב ייבוא הזהות), `build_android_full` (חסרה טביעת ה-test; תוקן), `update_packages_*` (אין שחרור קודם במאגר הניסוי; בריפו הרשמי המקור הוא `Otzaria/otzaria`).
  בגלל הכשלים `create_release` לא רץ בריצה הזו. (היסטורי: ריצות מלאות מאוחרות יותר, הכשלים שלהן והתיקונים: סעיף "מצב נוכחי".)

| commit | OS | job | run link | result | fixture או תוצר אמיתי | Test / Production |
|---|---|---|---|---|---|---|
| `f4227fb80` | לא נמדד (job אחד ב-Linux לפי ה-workflow) | `Signing E2E Validation` (Attestations אמיתיים, שער ב-`enforce`, ארבעה תרחישי שלילה) | [46262619428](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46262619428) | הצליחה (29.11.2026, כ-1 דק' 25 שנ' בסך הכול) | טיוטה זמנית אמיתית, תוצרי בדיקה | Test |
| `a55b47b9a` | Windows, Linux, Android, macOS | `Build, Release and Announce` מלא במצב בדיקה | [46264445552](https://github.com/mmichaelush/otzaria-signing-validation/actions/runs/46264445552) | נכשלה (29.11.2026, כ-41 דק' בסך הכול): `build_macos`, `build_android_full`, `update_packages_*` נכשלו; השאר הצליחו; `create_release` לא רץ | תוצר אמיתי | Test |

## 2. טבלת ממצאים

חומרה: **P0** חוסם ייצור, **P1** משמעותי, **P2** תשתית ו-QA. "מקור": הסקירה העצמאית (סעיף), או "נמצא בריצה/בבדיקה" כשהתגלה במהלך העבודה.

| # | ממצא | חומרה | מקור | תיקון | PR | הוכחה |
|---|---|---|---|---|---|---|
| 1 | אין מסלול בדיקה שאינו מפרסם | P0 | סעיף 1 | קלט `signing_validation`: טיוטה זמנית עם תג ייחודי, מפתחות test שנוצרים בריצה, אין שלב פרסום/חנויות/פורום/דחיפת commit/שליחה ל-SeforimLibrary, ו-`latest_release_policy.py` מסרב לפרסם | 5 | `test_validation_mode.py` (מעריך את תנאי ה-workflow האמיתיים בכל צירוף קלטים; בדיקת מוטציה), `test_latest_release_policy.py`, ריצה אמיתית |
| 2 | אימות Attestations = פענוח JSON, לא קריפטוגרפיה | P0 | סעיף 2 | `attestation.py` עם `sigstore`: חתימה, שרשרת, שקיפות, זהות OIDC (מאגר+מזהה, workflow, ref, commit, ריצה, runner); כל הנכסים כולל `SHA256SUMS` | 5 | `test_attestation_crypto.py` (18, Attestation אמיתי אופליין, כולל תעודה/חתימה/payload פגומים ו-Attestation תקין ממקור אחר), e2e אמיתי |
| 2a | `SHA256SUMS` וחתימתו לא הוכנסו לרשימת ה-Attestation | P0 | נמצא בריצת e2e אמיתית | `build_attest_subjects` כולל את כולם | 3 | `test_release_signing.py` (נכשל לפני התיקון בריצה אמיתית) |
| 3 | בדיקת commit הבנייה לפי שמות קבצים | P0 | סעיף 3 | שחזור `update_version.sh` על `GITHUB_SHA` והשוואת עצים; ילד ישיר בלבד | 5 | `test_source_commit.py` (13; קוד ב-`main.dart`, תלות ב-`pubspec.yaml`, סקריפט התקנה, הסקריפט עצמו, קובץ חדש) |
| 4 | Environment לא מחובר; בדיקת הסודות ב-`bump_version` לא תעבוד עם Environment | P0 | סעיף 4 | `signing_preflight` ב-Environment לפני `bump_version`; `environment` רק בשחרור רשמי ובעבודות החתימה; מצב נגזר מהקלט בלבד; כללי "מי ומאיפה" `hard` גם ב-`report` | 5 | `test_validation_mode.py` (Environment לפי קלטים), `test_release_gate.py` (hard) |
| 4a | `vars.SIGNING_ENVIRONMENT`/`SIGNING_TEST_FINGERPRINTS_*` אפשרו מפתח test בריפו הרשמי | P0 | סעיף 4 | הוסרו; מפתח test נדחה בריפו הרשמי מחוץ לריצת בדיקה | 5 | `test_release_gate.py`, `test_validation_mode.py` |
| 5 | `otzaria-release-manifest.json` אופציונלי (`continue-on-error`) | P0 | סעיף 5 | חובה בשחרור חתום, והשער דורש אותו ואת חתימתו | 5 | `test_validation_mode.py`, `test_release_gate.py` |
| 5a | נכס שדורש חתימה טבעית ללא ראיה / קובץ שאומת ≠ קובץ שהועלה | P0 | סעיף 5 | `evidence` בכל job + `check_native_signatures` בשער (sha256 תואם, חותם מורשה) | 5 | `test_release_gate.py`, `test_validation_mode.py` (חיווט), `test_release_signing.py` |
| 5b | נכס שהוחלף אחרי האימות מתפרסם | P0 | סעיף 5 | `recheck` לפני הפרסום ואחריו מול `verified-assets.json`; אזהרת Immutable | 5 | `test_release_gate.py`, e2e אמיתי (נכס שהוחלף נחסם) |
| 5c | רשומות חובה לא נאכפות בשער | P0 | סעיף 5 | `assets.required_records` מקור יחיד, נאכף בשער | 5 | `test_release_gate.py` |
| 6 | ה-registry לא מחובר לבנייה; ספקים עתידיים רק מוצהרים | P1 | סעיף 6 | `sign.py` בוחר ספק לפי policy דרך ה-registry; ספק מתוכנן שלא מומש נדחה; `self_signed` (Windows/macOS), ספק מרוחק כללי, `ad_hoc`, `apple_developer_id` | 3 | `test_provider_swap.py` (החלפה ל"שירות מרוחק" לפי policy בלבד) |
| 7 | Windows: zstd נוסף אחרי החתימה והאריזה; ARM64 מוריד `latest` | P1 | סעיף 7 | `stage_third_party.ps1` לפני החתימה, גרסאות ו-sha256 מקובעים | 2 | `WorkflowOrderTest`, CI Windows אמיתי |
| 7a | Windows: אין מדיניות רכיבים; חתימת ספק כלשהי התקבלה; קובץ לא מזוהה דולג | P1 | סעיף 7 | `components.json` + מאמת מחמיר (PE לפי כותרת, חתימת ספק רק ל-allowlist, `flutter_windows.dll` מקובע) | 2 | `test_windows_components.py` (35, PowerShell אמיתי, שליליים) |
| 7b | `download_assistant.iss` לא מתקמפל (שורה 545) | P1 | סעיף 7 | תיקון ההערה (קומיט בלתי תלוי) | 2 | CI קומפילציה עם/בלי חתימה; `inno_code_comments_test.dart` |
| 7c | Windows: התקנה/הסרה/נייד לא נבדקו | P1 | סעיף 7 | `signing_install_windows.yml`: התקנה שקטה אמיתית, uninstaller חתום, נייד | 2 | CI (windows-latest, windows-11-arm) |
| 8 | macOS: סדר/entitlements/Gatekeeper/DMG/עדכון לא נבדקו | P1 | סעיף 8 | אימות בכל עותק (DMG, zip, FULL, מסייע, חבילת עדכון), entitlements מלא, Intel+arm64, מדידת Gatekeeper → ההחלטה: נשארים `self_signed` | 2 | `signing_install_macos.yml` (2 runners), `test_macos_wiring.py` |
| 8a | macOS: שלב ייבוא הזהות — `\n` מילולי, שגיאת תחביר | P0 | נמצא בריצה אמיתית | תוקן | 2 | `test_workflow_scripts_syntax.py` (`bash -n` לכל סקריפט מוטמע) |
| 8b | Developer ID/Notarization | P1 | סעיף 8 | `notarize.sh`, ספק `apple_developer_id` (מומש, **לא נוסה מול Apple**) | 2 | `test_apple_developer_id.py` (fakes) |
| 9 | Linux: RPM שפורסם **אינו ניתן להתקנה ב-Fedora**; 230 ספריות פרטיות כ-Provides; חסרות תלויות ב-DEB | P1 | נמצא בבדיקת ההתקנה | `patch_rpm_spec.sh`, `assert_rpm_private_libs.sh`, `requires` | 2 | `signing_install_linux.yml` (Fedora/Ubuntu/Debian, x86_64+aarch64), `test_rpm_spec_filters.py` |
| 9a | אימות RPM במפתח ציבורי בלבד, שליליים | P1 | סעיף 9 | rpmdb זמני + `--import`; שינוי בית/מפתח אחר/לא חתום נדחים | 2 | CI Linux |
| 10 | Android: אין אימות AAB; הבחנת מפתח העלאה/חתימה לא מתועדת | P1 | סעיף 10 | `aab_verify.py`, Attestation ל-AAB, תיעוד | 2 | `test_android_aab.py` (29), CI |
| 10a | עדכון מעל גרסה קיימת | P1 | סעיף 10 | אמולטור אמיתי: אותו מפתח שומר נתונים; מפתח אחר נדחה; ה-APK הרשמי מותקן ועולה | 2 | `signing_android_verify.yml` |
| 10b | `verify-android-zip`: כרך חסר קרס | P2 | נמצא בבדיקה | כשל נקי | 2 | `test_android_full_bundle.py` (נכשל לפני) |
| 11 | מימוש OpenPGP עצמי בלי ביקורת | P1 | סעיף 11 | ביקורת + 8 ממצאים (fail-open בביטול, בלוק armor יחיד, subpacket קריטי, חתימת-גב, ועוד), מגבלות, פאזר, מטריצה מול GnuPG (66 מקרים: 0 מתירניים), מסמך | 4 | `openpgp_regression_test.dart` (נכשל על הקוד המקורי: `+6 -18`), `+216` בשלוש מערכות |
| 12 | מחזור חיי מפתחות: ביטול תת-מפתח, rollback, מעבר | P1 | סעיף 12 | `keyringVersion`, `revokedSubkeys`, `keyring_progress.py` ב-CI, מניפסט נושא גרסה, API ב-Dart | 3+4 | `test_keyring_lifecycle.py` (gpg אמיתי), `openpgp_lifecycle_test.dart` |
| 13 | אימות עדכונים: מסייעים בלי חתימה; TOCTOU; סכמה רופפת | P1 | סעיף 13 | `otzaria_verify` + שלושת המסייעים, קובץ מאומת מגובב שוב, תיקייה פרטית, סכמה קשיחה, replay/rollback, e2e חתום | 4 | `+339` Dart, CI שלושה מסייעים, `signing_update_e2e.yml` |
| 14 | כיסוי: מסלולי Android נוספים; `ATTESTATIONS=off` | P1 | סעיף 14 | Attestation ל-AAB (Play); `vars.ATTESTATIONS` מתעלם בריפו הרשמי; מיפוי כל 71 ה-workflows | 2+5 | `test_validation_mode.py`, `test_audit_workflows.py` |
| 15 | בדיקות Dart ללא תלות ב-`run-ci` | P2 | סעיף 15 | `signing_dart_tests.yml` (3 מערכות) | 4 | CI |
| 16 | אין ניסוי מלא | P2 | סעיף 16 | `signing_validation` + מאגר ניסוי | 5 | ריצות בסעיף 1 |
| 17 | שרשרת אספקה: הרשאות, SHA, credentials, lint טקסטואלי | P1 | סעיף 17 | token לקריאה בלבד + הרשאות לכל job, 118+ actions מקובעים ל-SHA, `persist-credentials: false`, `audit_workflows.py`, lint `pin`, בדיקות התנהגות | 5 | `test_supply_chain.py`, `test_workflow_scripts_syntax.py` |
| 17a | קריאה ל-workflow של חנות Microsoft דחויה בהפעלה (`actions: read` חסר) | P1 | נמצא בריצה אמיתית | הרשאות מפורשות ל-job הקורא | 5 | ריצות אמיתיות |
| 17b | `env:` ריק אחרי עריכה: GitHub דוחה | P1 | נמצא בהפעלה אמיתית | תוקן | 5 | `WorkflowShapeTest` |
| 18 | סנכרון מול `upstream/dev` | P2 | סעיף 18 | PR #6247 מוזג בינתיים ע"י מתחזק (עם קומיט הקשחה משלו); #6248–#6256 נבנו מחדש מעליו | – | סעיף 6 |
| 19 | OWNER-ACTIONS: פעולות שמצריכות עריכה ידנית | P2 | סעיף 19 | `configure_repository.py` (plan/apply/verify, אידמפוטנטי, התאוששות), `CODEOWNERS.proposed` | 5 | `test_configure_repository.py` |

## 3. מה בדיוק אומת קריפטוגרפית, ובאיזה כלי

ראו [`release-verification.md`](release-verification.md) ("אימות קריפטוגרפי של Attestations"). שני מאמתים בלתי תלויים עברו על אותו Attestation אמיתי: `sigstore` (בשער) ו-`gh attestation verify` (ב-e2e).

## 4. כיסוי לפי תוצר, מערכת הפעלה ומסלול הפצה

הטבלה המלאה, כולל סטטוס מנוסה/לא מנוסה: [`signing-coverage.md`](signing-coverage.md). מיפוי ה-workflows לתפקידים: `python tool/signing/audit_workflows.py` (נאכף ב-CI: workflow חדש שמפרסם/חותם/קורא לחנות חייב להיות מסווג).

## 5. מה לא נבדק, ולמה (היסטורי, 29.11.2026; המצב הנוכחי: "מצב נוכחי" למעלה)

* **שחרור רשמי חתום במפתחות production**: (היסטורי: "אין מפתחות"; היום `keyring.json` כולל מפתחות production, אבל שחרור חתום עדיין לא פורסם והשער לא הורץ על שחרור אמיתי.)
* **ריצה מלאה של `build-and-announce.yml` עד `create_release` על הענף הסופי**: (היסטורי; ריצות מאוחרות יותר רשומות בסעיף "מצב נוכחי", ועדיין אין ריצה שעוברת את השער.)
* **`build_linux` המתוקן** (RPM) הוכח על payload פומבי ו-`rpm 4.18`, לא על ה-spec ש-`flutter_distributor` מייצר בבנייה אמיתית.
* **ספרייה אמיתית (20 GB)**: FULL נבדק עם payload ממלא-מקום; אשף התקנה עם ממשק, והרצת האפליקציה המותקנת ב-Windows, לא נבדקו.
* **Gatekeeper בפועל** על משתמש אמיתי (נראה רק שתהליך לא נפתח, ללא חלון), הנחיות TCC/Keychain; הרצה מוקשחת ו-notarization מול Apple (אין חשבון).
* **מכשיר Android פיזי**, arm64 אמיתי, ובדיקת עדכון עם מפתח הייצור (ראו OWNER-ACTIONS).
* **Immutable releases, Environment, חוק תגים** נבדקו מול API מדומה ומול מאגר הניסוי (Immutable), לא מול `Otzaria/otzaria` (דורש admin).
* **`gh`/GitHub CLI והאימות מול Sigstore מ-NetFree**: מהמחשב המקומי לא ניתן להגיע ל-TUF, לכן האימות החי רץ ב-CI; האימות המקומי הוא אופליין מול שורש אמון שנשמר מהריצה האמיתית.
* **`test/release/update_packages_workflow_test.dart`** נכשל ב-5 בדיקות גם על בסיס הענף (קיים לפני השינוי; לא קשור).

## 6. מיזוג וסנכרון

* **#6247 מוזג ל-`dev` על ידי מתחזק** (לא על ידי), יחד עם קומיט הקשחה שלו (`secret_guard.py`, סקריפטי יצירת מפתחות, `signing_guard.yml`). שילבתי את שינויי המתחזק: `new_openpgp_keys.sh` (שמר את דרישת הספרייה החדשה, והוספתי חזרה `--purpose linux-rpm` וסיסמה למפתח test), `new_windows_certificate.ps1`, `keyring.py` (בדיקת `replacedBy` שלו) ו-`signing_guard.yml` (המבנה החדש עם `ci_gate`; חיברתי אליו את בדיקות התוספת).
* #6248–#6256 נבנו מחדש מעל `upstream/dev` הנוכחי, ללא התנגשויות מעבר לאלה. סדר המיזוג וה-restack: [`OWNER-ACTIONS.md`](OWNER-ACTIONS.md) שלב 0.


## 7. סבב האינטגרציה הסופי (PR 6): מה נמצא בריצה המלאה, ב-CI ובסקירות עצמאיות

### 7.1 ליקויים שנמצאו בהרצה אמיתית ותוקנו (כולם עם בדיקה שנכשלה לפני התיקון, או הוכחת ריצה)

| ליקוי | איך נמצא | תיקון | הוכחה |
|---|---|---|---|
| ב-`signing_validation` כל job יוצר מפתח test משלו; `build_windows_installer` אימת את העצים מול המפתח שלו ונכשל | ריצה מלאה אמיתית | כל עץ מאומת מול המפתח של ה-job שחתם אותו (`validation_windows_fingerprint`) | `test_workflow_wiring` (נכשל בלי התיקון), ריצה חוזרת |
| `gh attestation download` כותב את הקובץ בשם שונה בין גרסאות; הייצוא נכשל עם הודעה ריקה | e2e אמיתי | הקובץ נמצא לפי ה-digest, ההודעה כוללת stdout ורשימת קבצים | `ExportNamingTest` (נכשל עם הודעה ריקה זהה) |
| `revokedSubkeys` מה-keyring לא הגיע לשער ולחתימה | סקירה עצמאית של השער | מועבר ל-`verify_release_folder` ול-`cmd_sign` | `test_the_release_folder_check_of_the_gate_applies_the_keyrings_revoked_subkeys` (gpg אמיתי) |
| ראיית חתימה בשיטה אחרת (למשל rpm) התקבלה ל-`.exe` כשקבוצת Authenticode ריקה | סקירה עצמאית | השיטה בראיה חייבת להיות שיטת הנכס | `test_evidence_for_another_signature_method_is_not_accepted` (נכשל לפני) |
| נכס מסייע ההורדה החסר הפיל את לולאת הראיות של Windows | סקירה עצמאית | `[ -f "$f" ] || continue` | חיווט |
| בדיקות Windows ב-CI: `bash` הוא WSL ללא distro (9 בדיקות), פורמט בדיקות Dart | CI | `usable_bash` (Git Bash), `dart format` | הרצה מקומית + CI |
| `update_check_concurrency_test` נכשלת ב-Windows | CI; **נכשלת בדיוק כך גם על `dev` נקי** (3 מתוך 3 ריצות ב-windows-latest) | ההרנס ממתין למצב ולא להופעת הקובץ | probe על `dev` עם התיקון: עבר (47678696937) |

### 7.2 ממצאי ה-P2 בקוד העדכון והסקירה העצמאית של השער (נסגרו, מלבד המסומן)

מצב של שמונת ממצאי ה-P2 בקוד העדכון ב-Dart (אין P0/P1; אין נתיב שבו נכס מזויף, של פלטפורמה שגויה, ישן או משוחזר מותקן כשהטביעות מוגדרות):

| # | ממצא | מצב | הוכחה |
|---|---|---|---|
| 1 | ארכיטקטורה ב-Windows ARM | תוקן קודם: העדכון המצומצם נקבע לפי `installedWindowsArchitecture` (בנייה x64 באמולציה נשארת x64), ורשימת הקבצים החתומה של ZIP נייד נטענת לפי הארכיטקטורה של הנכס שנבחר (`prepareWindowsPortableUpdate`). מעבר מאמולציה ל-ARM64 הוא מסלול מכוון דרך המתקין | `differential_update_service_test.dart` (שלושת המצבים) |
| 2 | בעלות על תיקיית העבודה | תוקן: `isPrivateDirectory` דורש גם כתיבת בדיקה בפועל, כך שתיקייה 0700 של משתמש אחר נדחית ועובדים בתיקייה אקראית פרטית (`prepareUpdateInstallerFile`) | `verified_artifact_test.dart` (POSIX בלבד; לא הורץ ב-Windows המקומי, ירוץ ב-CI של Linux) |
| 3 | הורדה חוזרת של מניפסט בהתקנה | תוקן קודם: רשימת הקבצים החתומה נטענת פעם אחת בהורדה ונשמרת ב-`_installer.portable`; ההתקנה משתמשת בה ואינה פונה לרשת | קוד: `my_update_widget.dart` (`prepareWindowsPortableUpdate` נקרא רק בהורדה). אין בדיקה אוטומטית ייעודית |
| 4 | תג `+rc1` | תוקן: שער האפליקציה מקבל רק `+<ספרות>` (הדקדוק ש-`release_tag.sh` מפיק והמאמת מקבל), כך שתג כזה אינו מוצע ואינו נכשל באמצע העדכון | `latest_release_test.dart` (נכשלה לפני התיקון: `+4 -1`) |
| 5 | כשל Atomic Swap ב-Linux | תוקן: רק היעדר מנהל חבילות (`NoSupportedPackageManagerException`) נופל למתקין הגרפי; כשל אחר מוצג כשגיאת שיגור | `linux_installer_test.dart` |
| 6 | שם קבוע לתיקיית העבודה | תוקן ל-macOS ול-Linux (`createDifferentialWorkDirectory`: תיקייה אקראית פרטית ומחיקת שאריות). ב-Windows נשאר שם קבוע בכוונה: השחזור אחרי קריסה (`main.dart`) מחפש בו את התוכנית, וה-temp שם פרטי למשתמש | `swap_recovery_test.dart` |
| 7 | גיבוב ב-isolate הראשי | תוקן: האימות מול הרשימה, בניית העץ והשוואת הקבצים כבר רצים ב-isolate (`compute` / `Isolate.run`); `assertUnchanged` עבר גם הוא ל-`Isolate.run(sha256OfFileFast)` | התנהגות מכוסה ב-`verified_artifact_test.dart`; מיקום ה-isolate אינו נבדק אוטומטית |
| 8 | `readyToInstall` אחרי כשל אימות | תוקן קודם: `_showUpdateError` מעביר ל-`dismissed`, ובדיקה חדשה מתחילה הורדה חדשה בלי הפעלה מחדש | קוד: `_launchInstallerOnce`. אין בדיקת widget ייעודית (דורשת release חתום בבדיקת ה-widget) |

סקירה עצמאית של השער וה-workflows:

* **(היסטורי, נסגר) P1: ברירת המחדל של השער הייתה `report`.** ב-`report` רוב הממצאים אינם חוסמים, ולכן שחרור רשמי לא היה מוגן. **היום `policy.json` הוא `enforce`** ופרסום רשמי נדחה אם המדיניות אינה `enforce` (ראו "מצב נוכחי"); אין עוד חריג מעבר.
* (היסטורי, נסגר) רשומה ריקה של job נדרש נחשבה "דווחה". היום רשומה ריקה, חסרה או בלי תוצר חובה חוסמת (`empty-record`, `missing-record`, `missing-artifact`).
* הראיה ל-APK ול-RPM נקראת מהתוצר עצמו (חתימת ה-APK, כותרת ה-RPM), מושווית לרשימת המורשים ונשמרים החותם, השיטה והגיבוב; ראיה בלי חותם מזוהה נדחית (`tool/signing/release/signer_identity.py`, `test_signer_identity.py`).
* הדפוס `a && b || secrets.X` יפול לסוד האמיתי אם משתנה `VALIDATION_*` יצא ריק (היום כל השלבים אחרי שלב יצירת המפתח, שנכשל בקול).
* (היסטורי, נסגר) ה-`recheck` לא השווה `tag_name` / `target_commitish`. היום `verified-assets.json` מקבע `id`, `tag_name` ו-`target_commitish`, ושינוי באחד חוסם. נשאר: בלי Immutable releases (כבוי בכוונה) אפשר להחליף נכס אחרי הפרסום; זה גילוי בלבד, אין rollback.
* טיוטת `signing_validation` נמחקת גם כש-`create_release` מדולג: ה-job `cleanup_validation_draft` רץ אחריו ב-`always()` (`test_validation_mode.py`).
* `library-release-sync.yml` (`refresh_assistant`) לא נסקר לעומק.
