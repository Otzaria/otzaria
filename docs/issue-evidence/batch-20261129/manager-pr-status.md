# מעקב PRs ותיקוני CI — Otzaria

עדכון: **2026-11-30 05:59:18 UTC**. המנהל מתאם שלושה סוכנים; המימושים, סקירות הקוד וקריאת הלוגים מחולקים ביניהם.

## תמונת מצב

| מדד | כמות |
|---|---:|
| PRs במעקב הצוות לאורך העבודה | 83 |
| פתוחים ב־Review | 56 |
| פתוחים ב־Draft | 8 |
| מוזגו בידי אחרים | 12 |
| יושמו ידנית ונסגרו | 3 |
| נסגרו ללא שילוב | 4 |

64 PRs פתוחים כעת. מספר הפריטים שנחקרו או סווגו בתור אינו מספר בעיות שתוקנו. אין פעולת merge או auto-merge מטעם צוות זה.

## המעברים האחרונים ל־Review

**[#6388](https://github.com/Otzaria/otzaria/pull/6388)** — הועבר ל־Review ב־ 05:36:23 UTC על `de166b77b491`, ואומת בידי המנהל ב־ 05:36:52. כל 13 ה־workflows המעשיים הצליחו; אחרי המעבר Automerge דולג, ולא הופעל auto-merge. כל 30 מקרי FindRef עברו בביצוע הראשון, פורמט 17/0 עבר, וגם Apple ו־Windows בשתי הארכיטקטורות עברו. בדיקות Windows כללו 384assertions ו־ 50 מחזורי lifecycle בכל ארכיטקטורה.

**[#6378](https://github.com/Otzaria/otzaria/pull/6378)** — הראש `b1538dad62fb` הועבר ל־Review ואומת עצמאית בידי המנהל ב־ 2026-11-30 05:09:16 UTC. כל 14 ה־workflows הרלוונטיים הצליחו; Automerge דולג כצפוי. 49 בדיקות הרישום והמיגרציה עברו בפועל על הראש הזה: 35 מקוריות ו־ 14 רגרסיות סכמה. שער הפורמט עיבד 26 קובצי Dart ללא שינוי. macOS ו־iOS עברו. בריצה הקודמת של תיקון הסכמה נבדקו לפי שמותיהם גם 269 מקרי Linux ו־ 8 מקרי Windows שנכשלו קודם; ספירות פלטפורמה אלו אינן מוצגות כמקרים ייחודיים נוספים.

**[#6381](https://github.com/Otzaria/otzaria/pull/6381)** — הראש `9288fe17b9b9` הועבר ל־Review ואומת עצמאית באותה בדיקה. כל 13 ה־workflows הרלוונטיים הצליחו; Automerge דולג כצפוי. תשעת מקרי ה־cache עברו בביצוע רגיל, ללא retry של הקובץ, ושער הפורמט עיבד 17 קבצים ללא שינוי. גם שערי Apple, Windows ו־WPE הושלמו.

**[#6380](https://github.com/Otzaria/otzaria/pull/6380)** — הועבר ל־Review ב־ 04:05:08 UTC, ואומת ב־ 04:05:30. הראש `4bf0a68d3818`; 16 workflows הצליחו עם דילוג צפוי של Automerge. 69 הבדיקות החדשות אומתו בשמותיהן בביצוע הראשון, כולל דוחות macOS ו־iOS בפועל.

**[#6359](https://github.com/Otzaria/otzaria/pull/6359)** — נמצא ב־Review בראש `8740d224bc04` לאחר 14 workflows מוצלחים והשלמת ראיות הממשק. המעבר בוצע חיצונית ואינו מיוחס לצוות.

סריקה חוזרת של כל 55 הראשים ב־Review ב־ 05:24:01 UTC מצאה 54 עם כל ה־workflows האחרונים מוצלחים או בדילוג צפוי, ללא כשל או עבודה ממתינה. Quill#1 אינו כולל workflows עצמאיים; אימותו דרך היישום מתועד בנפרד. כל 64 הראשים הפתוחים ומצביהם התאימו למלאי ב־ 05:20:35; שני עדכוני הראש המתואמים האחרונים של #6387 ושל updater#358 אומתו עצמאית ב־ 05:25:21. אין כאן טענה שלפיה כל ה־Drafts ירוקים.

## Drafts והשלב שנותר

| PR | השלב שנותר |
|---|---|
| [Otzaria/otzaria#6334](https://github.com/Otzaria/otzaria/pull/6334) | CI עבר; בדיקת Windows 11 touch וטקסט מוגן, יישור הבסיס לאחר #6290 וחפיפות #6309/#5740 לפי הערת הסקירה. |
| [Otzaria/otzaria#6348](https://github.com/Otzaria/otzaria/pull/6348) | CI עבר; נדרשת גרירה בפועל מ־Windows אל Word. |
| [Otzaria/otzaria#6358](https://github.com/Otzaria/otzaria/pull/6358) | CI והראיות הושלמו; נדרשת החלטת היקף מוצר מפורשת. |
| [Otzaria/otzaria#6361](https://github.com/Otzaria/otzaria/pull/6361) | CI עבר; תלוי ב־library#1821 שעודנו פתוח ולא ממוזג. |
| [Otzaria/otzaria#6368](https://github.com/Otzaria/otzaria/pull/6368) | CI עבר; נדרשת החלטת היקף וחוויית הגדרות. |
| [Otzaria/otzaria#6385](https://github.com/Otzaria/otzaria/pull/6385) | כל 14 תהליכי CI עברו על 71b, כולל 59 מקרי התכונה ו־iOS. Draft נשמר לפי הדרישה הפיזית ואימות החפיפות בתגובה 7269807928. |
| [Otzaria/otzaria#6387](https://github.com/Otzaria/otzaria/pull/6387) | 377d פורסם עם שני fixtures מסוקרים בלבד מעלa095; כל 23 קובצי התכונה נשמרו. נדרש CI מלא על הראש המשולב, כולל 69 מקרי תכונה,6 מקרי עדכון,30FindRef ושני busy. |
| [Otzaria/Otzaria_Offline_update#358](https://github.com/Otzaria/Otzaria_Offline_update/pull/358) | כל CI עבר על 4ddd:8 עבודות הצליחו ו־ 2 דולגו לפי התכנית. Draft נותר בשל בדיקות מקומיות הנדרשות במפורש ב־AGENTS. |

ב־#6385, 39 מקרי repository עברו ב־job141638629094 ו־ 20 מקרי UI עברו ב־job141638629048. שני כשלי ציפיית נתיב LTR הישנים תוקנו ושמרו על מלוא בדיקת התוכן והכיווניות. 59 המקרים עברו בביצוע הראשון ללא retry של קובצי התכונה.

**דרישת סקירה חדשה ל־#6385:** [תגובה 7269807928](https://github.com/Otzaria/otzaria/pull/6385#issuecomment-7269807928), שנקראה במלואה ב־ 05:43:00 UTC, דורשת לשמור Refs ו־Draft עד CI מלא ואימות פיזי של בחירת תיקייה ב־Windows ובכונן נשלף. היא מציינת גם העדר merge-tree ממשי מול החפיפות. אלו בדיקות שלא בוצעו; צעדי הקבלה בגוף ה־PR הם תכנית בלבד. סיום iOS לבדו אינו משחרר את דרישת הסקירה.

ב־#6387, הראש הנוכחי הוא 377d832bc2c9. הוא מוסיף מעלa095 רק את שני קובצי הבדיקות המסוקרים של FindRef ושל סיום ההורדה; כל 23 קובצי התכונה נשמרו. כל 69 מקרי התכונה עברו בפועל עלa095 לפני העדכון, והראיות האלה מיוחסות לראש ההיסטורי. חמש בדיקות הגיבוי והשחזור עברו בפועל על e4b לאחר תיקון הקריאה האחרונה למצב merge; ה־QA באותו ראש סיים 850 הצלחות,1skip וכשל יחיד של מפתח תרגום. התיקון האחרון משתמש במפתח הקיים ״חזרה אחורה״. ביקורת 16 קריאות settingsText מצאה 13 מפתחות ייחודיים, כולם קיימים ותואמים; אין התנגשות עם PR6389. כל 69 מקרי התכונה ושני מקרי התמיכה נשמרו, והם נדרשים להרצה על הראש הסופי. 29 המקרים ההיסטוריים שלא גובו לפני אובדן הסביבה אינם נכללים בספירה. תוצאות עבר שייכות לראש שבו בוצעו.

ב־#6388, התיקון שולט בסדר אירועי הדדליין בבדיקת FindRef, ומשמר 30 מקרים קיימים. כל 30 המקרים עברו בפועל בביצוע הראשון ב־job141643186417, כולל מקרה הדדליין, וכל 15 עבודות Flutter הושלמו. שער הפורמט עיבד 17 קבצים ללא שינוי. אין שינוי ייצור או timeout. Reporting QA אינו מופעל בהיקף זה; הפורמט נבדק בשער Flutter Tests.

ב־updater#358, הטיפול מוגבל לסנכרון מפורש של הרכיבים שנבחרו ולדוחות שכבר ניתנה הסכמה לשליחתם. אין איסוף דוחות אוטומטי חדש. כל CI עבר על 4ddd בריצה 46359143977:8 עבודות הצליחו ו־ 2 עבודות native דולגו לפי התכנית הקיימת. הכיסוי הכולל הוא 89.59%. תיעוד 43 התרחישים משלב מפת job+blob זהה והצלחת הראש הסופי; אין טענה שכל 43 השמות הודפסו בלוג יחיד של הראש הסופי. ה־PR נשאר Draft: הוראת AGENTS מחייבת format, analyze ובדיקות ממוקדות מקומיות בחבילות שנגעו בהן, ואינה מגדירה CI כתחליף.

## סביבת העבודה והגבלות האימות

הסביבה המקומית אינה זמינה מאז כ־ 03:16 UTC. בדיקת זמינות אחת החזירה שאין סביבת הרצה שימושית; לא חוזרים עליה ללא שינוי זמינות. גם ניסיון חיבור לדפדפן לא מצא הקשר דפדפן מחובר. GitHub ו־CI פועלים, ומקור חדש נשמר מרחוק באופן שוטף.

בדיקות שלא הורצו אינן מוצגות כהצלחות. התאמת trees וסקירות חפיפה דרך API אינן מוצגות כהרצת git merge-tree. שינוי התמיכה המבודד `11d08a56861b` בודק בפועל את קובצי Dart ששונו ב־PR; הוא אומת ב־#6378 וב־#6381 ונוסף ל־#6388. PRs ירוקים אינם משוכתבים רק כדי להפיץ אותו.

תיקון המנוע ל־#6351 ו־ 28 בדיקות Rust שמורים עם סקירות מקור. כתיבה למאגר המנוע נחסמה ב־ 403, והבדיקות לא הורצו. אין PR במאגר זה ואין ניסיון לעקוף את הרשאותיו.

## תור הבעיות

סריקת הבעיות הפתוחות ללא אחראי ב־ 05:20:35 UTC החזירה 98 פריטים בעמוד מלא, incomplete_results=false, ללא פריט חדש שטרם נבדק. לעומת צילום המצב הקודם יצאו מהרשימה #6233,#6192,#6014,#4451,#3327. יציאה מרשימת ״ללא אחראי״ אינה הוכחה לתיקון. #6014 הוא updater#358 של הצוות; #4451 מכוסה ב־PR6389 חיצוני, ו־#6233 ב־library#1824 חיצוני.

בבדיקות המשך, #1620, #2856, #4457, #4450 ו־#4928 נמצאו מכוסים ב־PRs חיצוניים. #1692 כבר ממומש ב־dev הנוכחי. סעיף 9 של #6162 דורש בחירת מוצר שלא התקבלה; #6029 עדיין חסום בהיעדר הבחנה אמינה בין ספר בסיס לציטוט בנתונים. אין יצירת תיקונים כפולים או ניחוש החלטת מוצר כדי להגדיל את מספר ה־PRs.

## כל ה־PRs במעקב

| PR | נושא | מצב שנצפה | ראש |
|---|---|---|---|
| [Otzaria/flutter-quill#1](https://github.com/Otzaria/flutter-quill/pull/1) | תיקון קיצורי מקלדת שמשנים עורך לקריאה בלבד (#6108) | Review | `de9bf2658ddd` |
| [Otzaria/otzaria#6388](https://github.com/Otzaria/otzaria/pull/6388) | CI: לסנכרן את פקיעת זמן קטלוג FindRef בבדיקה | Review | `de166b77b491` |
| [Otzaria/otzaria#6387](https://github.com/Otzaria/otzaria/pull/6387) | שמור וזכור: מעקב אופציונלי לפי משניות ושמירת סימונים קיימים | Draft | `377d832bc2c9` |
| [Otzaria/otzaria#6385](https://github.com/Otzaria/otzaria/pull/6385) | ספריות מצורפות: בחירת מיקום חדש לתיקיית מסדים מקושרים (#6158) | Draft | `71b73a3cd464` |
| [Otzaria/otzaria#6381](https://github.com/Otzaria/otzaria/pull/6381) | בדיקות: מחסום דטרמיניסטי לקריאת הקטלוג המשותפת | Review | `9288fe17b9b9` |
| [Otzaria/otzaria#6380](https://github.com/Otzaria/otzaria/pull/6380) | תוספים: העתקת הבחירה בקורא לפי מדיניות המארח (#3195) | Review | `4bf0a68d3818` |
| [Otzaria/otzaria#6378](https://github.com/Otzaria/otzaria/pull/6378) | פרי מגדים: הגירת טאבים וסימניות לפי זהות הפיצול ושמירת נתוני התאוששות (#4991) | Review | `b1538dad62fb` |
| [Otzaria/otzaria#6375](https://github.com/Otzaria/otzaria/pull/6375) | העתקה: תאימות קמץ קטן לפי העדפה מפורשת (#3577) | Review | `b68c5b7009b0` |
| [Otzaria/otzaria#6373](https://github.com/Otzaria/otzaria/pull/6373) | שולחנות עבודה: שיתוף קישור לספרים ולמיקומי הקריאה (#4165) | Review | `289592fc91f1` |
| [Otzaria/otzaria#6371](https://github.com/Otzaria/otzaria/pull/6371) | ספרייה: תצוגת ארון ספרים לבחירה (#4449) | Review | `084ea30b7c25` |
| [Otzaria/otzaria#6370](https://github.com/Otzaria/otzaria/pull/6370) | כרטיסיות: תמונה ממוזערת בריחוף עכבר (#6162, סעיף 2) | Review | `e2f4f8871e82` |
| [Otzaria/otzaria#6368](https://github.com/Otzaria/otzaria/pull/6368) | תצוגת טקסט: מעבר מפורש להגדרות לכל הספרים (#6033) | Draft | `9633fc5fe10e` |
| [Otzaria/otzaria#6361](https://github.com/Otzaria/otzaria/pull/6361) | ספרים: שימור כרטיסיות והערות במעבר לשם שו״ת מהר״ם לובלין | Draft | `850d547d2854` |
| [Otzaria/otzaria#6359](https://github.com/Otzaria/otzaria/pull/6359) | קורא: הצעת קישור חדש דרך הדיווח הקיים (#4250) | Review | `8740d224bc04` |
| [Otzaria/otzaria#6358](https://github.com/Otzaria/otzaria/pull/6358) | הדפסת הקטע המדויק שנבחר בקורא הטקסט (#6328) | Draft | `a77573d12bf5` |
| [Otzaria/otzaria#6348](https://github.com/Otzaria/otzaria/pull/6348) | גרירת טקסט: שימור הבחירה החיה בזמן גרירה ולאחריה (#6308) | Draft | `4cf46a5f9f73` |
| [Otzaria/otzaria#6347](https://github.com/Otzaria/otzaria/pull/6347) | ייצוא PDF לתיקיות מאושרות במצב סייפר (#3200) | Review | `2501d1f9f4b9` |
| [Otzaria/otzaria#6341](https://github.com/Otzaria/otzaria/pull/6341) | קורא: גודל מפרשים עצמאי לכל כרטיסייה (#6318) | Review | `86ce4557c598` |
| [Otzaria/otzaria#6334](https://github.com/Otzaria/otzaria/pull/6334) | מגע בקורא: בחירת טקסט מההחזקה הראשונה באצבע (#6288) | Draft | `43ea60ff4f5a` |
| [Otzaria/otzaria#6333](https://github.com/Otzaria/otzaria/pull/6333) | ספרייה ומפרשים: קבוצת גאונים עצמאית (#6237) | Review | `94d66a451692` |
| [Otzaria/otzaria#6326](https://github.com/Otzaria/otzaria/pull/6326) | דיווח: הצעת יעד מדויק לקישור מתוך המקור שבו הופיע | Review | `a701630ba04d` |
| [Otzaria/otzaria#6325](https://github.com/Otzaria/otzaria/pull/6325) | ניווט עליון אופציונלי בדסקטופ לפינוי רוחב הקריאה | Review | `9e54e8e69e18` |
| [Otzaria/otzaria#6324](https://github.com/Otzaria/otzaria/pull/6324) | קורא: בחירה ישירה במיקומים קודמים בספר | Review | `c838674bd297` |
| [Otzaria/otzaria#6319](https://github.com/Otzaria/otzaria/pull/6319) | קורא: שמירת רוחב הטקסט לכל ספר (#6195) | Review | `48da2f3fb800` |
| [Otzaria/otzaria#6314](https://github.com/Otzaria/otzaria/pull/6314) | חיפוש: תצוגה מקדימה גם כשהחלונית צרה | Review | `8d351f3f9643` |
| [Otzaria/otzaria#6311](https://github.com/Otzaria/otzaria/pull/6311) | ספריות מצורפות: בחירת מיקום חדש למסד מקושר תוך שימור זהות (#6158) | Review | `ca1ebaee2ec1` |
| [Otzaria/otzaria#6310](https://github.com/Otzaria/otzaria/pull/6310) | היסטוריה: רענון כותרות לרשומות ישנות עם מספר שורה | Review | `fc4c505edb5b` |
| [Otzaria/otzaria#6304](https://github.com/Otzaria/otzaria/pull/6304) | מפרשים: דלג למקום ומיון הבחירה לפי דורות | Review | `d7391e176bb9` |
| [Otzaria/otzaria#6298](https://github.com/Otzaria/otzaria/pull/6298) | התקנת ספרייה: הצגת שגיאה גלויה בדיאלוג קצר (#5938) | Review | `ff8076b4e058` |
| [Otzaria/otzaria#6296](https://github.com/Otzaria/otzaria/pull/6296) | קישור סמני סעיפים לבסיס מוצהר בשני קוראי הטקסט (#6011) | Review | `fd4ad86ef71c` |
| [Otzaria/otzaria#6290](https://github.com/Otzaria/otzaria/pull/6290) | תיקוני CI משותפים: נתיבי חתימה ב־Windows, חוזי שחרור וניקוי משאבים | Review | `b4bcd9b9213d` |
| [Otzaria/otzaria#6278](https://github.com/Otzaria/otzaria/pull/6278) | מסדים ניידים: שחזור שורש זמני וסנכרון מפרט התוספים (#6158) | Review | `95bbec5c68d8` |
| [Otzaria/otzaria#6273](https://github.com/Otzaria/otzaria/pull/6273) | מפרשים מתחת: מעבר למפרש שנבחר בתפריט הפסקה (#1172) | Review | `2850ac6ce54a` |
| [Otzaria/otzaria#6268](https://github.com/Otzaria/otzaria/pull/6268) | קורא הטקסט: הצגת קישורי כל הקטע בבחירת כותרת | Review | `9365b985b454` |
| [Otzaria/otzaria#6265](https://github.com/Otzaria/otzaria/pull/6265) | מסדים ניידים: העברת נתיבים לאחר החשיפה עם התאוששות עמידה | מוזג בידי אחרים | `1d747e90904a` |
| [Otzaria/otzaria#6259](https://github.com/Otzaria/otzaria/pull/6259) | חיפוש: הצגת הפרשה לפי ספר התוצאה ומיקום המקטע (#6027) | Review | `5ba6ba96f36a` |
| [Otzaria/otzaria#6254](https://github.com/Otzaria/otzaria/pull/6254) | הגדרות: הסבר על אחסון האינדקס לספרים אישיים (#6129) | Review | `56a536a0b294` |
| [Otzaria/otzaria#6251](https://github.com/Otzaria/otzaria/pull/6251) | איתור וחיפוש: דיווח מתוך השאילתה ועזרה בתחביר (#6162, סעיפים 3/7) | Review | `119da7d4cd62` |
| [Otzaria/otzaria#6250](https://github.com/Otzaria/otzaria/pull/6250) | קישור לטקסט מסומן: הדגשת כל טווח הבחירה (#6173) | מוזג בידי אחרים | `004d15053b4f` |
| [Otzaria/otzaria#6249](https://github.com/Otzaria/otzaria/pull/6249) | בדיקות צורת הדף: השלמת אתחול המסד לפני סיום הבדיקה | מוזג בידי אחרים | `1aacec7a0781` |
| [Otzaria/otzaria#6244](https://github.com/Otzaria/otzaria/pull/6244) | ספרייה: פתיחת טיוטת דיווח על ספר או על הספרייה (#4891) | Review | `e2285fc23026` |
| [Otzaria/otzaria#6243](https://github.com/Otzaria/otzaria/pull/6243) | שמירת בחירת טקסט בעת מעבר בין כרטיסיות | Review | `1d1eaf1b3bb7` |
| [Otzaria/otzaria#6225](https://github.com/Otzaria/otzaria/pull/6225) | פתיחת ספרים: העדפה לכרטיסייה חדשה עם מקום עצמאי (#6182) | Review | `3bbb809f1252` |
| [Otzaria/otzaria#6224](https://github.com/Otzaria/otzaria/pull/6224) | איתור מקורות: שמירת חלק קבוע בין חיפושים (#3197) | Review | `f087374284e0` |
| [Otzaria/otzaria#6223](https://github.com/Otzaria/otzaria/pull/6223) | מפרשים: בחירה בלעדית וניווט למפרש הבא (#6183) | Review | `4c7ba0a60f2f` |
| [Otzaria/otzaria#6222](https://github.com/Otzaria/otzaria/pull/6222) | חיפוש: עדכון אינדקס מתוך אזהרת שינוי תוכן (#6157) | Review | `066743101a6b` |
| [Otzaria/otzaria#6221](https://github.com/Otzaria/otzaria/pull/6221) | קורא PDF: מעבר להתאמה הבאה ב־Enter בשדה החיפוש (#5478) | Review | `3eeda5daedf0` |
| [Otzaria/otzaria#6220](https://github.com/Otzaria/otzaria/pull/6220) | מפרשים: ברירת מחדל לפתיחת החלונית לכל ספר (#5400) | Review | `81166ce401cf` |
| [Otzaria/otzaria#6217](https://github.com/Otzaria/otzaria/pull/6217) | מתקין הספרייה: ניקוי תיקיות חילוץ לאחר כשל (#5619) | Review | `fc2742e6f0bf` |
| [Otzaria/otzaria#6216](https://github.com/Otzaria/otzaria/pull/6216) | חיפוש מתקדם: הסבר לחיפוש צורות ניקוד (#4904) | Review | `d665b0dabfaf` |
| [Otzaria/otzaria#6215](https://github.com/Otzaria/otzaria/pull/6215) | ניווט: ברירות מחדל נפרדות לספרי טקסט ולקובצי PDF | Review | `f31fcd396996` |
| [Otzaria/otzaria#6214](https://github.com/Otzaria/otzaria/pull/6214) | קורא הטקסט: קיבוץ קישורים לפי בסיס, מובאות וקישורים נוספים (#6029) | נסגר ללא שילוב | `605f38b8c083` |
| [Otzaria/otzaria#6213](https://github.com/Otzaria/otzaria/pull/6213) | קורא הטקסט: הצגת מקור פעם אחת בתפריט הקישורים (#6076) | מוזג בידי אחרים | `4786f5600a74` |
| [Otzaria/otzaria#6212](https://github.com/Otzaria/otzaria/pull/6212) | ספרים אישיים: פתיחת קובץ המקור ביישום ברירת המחדל (#3826) | Review | `110befba42b5` |
| [Otzaria/otzaria#6211](https://github.com/Otzaria/otzaria/pull/6211) | מפרשים: אפשרות לבטל פתיחת כרטיסייה בלחיצה כפולה (#1301) | נסגר ללא שילוב | `89aa3a0252c8` |
| [Otzaria/otzaria#6210](https://github.com/Otzaria/otzaria/pull/6210) | קורא הטקסט: איתור מראה מקום מתוך הבחירה | Review | `827ec83ff3d2` |
| [Otzaria/otzaria#6209](https://github.com/Otzaria/otzaria/pull/6209) | ספרים אישיים: פעולת רענון בתפריט הקורא (#1535) | נסגר ללא שילוב | `524633126ccb` |
| [Otzaria/otzaria#6208](https://github.com/Otzaria/otzaria/pull/6208) | תיקון: ברירות מחדל נפרדות לחיפוש בספר ולחיפוש הכללי | Review | `2886544164ec` |
| [Otzaria/otzaria#6207](https://github.com/Otzaria/otzaria/pull/6207) | חיפוש חכם: הצגת תיקיות המודל והנתונים ופתיחתן (#6031) | Review | `af6ef3922fca` |
| [Otzaria/otzaria#6206](https://github.com/Otzaria/otzaria/pull/6206) | כלים: מיון א–ב עם שימור הסדר האישי (#6154) | מוזג בידי אחרים | `155823312395` |
| [Otzaria/otzaria#6205](https://github.com/Otzaria/otzaria/pull/6205) | הוספת קיצור לחזרה לכרטיסייה האחרונה שנצפתה (#3918) | Review | `63e47b5da148` |
| [Otzaria/otzaria#6204](https://github.com/Otzaria/otzaria/pull/6204) | העתקה: כותרת בלבד וסוגריים סביב המיקום | Review | `f7c3b0027cf1` |
| [Otzaria/otzaria#6203](https://github.com/Otzaria/otzaria/pull/6203) | כלים: הצגת תיאור התוסף בריחוף ממושך | מוזג בידי אחרים | `e0020808aa4d` |
| [Otzaria/otzaria#6202](https://github.com/Otzaria/otzaria/pull/6202) | פתיחת קישור: בחירת שורת היעד בקורא ובטקסט חלופי (#6097) | Review | `cf16a2010eb9` |
| [Otzaria/otzaria#6201](https://github.com/Otzaria/otzaria/pull/6201) | הערות אישיות: מניעת שינוי עיצוב מקיצורי מקלדת במצב תצוגה (#6108) | מוזג בידי אחרים | `a977a0cf4a09` |
| [Otzaria/otzaria#6200](https://github.com/Otzaria/otzaria/pull/6200) | מסדים ניידים: שחזור קישורים לאחר החלפת אות הכונן (#6158) | נסגר ללא שילוב | `f15d1098cb39` |
| [Otzaria/otzaria#6199](https://github.com/Otzaria/otzaria/pull/6199) | תיקון #6145 — גלילת תוספים במגע גם ב-Windows, סידור בלחיצה ארוכה | מוזג בידי אחרים | `815210c12f70` |
| [Otzaria/Otzaria_Offline_update#358](https://github.com/Otzaria/Otzaria_Offline_update/pull/358) | סנכרון מפורש מהבית: עדכון הכלי, רכיבים נבחרים ותיבת הדיווחים | Draft | `4dddcc03a3cf` |
| [Otzaria/Otzaria_Website#333](https://github.com/Otzaria/Otzaria_Website/pull/333) | מידע על ספרים: הכרה בקבוצת הגאונים ושימור תאימות CSV | Review | `e46a874353ee` |
| [Otzaria/otzaria-library#1821](https://github.com/Otzaria/otzaria-library/pull/1821) | ספר התשובות: שינוי השם לשו״ת מהר״ם לובלין ושימור הזהות | Review | `7dc7108a734d` |
| [Otzaria/otzaria-library#1746](https://github.com/Otzaria/otzaria-library/pull/1746) | קטלוג: קבוצת גאונים עצמאית והעברת האמונות והדעות | Review | `7c859533ce4e` |
| [Otzaria/otzaria-library#1722](https://github.com/Otzaria/otzaria-library/pull/1722) | קרדיט: סדר שמות ההקלדה במסעי היר״ח ומאמריו (#5760) | Review | `428595289142` |
| [Otzaria/otzaria-library#1716](https://github.com/Otzaria/otzaria-library/pull/1716) | קטלוג: העברת פירושי ראב״ד וחפץ חיים לתיקיית ספרא (#6235) | Review | `58d569ab9a28` |
| [Otzaria/otzaria-library#1707](https://github.com/Otzaria/otzaria-library/pull/1707) | תיאורי מסכתות: החלת התקציר המאושר במשנה על בבלי, ירושלמי ותוספתא (#5826) | Review | `d69273ba7468` |
| [Otzaria/otzaria-library#1705](https://github.com/Otzaria/otzaria-library/pull/1705) | דרשות ודרושים: תיאור המדף לפי הנוסח שאישר העורך | יושם ידנית ונסגר | `06e87e36e971` |
| [Otzaria/otzaria-library#1704](https://github.com/Otzaria/otzaria-library/pull/1704) | תיקון סמני ההערות במאמר דבר תורה | יושם ידנית ונסגר | `76a2821ba266` |
| [Otzaria/otzaria-library#1690](https://github.com/Otzaria/otzaria-library/pull/1690) | בבא בתרא: תיאור קצר מאושר במקום המשך לא שלם | יושם ידנית ונסגר — חלקית | `0e8e6404fa55` |
| [Otzaria/SeforimLibrary#170](https://github.com/Otzaria/SeforimLibrary/pull/170) | פרי מגדים: פיצול אשל אברהם ומשבצות זהב תוך שימור מזהים ו־ForDB (#4991) | Review | `3ee4e6d8654e` |
| [Otzaria/SeforimLibrary#168](https://github.com/Otzaria/SeforimLibrary/pull/168) | מכילתא דרשב״י: תיקון האות המאומתת תוך שימור מזהים וקישורים (#5272) | Review | `4b2b3dd392e8` |
| [Otzaria/SeforimLibrary#167](https://github.com/Otzaria/SeforimLibrary/pull/167) | ספריא: עיגון רמב״ן שבת קמא: ב לטווח הגמרא הנכון | מוזג בידי אחרים | `932fa60da9cb` |
| [Otzaria/SeforimLibrary#166](https://github.com/Otzaria/SeforimLibrary/pull/166) | ספריא: קישורים מקבילים בין בית יוסף לשולחן ערוך לפי סימן | מוזג בידי אחרים | `f69551a4bd9a` |
| [Otzaria/SeforimLibrary#164](https://github.com/Otzaria/SeforimLibrary/pull/164) | fix(announce): השמעת ספרים חדשים לפני ספרים שהשתנו | מוזג בידי אחרים | `34bcc730dca9` |
| [Otzaria/SeforimLibrary#163](https://github.com/Otzaria/SeforimLibrary/pull/163) | fix(sefaria): סדר מספור התשובות והפסקאות ברדב״ז חלק ה | מוזג בידי אחרים | `0e80f5397077` |

## ראיות

ה־ledger המלא: [recovery-ledger.json](recovery-ledger.json). מצב העבודה המקוצר: [current-work.json](current-work.json). מפת קובצי 131 ה־PRs הידועים ביישום: [pr-file-coverage-live.json](pr-file-coverage-live.json). המספר 131 כולל עבודת אחרים ואינו ספירת PRs של הצוות.

ענפי הראיות של הסוכנים: `codex/evidence-worker-a-recovery-20261129-095232`, `codex/evidence-6011-recovery`, `codex/evidence-worker-c-recovery-20261129`. הרשומות המפורטות מציינות ראש מדויק, job, ניסיונות הרצה, מקור סקירה והגבלות.
