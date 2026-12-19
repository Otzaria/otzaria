# גופני צורת הדף

הגופן המרובע של תצוגת צורת הדף (`lib/tzurat_hadaf`).

| קובץ | גופן |
|---|---|
| `OTVilna-Regular.otf` | OT Vilna Regular |
| `OTVilna-Bold.otf` | OT Vilna Bold |

Copyright © 2025 Levi Chyrek. All rights reserved.

הגופנים כלולים כאן ברשות היוצר, לשימוש בתוכנת אוצריא בלבד. אין רישיון
להעתקה או לשימוש מחוץ לאוצריא, ואין רישיון לשימוש מסחרי. רישיון הקוד של
המאגר אינו חל על קבצים אלה.

## Romm Vilna

| קובץ | גופן |
|---|---|
| `RommVilna-Regular.ttf` | Romm Vilna Regular |

Copyright (c) 2025, Ross Ilan Elovitz, with Reserved Font Name "Romm Vilna".
מופץ ברישיון SIL Open Font License 1.1, בקובץ `OFL-RommVilna.txt`; אותו
רישיון מוטמע גם בטבלת השמות של הגופן. הקובץ זהה לעותק שבמאגר
[Otzaria/tzurat-hadaf](https://github.com/Otzaria/tzurat-hadaf). הגופן
כלול ישירות כי אין לו חבילת Flutter. אין בו משקל מודגש.

## Mekorot

כתב רש"י בצורת הדף הוא גופן Mekorot מהחבילה `otzaria_mekorot` שכבר כלולה
באפליקציה: SemiBold לטקסט (נכס נוסף ב-`pubspec.yaml`) ו-Bold להדגשה.

עמוד רשאי לבקש כל אחד מהגופנים האלה בשם הקובץ שלו: OT Vilna (Regular
ו-Bold), Romm Vilna, ו-Mekorot ב-Light, ב-Regular, ב-SemiBold וב-Bold. משקל
Bold משמש גם להדגשה, אבל בשמו הוא גופן בפני עצמו. המשקלים של Mekorot באים
מאותה חבילה: Light ו-Bold כבר רשומים במשפחת `Mekorot`, ו-Regular נוסף כנכס.
רשימת השמות ב-`docs/fixed_page_source_coverage.md`.

הגופנים נטענים בזמן ריצה (`FontLoader`) רק כשתצוגת צורת הדף נפתחת, ואינם
רשומים כמשפחות ב-`pubspec.yaml`.
