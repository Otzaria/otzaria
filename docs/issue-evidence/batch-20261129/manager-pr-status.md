# סיום סבב תיקוני CI — Otzaria

עדכון הדוח: **2026-11-30 06:36:42 UTC**. הסריקה הסופית מול GitHub בוצעה ב־**2026-11-30 06:31:56 UTC**.

## תוצאה

**57 PRs פתוחים ב־Review ו־ 7 ב־Draft.** כל 63 ה־PRs הפתוחים שיש להם workflows עצמאיים השלימו את הבדיקות, עם הצלחה או דילוג צפוי בלבד. אין כשל או הרצה ממתינה על הראשים שנבדקו. Quill#1 אינו כולל workflow עצמאי; אימותו דרך היישום מתועד בנפרד.

| מצב מצטבר | כמות |
|---|---:|
| PRs במעקב לאורך העבודה | 83 |
| פתוחים ב־Review | 57 |
| פתוחים ב־Draft, עם CI תקין | 7 |
| מוזגו בידי אחרים | 12 |
| יושמו ידנית ונסגרו | 3 |
| נסגרו ללא שילוב | 4 |

סך ה־PRs הפתוחים הוא 64. מבין שלוש הסגירות לאחר יישום ידני, library#1690 היה יישום חלקי. אלה קטגוריות מצב שונות, ואין להציג את 83 הפריטים כ־ 83 תיקונים ששולבו.

## תיקוני CI ואימותים אחרונים

| PR | תוצאה על הראש הסופי |
|---|---|
| [#6387 — מעקב לפי משניות](https://github.com/Otzaria/otzaria/pull/6387) | Ready על 377d832bc2c9. כל 69 מקרי התכונה ו־ 38 מקרי התמיכה עברו בביצוע הראשון. כל 15workflows הצליחו; Automerge דולג.68checks:63success ו־ 5skips צפויים. QA851+1skip, פורמט 41 קבצים/0 שינויים ו־Analyze נקיים. |
| [#6388 — בדיקת FindRef](https://github.com/Otzaria/otzaria/pull/6388) | Ready עלde166b77b491. כל 30 המקרים הקיימים עברו בביצוע הראשון; פורמט 17/0 ו־ 13workflows מוצלחים. Reporting QA אינו מופעל בהיקף הזה; הפורמט נבדק בשער Flutter. |
| [#6381 — בדיקת cache](https://github.com/Otzaria/otzaria/pull/6381) | Ready על 9288fe17b9b9. תשעת המקרים עברו בביצוע רגיל, פורמט 17/0 וכל שערי הפלטפורמה הושלמו. |
| [#6378 — מיגרציית פרי מגדים](https://github.com/Otzaria/otzaria/pull/6378) | Ready עלb1538dad62fb. כל 49 מקרי הרישום והמיגרציה עברו על הראש הסופי, כולל 14 רגרסיות סכמה; פורמט 26/0 ו־CI מלא. |
| [#6380 — אפשרויות הדפסה](https://github.com/Otzaria/otzaria/pull/6380) | Ready על 4bf0a68d3818. כל 69 הבדיקות החדשות עברו בביצוע הראשון;16workflows מוצלחים, כולל קבלות Apple בפועל. |
| [#6359 — טופס דיווח](https://github.com/Otzaria/otzaria/pull/6359) | Ready על 8740d224bc04 לאחר 14workflows מוצלחים וראיות ממשק. המעבר בוצע חיצונית; אין לייחס אותו לצוות. |
| [#6385 — תיקיית ספרייה](https://github.com/Otzaria/otzaria/pull/6385) | כל 59 מקרי התכונה ו־ 14workflows עברו על 71b73a3cd464. נשאר Draft בשל דרישת האימות הפיזי ואימות החפיפות. |
| [Updater#358 — סנכרון מפורש](https://github.com/Otzaria/Otzaria_Offline_update/pull/358) | CI עבר על 4dddcc03a3cf:8 עבודות הצליחו ו־ 2 עבודות native דולגו לפי התכנית. כיסוי 89.59%. נשאר Draft בשל דרישת AGENTS לבדיקות מקומיות. |

## מה תוקן

בתיקון הסכמה של #6378 הוסרה הנחה שעמודות מפוצלות תמיד קיימות במסד. התיקון נבדק בסכמות חלקיות ובסכמות שאינן תקינות; אין עקיפה של דרישות הנתונים. ב־#6381, #6388 ובתמיכות #6387 תוקנו בדיקות שנשענו על סדר אירועים שאינו מובטח: חפיפה בין קוראי cache, קדימות דדליין FindRef, תיחום זמן המתנה מוזרק ל־worker והמתנה להשלמת פעולת הורדה אמיתית.

ב־#6385 תוקנו לינט, פורמט ובדיקות נתיב RTL/LTR, תוך שמירה על בדיקת תוכן הנתיב והכיווניות. ב־#6387 תוקנו גם קריאת פונקציה, מפתח תרגום קיים ומצב merge מפורש בבדיקת השחזור. בכלי העדכון תוקנו שימוש ב־API ניקוי ההודעות, הצטרפות לטעינת תוספים לפני הפינוי וציור הפריים לאחר הגלילה בבדיקת הניווט.

שער התמיכה המבודד לבדיקת Dart ששונה ב־PR אומת בפועל ב־#6378, #6381 ו־#6388. האימות הסופי מבוסס על ה־head המדויק, ה־jobs והלוגים; הצלחת ראש קודם אינה מוצגת כהצלחת ראש חדש.

## שבע הטיוטות שנותרו

כל השבע השלימו CI. הערות הסקירה הרלוונטיות רועננו ב־ 06:28:52 UTC, ולא נמצאה הסרה של הדרישות.

| PR | נושא | מה עדיין נדרש |
|---|---|---|
| [Otzaria/otzaria#6334](https://github.com/Otzaria/otzaria/pull/6334) | בחירת טקסט במגע | Windows11 touch עם טקסט מוגן; יישור בסיס לאחר 6290 ואימות חפיפות 6309/5740 לפי הסקירה. [מקור הדרישה](https://github.com/Otzaria/otzaria/pull/6334#issuecomment-7261791951) |
| [Otzaria/otzaria#6348](https://github.com/Otzaria/otzaria/pull/6348) | גרירת טקסט | גרירה בפועל מ־Windows אל Word. [מקור הדרישה](https://github.com/Otzaria/otzaria/pull/6348#issuecomment-7263019038) |
| [Otzaria/otzaria#6358](https://github.com/Otzaria/otzaria/pull/6358) | הדפסת הקטע הנבחר | הכרעת maintainer על היקף מסלול ההדפסה החדש; CI והאימות הזמין כבר הושלמו. [מקור הדרישה](https://github.com/Otzaria/otzaria/pull/6358#issuecomment-7264507788) |
| [Otzaria/otzaria#6361](https://github.com/Otzaria/otzaria/pull/6361) | שינוי שם שו״ת מהר״ם לובלין | השלמת התלות ב־library#1821 ותיאום שחרור כך שהיישום התואם יהיה זמין לפני/יחד עם הקטלוג. [מקור הדרישה](https://github.com/Otzaria/otzaria/pull/6361#issuecomment-7264522769) |
| [Otzaria/otzaria#6368](https://github.com/Otzaria/otzaria/pull/6368) | הגדרות לכל הספרים | החלטת היקף וחוויית משתמש על המעבר המפורש להגדרות הכלליות. [מקור הדרישה](https://github.com/Otzaria/otzaria/pull/6368#issuecomment-7264540107) |
| [Otzaria/otzaria#6385](https://github.com/Otzaria/otzaria/pull/6385) | החלפת מיקום תיקיית ספרייה | אימות פיזי של הבורר ב־Windows/כונן נשלף ו־merge-tree ממשי מול החפיפות; Refs נשמר. [מקור הדרישה](https://github.com/Otzaria/otzaria/pull/6385#issuecomment-7269807928) |
| [Otzaria/Otzaria_Offline_update#358](https://github.com/Otzaria/Otzaria_Offline_update/pull/358) | סנכרון בכלי העדכון | AGENTS §3 דורש format/analyze ובדיקות מקומיות בחבילות; הסביבה אינה זמינה ו־CI אינו מוגדר כתחליף. [מקור הדרישה](https://github.com/Otzaria/Otzaria_Offline_update/blob/main/AGENTS.md) |

library#1821 עדיין פתוח ב־Review ולא מוזג. סדר השחרור המתועד מחייב יישום תואם לפני או יחד עם הקטלוג החדש. לא בוצעו merge או auto-merge מטעם הצוות.

## גבולות האימות

הסביבה המקומית אינה זמינה מאז כ־ 03:16 UTC. הקוד החדש נשמר ב־GitHub והבדיקות המאוחרות בוצעו ב־CI; אין טענת הרצה מקומית עבורו. ניסיון הדפדפן לא מצא הקשר מחובר. בדיקות פיזיות של Windows touch, Word או בורר תיקיות בכונן נשלף לא בוצעו.

ראיות #6387 כוללות 69 מקרי תכונה ו־ 38 מקרי תמיכה ייחודיים בתוך הקבוצות המתועדות; הן אינן 107 בדיקות חדשות. נתוני המשנה בבדיקות סינתטיים, ללא טענת הרצה מול נתוני v41 הרשמיים או צילומי ממשק. קבלות iOS מתייחסות לסימולטור; קבלות macOS כוללות smoke ו־WKWebView סינתטי. פלט driver המסומן+2 וכולל tearDownAll אינו נספר כשני תרחישים תפקודיים.

ב־Updater#358 יש 42 מקרים חדשים ועוד מופע נוסף בלולאת enum קיימת. מיפוי 43 התרחישים משלב jobs קודמים עם blobs זהים והצלחת החבילה המלאה על הראש הסופי; אין טענה שכל 43 השמות הודפסו באותו לוג סופי. שתי עבודות native שדולגו אינן מוצגות כהרצות.

זהות עץ ה־checkout של CI לעץ ה־PR נבדקה דרך GitHub API. ראיה זו אינה הרצת git merge-tree מול כל ה־PRs הפתוחים. השוואות merge-tree שבוצעו לפני אובדן הסביבה נשמרות עם ראשיהן ותאריכיהן.

## תור הבעיות וחסמי גישה

הסריקה הסופית החזירה 95issues פתוחים ללא אחראי, בעמוד מלא ו־incomplete_results=false. לא נמצא פריט חדש שטרם עבר סיווג. התור שומר את ההבדלים בין כיסוי קיים, צורך בנתוני שחזור, החלטת מוצר וחסם גישה; הוא אינו רשימת 95 תיקונים שהושלמו.

#6351 נשאר patch מסוקר עם 28 בדיקות Rust שהוכנו ולא הורצו. כתיבה למאגר המנוע נחסמה ב־ 403, ואין PR פתוח של הצוות עבור התיקון הזה. #6029 נשאר חסם חוזה נתונים, וסעיף 9 של #6162 נשאר חסם החלטת מוצר. אין משימת קוד מוסכמת או תיקון CI פעיל שנותרו אצל הסוכנים.

מפת החפיפות כוללת 133PRs פתוחים ידועים ביישום, כולל עבודת אחרים. PR6390 מכיל את אותו blob של spec.json שכבר נמצא ב־#6387. PR6391 אינו חופף לקובצי התכונה של #6387 או #6380. מפת 6384 ו־ 6362 רועננה לאחר שינויי ראש; לא נדרשה דלתה נוספת ב־#6387.

## כל ה־PRs במעקב

| PR | נושא | מצב | ראש |
|---|---|---|---|
| [Otzaria/flutter-quill#1](https://github.com/Otzaria/flutter-quill/pull/1) | תיקון קיצורי מקלדת שמשנים עורך לקריאה בלבד (#6108) | Review | `de9bf2658ddd` |
| [Otzaria/otzaria#6388](https://github.com/Otzaria/otzaria/pull/6388) | CI: לסנכרן את פקיעת זמן קטלוג FindRef בבדיקה | Review | `de166b77b491` |
| [Otzaria/otzaria#6387](https://github.com/Otzaria/otzaria/pull/6387) | שמור וזכור: מעקב אופציונלי לפי משניות ושמירת סימונים קיימים | Review | `377d832bc2c9` |
| [Otzaria/otzaria#6385](https://github.com/Otzaria/otzaria/pull/6385) | ספריות מצורפות: בחירת מיקום חדש לתיקיית מסדים מקושרים (#6158) | Draft — CI עבר | `71b73a3cd464` |
| [Otzaria/otzaria#6381](https://github.com/Otzaria/otzaria/pull/6381) | בדיקות: מחסום דטרמיניסטי לקריאת הקטלוג המשותפת | Review | `9288fe17b9b9` |
| [Otzaria/otzaria#6380](https://github.com/Otzaria/otzaria/pull/6380) | תוספים: העתקת הבחירה בקורא לפי מדיניות המארח (#3195) | Review | `4bf0a68d3818` |
| [Otzaria/otzaria#6378](https://github.com/Otzaria/otzaria/pull/6378) | פרי מגדים: הגירת טאבים וסימניות לפי זהות הפיצול ושמירת נתוני התאוששות (#4991) | Review | `b1538dad62fb` |
| [Otzaria/otzaria#6375](https://github.com/Otzaria/otzaria/pull/6375) | העתקה: תאימות קמץ קטן לפי העדפה מפורשת (#3577) | Review | `b68c5b7009b0` |
| [Otzaria/otzaria#6373](https://github.com/Otzaria/otzaria/pull/6373) | שולחנות עבודה: שיתוף קישור לספרים ולמיקומי הקריאה (#4165) | Review | `289592fc91f1` |
| [Otzaria/otzaria#6371](https://github.com/Otzaria/otzaria/pull/6371) | ספרייה: תצוגת ארון ספרים לבחירה (#4449) | Review | `084ea30b7c25` |
| [Otzaria/otzaria#6370](https://github.com/Otzaria/otzaria/pull/6370) | כרטיסיות: תמונה ממוזערת בריחוף עכבר (#6162, סעיף 2) | Review | `e2f4f8871e82` |
| [Otzaria/otzaria#6368](https://github.com/Otzaria/otzaria/pull/6368) | תצוגת טקסט: מעבר מפורש להגדרות לכל הספרים (#6033) | Draft — CI עבר | `9633fc5fe10e` |
| [Otzaria/otzaria#6361](https://github.com/Otzaria/otzaria/pull/6361) | ספרים: שימור כרטיסיות והערות במעבר לשם שו״ת מהר״ם לובלין | Draft — CI עבר | `850d547d2854` |
| [Otzaria/otzaria#6359](https://github.com/Otzaria/otzaria/pull/6359) | קורא: הצעת קישור חדש דרך הדיווח הקיים (#4250) | Review | `8740d224bc04` |
| [Otzaria/otzaria#6358](https://github.com/Otzaria/otzaria/pull/6358) | הדפסת הקטע המדויק שנבחר בקורא הטקסט (#6328) | Draft — CI עבר | `a77573d12bf5` |
| [Otzaria/otzaria#6348](https://github.com/Otzaria/otzaria/pull/6348) | גרירת טקסט: שימור הבחירה החיה בזמן גרירה ולאחריה (#6308) | Draft — CI עבר | `4cf46a5f9f73` |
| [Otzaria/otzaria#6347](https://github.com/Otzaria/otzaria/pull/6347) | ייצוא PDF לתיקיות מאושרות במצב סייפר (#3200) | Review | `2501d1f9f4b9` |
| [Otzaria/otzaria#6341](https://github.com/Otzaria/otzaria/pull/6341) | קורא: גודל מפרשים עצמאי לכל כרטיסייה (#6318) | Review | `86ce4557c598` |
| [Otzaria/otzaria#6334](https://github.com/Otzaria/otzaria/pull/6334) | מגע בקורא: בחירת טקסט מההחזקה הראשונה באצבע (#6288) | Draft — CI עבר | `43ea60ff4f5a` |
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
| [Otzaria/Otzaria_Offline_update#358](https://github.com/Otzaria/Otzaria_Offline_update/pull/358) | סנכרון מפורש מהבית: עדכון הכלי, רכיבים נבחרים ותיבת הדיווחים | Draft — CI עבר | `4dddcc03a3cf` |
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

## קישורי ראיות

- [Ledger מלא](recovery-ledger.json), כולל סריקת 64 ה־PRs הפתוחים על הראשים המדויקים.
- [מצב עבודה מקוצר](current-work.json).
- [מפת קבצים — יישום](pr-file-coverage-live.json) ו־[ספרייה](pr-file-coverage-library-live.json).
- [Ready סופי של 6387](https://github.com/Otzaria/otzaria/blob/9e526974114a8ad71b9ccb51a41b0d20b3c83946/docs/issue-evidence/batch-20261129/worker-c-6387-ready.json).
- [69+38 מקרי 6387](https://github.com/Otzaria/otzaria/blob/f2b2c2fe68b3525982566f0c11339ce6c970cf9c/docs/issue-evidence/batch-20261129/worker-c-6387-377d-cases.json).
- [קבלות Windows/WPE של 6387](https://github.com/Otzaria/otzaria/blob/11ca413866b8f9b7ed26dc640128e0acd51c4e3e/docs/issue-evidence/batch-20261129/worker-b/reviews/6387-native-final.json).
- [אבחון תיקון בדיקת ההורדה](https://github.com/Otzaria/otzaria/blob/abca206566e9224259bfb10002d0fdda49405d9a/docs/issue-evidence/batch-20261129/worker-a-update-priority-fixture.json).
- [CI סופי של כלי העדכון](https://github.com/Otzaria/otzaria/blob/bfdd58950412daf20ba872164244e18002888eea/docs/issue-evidence/batch-20261129/worker-a-6014-final-ci.json).
