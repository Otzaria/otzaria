# התאמה: Dart (OpenPGP, אימות עדכונים, מסייעי הורדה, מעדכנים)

תחום: `lib/update/**`, `tool/updater/`, `tool/verify/` (`otzaria_verify`), `tool/download_assistant/`,
`installer/download_assistant*.iss`, `test/update/**`, `test/installer/**`, תיעוד `update-verification.md`,
`openpgp-audit.md`, `download_assistant.md`. בסיס: `upstream/dev` (678ac7f83). מקורות: צילום סבב התיקונים
(`fix/round-snapshot`), `base2` (המקור שלי לפני ההקשחה של המתחזק), והקומיט `b8bb45870` של המתחזק.

## 1. מה הוחלט

* **`openpgp.dart` הרשמי נשאר הבסיס.** לא הוחלף. הוא נקרא, ועליו הורצו מבחני הרגרסיה והפאזר ומטריצת GnuPG שלי.
  מה שנכשל תוקן בנקודות (סעיף 2). מעליו נוסף (לא במקומו) מחזור חיי המפתחות. אין מימוש קריפטוגרפי שני.
* **מאמת אחד לאפליקציה ולמסייעים.** `release_verification.dart` (של המתחזק: `compute` ב-isolate, גיבוב נייטיבי,
  בדיקת גודל לפני גיבוב) נשאר מעטפת ה-Flutter; הלוגיקה הקריפטוגרפית והסכימה עברו ל-`release_data.dart`
  (Dart טהור, שמופעל גם מ-`otzaria_verify`). שלושת המסייעים (Windows, Linux, macOS) קוראים לאותה תוכנית Dart.
* **נשמר:** כל בדיקות המתחזק (`openpgp_test.dart`: 25 בדיקות, `release_verification_test.dart`) עוברות בלי שינוי
  בטענות (שינוי בקובצי הבדיקה: רק קביעת שעון קבוע וקובץ ה-fixtures, ראו סעיף 5).

## 2. OpenPGP: ממצא-ממצא

"הבדיקה" = `openpgp_regression_test.dart` (נכשלה על הקוד המקורי: `+6 -18`). על **הקוד הרשמי הנוכחי** לפני
התיקונים: `00:02 +38 -13: Some tests failed.` (`openpgp_test.dart` + `openpgp_regression_test.dart`; 25 מבחני המתחזק עברו, 13 מבחני
הרגרסיה שלי נכשלו). אחרי: כולן עוברות (סעיף 6).

| # | ליקוי (מקורי) | מה תיקן המתחזק | צילום הסבב | נדרש עוד? | נבחר ולמה | בדיקת רגרסיה (נכשלה על הרשמי / עוברת) |
|---|---|---|---|---|---|---|
| F1 | ביטול (0x20/0x28) עם SHA-1 נבלע; ביטול ראשי שאינו צמוד לחבילה (`afterPrimary`) נבלע: **fail open** | לא. ה-`_checkKey` מחזיר false על גיבוב שאינו SHA-2, והביטול נשאר מחוץ להקשר | תוקן: גיבוב חלש לביטולים בלבד, בכל מיקום | **כן** | הקוד הרשמי + `_verifyRsa(allowWeakHash:)` לביטולים בלבד (MD5/SHA-1/SHA-224, ביטול מזויף עולה רק בזמינות), ביטול ראשי בכל מיקום. נשמר ביטול שנושא subpacket קריטי | `a subkey/primary revocation signed with SHA-1 still revokes`, `placed AFTER the user id` |
| F2 | `dearmor` בלוק ראשון בלבד: ביטול בבלוק מאוחר / תעודת ביטול עצמאית / אותו מפתח פעמיים מתעלמים: **fail open** | לא | `OpenPgpKeyring` + מיזוג | **כן** | `dearmorAll` ומיזוג כל הבלוקים (לפי טביעה, תעודת ביטול עצמאית לפי issuer) בתוך `parsePublicKeyBlock`: ה-API של המתחזק נשאר, התוצאה מכילה גם את הבלוקים המאוחרים | `stand-alone revocation certificate in a LATER armor block`, `same key repeated in a later block` |
| F3 | subpacket קריטי לא מוכר | כן: נדחה ב-parse | self-sig נפסלת; ביטול עם קריטי עדיין מבטל | חלקי | נשמר דחיית המתחזק לחתימת מסמך (אותה הודעה: `unsupported critical signature subpacket N`). בחבילת מפתח: חתימה כזאת נפסלת בלי להפיל את כל המפתח, וביטול עם קריטי נספר | `an unknown CRITICAL subpacket…`, `a subkey binding with an unknown critical subpacket`, `a revocation with an unknown critical subpacket still revokes` |
| F4 | חתימת גב (0x19) לא אומתה | כן | כן | לא | הרשמי (חתימה בלי גב: ה-binding קיים אך דגל החתימה נמחק) | `without a back-signature`, `DIFFERENT key`, `wrong type` |
| F5 | ראשי בלי self-signature תקף | כן (`no valid user certification`) | כן | לא (הודעה בלבד) | הרשמי; ההודעה הורחבה ל-`… (self-signature)` | `a primary key without ANY valid self-signature` |
| F6 | subpackets כפולים; תפוגת חתימת binding לא נבדקה | כן | כן | לא (הודעה בלבד) | הרשמי; ההודעה `duplicated signature subpacket` | `duplicate creation-time`, `expired binding` |
| F7 | `=!!!!` ב-CRC זורק `FormatException`; טקסט מחוץ לבלוק, בלוק שני בקובץ חתימה, שורה ריקה בגוף מתקבלים; אין תקרות | לא | armor קשיח + `OpenPgpLimits` | **כן** | `dearmorAll`/`dearmor` הקשיחים שלי (בלוק יחיד, CRC תקין חובה אם קיים, תקרות) + תקרות packets/subpackets/subkeys/מסמך. **הבדל מהצילום:** תקרת אקספוננט 32 ביט (של המתחזק) ומודולוס 8192 (במקום 64/16384) | `garbage in the CRC line`, `second armor block`, `oversized armored input` |
| F8 | MPI לא קנוני, בתים עודפים | כן | כן | לא (הודעה בלבד) | הרשמי; ההודעה `non-canonical MPI` | `trailing bytes after the exponent`, `signature MPI with trailing bytes`, `lies about its bit length` |
| F9 | גיבוב על רשימה מורחבת | חלקי (בלי `[...data, ...trailer]`, עדיין העתק אחד) | chunks | קטן | גיבוב ב-chunks בלי העתק + תקרת מסמך | `signed data above the cap` |
| F10 | תת-מפתח לא-RSA/קטן הפיל את כל החבילה | לא | מדולג | **כן** | `OpenPgpUnsupportedException`: תת-מפתח לא נתמך מדולג; ראשי כזה עדיין שגיאה | `unsupported algorithm … is ignored` (lifecycle) |

תוספות מעבר ל-8: **מדיניות `OpenPgpPolicy`** (ברירת מחדל: ראשי אינו חותם, כי הוא offline ומפתח הייצור certify-only; `historical`
לאימות גרסאות ישנות), `OpenPgpKeyring` (כמה מפתחות בקובץ, `verifyDetachedPinned`), `updated`/`minimumKeyUpdate`
(טריות), `revokedSubkeys` (רשימת האפליקציה), `requireMinimumVersion`/`advanceMonotonic`, `_guard` (כל כשל פנימי הופך
`OpenPgpException`).

**שינוי התנהגות מכוון מול הקוד הרשמי:** (1) המפתח הראשי אינו חותם גרסאות כברירת מחדל (גם אם סומן בו דגל חתימה); (2) ביטול תקף
דוחה בלי קשר לתאריך החתימה; (3) בלוק מפתחות עם כמה בלוקי armor ממוזג (לפני כן הבלוק הראשון בלבד).

## 3. ביקורת מול GnuPG של המימוש המאוחד

gpg 2.4.8 (Git for Windows). המטריצה השמורה (66 מקרים מ-`make_openpgp_matrix.sh`) ומטריצה **טרייה** שנוצרה מקומית עם ה-gpg הזה
(`bash tool/signing/tests/make_openpgp_matrix.sh <dir>`, 64 מקרים):

```
matrix: 66 cases, both accept 28, both reject 18, Dart stricter 20, Dart more permissive 0     (השמורה)
matrix: 64 cases, both accept 28, both reject 17, Dart stricter 19, Dart more permissive 0     (טרייה, gpg 2.4.8 מקומי)
live gpg agreed with Dart on 28 accepted cases
```

כלומר: **אפס מקרים שבהם Dart מקבל מה ש-gpg דוחה**; כל מקרה שבו Dart מחמיר נושא סיבה. כוסו: binding וחתימת גב, ביטול (ראשי/משני,
soft/hard, בלוק מאוחר, תעודה עצמאית), תפוגה (מפתח/תת-מפתח/חתימה, הארכה), subpackets קריטיים, כפילויות, גיבובים חלשים, מגבלות קלט
(פאזר), חתימות פגומות. **באג שנמצא בדרך (בכלי הבדיקה):** `make_openpgp_matrix.sh` יצר מראש את תיקיית ה-`--out` של סקריפט המפתחות,
שאחרי הקשחת המתחזק דורש תיקייה חדשה (`--out must be a new directory`); תוקן.

## 4. אימות העדכון: מה אוחד

| רכיב | המתחזק | צילום הסבב | נבחר |
|---|---|---|---|
| בדיקת הרשימות והמניפסט | `compute` ב-isolate, מאמת JSON בסיסי | סכמה קשיחה (`release_data.dart`): `project`/`repository`/`schemaVersion`, שמות בטוחים, כפילויות גם באותיות, CRLF, תקרות, `SHA256SUMS` מול המניפסט | סכמה קשיחה שלי, מורצת ב-`compute` של המתחזק |
| גודל לפני גיבוב; `verifyRelease()` לפני ההורדה | כן | — | נשמרו |
| replay/rollback/ארכיטקטורה | תג בלבד | `installedVersion`, פלטפורמה/ארכיטקטורה מהמניפסט החתום | נוסף |
| קובץ מאומת מגובב שוב (TOCTOU) | לא | `VerifiedArtifact`, תיקייה פרטית, עותק root, `--plan-sha256` | נוסף |
| עץ שחולץ מול `otzaria-app-files-*.json` החתום | לא | `signed_app_files.dart` | נוסף |
| מפתח קובץ עם כמה מפתחות | שגיאה | keyring | keyring: רק המקובעים נקראים, מעבר בין שני ראשיים אפשרי |

הערת שער: ה-workflow מעלה את `otzaria-app-files-*.json` כ-**אופציונלי** (`optional+=` תחת `APP_FILE_MANIFEST`), ואילו
`_signedAppFileHashes` באפליקציה זורק כשהוא חסר באימות מופעל. לפני הפעלת האכיפה יש להפוך אותו ל-**חובה** ב-Windows (ראו
`workflow-requests-dart.md`).

## 5. נקודות מגע בקבצים

* `release_verification_test.dart`: fixtures מ-`fixtures/release/` (מניפסט חתום עם `project`/`repository` של הסכמה הקשיחה),
  שעון קבוע של המתחזק (`_fixtureTime`), פקיעת מפתח ב-+8000 יום (תוקף ה-fixtures שלי ארוך משלו).
* fixtures העליונים (`release-key.asc` ועוד) הוחזרו לגרסת המתחזק כדי ש-25 מבחניו יעברו על הנתונים שלו; שלי נמצאים ב-`fixtures/release/`
  ו-`matrix/`.
* `openpgp_fuzz_test.dart` הותאם לתקרות ולחומרה של הקוד הרשמי: אקספוננט 32 ביט (במקום 64), subpacket קריטי רק בסוגים שהקוד
  מפענח, אורכי subpackets ידועים נבדקים, והקישורים בבדיקת תקרת תתי-המפתחות מתוארכים אחרי המפתח (חוק של המתחזק: binding לפני
  יצירת התת-מפתח אינו תקף). אין החלשה: הטענות נשארו, המודל התאים לקוד המחמיר.

## 6. תוצאות

ראו את הדוח הסופי של הסוכן (שורות מלאות). בקצרה: `dart test` (harness טהור) של 5 קובצי OpenPGP: `00:35 +199: All tests passed!`;
`flutter test test/update test/installer/...`: `04:34 +736 ~5 -8` (שני כשלים שלי תוקנו אחרי הריצה; 6 האחרים: בדיקות חיווט של
`installer_scripts_test.dart` שקוראות את `build-and-announce.yml` שעדיין נושא סמני התנגשות אצל סוכן ה-gate).

## 7. לא נבדק ולמה

* מסייע Linux (C): אין gcc / GTK במחשב; `test_verify.c`, `test_build_info_pins.sh` רצים רק ב-CI (`signing_assistant_linux.yml`).
* מסייע macOS (Swift): לא ניתן על Windows (`signing_assistant_macos.yml`).
* מסייע Windows (Inno): אין Inno Setup 6 מקומי; קומפילציה והרצה אמיתית ב-`signing_assistant_windows.yml`. נבדק כאן: `inno_code_comments_test.dart`
  ו-`download_assistant_verify_test.dart`.
* מעדכן Windows האמיתי (`otzaria_updater.exe`) ו-`signing_update_e2e.yml` על שלוש מערכות: רק ב-CI.
* ביקורת חיצונית של המימוש: לא בוצעה (נשארת סיכון, `openpgp-audit.md` סעיף 11).
