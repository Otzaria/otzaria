# טבלת התאמה: סבב החתימה מול `dev` הנוכחי

מסמך זה מרכז, לכל ממצא, מה היה במימוש המקורי (#6247–#6256), מה הוסיף Y-PLONI (ypl), מה נעשה בסבב התיקונים (`fix/signing-round-snapshot`, `f259ec1fc`),
מה השתנה ב-`dev` מאז, והאם הבעיה עדיין קיימת. הבסיס: `upstream/dev` `e5a695d0c` (6.12.2026), שכולל את #6290 (`502b5eedb`).

כלל ההכרעה: **שילוב סלקטיבי.** לא לבחור גרסה גורפת בהתנגשות, לא לדרוס תיקוני ypl, ולא לוותר על תיקון נחוץ רק משום שהקובץ כבר נערך. מה שפשוט, בטוח וניתן לתחזוקה יותר, על סמך בדיקה ולא על סמך שמות קבצים.

פירוט לפי אזור (שורה לכל נושא, כולל קבצים ובדיקות): [`reconciliation/gate.md`](reconciliation/gate.md) (שער, workflow, Python),
[`reconciliation/native.md`](reconciliation/native.md) (Windows, macOS, Linux, Android), [`reconciliation/dart.md`](reconciliation/dart.md) (OpenPGP ואימות עדכונים).
בקשות לשינוי workflow שנדחו במכוון: [`workflow-requests-native.md`](reconciliation/workflow-requests-native.md), [`workflow-requests-dart.md`](reconciliation/workflow-requests-dart.md).

## 1. הממצאים הקריטיים (P0)

"קיים ב-dev?" נבדק מול `upstream/dev` `e5a695d0c` (בדיקות הבסיס: `Ran 254 tests ... OK (skipped=1)`; הממצא נחשב קיים אם אין בו קוד או בדיקה שמטפלים בו).

| # | ממצא | המקור | ypl | הסבב | קיים ב-dev? | נבחר | נימוק | בדיקת רגרסיה | Commit |
|---|---|---|---|---|---|---|---|---|---|
| 1 | אימות Attestations | פענוח JSON של ה-payload, בלי אימות קריפטוגרפי | `gh attestation verify` + `uploaded-assets.json` | מאמת נפרד על `sigstore` | לא: ypl כבר מאמת בצורה קריפטוגרפית; חסרים כיסוי מלא, זהות ריצה, ריבוי רשומות, pagination | `gh` בלבד; בדיקות הסבב הועברו אליו; בלי `sigstore` ב-production | `gh` מאומת ונתמך ע"י GitHub; ספרייה שנייה מכפילה מימוש | `test_attestation_gh.py`, `test_release_gate.py` | `b70fed9c2` |
| 2 | הוכחת commit הבנייה | רשימת שמות קבצים מותרת | `VERSION_BUMP_FILES` | `reproduce_version_bump`: שחזור והשוואת עצים, ילד ישיר | **כן**, `gate.py` ב-dev בודק שמות | השחזור לפי תוכן | שם קובץ אינו מוכיח מה שונה בו | `test_source_commit.py` (git אמיתי: קוד ב-`main.dart`, תלויות, סקריפט התקנה, הוספה/מחיקה/rename, hotfix) | `679abcea2` (שחזור הגרסה מהסבב), `b70fed9c2` |
| 3 | הפרדת Attestations מחתימה | תלוי ב-`sign_release` וב-`ATTESTATIONS` | `vars.ATTESTATIONS != 'off'` | מתעלם מהמשתנה בריפו הרשמי | **כן** | Attestation לכל נכס גם בלי מפתחות; הכיבוי נדחה בריפו הרשמי ובריצת בדיקה | provenance אינו חתימה ואינו תלוי בה | `test_validation_mode.py` | `646465439` |
| 4 | מסלול `signing_validation` | אין | `draft_only` | טיוטה ייחודית, מפתחות test בריצה, בלי פרסום/חנויות/פורום | חלקי (`draft_only` בלבד) | שניהם | `draft_only` נשמר; החדש מבודד וחסום גם בקוד | `test_validation_mode.py` (כל צירופי הקלט) | `646465439` |
| 5 | הפרדת Test/Production | `workflow_dispatch` מספיק | production-signing ל-8 jobs | ביטוי יחיד, `signing_preflight` | **כן**, חיווט חלקי | ביטוי אחד בכל ה-jobs; מפתח test נדחה בריפו הרשמי | מדיניות ריצה אחת במקום תנאים מפוזרים | `test_workflow_wiring.py` | `646465439`, `a7e6bd86f` |
| 6 | מניפסט חובה | `continue-on-error: true` | אופציונלי | חובה בשחרור חתום, נבדק גם בשער | **כן** | חובה, בלי `continue-on-error` | שחרור חתום בלי מניפסט חתום אסור | `test_validation_mode.py`, `test_release_gate.py` | `646465439` |
| 7 | ראיות חתימה טבעית | – | – | `evidence` לכל נכס, sha256 של הקובץ הסופי | לא קיים | נשמר ומוקשח | הקובץ שאומת הוא הקובץ שהועלה | `test_release_gate.py` | `679abcea2`, `b70fed9c2` |
| 8 | רשימת חותמים ריקה | – | – | `if accepted and signer not in accepted` | – | רשימה ריקה נדחית במפורש | רשימה ריקה אסור שתהיה הצלחה | `test_release_gate.py` | `679abcea2`, `b70fed9c2` |
| 9 | חלקי קובץ מפוצל | – | – | מניפסט פיצול נחשב רק אם הוא הקובץ שנרשם | – | קשר מפורש בין השלם לחלקיו | חלק חסר או מוחלף חייב להיכשל | `test_release_gate.py` | `679abcea2`, `f31e89c64` |
| 10 | בדיקה אחרי פרסום בלבד | – | – | `recheck` לפני הפרסום ואחריו | – | נשמר | נכס לא תקין אסור שייחשף | `test_release_gate.py`, e2e אמיתי | `679abcea2`, `b70fed9c2` |
| 11 | Windows: סדר זה/zstd, מדיניות רכיבים | zstd אחרי חתימה | סדר תוקן; `NotSupportedFileFormat` כשל | `components.json` + מאמת מחמיר | חלקי (הסדר תוקן) | מדיניות הסבב על גבי ypl | חתימת ספק לא צפוי על רכיב של אוצריא נדחית | `WorkflowOrderTest`, `EnforcementTest` | `67bcff8db` |
| 12 | Windows: נתיבי OpenSSL/GnuPG | – | #6290 | הסבב השתמש בהיוריסטיקה ישנה | נפתר ב-#6290 | **של dev**; ההיוריסטיקה הישנה לא הועברה | תיקון #6290 מבוסס `cygpath` מהתקנה עצמה | `test_openpgp_paths.py` | מיזוג `ed0969640` |
| 13 | RPM: Requires/Provides בפדורה | – | #6290: אימות סטטוס RPM | `patch_rpm_spec.sh`, `assert_rpm_private_libs.sh` | נפתר חלקית | תיקוני הסבב נשמרו; זיהוי הסטטוס של #6290 נשמר | רק spec אמיתי הוכיח את הבעיה | `test_rpm_spec_filters.py`, `test_rpm_status.py`, `test_rpm_verification_status.py` | `679abcea2`, `0813ce8bd` |
| 14 | Android: AAB | אין אימות | – | `aab_verify.py`, הבחנה בין מפתח העלאה למפתח Play | לא קיים | נשמר | כיסוי AAB נדרש ב-Play | `test_android_aab.py` (29) | `a70c3f5c4` (הסבב), `679abcea2`; חיווט Play ב-`646465439` |
| 15 | OpenPGP | – | הקשחות ב-`b8bb45870` | מימוש חדש מקביל | נשאר המימוש של המתחזק | **המימוש של המתחזק הוא הבסיס**; תיקונים נקודתיים F1/F2/F7/F10 | אין שני מימושים | `test/update/signature/*` | `8cb4e262f` |
| 16 | מחזור חיי מפתחות | – | `b7bc9af14` | `keyringVersion`, `revokedSubkeys`, rollback | חלקי | משולב | ביטול לא נשען על המפתח שהוא מגן עליו | `test_keyring_lifecycle`, `keyring_progress.py` ב-CI | `8cb4e262f`, `3d5f852ce` |
| 17 | מסייעי הורדה | בלי אימות חתימה | – | `otzaria_verify` | לא קיים | מאמת אחד לאפליקציה ולמסייעים | קוד אימות יחיד | `tool/verify/smoke_test.py`, `signing_assistant_*.yml` | `3d5f852ce` |

## 2. תיקונים שנדרשו בשילוב עצמו (לא היו בשום צד)

| ממצא | סיבה | תיקון | בדיקה | Commit |
|---|---|---|---|---|
| ארבע בדיקות `supply_chain`/`lint_workflows` נכשלות | `dev` הוסיף `actions/cache@v5` ב-`setup-flutter` ושני `upload-artifact@v7.0.2` ב-`build-and-announce.yml` בלי קיבוע ל-SHA | קיבוע ל-SHA עם הערת גרסה | `Ran 80 tests ... OK` על `test_lint_workflows`, `test_supply_chain`, `test_workflow_wiring`, `test_validation_mode`; `lint_workflows.py`: `74 workflows, 0 finding(s)` | `85151051d` |
| התנגשות ב-`setup-flutter/action.yml` ובשלושת קובצי ה-`deploy-*` | `dev` החליף את הפעולה (SDK מקובע לפי manifest) | נשמר המבנה של `dev`; רק קיבוע ל-SHA של מה שנשאר | אותן בדיקות | `ed0969640` |
| `_gpg_path` | `dev` (#6290) מול היוריסטיקה ישנה | `dev` | `test_openpgp_paths.py` | `ed0969640` |

## 3. מה לא הועבר במכוון

* ספריית `sigstore` ב-production (אין צורך; `gh` מספיק).
* מימוש OpenPGP חלופי (המימוש של המתחזק נשאר).
* תיקוני נתיבי Windows ישנים שמבטלים את #6290.

## 4. סטטוס הבדיקה של מסמך זה

העמודות "קיים ב-dev?" ו"Commit" נשענות על הבדיקות המצוינות ועל `git log`; שורות שסימנתי כ"חלקי" מפורטות בקובצי האזור.
תוצאות הריצות (מקומית ו-CI) ב-[`signing-test-report.md`](signing-test-report.md).
