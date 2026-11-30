# מצב PRs — Otzaria

עודכן: 2026-11-30 03:32:49 UTC.

## מצב נוכחי

- **79 PRs מנוהלים** בסבב העבודה.
- **51 פתוחים ל־Review**; **9 פתוחים כ־Draft**.
- 12 מוזגו בידי אחרים; 3 נסגרו לאחר יישום ידני (אחד חלקי); 4 נסגרו בלי שילוב. אין לייחס פעולות מיזוג לצוות זה.
- סריקת התור האחרונה: 253 issues עברו מיון; אין פירוש הדבר ש־253 תוקנו. ב־02:34:52 UTC נשארו104פתוחים לא מוקצים; לא נמצאו חדשים ללא מיון.

## התקדמות אחרונה

- #6370, #6371, #6373, #6375 ו־SeforimLibrary#170 אומתו ב־Review לאחר CI על ראשיהם הנוכחיים.
- #6380 פורסם עם15קובצי תכונה, וזהות blobs/tree לקוד שנבדק לפני נפילת סביבת ההרצה.140מקרי בסיס עברו;43בקרות בענף משולב ו־10בדיקות קורא חוזרות מתועדות בנפרד ואינן נספרות כמקרים ייחודיים נוספים.
- #6381 מבודד תיקון fixture של מטמון:8מקרים קיימים ובקרה עוקבת אחת, לאחר סקירת קוד. עדיין אין טענה להרצה מקומית.
- #6378: תיקון תאימות לסכמות חלקיות פורסם בראש02b5e9ee4a0e, אחרי סקירת ייצור ו־14בדיקות רגרסיה חדשות. האימות הוא CI על הראש החדש; אין טענת הרצה מקומית לאחר ניתוק הסביבה.
- #6368: כל14תהליכי CI עברו בראש9633. נשארת החלטת המוצר המפורשת בדיון.
- #6359: ראיות הממשק לראש8740 הושלמו;13מתוך14תהליכים עברו,Apple האחרון בתהליך.

## מגבלת סביבת ההרצה

סביבת הביצוע המקומית אינה זמינה מאז כ־03:16UTC. קריאות GitHub, שמירת מקור, פתיחתPRs ו־CI ממשיכים לעבוד. אין לייחס בדיקות מקומיות לשינויים שנכתבו לאחר הנפילה. ל־#2737 נשמר checkpoint אך לא גיבוי מלא של13גופי המקור; המודל המדויק שוחזר מהקשר של סוכן אחר ונשמר כ־blob68534bf45ffcbee617137909915516cc0eb8d8dc. יתר המקור יסומן כמימוש מחדש ככל שלא ניתן לשחזרו בדיוק.

## פתוחים ל־Review

| PR | נושא | ראש ענף | מצב |
|---|---|---|---|
| [Otzaria/flutter-quill#1](https://github.com/Otzaria/flutter-quill/pull/1) | תיקון קיצורי מקלדת שמשנים עורך לקריאה בלבד (#6108) | de9bf2658ddd | Review |
| [Otzaria/otzaria#6202](https://github.com/Otzaria/otzaria/pull/6202) | פתיחת קישור: בחירת שורת היעד בקורא ובטקסט חלופי (#6097) | cf16a2010eb9 | Review |
| [Otzaria/otzaria#6204](https://github.com/Otzaria/otzaria/pull/6204) | העתקה: כותרת בלבד וסוגריים סביב המיקום | f7c3b0027cf1 | Review |
| [Otzaria/otzaria#6205](https://github.com/Otzaria/otzaria/pull/6205) | הוספת קיצור לחזרה לכרטיסייה האחרונה שנצפתה (#3918) | 63e47b5da148 | Review |
| [Otzaria/otzaria#6207](https://github.com/Otzaria/otzaria/pull/6207) | חיפוש חכם: הצגת תיקיות המודל והנתונים ופתיחתן (#6031) | af6ef3922fca | Review |
| [Otzaria/otzaria#6208](https://github.com/Otzaria/otzaria/pull/6208) | תיקון: ברירות מחדל נפרדות לחיפוש בספר ולחיפוש הכללי | 2886544164ec | Review |
| [Otzaria/otzaria#6210](https://github.com/Otzaria/otzaria/pull/6210) | קורא הטקסט: איתור מראה מקום מתוך הבחירה | 827ec83ff3d2 | Review |
| [Otzaria/otzaria#6212](https://github.com/Otzaria/otzaria/pull/6212) | ספרים אישיים: פתיחת קובץ המקור ביישום ברירת המחדל (#3826) | 110befba42b5 | Review |
| [Otzaria/otzaria#6215](https://github.com/Otzaria/otzaria/pull/6215) | ניווט: ברירות מחדל נפרדות לספרי טקסט ולקובצי PDF | f31fcd396996 | Review |
| [Otzaria/otzaria#6216](https://github.com/Otzaria/otzaria/pull/6216) | חיפוש מתקדם: הסבר לחיפוש צורות ניקוד (#4904) | d665b0dabfaf | Review |
| [Otzaria/otzaria#6217](https://github.com/Otzaria/otzaria/pull/6217) | מתקין הספרייה: ניקוי תיקיות חילוץ לאחר כשל (#5619) | fc2742e6f0bf | Review |
| [Otzaria/otzaria#6220](https://github.com/Otzaria/otzaria/pull/6220) | מפרשים: ברירת מחדל לפתיחת החלונית לכל ספר (#5400) | 81166ce401cf | Review |
| [Otzaria/otzaria#6221](https://github.com/Otzaria/otzaria/pull/6221) | קורא PDF: מעבר להתאמה הבאה ב־Enter בשדה החיפוש (#5478) | 3eeda5daedf0 | Review |
| [Otzaria/otzaria#6222](https://github.com/Otzaria/otzaria/pull/6222) | חיפוש: עדכון אינדקס מתוך אזהרת שינוי תוכן (#6157) | 066743101a6b | Review |
| [Otzaria/otzaria#6223](https://github.com/Otzaria/otzaria/pull/6223) | מפרשים: בחירה בלעדית וניווט למפרש הבא (#6183) | 4c7ba0a60f2f | Review |
| [Otzaria/otzaria#6224](https://github.com/Otzaria/otzaria/pull/6224) | איתור מקורות: שמירת חלק קבוע בין חיפושים (#3197) | f087374284e0 | Review |
| [Otzaria/otzaria#6225](https://github.com/Otzaria/otzaria/pull/6225) | פתיחת ספרים: העדפה לכרטיסייה חדשה עם מקום עצמאי (#6182) | 3bbb809f1252 | Review |
| [Otzaria/otzaria#6243](https://github.com/Otzaria/otzaria/pull/6243) | שמירת בחירת טקסט בעת מעבר בין כרטיסיות | 1d1eaf1b3bb7 | Review |
| [Otzaria/otzaria#6244](https://github.com/Otzaria/otzaria/pull/6244) | ספרייה: פתיחת טיוטת דיווח על ספר או על הספרייה (#4891) | e2285fc23026 | Review |
| [Otzaria/otzaria#6251](https://github.com/Otzaria/otzaria/pull/6251) | איתור וחיפוש: דיווח מתוך השאילתה ועזרה בתחביר (#6162, סעיפים 3/7) | 119da7d4cd62 | Review |
| [Otzaria/otzaria#6254](https://github.com/Otzaria/otzaria/pull/6254) | הגדרות: הסבר על אחסון האינדקס לספרים אישיים (#6129) | 56a536a0b294 | Review |
| [Otzaria/otzaria#6259](https://github.com/Otzaria/otzaria/pull/6259) | חיפוש: הצגת הפרשה לפי ספר התוצאה ומיקום המקטע (#6027) | 5ba6ba96f36a | Review |
| [Otzaria/otzaria#6268](https://github.com/Otzaria/otzaria/pull/6268) | קורא הטקסט: הצגת קישורי כל הקטע בבחירת כותרת | 9365b985b454 | Review |
| [Otzaria/otzaria#6273](https://github.com/Otzaria/otzaria/pull/6273) | מפרשים מתחת: מעבר למפרש שנבחר בתפריט הפסקה (#1172) | 2850ac6ce54a | Review |
| [Otzaria/otzaria#6278](https://github.com/Otzaria/otzaria/pull/6278) | מסדים ניידים: שחזור שורש זמני וסנכרון מפרט התוספים (#6158) | 95bbec5c68d8 | Review |
| [Otzaria/otzaria#6290](https://github.com/Otzaria/otzaria/pull/6290) | תיקוני CI משותפים: נתיבי חתימה ב־Windows, חוזי שחרור וניקוי משאבים | b4bcd9b9213d | Review |
| [Otzaria/otzaria#6296](https://github.com/Otzaria/otzaria/pull/6296) | קישור סמני סעיפים לבסיס מוצהר בשני קוראי הטקסט (#6011) | fd4ad86ef71c | Review |
| [Otzaria/otzaria#6298](https://github.com/Otzaria/otzaria/pull/6298) | התקנת ספרייה: הצגת שגיאה גלויה בדיאלוג קצר (#5938) | ff8076b4e058 | Review |
| [Otzaria/otzaria#6304](https://github.com/Otzaria/otzaria/pull/6304) | מפרשים: דלג למקום ומיון הבחירה לפי דורות | d7391e176bb9 | Review |
| [Otzaria/otzaria#6310](https://github.com/Otzaria/otzaria/pull/6310) | היסטוריה: רענון כותרות לרשומות ישנות עם מספר שורה | fc4c505edb5b | Review |
| [Otzaria/otzaria#6311](https://github.com/Otzaria/otzaria/pull/6311) | ספריות מצורפות: בחירת מיקום חדש למסד מקושר תוך שימור זהות (#6158) | ca1ebaee2ec1 | Review |
| [Otzaria/otzaria#6314](https://github.com/Otzaria/otzaria/pull/6314) | חיפוש: תצוגה מקדימה גם כשהחלונית צרה | 8d351f3f9643 | Review |
| [Otzaria/otzaria#6319](https://github.com/Otzaria/otzaria/pull/6319) | קורא: שמירת רוחב הטקסט לכל ספר (#6195) | 48da2f3fb800 | Review |
| [Otzaria/otzaria#6324](https://github.com/Otzaria/otzaria/pull/6324) | קורא: בחירה ישירה במיקומים קודמים בספר | c838674bd297 | Review |
| [Otzaria/otzaria#6325](https://github.com/Otzaria/otzaria/pull/6325) | ניווט עליון אופציונלי בדסקטופ לפינוי רוחב הקריאה | 9e54e8e69e18 | Review |
| [Otzaria/otzaria#6326](https://github.com/Otzaria/otzaria/pull/6326) | דיווח: הצעת יעד מדויק לקישור מתוך המקור שבו הופיע | a701630ba04d | Review |
| [Otzaria/otzaria#6333](https://github.com/Otzaria/otzaria/pull/6333) | ספרייה ומפרשים: קבוצת גאונים עצמאית (#6237) | 94d66a451692 | Review |
| [Otzaria/otzaria#6341](https://github.com/Otzaria/otzaria/pull/6341) | קורא: גודל מפרשים עצמאי לכל כרטיסייה (#6318) | 86ce4557c598 | Review |
| [Otzaria/otzaria#6347](https://github.com/Otzaria/otzaria/pull/6347) | ייצוא PDF לתיקיות מאושרות במצב סייפר (#3200) | 2501d1f9f4b9 | Review |
| [Otzaria/otzaria#6370](https://github.com/Otzaria/otzaria/pull/6370) | כרטיסיות: תמונה ממוזערת בריחוף עכבר (#6162, סעיף 2) | e2f4f8871e82 | Review |
| [Otzaria/otzaria#6371](https://github.com/Otzaria/otzaria/pull/6371) | ספרייה: תצוגת ארון ספרים לבחירה (#4449) | 084ea30b7c25 | Review |
| [Otzaria/otzaria#6373](https://github.com/Otzaria/otzaria/pull/6373) | שולחנות עבודה: שיתוף קישור לספרים ולמיקומי הקריאה (#4165) | 289592fc91f1 | Review |
| [Otzaria/otzaria#6375](https://github.com/Otzaria/otzaria/pull/6375) | העתקה: תאימות קמץ קטן לפי העדפה מפורשת (#3577) | b68c5b7009b0 | Review |
| [Otzaria/Otzaria_Website#333](https://github.com/Otzaria/Otzaria_Website/pull/333) | מידע על ספרים: הכרה בקבוצת הגאונים ושימור תאימות CSV | e46a874353ee | Review |
| [Otzaria/otzaria-library#1707](https://github.com/Otzaria/otzaria-library/pull/1707) | תיאורי מסכתות: החלת התקציר המאושר במשנה על בבלי, ירושלמי ותוספתא (#5826) | d69273ba7468 | Review |
| [Otzaria/otzaria-library#1716](https://github.com/Otzaria/otzaria-library/pull/1716) | קטלוג: העברת פירושי ראב״ד וחפץ חיים לתיקיית ספרא (#6235) | 58d569ab9a28 | Review |
| [Otzaria/otzaria-library#1722](https://github.com/Otzaria/otzaria-library/pull/1722) | קרדיט: סדר שמות ההקלדה במסעי היר״ח ומאמריו (#5760) | 428595289142 | Review |
| [Otzaria/otzaria-library#1746](https://github.com/Otzaria/otzaria-library/pull/1746) | קטלוג: קבוצת גאונים עצמאית והעברת האמונות והדעות | 7c859533ce4e | Review |
| [Otzaria/otzaria-library#1821](https://github.com/Otzaria/otzaria-library/pull/1821) | ספר התשובות: שינוי השם לשו״ת מהר״ם לובלין ושימור הזהות | 7dc7108a734d | Review |
| [Otzaria/SeforimLibrary#168](https://github.com/Otzaria/SeforimLibrary/pull/168) | מכילתא דרשב״י: תיקון האות המאומתת תוך שימור מזהים וקישורים (#5272) | 4b2b3dd392e8 | Review |
| [Otzaria/SeforimLibrary#170](https://github.com/Otzaria/SeforimLibrary/pull/170) | פרי מגדים: פיצול אשל אברהם ומשבצות זהב תוך שימור מזהים ו־ForDB (#4991) | 3ee4e6d8654e | Review |

## Draft — מה עוד חסר

| PR | נושא | ראש ענף | מצב |
|---|---|---|---|
| [Otzaria/otzaria#6334](https://github.com/Otzaria/otzaria/pull/6334) | מגע בקורא: בחירת טקסט מההחזקה הראשונה באצבע (#6288) | 43ea60ff4f5a | CI passed; explicit Windows11 touch/protected-text and base/overlap QA hold |
| [Otzaria/otzaria#6348](https://github.com/Otzaria/otzaria/pull/6348) | גרירת טקסט: שימור הבחירה החיה בזמן גרירה ולאחריה (#6308) | 4cf46a5f9f73 | CI passed; explicit actual Windows-to-Word drag QA hold |
| [Otzaria/otzaria#6358](https://github.com/Otzaria/otzaria/pull/6358) | הדפסת הקטע המדויק שנבחר בקורא הטקסט (#6328) | a77573d12bf5 | CI and local/UI/overlap QA complete; explicit product scope decision pending |
| [Otzaria/otzaria#6359](https://github.com/Otzaria/otzaria/pull/6359) | קורא: הצעת קישור חדש דרך הדיווח הקיים (#4250) | 8740d224bc04 | Current8740 final Apple workflow pending; UI evidence complete |
| [Otzaria/otzaria#6361](https://github.com/Otzaria/otzaria/pull/6361) | ספרים: שימור כרטיסיות והערות במעבר לשם שו״ת מהר״ם לובלין | 850d547d2854 | CI passed; explicit coordinated dependency/publication hold with library1821 |
| [Otzaria/otzaria#6368](https://github.com/Otzaria/otzaria/pull/6368) | תצוגת טקסט: מעבר מפורש להגדרות לכל הספרים (#6033) | 9633fc5fe10e | All14 current9633workflows passed; explicit product scope decision pending |
| [Otzaria/otzaria#6378](https://github.com/Otzaria/otzaria/pull/6378) | פרי מגדים: הגירת טאבים וסימניות לפי זהות הפיצול ושמירת נתוני התאוששות (#4991) | 02b5e9ee4a0e | Reviewed compatibility fix +14regressions pushed; current CI pending |
| [Otzaria/otzaria#6380](https://github.com/Otzaria/otzaria/pull/6380) | תוספים: העתקת הבחירה בקורא לפי מדיניות המארח (#3195) | 4bf0a68d3818 | Draft published; exact tested15blobs/tree verified; first current CI in progress |
| [Otzaria/otzaria#6381](https://github.com/Otzaria/otzaria/pull/6381) | בדיקות: מחסום דטרמיניסטי לקריאת הקטלוג המשותפת | a4b114f6b8ca | Draft published; reviewed deterministic cache fixture;9cases awaiting first CI execution |

## אופן האימות

סריקת Ready רוחבית ב־03:31:16UTC:51ראשים נוכחיים נבדקו.50כוללים workflows שהסתיימו בהצלחה/דילוג צפוי;Quill#1ללאworkflowsעצמאיים. אין כשל או המתנה בתהליכים העדכניים שלReady.

נבדקים ראש הענף המדויק, ההרצות העדכניות לכל workflow/event, תוצאות jobs והמקרים החדשים בפועל. תוצאות ישנות/מבוטלות אינן מיוחסות לראש חדש. ראיות של תשתית, UI מקומי או Windows CI אינן מוצגות כבדיקת חומרה ידנית. לא בוצעו מיזוג, auto-merge או עקיפת חסימות מפורשות. תוצאת CI ירוקה אינה מחליפה החלטת מוצר או תנאי שחרור שנדרשו בדיון.

היומן המלא: [recovery-ledger.json](./recovery-ledger.json). נקודת המשך מצומצמת: [current-work.json](./current-work.json).
