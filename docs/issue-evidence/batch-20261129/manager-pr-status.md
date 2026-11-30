# מצב PRs — Otzaria

עודכן: 2026-11-30 03:56:17 UTC.

## מצב נוכחי

- **79 PRs מנוהלים**, מהם **52 פתוחים ל־Review** ו־**8 ב־Draft**.
- 12 מוזגו בידי אחרים;3נסגרו לאחר יישום ידני (אחד חלקי);4נסגרו בלי שילוב.
- 253 issues עברו מיון. זהו מספר הממוינים, לא מספר הבעיות שתוקנו. בסריקה האחרונה נשארו103פתוחים לא מוקצים, ללא issue חדש שטרם מוין.

## עדכון האימות

#6359 עבר ל־Review בראש8740 לאחר14תהליכיCI מוצלחים, כולל הרצת PDF/iOS שהסתיימה ב־03:35:39UTC ו־macOS שהסתיים ב־03:16:13UTC. ראיות הממשק לראש זה הושלמו קודם. יתר51הראשים ב־Review נסרקו ב־03:31:16UTC:50עםworkflowsמוצלחים או דילוג צפוי;Quill#1ללאworkflowsעצמאיים. לא נמצא כשל או תהליך ממתין בתוצאות העדכניות שלReady.

#6378 תוקן בראש02b5e9ee4a0e לאחר כשל תאימות לסכמות חלקיות.49מתוך49בדיקות התכונה עברו (35מקוריות+14רגרסיות חדשות).269המקרים שנכשלו ב־Linux ו־8Windows אומתו כעוברים לפי שמותיהם. נותרו תהליכי פלטפורמה בתהליך. #6380 פורסם עם15blobs ועץ זהים לקוד שנבדק לפני הנפילה;Flutter עבר ויתר התהליכים מתקדמים. #6381 כולל כעת כיסוי formatter קבוע בראשa57673229682. ההרצה האמיתית הפיקה diff נדרש; הוא בתיקון על סמך פלט ה־formatter, וה־PR נשארDraft עד לראש סופי ירוק.

## עבודה פעילה נוספת

- #2737: שני קובצי ליבה נשמרו כמקור מדויק; יתר המימוש נכתב מחדש במפורש ונשמר ב־GitHub. הבדיקות החדשות עדיין לא הורצו.
- יתרת #6158: בחירת מיקום חדש לתיקיית מקור מצורפת, עם אימות זהות כל המסדים ושימור הרשומות וההעדפות בפרסום אטומי. זהו ההמשך שהושאר במפורש מחוץ ל־#6311;PR6311נשאר ללא שינוי.
- #6351: patch מסודר ו־28בדיקות Rust שמורים, עם סקירות נקיות. הרשאת כתיבה למאגר המנוע חסומה ב־403, והרצה מקומית אינה זמינה; אין טענת בדיקה או פרסום במאגר זה.
- #6014: בדיקת כיסוי קיים במאגר העדכון הלא מקוון;עדיין ללא claim או שינוי.

## סביבת האימות

הסביבה המקומית אינה זמינה מאז כ־03:16UTC. GitHub ו־CI פועלים. בדיקות שנכתבו לאחר הניתוק אינן מוצגות כבדיקות מקומיות שבוצעו. ל־#2737 לא היה גיבוי מלא של13גופי המקור; שני גופים מדויקים שוחזרו מהקשר של סוכן אחר, והיתר מסומנים כמימוש חדש. ניסיון הפעלת workflow דרך דפדפן נעצר כי אין דפדפן מחובר; לא בוצעה הפעלה דרך אותו מסלול.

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
| [Otzaria/otzaria#6359](https://github.com/Otzaria/otzaria/pull/6359) | קורא: הצעת קישור חדש דרך הדיווח הקיים (#4250) | 8740d224bc04 | Review |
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
| [Otzaria/otzaria#6334](https://github.com/Otzaria/otzaria/pull/6334) | מגע בקורא: בחירת טקסט מההחזקה הראשונה באצבע (#6288) | 43ea60ff4f5a | CI עבר; נדרשים אימות Windows11 במגע ויישור חפיפות |
| [Otzaria/otzaria#6348](https://github.com/Otzaria/otzaria/pull/6348) | גרירת טקסט: שימור הבחירה החיה בזמן גרירה ולאחריה (#6308) | 4cf46a5f9f73 | CI עבר; נדרשת בדיקת גרירה אמיתית מ־Windows ל־Word |
| [Otzaria/otzaria#6358](https://github.com/Otzaria/otzaria/pull/6358) | הדפסת הקטע המדויק שנבחר בקורא הטקסט (#6328) | a77573d12bf5 | CI ו־QA הושלמו; החלטת מוצר מפורשת עדיין חסרה |
| [Otzaria/otzaria#6361](https://github.com/Otzaria/otzaria/pull/6361) | ספרים: שימור כרטיסיות והערות במעבר לשם שו״ת מהר״ם לובלין | 850d547d2854 | CI עבר; שער תלות ושחרור מתואם עם library1821 |
| [Otzaria/otzaria#6368](https://github.com/Otzaria/otzaria/pull/6368) | תצוגת טקסט: מעבר מפורש להגדרות לכל הספרים (#6033) | 9633fc5fe10e | כל14התהליכים עברו; החלטת מוצר מפורשת עדיין חסרה |
| [Otzaria/otzaria#6378](https://github.com/Otzaria/otzaria/pull/6378) | פרי מגדים: הגירת טאבים וסימניות לפי זהות הפיצול ושמירת נתוני התאוששות (#4991) | 02b5e9ee4a0e | תיקון תאימות02b עם14רגרסיות; CI נוכחי בתהליך |
| [Otzaria/otzaria#6380](https://github.com/Otzaria/otzaria/pull/6380) | תוספים: העתקת הבחירה בקורא לפי מדיניות המארח (#3195) | 4bf0a68d3818 | הקוד שנבדק פורסם במדויק; Flutter עבר, יתרCI בתהליך |
| [Otzaria/otzaria#6381](https://github.com/Otzaria/otzaria/pull/6381) | בדיקות: מחסום דטרמיניסטי לקריאת הקטלוג המשותפת | a57673229682 | כיסוי formatter פועל; תיקון לפי הדיפ והשלמתCI |

## ראיות וגבולות

האימות מתייחס לראש המדויק ולתהליך העדכני מכל workflow/event. הרצות מבוטלות או ישנות נשמרות כהיסטוריה ואינן מיוחסות לראש חדש. מספרי בדיקות ייחודיות מופרדים מהרצות חוזרות ומענפים משולבים. CI ירוק אינו מחליף בדיקת חומרה או החלטת מוצר שנדרשו במפורש בדיון. לא בוצעו מיזוגים או auto-merge בידי צוות זה.

[היומן המלא](./recovery-ledger.json) · [נקודת ההמשך](./current-work.json) · [מפת123ה־PRs הפתוחים ביישום](./pr-file-coverage-live.json)
