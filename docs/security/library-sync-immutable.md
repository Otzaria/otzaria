# Immutable Releases מול סנכרון הספרייה (library-release-sync)

מסמך ניתוח, תכנון ותוכנית PR המשך. סטטוס: **Immutable releases אינו מופעל ואין להפעילו עד סיום PR ההמשך (סעיף 6).**
`configure_repository.py` אינו מפעיל אותו כברירת מחדל; הדגל `--enable-immutable-releases` קיים רק לאחר ההפרדה.

## 1. הקונפליקט

Immutable releases (הגדרה ברמת המאגר) נועל Release שפורסם: אי אפשר להוסיף, להחליף או למחוק נכס, ואי אפשר להזיז את התג.
`.github/workflows/library-release-sync.yml` (cron כל 30 דקות, וגם על `release: published/edited`) עושה בדיוק את זה ל-**Latest** שכבר פורסם:

1. `tool/release/sync_library_release.py` קורא את `otzaria-release-manifest.json` של ה-Latest, מוצא את תג הספרייה שהוא מצמיד (`libraryReleaseTag`) ובודק מול
   `Otzaria/SeforimLibrary` שהאינדקס והווקטורים של אותו תג מוכנים (או מפעיל בנייה).
2. `refresh_assistant` (כשהווקטורים מוכנים) מריץ `refresh_semantic_manifest.dart`, שמעדכן את המניפסט (רכיבי `semantic-model` / `semantic-vectors`, `libraryReleaseTag`).
3. `tool/release/refresh_release_metadata.py` מחתים מחדש (מפתח ה-release של production) ומעלה `gh release upload --clobber` את **שישה קבצים** של ה-Release שפורסם:
   `otzaria-release-manifest.json` + `.asc`, `otzaria-release-assets.json` + `.asc`, `SHA256SUMS` + `.asc`.
4. Attestation חדש לקבצים שהוחלפו.

מכיוון שהשלב 3 משנה נכסים אחרי הפרסום, Immutable יגרום לו להיכשל בכל פעם שיש מה לרענן (ואחרי כישלון: ר' ממצא L-3). זה המקום היחיד בקוד שמשנה Release שפורסם
(`grep` על `release upload` / `--clobber` / `delete-asset` / `release edit` ב-`.github` וב-`tool`; `upload_release_assets.sh` פועל על טיוטה בלבד). בדיקה שננעלת על כך: `test_no_other_post_publish_asset_mutation`.

## 2. צרכני המניפסט המשתנה

| צרכן | מה קורא | תלות בכך שהקובץ משתנה אחרי הפרסום |
|---|---|---|
| מסייע ההורדה (`installer/download_assistant.iss`, ~שורה 1600) | `otzaria-release-manifest.json` של התג המוצמד (URL ישיר) או של Latest | רכיבי ה-semantic שנוספו אחרי הבנייה. בלי רענון: מוצגים רק הרכיבים שהיו בבנייה (ירידה חיננית, לא כשל) |
| `lib/update/signature/release_data.dart` `crossCheckLegacyManifest`, `tool/verify/otzaria_verify.dart --legacy-manifest` | המניפסט מול `SHA256SUMS` החתום | **דורש שהמניפסט ו-`SHA256SUMS` יהיו עקביים.** בזמן הרענון (שישה קבצים, לא אטומי) יש חלון שבו הם אינם עקביים והאימות נכשל (fail closed). אחרי כשל באמצע: ר' L-3 |
| `sync_library_release.py` | המניפסט של Latest, כדי לדעת איזה תג ספרייה מוצמד | קורא ללא אימות חתימה (L-5) |
| `library_update_bloc.dart`, `companion_assets_service.dart`, `semantic_release_locator.dart` | **אינם** קוראים את מניפסט ה-release של האפליקציה. הם קוראים Releases של `SeforimLibrary` (`vectors-*`, מניפסטים משלהם) ומשווים `libraryReleaseTag` של המניפסט שלהם | אין תלות. Releases של הספרייה אינם משתנים אחרי פרסום, ו-Immutable לא חל עליהם (מאגר אחר) |
| `tool/release/download_library_db.sh`, `fetch_prebuilt_library_index.sh` | Releases של `SeforimLibrary` | אין תלות במניפסט של האפליקציה |
| `build-and-announce.yml` (יצירה) | כותב את המניפסט בטיוטה לפני הפרסום | תקין גם תחת Immutable (טיוטה ניתנת לשינוי) |

מסקנה: קבצי הבינארי, `SHA256SUMS` והמניפסט המקורי יכולים להיות קבועים. מה שמשתנה בפועל הוא **מצביע אחד (`libraryReleaseTag`) ורשימת רכיבי semantic**,
והוא מחייב היום להחליף ולחתום מחדש שלושה מסמכים חתומים של אותו Release.

## 3. הפרדה: נכסים קבועים מול מטא-דאטה חתום שמתעדכן בנפרד

### עקרון
ה-Release של האפליקציה הופך לחלוטין קבוע ומכיל רק את מה שנקבע בבנייה. כל מה שמשתנה אחרי כן עובר למסמך **`otzaria-library-metadata.json`** חתום, נפרד,
שאינו חלק מ-`SHA256SUMS` של ה-Release (ולכן אין צורך לחתום מחדש על אף נכס קבוע).

### מבנה המסמך (schemaVersion 1)
```
{
  "schemaVersion": 1,
  "project": "otzaria", "repository": "Otzaria/otzaria",
  "appReleaseTag": "1.2.3+45",                  // ל-Release הקבוע שהמסמך משלים
  "appSha256sumsDigest": "<sha256 של SHA256SUMS של אותו Release>",   // קשירה ל-Release הקבוע החתום
  "sequence": 118,                              // מונה מונוטוני גלובלי; כל מסמך חדש גבוה מכל קודמיו
  "issuedAt": "2026-12-07T10:00:00Z",
  "notAfter": "2027-01-06T10:00:00Z",           // רעננות; אחרי התאריך הלקוח מתעלם ושומר על המסמך הקבוע
  "libraryReleaseTag": "v42-20261206004418",
  "components": [ ... כמו components של המניפסט היום ... ]
}
```
חתימה: OpenPGP מנותקת (`.asc`) של **אותו מפתח release** שהאפליקציה כבר מצמידה (`lib/update/signature`, `tool/signing/keys`). אין עוגן אמון חדש, ולכן
גם החלפת מפתח ממשיכה לעבוד דרך אותו מחזור חיים (`key-management.md`, `certificate-migration.md`).

### איפה הוא יושב (תחת Immutable)
Immutable רחב-מאגר ולא ניתן להחריג Release אחד. לכן **אין "Release משתנה"**; במקום זה, **יומן הוספה בלבד**:
כל עדכון הוא Release חדש בלתי-ניתן-לשינוי בשם `library-metadata-<sequence>` (`make_latest=false`, כך ש-Latest של האפליקציה אינו זז ואף עדכון אינו מעביר "Latest"),
שמכיל `otzaria-library-metadata.json` + `.asc`. הלקוח אינו צריך מצביע משתנה: הוא מפרט את ה-Releases עם התחילית, מאמת כל מסמך ובוחר את ה-`sequence` הגבוה ביותר
שמתאים ל-`appReleaseTag` שלו. אלטרנטיבה שנבחנה: קובץ בענף מוגן או עמוד ב-otzaria.org (מצביע משתנה אמיתי). נדחתה כברירת מחדל כי היא מוסיפה תשתית ותלות שאינה GitHub;
נשארת אפשרות אם מספר ה-Releases ביומן יגדל מדי (אז מצטרף Release `library-metadata-index` מתחדש רק ב-GitHub Pages).

### אימות בלקוח (מסייע ההורדה, `otzaria_verify`, האפליקציה)
1. הורדת המסמך וה-`.asc`; אימות חתימה מול מפתח ה-release המוצמד (טביעת אצבע מורשית; כל כשל = דחייה).
2. `repository`, `project`, `appReleaseTag` חייבים להתאים לגרסה שהלקוח עובד איתה (מניעת העברה בין גרסאות).
3. `appSha256sumsDigest` חייב להתאים ל-`SHA256SUMS` שאומת (מניעת הצמדה ל-Release אחר/מזויף).
4. **מניעת rollback:** הלקוח שומר מקומית את ה-`sequence` הגבוה ביותר שקיבל (ולצידו ה-digest שלו). `sequence` נמוך משמור נדחה. `sequence` שווה עם digest שונה נדחה (equivocation).
5. **מניעת replay:** מסמך ישן חתום ותקין נדחה לפי סעיף 4 (אחרי שראינו חדש) או לפי `notAfter` (לפני). מסמך של גרסה אחרת נדחה לפי 2–3.
6. כל רכיב חיצוני (Release של הספרייה) נבדק כמו היום מול ה-digest שבמסמך; רק אז נוגעים בו.
7. אין מסמך תקף: הלקוח נשאר עם המניפסט הקבוע (הנכס המקורי) ומציג רק את הרכיבים שבו.

הערת מגבלה: מונה מקומי אינו מגן על התקנה חדשה (שעוד לא ראתה מסמך) מפני מסמך ישן שעדיין בתוקף. את זה מצמצם `notAfter` קצר: המסמך נחתם מחדש (באותו `sequence` ותוכן, `notAfter` חדש) בכל ריצת סנכרון, ר' PR-C.
ב-`library-release-sync` (גם ללא שינוי תוכן, `sequence` עולה רק בשינוי, ו-`notAfter` מתחדש רק עם `sequence` חדש; ר' PR-C).

### תאימות לגרסאות קיימות
* אפליקציות ומסייעי הורדה קיימים קוראים רק את `otzaria-release-manifest.json` של ה-Release. הוא נשאר בדיוק כפי שנבנה (עם `libraryReleaseTag` של הבנייה). לא נשבר דבר.
* מחיר: הם לא יקבלו רכיבי semantic שהתווספו אחרי הבנייה. זה בדיוק מה שקורה היום ל-Release שבו הרענון לא רץ, והתצוגה מתנוונת בחן (ר' סעיף 2).
* תקופת מעבר: `library-release-sync` מפרסם את המסמך החדש **וגם** ממשיך לרענן את המניפסט הישן, כל עוד Immutable כבוי. כשכל הלקוחות הנתמכים קוראים את המסמך החדש,
  מכבים את הרענון הישן ורק אז מפעילים Immutable.

## 4. מה לא נעשה כאן ולמה
* לא נבנתה הארכיטקטורה (סכמה, חותם, מאמת Dart, מסייע ההורדה): שינוי רב-רכיבי שדורש גם בדיקת התקנה בכל מערכת. מתוכנן ב-PR-B עד PR-F.
* **לא בוצעה בדיקה אמיתית** של עדכון ספרייה אחרי פרסום גרסת תוכנה במאגר ניסוי תחת Immutable. היא חלק מ-PR-F (תנאי הכרחי להפעלת הדגל).

## 5. סקירת library-release-sync המלאה: ממצאים

| # | חומרה | ממצא | ראיה | טיפול |
|---|---|---|---|---|
| L-1 | גבוה (אם מוגדרים reviewers) | `refresh` נדלק בכל ריצה שבה האינדקס והווקטורים של התג המוצמד מוכנים (`refresh \|= tag == packaged`), כלומר **כל 30 דקות** לכל Latest מוצמד, גם כשאין מה לרענן. ה-Job `refresh_assistant` מקושר ל-Environment `production-signing`; עם required reviewers (ש-`configure_repository.py` ממליץ עליהם) כל ריצה ממתינה לאישור אנושי | `sync_library_release.py` שורה ~122; `library-release-sync.yml` `environment:` | PR-B: להחליט על רענון רק כשהמניפסט הקיים שונה מהרצוי (השוואה לפני כניסה ל-Environment), או להוציא את הבדיקה ל-Job בלי Environment |
| L-2 | בינוני | סדר ההעלאה אינו אטומי: שישה קבצים ב-`gh release upload` אחד. בחלון ההחלפה `SHA256SUMS` והמניפסט אינם עקביים והאימות (`crossCheckLegacyManifest`, `otzaria_verify`) נכשל (fail closed, אבל בפועל "downtime" של אימות) | `refresh_release_metadata.py` שורה ~113 | נעלם בתכנון ההפרדה (אין החלפה של נכסים חתומים). עד אז: מתועד |
| L-3 | בינוני-גבוה | **כשל חלקי אינו ניתן לתיקון עצמי.** אם ההעלאה נקטעה אחרי שהמניפסט החדש עלה אך לפני `SHA256SUMS`, הריצה הבאה מורידה את המניפסט (כבר חדש) כ-`.original`, `refresh_semantic_manifest` לא משנה דבר, `main()` מדפיס "already current" ויוצא. `SHA256SUMS` נשאר מיושן ל-Release עד התערבות ידנית | `refresh_release_metadata.py` `main()` שורות ~76-80 מול סדר `uploads` | PR-B: לאמת עקביות המניפסט-מול-`SHA256SUMS` כחלק מ-"current" ולחדש חתימות כשאינה |
| L-4 | נמוך | `--clobber` על Release שפורסם אינו אפשרי תחת Immutable | סעיף 1 | זה נושא המסמך: `configure_repository.py` אינו מפעיל Immutable; הפרדה ב-PR-C..F |
| L-5 | בינוני | `sync_library_release.py` מחליט על `packaged` ועל שליחת `repository_dispatch` לספרייה (עם `SEFORIM_LIBRARY_DISPATCH_TOKEN`) לפי מניפסט שנקרא **בלי אימות חתימה** מול `SHA256SUMS.asc`. כותב ל-Release יכול להצמיד תג ולהפעיל בנייה | `GitHub.asset`, `reconcile` | PR-B: לאמת מול `SHA256SUMS` החתום לפני שימוש. התוקף מוגבל כי נדרשת הרשאת כתיבה למאגר |
| L-6 | בינוני | `refresh_assistant` נושא את מפתח ה-release של production וגם מריץ קוד מ-`ref: dev` (לא מתג ה-Release). כל קוד שנכנס ל-`dev` ויכול לרוץ שם משפיע על חתימת Release ישן. מוגן חלקית על ידי CODEOWNERS על `tool/release/` ועל מדיניות הענפים של ה-Environment | `library-release-sync.yml` checkout `ref: dev` | PR-B/C: להחליף חתימת Release ישן במסמך נפרד שנחתם בתהליך ייעודי עם הרשאות מצומצמות |
| L-7 | נמוך (טופל) | בעבר ה-Job רץ בלי Environment ועם סודות Repository ישנים כשהמשתנה כבוי. אחרי `6f83b8527` ריענון חתום דורש `production-signing`, ריצה מ-`dev` והמשתנה `true`, אחרת ה-Job `reconcile` נכשל בקול | `library-release-sync.yml` (`Require the production environment...`) | אין עבודה נוספת כאן; הפרדת test/production הכללית בטיפול נפרד |
| L-8 | נמוך | `legacy_library_tag` / `legacy_app_tag` (backfill) מוגבלים לפורמט ול-Latest המדויק; אין מגבלת תג מוצמד שונה. נבדק: `test_library_release_sync.py` | `reconcile` | אין שינוי: מתועד ונבדק |
| L-9 | נמוך | `timeout 300` על ההעלאה ו-`timeout 60` על קריאות `gh` בלי retry מפורש: כשל זמני גורם לריצה כושלת עד הריצה הבאה (30 דקות); בשילוב עם L-3 עלול להשאיר מצב חלקי | `refresh_release_metadata.py` | ייפתר עם L-3 |
| L-10 | מידע | `release: [published, edited]` מפעיל את הסנכרון גם בהכרזות; `GITHUB_TOKEN` של ה-publish אינו מפעיל workflows (מתועד ב-`build-and-announce.yml`), ולכן ה-cron הוא המנגנון בפועל | `library-release-sync.yml` | אין שינוי |

פסק דין: הסנכרון עובד כיום, אבל אינו מוכן ל-Immutable ואינו חסין לכשל חלקי (L-3) ולרעש אישורים (L-1). ממצאים L-1, L-3, L-5 ניתנים לתיקון בנפרד
ולפני ההפרדה, ולכן ב-PR-B. אף אחד מהם אינו משנה את תוצאת ה-PR הנוכחי: הוא רק מסיר את ההפעלה של Immutable ומתעד.

## 6. תוכנית PR המשך (בסדר)

| PR | תוכן | בדיקות | תנאי מעבר |
|---|---|---|---|
| **PR-B** תיקוני סנכרון | L-1 (החלטת רענון לפני Environment), L-3 (עקביות מניפסט מול `SHA256SUMS`, חידוש חתימות אחרי כשל חלקי), L-5 (אימות החתימה לפני שימוש בתג), retry מוגבל ל-L-9 | יחידה על `prepare`/`reconcile`: כשל חלקי ואז ריצה שנייה מתקנת; מניפסט עם `SHA256SUMS` לא תואם נדחה; "אין מה לרענן" אינו מתחיל Job חתום | ירוק + ריצת `workflow_dispatch` על מאגר ניסוי |
| **PR-C** סכמה וחותם | `tool/release/library_metadata.py` (בנייה, חתימה, אימות), `release_metadata.schema.json`, `sequence` מונוטוני, `notAfter`, קשירה ל-`appSha256sumsDigest` | rollback (sequence נמוך), replay (גרסה/Release אחרים), equivocation, חתימה פסולה, מפתח לא מורשה, פג תוקף, אי-התאמה ל-`appReleaseTag` | דטרמיניסטי; בלי רשת |
| **PR-D** Workflow | `library-release-sync.yml` מפרסם Release `library-metadata-<sequence>` (`make_latest=false`) במקום `--clobber`; בתקופת המעבר ממשיך גם לרענן את הישן | `test_workflow_wiring`/`test_lint_workflows`; בדיקת מעבר: אין עוד `--clobber` כשהדגל "legacy refresh" כבוי | PR-C ממוזג |
| **PR-E** לקוחות | מאמת Dart ב-`lib/update/signature/` + אחסון המונה המקומי; `otzaria_verify` (פקודה חדשה); מסייע ההורדה קורא את המסמך עם נפילה למניפסט הקבוע | בדיקות Dart ו-fixtures (rollback/replay), בדיקת התקנה ב-Windows x64/ARM64 | PR-C ו-PR-D |
| **PR-F** הוכחה והפעלה | **בדיקה אמיתית במאגר ניסוי:** Immutable פעיל, פרסום גרסת תוכנה, עדכון ספרייה (מסמך חדש), בדיקת מסייע הורדה ואפליקציה, ניסיון rollback; אחר כך כיבוי הרענון הישן והסרת `refresh_release_metadata.py` | ריצה מתועדת עם קישורים | תוצאה ירוקה; רק אז בעל הארגון מריץ `configure_repository.py apply --enable-immutable-releases` |

## 7. מה נעשה ב-PR הנוכחי
* `configure_repository.py`: Immutable אינו מופעל כברירת מחדל; הדגל `--enable-immutable-releases` מפורש; כשהוא מופעל כבר במאגר, הכלי מזהיר ואינו מכבה אותו (הוראת כיבוי ידנית מודפסת). `verify` אינו נכשל על כך שהוא כבוי (כוונה).
* בדיקות: `test_configure_repository.py` עודכן (הדרישה הישנה שהוא נדלק הוסרה, כי היא הייתה הקונפליקט עצמו) ונוספו שלוש בדיקות ובדיקת נעילה למוטטור היחיד.
* תיעוד: `OWNER-ACTIONS.md`, `release-verification.md`, `reconciliation/gate.md`.
* הממצא `immutable-release` ב-`tool/signing/release/gate.py` נשאר אזהרה (`warn`): זה תואם, כי כיבוי מכוון אינו שגיאה. הנוסח שלו ("enable Immutable releases") מטעה עד הפרדה ויש לעדכנו בבעלות מי שעורך את `gate.py`.
