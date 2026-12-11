# Immutable Releases מול סנכרון הספרייה (library-release-sync)

מסמך ניתוח, החלטה ותוכנית PR המשך. סטטוס: **Immutable releases אינו מופעל ואין להפעילו עד שתנאי ההפעלה (סעיף 4) התקיימו והוכחו במאגר ניסוי.**
ההחלטה הארכיטקטונית של PR ההמשך מפורטת בסעיף 3. תיקוני הקשחת הסנכרון L-1/L-3/L-9 נמצאים ב-PR Otzaria/otzaria#6851 (סעיף 5); L-5 כבר ב-`dev`.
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
| `lib/update/signature/release_data.dart` `crossCheckLegacyManifest`, `tool/verify/otzaria_verify.dart --legacy-manifest` | המניפסט מול `SHA256SUMS` החתום | **דורש שהמניפסט ו-`SHA256SUMS` יהיו עקביים.** בזמן הרענון (שישה קבצים, לא אטומי) יש חלון שבו הם אינם עקביים והאימות נכשל (fail closed). #6851 מצמצם את החלון ומתקן כשל באמצע (L-3), אך אינו מבטל אותו |
| `sync_library_release.py` | המניפסט של Latest, כדי לדעת איזה תג ספרייה מוצמד | מאומת מול `SHA256SUMS` החתום דרך `library_release_trust.py` (L-5, כבר ב-`dev`) |
| `library_update_bloc.dart`, `companion_assets_service.dart`, `semantic_release_locator.dart` | **אינם** קוראים את מניפסט ה-release של האפליקציה. הם קוראים Releases של `SeforimLibrary` (`vectors-*`, מניפסטים משלהם) ומשווים `libraryReleaseTag` של המניפסט שלהם | אין תלות. Releases של הספרייה אינם משתנים אחרי פרסום, ו-Immutable לא חל עליהם (מאגר אחר) |
| `tool/release/download_library_db.sh`, `fetch_prebuilt_library_index.sh` | Releases של `SeforimLibrary` | אין תלות במניפסט של האפליקציה |
| `build-and-announce.yml` (יצירה) | כותב את המניפסט בטיוטה לפני הפרסום | תקין גם תחת Immutable (טיוטה ניתנת לשינוי) |

מסקנה: קבצי הבינארי, `SHA256SUMS` והמניפסט המקורי יכולים להיות קבועים. מה שמשתנה בפועל הוא **מצביע אחד (`libraryReleaseTag`) ורשימת רכיבי semantic**,
והוא מחייב היום להחליף ולחתום מחדש שלושה מסמכים חתומים של אותו Release.

## 3. ההחלטה: מאגר יומן-מטא-דאטה ייעודי, לא Releases נוספים במאגר הראשי

### 3.1 מה מופרד
* **נכסים קבועים** (נשארים ב-Release של האפליקציה במאגר `Otzaria/otzaria`, נוצרים בטיוטה ונעולים בפרסום): בינאריים, `SHA256SUMS` + `.asc`, `otzaria-release-assets.json` + `.asc`, `otzaria-release-manifest.json` (+ `.asc`), `otzaria-release-signing-key.asc`. אחרי הפרסום אף אחד מהם אינו משתנה, ולכן Immutable אינו פוגע בהם.
* **מטא-דאטה משתנה:** מסמך חתום אחד, `otzaria-library-metadata.json` + `.asc` (+ חבילת המפתח הנוכחית), המחזיק את מה שמשתנה אחרי הבנייה: `libraryReleaseTag` ורשימת רכיבי ה-semantic/הספרייה. הוא אינו חלק מ-`SHA256SUMS` של ה-Release, ולכן עדכונו אינו נוגע בשום נכס קבוע.

### 3.2 ההחלטה והראיות
**נבחר: מאגר ייעודי** (שם מוצע: `Otzaria/otzaria-library-metadata`; באותו ארגון, ולכן עובר את `IsOtzariaRepository` ו-`otz_allowed_owner()`), שבו כל הנפקה היא Release חדש בלתי-ניתן-לשינוי בשם `meta-<sequence>`. ה-Latest של המאגר הזה הוא תמיד ההנפקה העדכנית, ומרחב השמות שלו נפרד מה-Latest של האפליקציה.
**נדחה:** הוספת Releases `library-metadata-<sequence>` (הצעת הטיוטה הקודמת של מסמך זה) למאגר הראשי. בדיקת צרכני ה-Releases בפועל:

| צרכן | מה קורא (מקור) | השפעה של Releases שאינם תוכנה במאגר הראשי |
|---|---|---|
| עדכון בתוך האפליקציה | `releases/latest` (`lib/update/my_update_widget.dart:396`; אנדרואיד `lib/android_update/repository/android_release_repository.dart:26`; הפניה ב-`lib/update/latest_release_redirect.dart`) | תקין רק כל עוד כל פרסום מדויק עם `make_latest=false`. פרסום אחד שגוי הופך מסמך מטא-דאטה ל-Latest ושובר עדכון בשולחן העבודה ובאנדרואיד |
| מסייעי ההורדה | `releases/latest` (`installer/download_assistant.iss:1888`), `/releases` (`tool/download_assistant/linux/ui.c:1495`), `releases/download/<tag>` (`AssetUrl`, `.iss:998`) | אותו סיכון Latest; עמוד `/releases` שמוצג למשתמש מתמלא בפריטים שאינם הורדה |
| האתר (`Otzaria/Otzaria_Website`, נקרא דרך `gh api`) | `src/lib/githubReleases.js` (`APP_RELEASES_URL = .../otzaria/releases/latest`; דוחה draft/prerelease, אך לא "Release שאינו תוכנה"); `src/lib/update-notifications/sources.js:72` (`releases/latest`, יוצר אירוע התראה לכל תג Latest חדש); `src/app/api/plugin-store-app-release/route.js:15` (`releases/tags/bundle`) | Latest שגוי = קישורי הורדה ריקים או התראת עדכון מזויפת לכל המשתמשים. במאגר נפרד האתר אינו דורש שינוי. כבר היום האתר נאלץ לצמצם ל-`per_page=10` ב-`SeforimLibrary` (`src/lib/homeStats/sources.js:36`) בגלל תגובה כבדה: דוגמה לעלות של ערבוב סוגי Releases |
| בניית חבילות דלתא | `gh release list --limit 40` (`tool/release/build_update_packages.sh:95`) | 40 ההנפקות האחרונות יתמלאו במסמכי מטא-דאטה, והבסיסים האמיתיים ייפלו מהרשימה בשקט (הסינון נעשה אחרי ה-limit) |
| בניית השחרור | `gh api --paginate releases?per_page=100` (`.github/workflows/build-and-announce.yml:334`) | עלות כל בנייה גדלה לינארית עם מספר ההנפקות |
| `latest_release_policy.py` | "רק Latest מוסמך להפעיל עדכונים"; `assert_current_checkout` משווה את הקומיט של ה-Latest ל-HEAD | תג מטא-דאטה במאגר הראשי חייב להצביע על קומיט, ופרסומו מפעיל את `library-release-sync.yml` (`on: release: published, edited`), כלומר לולאה |
| `library-release-sync` | כותב ל-Releases של המאגר הראשי עם מפתח production | הרשאות הכתיבה למאגר הראשי נשארות רחבות (L-6); במאגר נפרד אפשר טוקן ו-Environment צרים שאין להם גישה לנכסי האפליקציה |

עוד שיקולים:
* **נקודת כשל אחת פחות:** בלי Release שאינו תוכנה במאגר הראשי, טעות ביומן אינה יכולה לשבור את `releases/latest` של האפליקציה.
* **בלי API ובלי מכסה:** `releases/latest/download/<name>` של המאגר הייעודי הוא הפניה ללא API (בדיוק הדפוס של `fetchLatestStableTagViaRedirect`), בלי המכסה האנונימית, בלי סריקת רשימות ובלי תחילית שהלקוח מפרט.
* **Immutable גם על היומן:** מתאים במאגר הייעודי, כי כל הנפקה היא Release חדש ואין החלפת נכסים.
* **מחיר:** מאגר נוסף לתחזוקה (הרשאות, `CODEOWNERS`, Environment), ושינוי ברשימות ההיתר של האפליקציה ושל מסייעי ההורדה. ה-host (`github.com`) כבר מותר.
* **מגבלה ידועה:** היומן עוקב אחרי ה-Latest של האפליקציה בלבד (תואם `latest_release_policy.py` ואת הסנכרון הקיים). כל מסמך קשור ל-`appReleaseTag` אחד; לקוח על גרסה אחרת ידחה אותו בקשירה (3.5) ויישאר עם המניפסט הקבוע, כפי שקורה היום לגרסה שהרענון לא רץ עליה.
* **מה לא נבדק:** קוד האתר נקרא דרך חיפוש וקריאת קבצים ב-`gh api` (לא הוגדרות הפריסה); לא הורצו מסייעי ההורדה בפועל ב-Windows/Linux/macOS.

### 3.3 מבנה המסמך (schemaVersion 1)
```
{
  "schemaVersion": 1,
  "project": "Otzaria", "repository": "Otzaria/otzaria",
  "appReleaseTag": "0.9.98.3+809",              // ה-Release הקבוע שהמסמך משלים (קשירה לגרסה)
  "appSha256sumsDigest": "<sha256 של קובץ SHA256SUMS של אותו Release>",
  "permanentManifestDigest": "<sha256 של otzaria-release-manifest.json של אותו Release>",
  "sequence": 118,                               // מונה מונוטוני גלובלי ליומן; כל הנפקה, כולל חידוש, מקבלת ערך חדש
  "issuedAt": "2026-12-07T10:00:00Z",
  "notAfter": "2026-12-21T10:00:00Z",            // issuedAt + 14 ימים; תקרה קשיחה של 30 ימים בבדיקה
  "contentDigest": "<sha256 של ה-JSON הקנוני של {libraryReleaseTag, components}>",
  "libraryReleaseTag": "v42-20261206004418",
  "components": [ ... כמו components של המניפסט היום ... ]
}
```
* `appSha256sumsDigest` קושר לכל קבצי ה-Release הקבועים: `SHA256SUMS` מפרט את כל נכסי ה-Release חוץ מעצמו ומחתימתו (`EXCLUDED_FROM_SUMS` ב-`tool/signing/release/assets.py`), כולל את שני המניפסטים. `permanentManifestDigest` מפורש כדי שאפשר לאמת את המניפסט הקבוע גם לבדו (אופליין); הוא חייב להופיע ב-`SHA256SUMS` החתום.
* JSON קנוני: מפתחות ממוינים, UTF-8, בלי רווחים. אותה הגדרה בפייתון ובדארט (בדיקות הצלבה, PR-B ו-PR-C).
* חתימה: OpenPGP מנותקת (`.asc`), מעוגנת ב-`kTrustedReleaseKeyFingerprints` (`lib/update/signature/trusted_release_keys.dart`), באותה רשימת `kRevokedReleaseSigningSubkeys` וב-`kMinimumReleaseKeyBundleUpdatedSeconds`; בצד הכלים דרך `tool/release/library_release_trust.py` (`authorized("release-manifest", ...)` ו-`revoked_subkeys`). **אין עוגן אמון חדש ואין תפקיד חדש ב-keyring.** מדיניות OpenPGP היא `OpenPgpPolicy.release`: מפתח שפג תוקפו נדחה גם אם החתימה ישנה, ולכן כל הנפקה נושאת **חבילת מפתח משלה** (`otzaria-release-signing-key.asc` הנוכחי, ולא חבילת ה-Release הישן, שתת-המפתח שבה עלול כבר לפוג) ונבדקת מול ההצמדה בדיוק כמו היום. תוקף תת-המפתח חייב לכסות את `notAfter` (בדיקה ב-PR-B).

### 3.4 כלל אחד עקבי: חידוש = sequence חדש (פתרון הסתירה)
הטיוטה הקודמת של מסמך זה הכילה שני כללים שאינם מתיישבים: (א) "`sequence` שווה עם digest שונה נדחה (equivocation)", ו-(ב) "חתימה מחדש באותו `sequence` ותוכן, עם `notAfter` חדש". מסמך מחודש עם `notAfter` אחר הוא בהכרח digest אחר, כלומר (ב) הוא בדיוק מה ש-(א) אוסר, והלקוח אינו יכול להבדיל בין חידוש לגיטימי להצגת שני מסמכים שונים תחת אותו מספר. **הכרעה: (ב) בטל.**

**הכלל:** כל מסמך שנחתם מקבל `sequence` חדש ויחיד. אין שני מסמכים עם אותו `sequence`. חידוש תוקף בלי שינוי תוכן הוא הנפקה רגילה עם `sequence` גבוה יותר, אותו `contentDigest` ו-`issuedAt`/`notAfter` חדשים. ההבדל בין תוכן חדש לחידוש הוא רק `contentDigest`.

מצב הלקוח לכל `appReleaseTag` (באחסון מקומי של הלקוח, לא בקובץ שנשלח עם ההורדה): `{sequence, documentDigest, contentDigest, notAfter, highWaterIssuedAt}`.

| מצב המסמך הנכנס (אחרי חתימה, קשירה ותקינות סכמה) | תוצאה |
|---|---|
| `sequence` < השמור | נדחה: rollback |
| `sequence` = השמור, `documentDigest` זהה | מתקבל בלי שינוי מצב (קריאה חוזרת) |
| `sequence` = השמור, `documentDigest` שונה | נדחה: equivocation; המצב נשמר; נרשם אירוע לאבחון |
| `sequence` > השמור, `contentDigest` זהה | חידוש: מתקבל ומעדכן `notAfter` ו-`documentDigest` |
| `sequence` > השמור, `contentDigest` שונה | שינוי תוכן: מתקבל ומעדכן הכול |

כללים נלווים:
* **המפיק:** אינו חותם `sequence` פעמיים (הקצאה אטומית: יצירת התג `meta-<N>`, שנכשלת אם הוא קיים). `N` = `sequence` של ה-Latest המאומת של היומן + 1; אם ה-Latest אינו מאומת, ההנפקה נכשלת בקול ואינה מנחשת. קבוצת concurrency בלי ביטול.
* **מתי מחדשים:** רק כשיש שינוי תוכן או כשנותר פחות משליש מחלון התוקף (פחות מ-5 מתוך 14 ימים). שלב תכנון בלי מפתח (כמו `plan_refresh` ב-#6851) מחליט, כך ש-cron של 30 דקות אינו מנפיק דבר כשאין צורך ואינו נכנס ל-Environment.
* **תוקף (`notAfter`):** נבדק לרעננות בלבד, לא לאמינות. אחרי התוקף הלקוח **מתעלם** מהמסמך (נשאר עם המניפסט הקבוע, בלי שגיאה למשתמש) ואינו מוריד את המצב השמור. המאמת דוחה `notAfter - issuedAt` מעל 30 יום, כך שטעות של המפיק אינה יוצרת מסמך לשנה.
* **שעון:** השעון המקומי אינו אמין. "עכשיו" = המקסימום בין השעון ל-`highWaterIssuedAt` השמור; מסמך עם `issuedAt` מעבר ל-24 שעות קדימה נדחה.
* **replay:** מסמך תקף של גרסה אחרת נדחה בקשירה (`appReleaseTag`, `appSha256sumsDigest`, `permanentManifestDigest`); מסמך ישן של אותה גרסה נדחה ב-rollback אחרי שנראה חדש, ובפקיעה לפני כן. **מגבלה:** התקנה חדשה שעוד לא ראתה מסמך אינה מוגנת ב-rollback. כדי לצמצם, כל גרסת אפליקציה נושאת `kMinimumLibraryMetadataSequence` שנקבע בבנייה (ה-`sequence` הנוכחי של היומן ברגע הבנייה), ומסמך מתחתיו נדחה גם בהתקנה ראשונה. החשיפה הנותרת חסומה ב-`notAfter` (14 ימים).
* **חלופה שנדחתה:** שדה חידוש נפרד וחתום עם מונה (`sequence` + `renewalCounter`) מוסיף שני מונים, שני מסמכים ומצב לקוח כפול, ומשאיר פתוחה את השאלה איזה מהם קובע. הנפקת `sequence` חדש לכל חידוש עולה Release אחד קטן בשבוע ביומן הייעודי, ובתמורה יש כלל אחד בלבד.
* חורים במספור (gaps) תקינים: ה-`sequence` גלובלי והלקוח שומר ערך לכל `appReleaseTag`.

### 3.5 אימות בלקוח (אפליקציה, מסייעי הורדה, `otzaria_verify`)
1. הורדת המסמך, ה-`.asc` וחבילת המפתח מאותה הנפקה; אימות חתימה מול ההצמדה (טביעת אצבע, ביטולי תת-מפתח, מינימום עדכון חבילה). כל כשל הוא דחייה.
2. `project`, `repository`, `appReleaseTag` חייבים להתאים לגרסה שהלקוח עובד איתה.
3. `appSha256sumsDigest` חייב להתאים ל-`SHA256SUMS` שאומת, ו-`permanentManifestDigest` ל-`otzaria-release-manifest.json` שרשום בו.
4. `contentDigest` מחושב מחדש מהתוכן ומושווה; `notAfter - issuedAt` בתקרה; בדיקות sequence ושעון לפי 3.4.
5. כל רכיב חיצוני (Release של `SeforimLibrary`) נבדק מול ה-digest שבמסמך; רק אז נוגעים בו.
6. אין מסמך תקף או שפג תוקפו: מציגים רק את הרכיבים של המניפסט הקבוע.

### 3.6 שימוש אופליין עם המניפסט הקבוע
חבילה אופליין = תיקיית ה-Release הקבועה (`SHA256SUMS` + `.asc`, שני המניפסטים, חבילת המפתח) + מסמך המטא-דאטה האחרון + `.asc` + חבילת המפתח שלו. כל השרשרת נבדקת מקומית בלי רשת: חתימת `SHA256SUMS`, אז digest המניפסט הקבוע, אז קשירת המסמך. אופליין נבדקת אמינות בלבד: מסמך שפג תוקפו מתקבל עם אזהרה "ייתכן שאינו עדכני" ואינו מוחלף בשקט, ומצב ה-rollback המקומי חל כרגיל (מסמך מתחת לשמור נדחה).

### 3.7 תאימות לגרסאות קיימות
* אפליקציות ומסייעי הורדה קיימים קוראים רק את `otzaria-release-manifest.json` של ה-Release. הוא נשאר כפי שנבנה. לא נשבר דבר.
* מחיר: לקוחות ישנים לא יקבלו רכיבי semantic שהתווספו אחרי הבנייה, כמו Release שבו הרענון לא רץ היום (ירידה חיננית, סעיף 2).
* תקופת מעבר: כל עוד Immutable כבוי, הסנכרון מפרסם את המסמך החדש **וגם** ממשיך לרענן את המניפסט הישן (בהקשחת #6851). כיבוי הרענון הישן הוא צעד נפרד, בהחלטת בעל הארגון, אחרי שהגרסאות הנתמכות של האפליקציה ושל מסייעי ההורדה קוראות את המסמך.

## 4. תנאי להפעלת Immutable
Immutable (`configure_repository.py apply --enable-immutable-releases`) יופעל רק כשכל התנאים מתקיימים ומתועדים בקישורי הרצה:
1. **הוכחה במאגר ניסוי** (PR-F; הוכח חלקית, סעיף 9.3), בלי החלפת נכסים קבועים: פרסום Release של תוכנה, עדכון ספרייה (הנפקת מסמך חדש ביומן), ואימות כל הנכסים (`verify_release_folder` על ה-Release הקבוע ואימות המסמך בכל הלקוחות), כשה-Immutable **פעיל במאגר הניסוי לאורך כל התהליך**, כולל חידוש בלי שינוי תוכן וניסיון rollback/equivocation.
2. בהרצה אין `--clobber`, `delete-asset`, `release edit` או העלאה ל-Release שפורסם (`test_no_other_post_publish_asset_mutation` ובדיקה חדשה על הנתיב החדש).
3. הרענון הישן כבוי (דגל legacy refresh) ו-`refresh_release_metadata.py` אינו נקרא מאף workflow.
4. כל גרסת אפליקציה ומסייע הורדה נתמכים קוראים את המסמך החדש עם נפילה למניפסט הקבוע.
5. L-5 נשמר: הסנכרון והמפיק קוראים מניפסט רק דרך `library_release_trust.py` (`verified_manifest`), בלי אימות מקביל.
6. בעל הארגון מאשר ומריץ. אף סוכן אינו מפעיל אותו.

## 5. סקירת library-release-sync המלאה: ממצאים

| # | חומרה | ממצא | ראיה | טיפול |
|---|---|---|---|---|
| L-1 | גבוה (אם מוגדרים reviewers) | `refresh` נדלק בכל ריצה שבה האינדקס והווקטורים של התג המוצמד מוכנים (`refresh \|= tag == packaged`), כלומר **כל 30 דקות** לכל Latest מוצמד, גם כשאין מה לרענן. ה-Job `refresh_assistant` מקושר ל-Environment `production-signing`; עם required reviewers (ש-`configure_repository.py` ממליץ עליהם) כל ריצה ממתינה לאישור אנושי | `sync_library_release.py` שורה ~122; `library-release-sync.yml` `environment:` | **#6851:** להחליט על רענון רק כשהמניפסט הקיים שונה מהרצוי (השוואה לפני כניסה ל-Environment), או להוציא את הבדיקה ל-Job בלי Environment |
| L-2 | בינוני | סדר ההעלאה אינו אטומי: שישה קבצים ב-`gh release upload` אחד. בחלון ההחלפה `SHA256SUMS` והמניפסט אינם עקביים והאימות (`crossCheckLegacyManifest`, `otzaria_verify`) נכשל (fail closed, אבל בפועל "downtime" של אימות) | `refresh_release_metadata.py` שורה ~113 | #6851 מצמצם; נעלם בתכנון ההפרדה (אין החלפה של נכסים חתומים). עד אז: מתועד |
| L-3 | בינוני-גבוה | **כשל חלקי אינו ניתן לתיקון עצמי.** אם ההעלאה נקטעה אחרי שהמניפסט החדש עלה אך לפני `SHA256SUMS`, הריצה הבאה מורידה את המניפסט (כבר חדש) כ-`.original`, `refresh_semantic_manifest` לא משנה דבר, `main()` מדפיס "already current" ויוצא. `SHA256SUMS` נשאר מיושן ל-Release עד התערבות ידנית | `refresh_release_metadata.py` `main()` שורות ~76-80 מול סדר `uploads` | **#6851:** לאמת עקביות המניפסט-מול-`SHA256SUMS` כחלק מ-"current" ולחדש חתימות כשאינה |
| L-4 | נמוך | `--clobber` על Release שפורסם אינו אפשרי תחת Immutable | סעיף 1 | זה נושא המסמך: `configure_repository.py` אינו מפעיל Immutable; הפרדה ב-PR-B..F |
| L-5 | בינוני (**טופל ב-`dev`**) | `sync_library_release.py` מחליט על `packaged` ועל שליחת `repository_dispatch` לספרייה (עם `SEFORIM_LIBRARY_DISPATCH_TOKEN`) לפי מניפסט שנקרא **בלי אימות חתימה** מול `SHA256SUMS.asc`. כותב ל-Release יכול להצמיד תג ולהפעיל בנייה | `GitHub.asset`, `reconcile` | **כבר מתוקן ב-`dev`** (`tool/release/library_release_trust.py`, `verified_manifest`; commit `b329e8be3`). חובה לשמר ללא שינוי ולא להוסיף מאמת מקביל |
| L-6 | בינוני | `refresh_assistant` נושא את מפתח ה-release של production וגם מריץ קוד מ-`ref: dev` (לא מתג ה-Release). כל קוד שנכנס ל-`dev` ויכול לרוץ שם משפיע על חתימת Release ישן. מוגן חלקית על ידי CODEOWNERS על `tool/release/` ועל מדיניות הענפים של ה-Environment | `library-release-sync.yml` checkout `ref: dev` | PR-D: להחליף חתימת Release ישן במסמך נפרד שנחתם בתהליך ייעודי עם הרשאות מצומצמות |
| L-7 | נמוך (טופל) | בעבר ה-Job רץ בלי Environment ועם סודות Repository ישנים כשהמשתנה כבוי. אחרי `6f83b8527` ריענון חתום דורש `production-signing`, ריצה מ-`dev` והמשתנה `true`, אחרת ה-Job `reconcile` נכשל בקול | `library-release-sync.yml` (`Require the production environment...`) | אין עבודה נוספת כאן; הפרדת test/production הכללית בטיפול נפרד |
| L-8 | נמוך | `legacy_library_tag` / `legacy_app_tag` (backfill) מוגבלים לפורמט ול-Latest המדויק; אין מגבלת תג מוצמד שונה. נבדק: `test_library_release_sync.py` | `reconcile` | אין שינוי: מתועד ונבדק |
| L-9 | נמוך | `timeout 300` על ההעלאה ו-`timeout 60` על קריאות `gh` בלי retry מפורש: כשל זמני גורם לריצה כושלת עד הריצה הבאה (30 דקות); בשילוב עם L-3 עלול להשאיר מצב חלקי | `refresh_release_metadata.py` | **#6851** (retry מוגבל, timeout לכל קריאה, אימות אחרי העלאה) |
| L-10 | מידע | `release: [published, edited]` מפעיל את הסנכרון גם בהכרזות; `GITHUB_TOKEN` של ה-publish אינו מפעיל workflows (מתועד ב-`build-and-announce.yml`), ולכן ה-cron הוא המנגנון בפועל | `library-release-sync.yml` | אין שינוי |

פסק דין: הסנכרון עובד כיום, אבל אינו מוכן ל-Immutable ואינו חסין לכשל חלקי (L-3) ולרעש אישורים (L-1). ממצאים L-1, L-3, L-9 תוקנו ב-#6851 (עדיין פתוח), ו-L-5 כבר ב-`dev`. אף אחד מהם אינו משנה את תוצאת ה-PR הנוכחי: הוא רק מסיר את ההפעלה של Immutable ומתעד.

## 6. תוכנית PR המשך (בסדר)

כל PR נפתח מ-`upstream/dev` העדכני, בלי מיזוג אוטומטי, ומציין PR פתוחים חופפים. #6851 (L-1/L-3/L-9) הוא תנאי קדם; אין לשכפל בו עבודה.

| PR | תוכן | בדיקות קבלה | תנאי מעבר |
|---|---|---|---|
| **PR-B** סכמה, מפיק ומאמת (Python) | `tool/release/library_metadata.py` (בנייה, JSON קנוני, חתימה, אימות), `release_metadata.schema.json`, וקטורי בדיקה משותפים לדארט. שימוש חוזר ב-`library_release_trust.py` לאימות ה-Release הקבוע; בלי עוגן חדש | rollback (`sequence` נמוך); equivocation (אותו `sequence`, digest שונה); **חידוש תקין (`sequence` גבוה, אותו `contentDigest`)**; חידוש באותו `sequence` נדחה; replay (גרסה ו-`SHA256SUMS` אחרים); חתימה פסולה; מפתח לא מורשה; תת-מפתח מבוטל; תת-מפתח שיפוג לפני `notAfter`; פג תוקף; `notAfter` מעל 30 יום; `issuedAt` עתידי; `contentDigest` לא תואם; `permanentManifestDigest` שאינו ב-`SHA256SUMS` | דטרמיניסטי, בלי רשת; `library_release_trust.py` ללא שינוי |
| **PR-C** מאמת Dart ומצב לקוח | `lib/update/signature/library_metadata.dart` (טהור, בלי Flutter, כמו `release_data.dart`), אחסון מצב לכל `appReleaseTag`, `kMinimumLibraryMetadataSequence`, פקודה ב-`tool/verify/otzaria_verify.dart` | אותם וקטורים כמו ב-PR-B עם אותן תוצאות (הצלבה פייתון/דארט); התקנה ראשונה מתחת לרצפה נדחית; המצב נשמר אחרי דחייה; שעון שחזר אחורה; אופליין: תיקייה קבועה + מסמך (פג תוקף = אזהרה, לא החלפה) | PR-B |
| **PR-D** יומן ו-Workflow | מאגר `Otzaria/otzaria-library-metadata` (הרשאות, `CODEOWNERS`, Environment צר, Immutable); workflow מפרסם `meta-<sequence>` (`make_latest=true` רק ב-`sequence` גבוה מה-Latest); שלב תכנון בלי מפתח; קבוצת concurrency בלי ביטול; הרענון הישן ממשיך תחת דגל | `lint_workflows`/`test_workflow_wiring`: שלב התכנון read-only וללא סודות; "אין מה להנפיק" אינו נכנס ל-Environment; הקצאת `sequence` נכשלת על תג קיים; Latest לא מאומת נכשל בקול; אין `--clobber` כשהדגל כבוי; מאגר האפליקציה אינו מקבל Release חדש | PR-B ו-#6851 |
| **PR-E** צרכנים | האפליקציה ומסייעי ההורדה (Windows `.iss`, Linux C, macOS Swift): קריאת המסמך דרך `releases/latest/download` של היומן, רשימות היתר, נפילה למניפסט הקבוע; האתר: אימות שאין צורך בשינוי | בדיקות Dart ו-fixtures (rollback, equivocation, חידוש); `installer_scripts_test` ובדיקות Linux/macOS הקיימות עם fixtures חדשים; בדיקת התקנה ב-Windows x64/ARM64; גרסה אחרת מקבלת את המניפסט הקבוע בלי שגיאה; `releases/latest` של האפליקציה בלתי מושפע | PR-C ו-PR-D |
| **PR-F** הוכחה והפעלה | **במאגר ניסוי בלבד:** Immutable פעיל; פרסום גרסת תוכנה, עדכון ספרייה, חידוש בלי שינוי תוכן, ניסיון rollback ו-equivocation, בדיקת אפליקציה ומסייע הורדה; אחר כך כיבוי הרענון הישן והסרת `refresh_release_metadata.py` | ריצה מתועדת עם קישורים; כל התנאים בסעיף 4 | תוצאה ירוקה; רק אז בעל הארגון מריץ `configure_repository.py apply --enable-immutable-releases` |

## 7. מה נעשה ב-PR הנוכחי
* `configure_repository.py`: Immutable אינו מופעל כברירת מחדל; הדגל `--enable-immutable-releases` מפורש; כשהוא מופעל כבר במאגר, הכלי מזהיר ואינו מכבה אותו (הוראת כיבוי ידנית מודפסת). `verify` אינו נכשל על כך שהוא כבוי (כוונה).
* בדיקות: `test_configure_repository.py` עודכן (הדרישה הישנה שהוא נדלק הוסרה, כי היא הייתה הקונפליקט עצמו) ונוספו שלוש בדיקות ובדיקת נעילה למוטטור היחיד.
* תיעוד: `OWNER-ACTIONS.md`, `release-verification.md`, `reconciliation/gate.md`.
* הממצא `immutable-release` ב-`tool/signing/release/gate.py` נשאר אזהרה (`warn`): זה תואם, כי כיבוי מכוון אינו שגיאה. הנוסח שלו ("enable Immutable releases") מטעה עד הפרדה ויש לעדכנו בבעלות מי שעורך את `gate.py`.

## 8. מה לא נעשה בגרסה הראשונה של המסמך ולמה
* (היסטורי; מצב המימוש בסעיף 9.) הגרסה הראשונה הייתה החלטה ותוכנית בלבד: בלי קוד, בלי המאגר הייעודי, בלי Immutable.
* **הבדיקה האמיתית** תחת Immutable במאגר ניסוי בוצעה אחר כך חלקית: סעיף 9.3. עדיין לא הורצה ב-Actions ולא על מסייעי ההורדה.
* L-5 כבר ב-`dev` ונשמר; L-1/L-3/L-9 ב-#6851 וטרם מוזגו בזמן כתיבת המסמך.
## 9. מצב המימוש: PR-B..E וההוכחה במאגר ניסוי

PR "Signed library metadata ledger (PR-B..E)", ענף `feat/library-metadata-ledger`. אין בו הפעלת Immutable במאגר הרשמי, אין מפתח חדש ואין עוגן אמון חדש.

### 9.1 מה מומש

| רכיב | קבצים | בדיקות |
|---|---|---|
| סכמה, JSON קנוני, בנייה, חתימה ואימות (פייתון) | `tool/release/library_metadata.py` | `tool/release/test_library_metadata.py` |
| אימות דארט טהור (בלי Flutter), כללי sequence, שעון, פקיעה, אופליין | `lib/update/signature/library_metadata.dart` | `test/update/signature/library_metadata_test.dart` |
| מצב לקוח מתמשך לכל `appReleaseTag` ושירות עם נפילה למניפסט הקבוע | `lib/update/library_metadata_store.dart`, `lib/update/library_metadata_service.dart` | `test/update/library_metadata_service_test.dart` |
| וקטורים משותפים (מסמכים חתומים במפתחות ניסוי) | `test/update/signature/fixtures/library_metadata/`, `tool/release/make_library_metadata_fixtures.py` | אותם 27 מקרים באימות פייתון (`SharedVectors`) ובדארט |
| פקודת `library-metadata` ב-`otzaria_verify` (הקובץ שמסייעי ההורדה מריצים) | `tool/verify/otzaria_verify.dart` | `test/update/signature/otzaria_verify_library_metadata_cli_test.dart` |
| מפרסם היומן, workflow, README, סקריפט ההוכחה | `tool/release/ledger/` | `tool/release/ledger/test_ledger_publish.py` |

### 9.2 כללים שנקבעו במימוש (מעבר לסעיף 3.4)
* **סדר הבדיקות:** חתימת `SHA256SUMS` של ה-Release הקבוע, חתימת המסמך, סכמה קנונית קפדנית (בייטים = הצורה הקנונית; כפילות מפתח, רווחים ומספר עשרוני נדחים), קשירה (`project`, `repository`, `appReleaseTag`, `appSha256sumsDigest`, `permanentManifestDigest` גם מול הרשום ב-`SHA256SUMS`), `contentDigest`, ואז כללי הסדר. קודי הדחייה זהים בפייתון ובדארט: `bad-signature`, `malformed`, `wrong-app-release`, `wrong-sums`, `wrong-manifest`, `content-digest`, `lifetime`, `future-issued-at`, `below-floor`, `rollback`, `equivocation`.
* **פקיעה, מקוון:** מסמך שפג תוקפו מקבל את התוצאה `ignored/expired`. אין שימוש בו, אין שינוי במצב השמור, והמניפסט הקבוע נשאר המקור. `allowAutomaticUpdate` נכון רק למסמך `fresh` שאומת במצב מקוון.
* **אופליין (מוגדר במפורש):** נבדקת אמינות בלבד. התוצאה אינה `fresh` לעולם: `unverified-offline` בתוך חלון התוקף, ו-`stale-offline` עם אזהרה ("ייתכן שאינו עדכני") אחרי `notAfter`. בשני המקרים `allowAutomaticUpdate=false`. כללי rollback והרצפה חלים כרגיל, ומסמך אופליין אמין מקדם את המצב השמור (מסמך אמין שנראה אינו נבלע).
* **שעון:** "עכשיו" = המקסימום בין השעון ל-`highWaterIssuedAt`; `issuedAt` מעבר ל-24 שעות קדימה נדחה; `notAfter - issuedAt` מעל 30 יום או לא חיובי נדחה (מאמת) ונמנע (מפיק).
* **תת-מפתח:** המפיק מסרב לחתום כשתת-מפתח החתימה פג לפני `notAfter` (`sign_document`).
* **הקצאת sequence:** `max(sequence של ה-Latest המאומת, כל תג meta-* קיים) + 1`, ויצירת התג נכשלת על תג קיים. תג שנשרף (העלאה שנכשלה) הוא פער תקין. Latest לא מאומת, בעל נכסים לא צפויים או שתגו אינו שווה ל-sequence החתום עוצר בקול ולפני יצירת תג. מסמך חדש לגרסת אפליקציה חדשה מתחיל מ-`new-application-release`.
* **פרסום:** תג, אז טיוטה עם שלושת הנכסים, אז פרסום כ-Latest. אין `--clobber`, `delete-asset` או העלאה ל-Release שפורסם (בדיקת מקור ב-`test_ledger_publish.py`; `prove_in_test_repo.py` רשום ב-`test_no_other_post_publish_asset_mutation` כי הוא רק מנסה ומצפה לסירוב).
* **`kMinimumLibraryMetadataSequence`** קיים (ברירת מחדל 0) ונאכף; קביעתו בבנייה (ה-sequence של היומן ברגע הבנייה) טרם חוברה לתהליך הבנייה.

### 9.3 הוכחה במאגר ניסוי (הורצה בפועל)
מאגרים פרטיים תחת `mmichaelush`, Immutable Releases **פעיל לאורך כל התהליך** (`gh api repos/<repo>/immutable-releases` החזיר `{"enabled":true}`), מפתח ניסוי חד-פעמי בלבד, בלי סודות production:
`mmichaelush/otzaria-library-metadata-test` (היומן) ו-`mmichaelush/otzaria-library-metadata-test-app` (Release קבוע מדומה `0.0.1-test+1`, `immutable: true`).
ההרצה: `py -3 tool/release/ledger/prove_in_test_repo.py --ledger ... --app ... --probe-delete` **מעותק נקי** של הענף (`git clone` ל-commit `2d7058c`).

| מה | תוצאה |
|---|---|
| תכנון על יומן ריק, פרסום | `plan` -> `first`; `meta-1` פורסם (תג, טיוטה, פרסום), `immutable=True` |
| חידוש | `plan` -> `renewal`; `meta-2`, אותו `contentDigest`, `notAfter` חדש |
| אין מה להנפיק | `plan` -> `issue: false` כשהמסמך עדכני והתוכן לא השתנה |
| שינוי תוכן | `plan` -> `content`; `meta-3`; Latest = `meta-3` |
| לקוח פייתון מעותק נקי, לפי הסדר | `first`, `renewal`, `update`, כולם `fresh` |
| rollback | `meta-1` ו-`meta-2` אחרי `meta-3`: `rollback` (גם `--offline`); מצב נשמר ללא שינוי |
| equivocation | מסמך אחר עם sequence 3 החתום במפתח הניסוי: `equivocation` |
| אופליין | רק קבצים מקומיים, `gh` לא ב-PATH, פרוקסי מת: `unverified-offline`, `allowAutomaticUpdate=false` |
| העלאת נכס ל-`meta-3` | `HTTP 422: Cannot upload assets to an immutable release.` |
| החלפת נכס (`--clobber`) | `HTTP 422 ... Cannot delete asset from an immutable release` |
| מחיקת נכס | `HTTP 422 ... Cannot delete asset from an immutable release` |
| מחיקת תג | `Repository rule violations found ... Cannot delete this tag` |
| הזזת תג ל-commit אחר (נבדק ידנית על `meta-1`, commit `c76aad3`) | `Cannot update this protected ref.`; התג נשאר ב-`fa4667f` |
| יצירה מחדש של תג קיים | `HTTP 422 Reference update failed` |
| נכסי `meta-1..3` אחרי כל הניסיונות | זהים (3 נכסים לכל אחד) |

**ממצא בבדיקת מחיקה (`--probe-delete`):** מחיקת **ה-Release** עצמו מותרת גם תחת Immutable. אחרי `gh release delete meta-3`, `releases/latest` חזר ל-`meta-2`. יצירה מחדש של `meta-3` נדחתה: `tag_name was used by an immutable release`, כלומר אי אפשר להציג שני מסמכים תחת אותו מספר. משמעות: כותב עם הרשאה יכול להחזיר את ה-Latest למסמך קודם (השבתה או replay בתוך חלון התוקף). לקוח שכבר קיבל את המסמך החדש דוחה אותו (rollback), והתקנה ראשונה מוגנת רק ברצפה ובתוקף. לכן ההרשאות במאגר היומן (כתיבה, מחיקת Release) חייבות להיות צרות כמו מפתח החתימה: זו דרישת הגדרה לבעל הארגון, לא משהו שהקוד יכול לאכוף.

**מה לא הוכח:** ה-workflow (`ledger-publish.yml`) לא הורץ ב-Actions (הסקריפטים הורצו מקומית עם `gh` מאומת); לא נבדק Environment עם reviewers; לא נבדקו מסייעי ההורדה (Windows, Linux, macOS) ולא האפליקציה המותקנת מול המאגר הייעודי; לא הורץ שימוש בחבילה אופליין אמיתית של Release שפורסם ב-`Otzaria/otzaria`; כל ההוכחה במפתחות ניסוי ולא באמצעות מפתח הייצור.

### 9.4 מצב החיווט (עדכון)

* **האפליקציה:** `LibraryUpdateBloc` מקבל `libraryMetadataCheck` (אופציונלי). אחרי בדיקת עדכון ספרייה מהרשת שהצליחה, ובלי עיכוב הבדיקה, `LibraryMetadataCheck` (`lib/update/library_metadata_check.dart`) מוריד את קבצי ה-release הקבוע של ההתקנה (תג מקובץ החותם של ההתקנה; כרגע Windows בלבד, בשאר הפלטפורמות הבדיקה מדלגת), מאמת מול ה-ledger ושומר את התוצאה ב-`lastLibraryMetadata`. הבדיקה אינה על נתיב ההפעלה, אינה זורקת, ו-`permanentOnly` משאיר את המניפסט הקבוע בתוקף. כרגע התוצאה אינה משנה איזו גרסת ספרייה מותקנת: זה צעד נפרד שייעשה כשיש מסמכים מונפקים ב-ledger הרשמי.
* **רצפת הרצף:** `tool/release/library_metadata_floor.txt` הוא מקור האמת; `set_library_metadata_floor.py --from-ledger` מעדכן אותו ואת `library_metadata_floor.g.dart` (רק כלפי מעלה), ובדיקות מוודאות שהקבוע שווה לקובץ. שלב ההרצה לפני `flutter build` ב-`build-and-announce.yml` לא נוסף (קובץ שבבעלות אחרים); הערך ההתחלתי 0 פירושו "אין רצפה".
* **הורדה:** התג האחרון נפתר פעם אחת (הפניה של `/releases/latest`), שלושת הקבצים יורדים מאותו תג, והתג חייב להיות `meta-<הרצף החתום>`.
* **מצב מקומי:** כתיבה תחת נעילה בין-תהליכית, קובץ זמני + flush + שינוי שם, סירוב לאותו רצף עם מסמך אחר. כתיבה שנכשלה לא נותנת למסמך להניע דבר (`state-unwritable`) והמניפסט הקבוע ממשיך.
* **מסייע Windows:** שלב אופציונלי `LedgerMetadata` (דגל בנייה, כבוי בייצור) מוריד את ההנפקה האחרונה מתג אחד, מריץ `otzaria_verify library-metadata` ורושם את קוד היציאה; הוא אינו משנה מה יורד. נקמפל ב-CI (ISCC) והחוזה של קודי היציאה נבדק מול מאמת אמיתי. לא נבדקה התקנה מלאה מול ledger חי.
* **Linux (C) ו-macOS (Swift):** לא חוברו. הסיבה: אין קומפיילר מקומי, וה-CI שמקמפל אותם (`signing_assistant_linux/macos.yml`) לא הורץ על שינוי כזה. התוכנית: אותו שלב (פתרון תג אחד, שלושה קבצים, הרצת המאמת עם `library-metadata`, קוד 0 מתקבל, כל קוד אחר משאיר את המניפסט הקבוע) ב-`verify.c`/`ReleaseVerification.swift`, עם בדיקות הקיימות של כל פלטפורמה.
* **סדר ושחזור ב-ledger:** `publish` מסרב לפרסם Latest כשרצף גבוה יותר כבר פורסם, ומתקן את Latest אם רצף גבוה הופיע בין הבדיקה לפרסום. מחיקת Release (מותרת גם תחת Immutable) מחזירה את Latest לקודם, התג נשאר שרוף, והרצף הבא מדלג עליו.

### 9.5 הרשאות מינימליות ל-ledger העתידי (פעולת בעל הארגון)

לא נוצר `Otzaria/otzaria-library-metadata`, ו-Immutable לא הופעל באף מאגר רשמי.

* מאגר נפרד, Immutable Releases פעיל, ענף ראשי מוגן, `CODEOWNERS` על `.github/` ו-`keys/`.
* הרשאת כתיבה (write) רק לחשבון/אפליקציה שמריצים את ה-workflow ולבעלים; מחיקת Release מותרת לכל מי שיש לו write גם תחת Immutable, ולכן אין לתת write ליותר מצומצם הנדרש, ו-admin רק לבעלים.
* Environment `ledger-signing`: reviewers נדרשים (דורש תוכנית תשלום; במאגר הניסוי הוא נדחה, `HTTP 422`), מוגבל לענף הראשי; הסודות `RELEASE_GPG_PRIVATE_SUBKEY` ו-`RELEASE_GPG_PASSPHRASE` רק בו, לא ברמת המאגר.
* `permissions: {}` ברמת ה-workflow; `plan` עם `contents: read` בלבד ובלי סודות; `publish` עם `contents: write` בלבד. אין `pull_request_target`, אין deploy keys, Actions מוגבלים לפעולות מוצמדות ב-SHA, ו-`OTZARIA_TOOLS_SHA` מתעדכן בשינוי מסוקר.
* ה-`GITHUB_TOKEN` של ה-ledger קורא את מאגר האפליקציה הציבורי בלבד.

### 9.6 מה נשאר

1. יצירת המאגר והגדרתו בידי בעל הארגון (9.5), וחיבור `library-release-sync` ל-`repository_dispatch` מסוג `library-content` (לא בוצע כאן כדי לא להתנגש ב-#6851: שלב dispatch נפרד וקטן אחרי מיזוגו).
2. הוספת `set_library_metadata_floor.py --from-ledger` לתהליך הבנייה, חיבור Linux/macOS, ושימוש בתוצאה בבחירת גרסת הספרייה.
3. כיבוי הרענון הישן והפעלת Immutable במאגר הרשמי נשארים החלטה והרצה של בעל הארגון.
