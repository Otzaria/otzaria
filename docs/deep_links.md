# קישורי עומק (Deep Links) — סכמת `otzaria://`

## סקירה כללית

אוצריא רשומה במערכת ההפעלה כמטפלת בסכמת ה‑URI `otzaria://`, כך שכל לחיצה על קישור כזה — בדפדפן, באפליקציה אחרת, בקיצור דרך, ב‑PowerShell, או ב‑system tray — פותחת את אוצריא ומבצעת פעולה מוגדרת מראש (פתיחת מסך, פתיחת ספר, התקנת תוסף).

מטרת המסמך: לתעד את כל הכתובות הנתמכות, איך הן עובדות מאחורי הקלעים, ואיך מוסיפים יעדים חדשים.

## איפה הסכמה נרשמת

נייד (Android/iOS/macOS) — רישום סטטי דרך קונפיגורציית הפלטפורמה:

- **Android** — [`android/app/src/main/AndroidManifest.xml`](../android/app/src/main/AndroidManifest.xml) (`<intent-filter>` עם `<data android:scheme="otzaria"/>`). מסנן נוסף, `SEND` עם הסוג `application/vnd.otzaria.link`, אינו מטפל בשיתוף (ולכן אין בו `DEFAULT`): הוא רק חושף את אוצריא ל‑Kiwix, שמאנדרואיד 11 מזהה רק אפליקציות שתואמות ל‑`<queries>` שלו.
- **iOS** — [`ios/Runner/Info.plist`](../ios/Runner/Info.plist) (`CFBundleURLSchemes`).
- **macOS** — [`macos/Runner/Info.plist`](../macos/Runner/Info.plist) (זהה ל‑iOS).

דסקטופ (Windows/Linux) — **רישום דינמי בזמן ריצה** דרך [`PluginProtocolRegistrationService.ensureRegistered`](../lib/plugins/services/plugin_protocol_registration_service.dart). השם ההיסטורי מטעה — השירות אינו ספציפי לתוספים, הוא רושם את כל סכמת `otzaria://`:

- **Windows** — קריאה ל‑`reg.exe` שכותבת ל‑`HKCU\Software\Classes\otzaria` עם `shell\open\command` שמכוון ל‑exe הפעיל ([`buildWindowsRegistrationCommands`](../lib/plugins/services/plugin_protocol_registration_service.dart#L136-L153)). [`windows/runner/main.cpp`](../windows/runner/main.cpp) אחראי רק על מה שקורה אחרי שה‑OS הפעיל את אוצריא עם הארגומנט (forwarding למופע קיים), לא על הרישום עצמו.
- **Linux** — יצירה דינמית של `~/.local/share/applications/otzaria.desktop` עם `MimeType=x-scheme-handler/otzaria;`, ואז `update-desktop-database` ו‑`xdg-mime default` ([`_ensureLinuxRegistration`](../lib/plugins/services/plugin_protocol_registration_service.dart#L49-L85)). אין קובץ `.desktop` סטטי במאגר.

## כתובות נתמכות

### `otzaria://open/...` — ניווט פנימי

| כתובת | תוצאה |
|--------|--------|
| `otzaria://open/calendar` | פותח את לוח השנה (לשונית במסך הכלים) |
| `otzaria://open/gematria` | פותח את כלי הגימטריה |
| `otzaria://open/gematria?q=<text>` | פותח את כלי הגימטריה ומחפש פסוקים בערך הגימטרי של `text`. מספר (`?q=26`) מחופש כערך עצמו |
| `otzaria://open/notes` | פותח הערות אישיות |
| `otzaria://open/shamor_zachor` | פותח שמור וזכור |
| `otzaria://open/measurements` | פותח מדות ושיעורים |
| `otzaria://open/measurements?category=<קטגוריה>&value=<n>&from=<יחידה>&to=<יחידה>&opinion=<שיטה>` | פותח מדות ושיעורים עם החישוב. השמות כפי שהם מוצגים בכלי; `opinion` אופציונלי (אם נדרשת שיטה והיא חסרה, נבחרת שיטת ברירת המחדל). חישוב עם ערכים שגויים אינו מוחל. כפתור "העתק קישור לחישוב" בכלי יוצר את הקישור הזה |
| `otzaria://open/aramaic_dictionary` | פותח מילון ארמי-עברי |
| `otzaria://open/aramaic_dictionary?q=<text>` | פותח את המילון ומחפש את `text` מארמית לעברית |
| `otzaria://open/aramaic_dictionary?q=<text>&from=hebrew` | כנ"ל, מעברית לארמית. `from=aramaic`, ערך לא מוכר או בלי `from` — מארמית לעברית |
| `otzaria://open/acronyms_dictionary` | פותח ראשי תיבות |
| `otzaria://open/acronyms_dictionary?q=<text>` | פותח ראשי תיבות ומחפש את `text` |
| `otzaria://open/tikkun_korim` | פותח תיקון קוראים |
| `otzaria://open/biographies` | פותח ביוגרפיות |
| `otzaria://open/biographies?q=<text>` | פותח ביוגרפיות ומחפש רב לפי שם או כינוי |
| `otzaria://open/biographies?id=<id>` | פותח ערך לפי המזהה בחבילת הביוגרפיות. אם נמסר גם `q`, המזהה קודם |
| `otzaria://open/library` | פותח את חלונית הספרייה |
| `otzaria://open/search` | פותח את מסך החיפוש (ללא הפעלת חיפוש) |
| `otzaria://open/search?q=<text>` | פותח לשונית חיפוש חדשה ומפעיל חיפוש מיידית בכל הספרים, עם ברירות המחדל (מצב מתקדם, scope `/`) |
| `otzaria://open/search?q=<text>&mode=<mode>` | כנ"ל, עם קביעת מצב החיפוש ללשונית: `advanced` (מתקדם), `exact` (מדויק), `fuzzy` (מקורב) או `smart` (חיפוש חכם, בכרטיסייה חכמה). ערך לא מוכר מתעלם — מצב מתקדם |
| `otzaria://open/settings` | פותח את ההגדרות (הלשונית הנוכחית) |
| `otzaria://open/settings/design` | פותח הגדרות › מראה |
| `otzaria://open/settings/text` | פותח הגדרות › כתב |
| `otzaria://open/settings/library` | פותח הגדרות › ספרייה |
| `otzaria://open/settings/library/attached-databases` | פותח את לשונית הספרייה וגולל לכרטיס מסדי ספרים אישיים |
| `otzaria://open/settings/tools` | פותח הגדרות › כלים |
| `otzaria://open/settings/shortcuts` | פותח הגדרות › קיצורים |
| `otzaria://open/settings/system` | פותח הגדרות › מערכת |
| `otzaria://open/settings/about` | פותח הגדרות › אודות |
| `otzaria://open/tools` | פותח את פאנל הכלים (רשת הקוביות עם חיפוש) |
| `otzaria://open/history` | פותח את חלונית ההיסטוריה בפס הכותרת |
| `otzaria://open/bookmarks` | פותח את חלונית הסימניות בפס הכותרת |
| `otzaria://open/detection?q=<text>` | פותח את חלונית איתור מקורות עם טקסט מילוי-מראש ומפעיל חיפוש מיידית |
| `otzaria://open/detection` | פותח את חלונית איתור מקורות ריקה |
| `otzaria://open/inspection` | פותח את מסך העיון (הספר האחרון שנפתח) |
| `otzaria://open/sdk` | פותח את הגדרות › כלים (ניהול תוספים) |
| `otzaria://open/daily_page` | פותח את הדף היומי (PDF תלמוד בבלי בדף הנכון ליום) |
| `otzaria://open/report` | פותח את **טופס הדיווח** על התוכנה (תקלה, קריסה, ביצועים או הצעה) — דיווח חדש |
| `otzaria://open/reports` | פותח את **חלון ניהול הדיווחים השמורים** (הגדרות › מערכת › דיווחים) — דיווחים שנשמרו ועדיין לא נשלחו. אינו טופס דיווח חדש; שימו לב: `report` ביחיד הוא הטופס, `reports` ברבים הוא הניהול |
| `otzaria://open/donate` | פותח את חלונית התרומה בנדרים+ (שם הקופה, מספר הקופה וכתובת הדף, עם העתקה). כינוי: `otzaria://open/nedarim`. הקישור פותח את החלונית עצמה תמיד, בלי בדיקת חיבור ובלי לפתוח דפדפן |
| `otzaria://open/tool/<tool-id>` | פותח כרטיסיית כלי בעיון לפי מזהה מלא — תומך גם בתוספים |
| `otzaria://open/plugin/<plugin-id>` | פותח כרטיסיית תוסף בעיון לפי מזהה התוסף |
| `otzaria://open/tab/<index>` | מעבר לטאב פתוח לפי מיקומו (0-based). אינו פותח טאב חדש; אם המיקום לא קיים — מתעלם. המיקום נפתר מול החלון הפעיל האחרון |
| `otzaria://open/tab/<index>?window=<id>` | כמו הקודם, בחלון [`AppWindowId`](../lib/core/windowing/app_window_id.dart) הנתון, אם הוא גלוי |
| `otzaria://open/tab?window=<id>&key=<id>` | מעבר לכרטיסיה חיה בחלון גלוי, גם אם היא שינתה את שמה או את מיקומה. נבנה אוטומטית ב-Jump List של שורת המשימות (Windows), קטגוריה לכל חלון גלוי. הקישור מפסיק לפעול אחרי סגירת הכרטיסיה או יציאה מהתוכנה |
| `otzaria://open/book/<id>` | פותח ספר טקסט רשמי לפי מזהה מסד הנתונים. |
| `otzaria://open/book/<id>?source=user` | פותח ספר טקסט אישי לפי מזהה מסד הנתונים. |
| `otzaria://open/book/<id>?source=db:<slug>` | פותח ספר ממסד ספרים מצורף (`<id>` = `book.id` באותו מסד, `<slug>` = מזהה המסד). ראו [personal_databases.md](personal_databases.md). |
| `otzaria://open/book/<id>?index=<n>` | פותח ספר רשמי בסעיף `n` (אינדקס לא שלילי). הוסף `source=user&` לפני `index` לספר אישי. |
| `otzaria://open/book/<id>?q=<text>` | פותח את הספר עם מחרוזת חיפוש להדגשה. ניתן לשלב עם `index`. |
| `otzaria://open/book/<id>?index=<n>&mark` | פותח את הספר בסעיף `n` ומדגיש את כל רקע המקטע בצהוב. |
| `otzaria://open/book/<id>?index=<n>&m=<text>` | פותח את הספר בסעיף `n` ומדגיש את הטקסט `text` בצהוב בתוך המקטע. |
| `otzaria://open/book/<id>?index=<n>&select` | פותח ספר טקסט בסעיף `n` ובוחר אותו כשהקורא מגיע אליו, כך שהמפרשים מתיישרים לפסקה. עובד גם בספר שכבר פתוח. בחירה דורשת אינדקס שקיים בספר. ניתן לשלב עם `mark`. |
| `otzaria://open/pdf/<id>` | פותח ספר PDF רשמי לפי מזהה מסד הנתונים. |
| `otzaria://open/pdf/<id>?source=user` | פותח ספר PDF אישי לפי מזהה מסד הנתונים. |
| `otzaria://open/pdf/<id>?index=<n>` | פותח PDF רשמי בעמוד `n` (מספר עמוד חיובי). הוסף `source=user&` לפני `index` לספר אישי. |
| `otzaria://window/new` | פותח חלון אוצריא חדש וריק (Windows בלבד; בפלטפורמות אחרות מתעלם). זו גם משימת "חלון חדש" ב-Jump List של שורת המשימות |

**דוגמאות:**

```text
otzaria://open/calendar
otzaria://open/shamor_zachor
otzaria://open/measurements
otzaria://open/measurements?category=%D7%90%D7%95%D7%A8%D7%9A&value=5&from=%D7%90%D7%A6%D7%91%D7%A2%D7%95%D7%AA&to=%D7%98%D7%A4%D7%97%D7%99%D7%9D
otzaria://open/aramaic_dictionary
otzaria://open/acronyms_dictionary
otzaria://open/acronyms_dictionary?q=%D7%A8%D7%A9%22%D7%99
otzaria://open/aramaic_dictionary?q=%D7%92%D7%91%D7%A8%D7%90
otzaria://open/aramaic_dictionary?q=%D7%90%D7%99%D7%A9&from=hebrew
otzaria://open/gematria?q=%D7%90%D7%9E%D7%AA
otzaria://open/gematria?q=26
otzaria://open/tikkun_korim
otzaria://open/biographies
otzaria://open/biographies?q=%D7%90%D7%95%D7%A0%D7%A7%D7%9C%D7%95%D7%A1
otzaria://open/report
otzaria://open/reports
otzaria://open/donate
otzaria://open/library
otzaria://open/history
otzaria://open/bookmarks
otzaria://open/settings
otzaria://open/detection
otzaria://open/detection?q=%D7%91%D7%A8%D7%90%D7%A9%D7%99%D7%AA
otzaria://open/inspection
otzaria://open/sdk
otzaria://open/daily_page
otzaria://open/settings/design
otzaria://open/settings/text
otzaria://open/settings/library
otzaria://open/settings/tools
otzaria://open/settings/shortcuts
otzaria://open/settings/system
otzaria://open/settings/about
otzaria://open/tool/builtin.gematria
otzaria://open/tool/com.example.myplugin
otzaria://open/plugin/com.example.myplugin
otzaria://open/book/1234
otzaria://open/book/1234?index=42
otzaria://open/book/1234?q=%D7%91%D7%A8%D7%90%D7%A9%D7%99%D7%AA
otzaria://open/book/1234?index=42&q=%D7%91%D7%A8%D7%90%D7%A9%D7%99%D7%AA
otzaria://open/book/1234?index=42&mark
otzaria://open/book/1234?index=42&select
otzaria://open/book/1234?index=42&m=%D7%91%D7%A8%D7%90%D7%A9%D7%99%D7%AA
otzaria://open/search?q=%D7%91%D7%A8%D7%90%D7%A9%D7%99%D7%AA
otzaria://open/search?q=%D7%91%D7%A8%D7%90%D7%A9%D7%99%D7%AA&mode=exact
otzaria://open/search?q=%D7%91%D7%A8%D7%90%D7%A9%D7%99%D7%AA&mode=fuzzy
otzaria://open/search?q=%D7%91%D7%A8%D7%90%D7%A9%D7%99%D7%AA&mode=smart
otzaria://open/pdf/120
otzaria://open/pdf/120?index=17
otzaria://open/detection?q=%D7%91%D7%A8%D7%90%D7%A9%D7%99%D7%AA
```

**הערות על קידוד:** טקסט בעברית ב‑`q=` ו-`m=` מומלץ לקודד URL‑encoded (UTF‑8). עם זאת, הראוטר סלחני: עברית גולמית לא-מקודדת עוברת כמו שהיא, ואחוזי-קידוד בקידוד ANSI ישן (Windows‑1255 / ISO‑8859‑8 / CP862 — כפי שמייצרים מאקרו/VBA ותיקים של Office, למשל `?q=%F9%EC%E5%ED`) מזוהים ומפוענחים אוטומטית. ערך `index` שלילי או לא מספרי מתעלם — הספר ייפתח בתחילתו. `q=` ריק מתעלם. `m=` ריק או רווחים בלבד מתעלם. לגבי `detection?q=` — חובה לספק ערך לא-ריק; קישור ללא `q=` מתעלם לחלוטין.

**`q=` בכלים:** נתמך בביוגרפיות, בראשי תיבות, במילון הארמי ובגימטריה — הכלים שמסכיהם יודעים לקבל טקסט (`ToolQuery.supportedToolIds`). בשאר הכלים הפרמטר מתעלם והכלי נפתח כרגיל. אותו פרמטר עובד גם בצורה המלאה, למשל `otzaria://open/tool/builtin.gematria?q=26`. כשהכלי כבר פתוח הכרטיסיה שלו ממוקדת והחיפוש מחליף את מה שהיה בשדה; כשהוא עוד נטען, החיפוש רץ בסוף הטעינה.

**הבדל בין `mark` ל-`m=`:**
- `?mark` — מדגיש את **כל רקע המקטע** בצהוב (הדגשת שורה שלמה).
- `?m=<text>` — מדגיש **טקסט ספציפי** בתוך המקטע בצהוב (הדגשת מילים בלבד).
- ניתן לשלב `mark` עם `q=` (חיפוש פעיל + הדגשת שורה).
- ניתן לשלב `m=` עם `q=` (חיפוש פעיל + הדגשת טקסט ספציפי).

**`tool/<id>` מול `plugin/<id>`:** שניהם מנותבים כיום לאותה פונקציה — `openToolTabById` — ופותחים כרטיסיית כלי במסך העיון. ההבחנה נשמרה לתאימות אחורה בלבד. כלי שכבר פתוח מקבל מיקוד במקום כרטיסיה נוספת. כלי מוסתר, תוסף מושבת או תוסף שדורש רשת במצב מנותק — מציגים `UiSnack.showError` עם הסיבה. כשמערכת התוספים עדיין נטענת הכרטיסיה נפתחת מיד ומציגה מחוון טעינה עד שהמצב ידוע.

**רגישות לאותיות גדולות/קטנות:** הסכמה, ה‑host, ושמות הפעולה (`calendar`, `library`, `book`, `tool`, `plugin`, וכד') כולם case‑insensitive — `OTZARIA://OPEN/CALENDAR` ו‑`otzaria://Open/Book/1234` תקפים בדיוק כמו הצורה הקטנה. הערכים (tool id, plugin id, מזהי ספרים, כתובות `url=`) נשמרים כפי שהם.

### `otzaria://plugin/install?url=...` — התקנת תוסף

קישור התקנת תוסף מהמאגר. תומך גם ב‑download URLs חיצוניים.

| פרמטר | תיאור |
|--------|--------|
| `url` (חובה) | כתובת ה‑download של חבילת ה‑`.otzplugin`. חייב להיות `http`/`https`. |
| `overwrite` (אופציונלי) | `true`/`1`/`yes`/`on` — דרוס תוסף קיים בלי לשאול. ברירת מחדל `false`. |

**דוגמה:**

```text
otzaria://plugin/install?url=https%3A%2F%2Fexample.com%2Fmyplugin.otzplugin&overwrite=true
```

לאחר קבלת הקישור, אוצריא יוזמת זרימת התקנה (כולל בקשת אישור הרשאות אם נחוץ).

### `otzaria://library/reindex` — רענון הספרייה ועדכון האינדקס

מיועד לתוכנה חיצונית שמעדכנת את קבצי הספרייה (הוספה/עדכון של ספרים) ומבקשת מאוצריא לקלוט את השינויים:

1. הקטלוג נטען מחדש מהדיסק (`RefreshLibrary`).
2. ריצת אינדוקס אחת (`RunIndexing`) בודקת אילו ספרים שכבר באינדקס השתנו (השוואת טביעות-אצבע).
3. באותה ריצה נוספים ספרים חדשים, וספרים שהשתנו מוחלפים, ובסופה commit ואיחוד אחד.

הקישור מפעיל את האינדוקס **גם כשההגדרה "עדכון אינדקס אוטומטי" כבויה** — הבקשה החיצונית נחשבת מפורשת. אין כאן מחיקת אינדקס מלאה: איפוס מלא נשאר פעולה ידנית בהגדרות › ספרייה.

```text
otzaria://library/reindex
```

הערה למחליפי `seforim.db`: החלפת קובץ ה-DB עצמו נתמכת רק כשאוצריא סגורה (הקובץ נעול בזמן ריצה). לאחר ההחלפה, הפעלת הקישור תפתח את אוצריא והאינדקס יעודכן מול ה-DB החדש.

### `otzaria://info/...` — שאילתת מידע (פלט JSON)

בשונה מכל שאר הכתובות, קישור `info` **אינו יעד ניווט** — הוא שאילתה. אוצריא אוספת דוח JSON ומציגה אותו בפופאפ קטן ומעוצב, בלי לפתוח טאב, בלי לעבור מסך ובלי לשנות שום מצב באפליקציה.

השימוש העיקרי: הדבקת הכתובת **בתוך התוכנה** — בשדה החיפוש של חלונית הספרייה או בחלונית "איתור מקורות" — ואז הפופאפ נפתח מיד. הכתובת עובדת גם מבחוץ (דפדפן, שורת פקודה); אז החלון מוצף לחזית והפופאפ מוצג בו.

> **הפעלת URI אינה מחזירה ערך — לעולם.** סכמת `otzaria://` היא חד-כיוונית: הדפדפן/ה-OS מפעילים את ה-exe ואין ערוץ חזרה — לא stdout, לא קוד יציאה, לא גוף תגובה. לכן תוכנה שרוצה **לשאוב** את הדוח לא יכולה לעשות זאת דרך הקישור; היא משתמשת בפקודת ה-CLI שלהלן. (מאותה סיבה `plugin/install` מדווח דרך `callback=` ולא בערך מוחזר.)

#### `otzaria info` — אותו דוח, כפלט CLI לתוכנות חיצוניות

פקודת headless שמדפיסה את ה-JSON הגולמי ל-stdout ויוצאת. אין חלון, אין splash, ואין מעבר דרך ה-mutex של מופע-יחיד — לכן היא עובדת גם כשאוצריא פתוחה, בלי לגעת בחלון שלה.

> הדילוג על החלון וה-splash מוגדר ב-`IsCliInvocation` שב-runner של **Windows** בלבד. בלינוקס הפקודה תעבוד ותדפיס את ה-JSON, אבל ה-splash כן יוצג.

הפקודה מזוהה גם כ-`--info` וכ-`/info`. הנרמול חייב להישאר זהה בשני הצדדים — `normalizeCliCommand` ב-[`lib/core/cli_command.dart`](../lib/core/cli_command.dart) מול `IsCliInvocation` ב-[`windows/runner/main.cpp`](../windows/runner/main.cpp); פער ביניהם מייצר מופע שני שדילג על המנעול ועולה כאפליקציה מלאה בלי חלון, ולכן [`test/core/cli_command_test.dart`](../test/core/cli_command_test.dart) קורא את קובץ ה-C++ ואוכף את השקילות.

```text
otzaria.exe info                     # דוח כללי מהיר
otzaria.exe info app                 # מקטע אחד
otzaria.exe info errors --limit=20
otzaria.exe info folders             # תיקיות אישיות + קובצי הספרים שבהן
otzaria.exe info folders --files=0   # ספירות בלבד, בלי רשימת קבצים
otzaria.exe info --compact           # שורה אחת, לצינור לתוך מפענח
otzaria.exe info --out=report.json   # מטען נקי לקובץ
otzaria.exe info --help
```

| דגל | משמעות |
|--------|--------|
| `--limit=<n>` | מספר רשומות השגיאה. **אין תקרה כאן** — בשונה מ-`?limit=` בכתובת ה-URI שנחסם ב-50, הקורא בשורת הפקודה מהימן ומקבל בדיוק מה שביקש |
| `--files=<n>` | מספר הקבצים לכל תיקייה אישית (ברירת מחדל 50; `0` = ספירות בלבד). גם כאן **אין תקרה**, בשונה מ-`?files=` שנחסם ב-500 |
| `--compact` | JSON בשורה אחת |
| `--out=<path>` | כתיבת ה-JSON לקובץ במקום ל-stdout |
| `-h`, `--help` | מסך עזרה |

| קוד יציאה | משמעות |
|--------|--------|
| `0` | הצלחה — ה-JSON ב-stdout (או בקובץ `--out`). גם `--help`, שמדפיס טקסט עזרה ולא JSON |
| `1` | האיסוף או הכתיבה לקובץ נכשלו — הסיבה ב-stderr |
| `64` | שגיאת שימוש (נושא/דגל לא מוכר, שני נושאים, `--limit`/`--out` לא חוקי) |

**stdout אינו נקי לחלוטין ב-Windows.** `irondash_engine_context_plugin.dll` מדפיס `P ATTACH` מ-`DllMain` בזמן טעינת התהליך — לפני שקוד Dart רץ בכלל, ולכן אין דרך לחסום זאת מתוך האפליקציה. בבניית debug מצטרפות אליו שורת ה-Dart VM service והבאנר של `flutter_inappwebview` (שניהם `kDebugMode` בלבד).

מה שכן מובטח: **שום דבר אינו מודפס אחרי ה-JSON.** לכן שתי דרכי קריאה אמינות:

```csharp
// א' — השורה האחרונה, עם --compact (ה-JSON תמיד שורה אחת)
var psi = new ProcessStartInfo("otzaria.exe", "info app --compact") {
  RedirectStandardOutput = true, UseShellExecute = false,
};
using var proc = Process.Start(psi);
var lines = proc.StandardOutput.ReadToEnd()
  .Split('\n', StringSplitOptions.RemoveEmptyEntries);
var json = lines[^1].Trim();

// ב' — מטען מובטח בקובץ (מומלץ לאוטומציה)
Process.Start(new ProcessStartInfo("otzaria.exe",
  $"info app --out=\"{path}\"") { UseShellExecute = false }).WaitForExit();
var json2 = File.ReadAllText(path);   // רק ה-JSON, בלי newline נגרר
```

`print` שנורה מתוך קוד האפליקציה *במהלך* האיסוף (למשל `debugPrint` בשירותים) מנותב ל-stderr דרך `ZoneSpecification`, כך שהוא אינו מזהם את ה-JSON. ב-release `debugPrint` ממילא מנוטרל ב-`main.dart`, ולכן ה-Zone היא הרשת שמכסה תלויות ואת מצב ה-debug.

הפלט זהה בדיוק לזה שבפופאפ — שני הערוצים קוראים ל-[`AppInfoService.collect`](../lib/core/info/app_info_service.dart), ורק מקור רשימת התוספים שונה (BLoC בממשק, `PluginRegistryRepository` ב-CLI).

**בחירת הנושא היא גם בקרת הביצועים:** `app`, `plugins` ו-`errors` אינם נוגעים בספרייה ומחזירים מיד. `library` טוען את קטלוג הספרייה מ-`seforim.db`, ולכן לוקח כמה שניות. `folders` אינו נוגע ב-DB כלל אך **סורק את הדיסק** — הוא עובר רקורסיבית על כל תיקייה אישית, ולכן משכו נגזר ממספר הקבצים שבהן. `all` אינו סורק תיקיות; כדי לקבל אותן יש לבקש `folders` במפורש. `--files=0` (או `?files=0`) חוסך את בניית רשימת הקבצים, אבל לא את המעבר עצמו — הספירות דורשות אותו.

**איך ה-CLI קורא את ההגדרות בזמן שאוצריא פתוחה:** Hive נועל את תיבת ההגדרות בלעדית לכל התהליך (`app_preferences.lock` לצד הקובץ), ולכן תהליך שני שינסה לפתוח אותה ייכשל. [`SettingsSnapshot`](../lib/core/info/settings_snapshot.dart) מעתיק את קובץ התיבה לתיקייה זמנית ופותח את **העותק**; ה-`Settings` שנבנה מעליו הוא קריאה-בלבד (`ReadOnlySettingsCache`, כל ה-setters הם no-op). התיבה החיה אינה נפתחת ואינה משתנה. אם אין תיבה או שהקריאה נכשלה — `Settings` מאותחל ריק, הדוח נופל לנתיבי ברירת המחדל, ו-`settingsLoaded: false` מסמן זאת.

שתי מלכודות באותו מנגנון: (א) `Hive.openBox` מחזיר תיבה פתוחה קיימת **לפי שם, בהתעלם מהנתיב** — ולכן `SettingsSnapshot.read` מסרב לפעול בתהליך שבו התיבה כבר פתוחה, אחרת היה קורא את התיבה החיה וסוגר אותה. (ב) העותק חייב להיסגר לפני מחיקת התיקייה הזמנית: תיבה פתוחה מחזיקה את הקובץ ב-Windows, המחיקה נכשלת, והעותק — שמכיל גם hash של סיסמת המצב המוגן ואישורי Google Calendar — היה נשאר ב-`%TEMP%`.

מכיוון שההגדרות אינן כתיבות בתהליך הזה, `AppPaths.getLibraryPath()` אינו יכול לשמור תיקון נתיב. לכן מקטע `library` גוזר את `databasePath` מנתיב הספרייה ה**מפוענח** ולא מ-`Settings` הגולמי — אחרת `path` ו-`databasePath` באותו JSON היו יכולים לסתור זה את זה.

הרישום ב-`main.cpp` הוא `IsCliInvocation`, שמדלג על ה-mutex ועל ה-splash ובונה את `FlutterWindow` עם `headless=true` כך שהחלון לא מוצג לעולם; `AttachConsole(ATTACH_PARENT_PROCESS)` בראש `wWinMain` הוא מה שמחבר את stdout לקורא.

| כתובת | תוצאה |
|--------|--------|
| `otzaria://info` | דוח כללי — תוכנה + ספרייה + תוספים + שגיאות |
| `otzaria://info/all` | זהה ל-`otzaria://info` |
| `otzaria://info/app` | מידע על התוכנה |
| `otzaria://info/library` | מידע על הספרייה |
| `otzaria://info/folders` | התיקיות שהוגדרו כספרים אישיים, וקובצי הספרים הנתמכים שקיימים בהן בפועל |
| `otzaria://info/plugins` | מידע על התוספים |
| `otzaria://info/errors` | השגיאות האחרונות מקובצי הלוג |
| `?limit=<n>` | מספר רשומות השגיאה — ברירת מחדל 5, תקרה 50; ערך לא חוקי → ברירת המחדל. מתקבל בכל נושא, אך משפיע רק על מקטע `errors` |
| `?files=<n>` | מספר הקבצים המפורטים **לכל תיקייה** — ברירת מחדל 50, תקרה 500. `0` הוא ערך תקף ומשמעו ספירות בלבד בלי רשימת קבצים; ערך שלילי או לא-מספרי → ברירת המחדל. מתקבל בכל נושא, אך משפיע רק על מקטע `folders` |

**Aliases לנושאים:** `software`/`version` → `app`, `books` → `library`, `folder`/`personal`/`personal_books`/`personal_folders`/`custom_folders` → `folders`, `plugin` → `plugins`, `error`/`log`/`logs` → `errors`. נושא לא מוכר או נתיב עמוק (`info/app/extra`) מוחזרים `null` ומתעלמים בשקט, כמו כל כתובת לא מוכרת.

**שדות השורש** (בכל דוח, בשני הערוצים): `topic`, `generatedAt` (UTC עם סיומת `Z`), ו-`settingsLoaded` — `false` מסמן שהגדרות המשתמש לא נקראו ולכן כל הנתיבים והספירות הם ברירות מחדל ולא המצב בפועל. **מקטע שאיסופו נכשל מוחזר כ-`{"error": "<סיבה>"}`** במקום שדותיו, ובפופאפ מוצג כשורת "שגיאה באיסוף" — כך כשל בחלק אחד אינו מבטל את שאר הדוח.

**מה כל מקטע מחזיר:**

| מקטע | שדות |
|--------|--------|
| `app` | `version`, `buildNumber`, `fullVersion` (`version+build` — הפורמט שבו נשמר `previousVersion`), `installedAt` + `installedAtSource`, `updatedAt`, `previousVersion`, `installType` (`portable`/`allUsers`/`perUser`), `accountType` (`administrator`/`standard`/`unknown`), `elevated`, `platform`, `operatingSystem`, `dataRootPath`, `name`, `packageName` |
| `library` | `version` (מ-`schema_meta.db_version`), `lastUpdatedAt`, `totalBooks`, `personalBooks`, `officialBooks`, `pdfBooks`, `path`, `indexPath`, `databasePath`, `databaseExists`, `databaseSizeBytes`, `freeSpaceBytes` (מקום פנוי בכונן הספרייה) |
| `folders` | `configuredCount`, `existingCount`, `totalFiles`, `totalSizeBytes`, `fileLimit`, `supportedExtensions[]`, `folders[]` |
| `plugins` | `webViewVersion` (WebView2 — Windows בלבד), `installedCount`, `enabledCount`, `installed[]` עם `id`, `name`, `version`, `enabled`, `source`, `installedAt`, `updatedAt` |
| `errors` | `totalEntries`, `returnedEntries`, `files[]`, `recent[]` |

`files[]` — `path` ו-`exists` תמיד; `sizeBytes`, `modifiedAt`, `entryCount` רק לקובץ קיים; `readError` רק כשקובץ קיים לא נקרא/נפענח (בלעדיו מכונה שקורסת הייתה מקבלת דוח שמצהיר "אין שגיאות"). `recent[]` — `source` ו-`title` תמיד; `timestamp`, `version`, `message`, `stack` (3 פריימים ראשונים) מושמטים כשאין להם ערך, ולא מוחזרים כ-`null`.

**מקטע `folders` — רשומה לכל תיקייה** ב-`folders[]`:

| שדה | משמעות |
|--------|--------|
| `path`, `name` | הנתיב כפי שהמשתמש הגדיר אותו, ושם התיקייה בלבד (זהו גם שם הקטגוריה בעץ) |
| `exists` | האם התיקייה קיימת בדיסק כרגע. `false` = כונן חיצוני מנותק או תיקייה שנמחקה, והספירות שלה אפסיות |
| `addToDatabase` | האם תוכן התיקייה נסרק לתוך `user_books.db` (מול קריאה ישירה מהקבצים) |
| `mergeIntoLibrary` | הערך **האפקטיבי** — חריגת התיקייה, ובהיעדרה ההגדרה הגלובלית. `mergeIntoLibrarySource` מבחין בין השניים (`folder`/`default`), כי `null` גולמי אינו ניתן לפענוח בלי ההגדרה |
| `hidden` | התיקייה מוסתרת מעץ הספרייה (הספרים נשארים ב-DB) |
| `addedAt` | מתי נוספה, UTC |
| `fileCount`, `sizeBytes` | ספירת קובצי הספרים ונפחם — **תמיד מלאות**, גם כש-`files[]` קוצץ |
| `filesByType` | ספירה לפי סיומת, ממוינת: `{"pdf": 20, "txt": 100}` |
| `files[]` | הקבצים עצמם (עד `files=`), ממוינים לפי נתיב: `path`, `name`, `fileType`, `sizeBytes`, `modifiedAt`. מושמט לגמרי כש-`files=0` |
| `filesTruncated` | `true` כשיש בתיקייה יותר קבצים משפורטו |
| `scanTruncated` | הסריקה נעצרה בתקרת הרשומות של התיקייה — הספירות חלקיות. מוחזר רק כשקרה |
| `scanError` | שגיאת מערכת קבצים ראשונה (הרשאות וכד'). תת-תיקייה שנחסמה אינה מבטלת את שאר הסריקה. מוחזר רק כשקרה |

**מה נחשב "קובץ ספר" כאן:** אותם כללים בדיוק של סורק הספרייה, ולא רשימת סיומות מקבילה — הסיומות נגזרות מ-[`kProductionBookFormats`](../lib/utils/file/document_format.dart) (מוחזרות ב-`supportedExtensions`), קבצים ותיקיות מוסתרים/מערכת מדולגים, ו-‎.xml‎/‎.wbk‎ נספרים רק אם **תוכנם** אכן מסמך Word. בלי ההצמדה הזו הדוח היה מבטיח ספרים שהסורק לעולם לא יקלוט.

כל חותמות הזמן ב-JSON הן UTC עם סיומת `Z`. הפופאפ ממיר אותן לשעון מקומי לתצוגה.

הפופאפ מציג את השדות המרכזיים בעברית; ה-JSON המלא זמין בכפתור "הצג JSON" ובכפתור ההעתקה שבראש הפופאפ.

**נתוני התוספים** נקראים מ-`PluginRegistryRepository` בשני הערוצים. בממשק, כשמערכת התוספים עדיין נטענת, הדוח פונה למרשם ישירות במקום לדווח `installedCount: 0` — כך הפופאפ וה-CLI לא מציגים מספרים שונים על אותה התקנה.

**מאיפה מגיעים תאריכי ההתקנה והעדכון:** [`AppInstallTimelineStore`](../lib/core/info/app_install_timeline.dart) נקרא ב-`main.dart` מיד לאחר `Settings.init`, רושם את תאריך ההתקנה בהפעלה הראשונה, ומעדכן `updatedAt` + `previousVersion` בכל שינוי גרסה. בהתקנות שקדמו למנגנון אין רישום, ולכן ב-Windows התאריך נגזר מזמן היצירה של תיקיית הנתונים ומסומן `installedAtSource: derived` (בפופאפ: "מוערך"). ב-Linux/macOS `st_ctime` אינו זמן יצירה, ולכן אין גזירה והתאריך נרשם בהפעלה הראשונה שראתה את המנגנון.

**מאיפה מגיע סוג החשבון:** [`SystemAccountProbe`](../lib/core/info/system_account_info.dart) מריץ תהליך חד-פעמי לפי דרישה (לא בעלייה): ב-Windows `whoami /groups /fo csv /nh` — קיום `S-1-5-32-544` מעיד על חשבון מנהל (גם ב-token מפוצל), ו-`S-1-16-12288`/`S-1-16-16384` מעידים על ריצה elevated. ב-POSIX `id -u` ו-`id -Gn` (`sudo`/`wheel`/`admin`).

**קובצי הלוג הנסרקים:** `<dataRoot>/logs/errors.txt` (פורמט הבלוקים של [`ErrorLogFile`](../lib/core/error_log_file.dart) — שגיאות Flutter, כשלי אינדוקס, כשלי WebView של תוספים) ו-`%TEMP%\otzaria_shutdown_errors.log` ב-Windows (שורה לרשומה). קובץ נעול או פגום מדולג בלי לבטל את שאר הדוח.

```text
otzaria://info
otzaria://info/app
otzaria://info/library
otzaria://info/folders
otzaria://info/folders?files=0
otzaria://info/folders?files=200
otzaria://info/plugins
otzaria://info/errors
otzaria://info/errors?limit=20
```

## איך משתמשים בקישור

### מהדפדפן

```html
<a href="otzaria://open/calendar">פתח לוח שנה</a>
```

הדפדפן יציע למשתמש לפתוח את אוצריא בפעם הראשונה ויזכור את ההסכמה לאחר מכן.

### משורת פקודה

```powershell
# Windows
Start-Process "otzaria://open/calendar"

# או דרך ShellExecute
explorer "otzaria://open/calendar"
```

```bash
# Linux
xdg-open "otzaria://open/calendar"

# macOS
open "otzaria://open/calendar"
```

### מקיצור דרך בדסקטופ (Windows)

יוצרים קובץ `.lnk` שה‑target שלו הוא:

```text
explorer.exe otzaria://open/calendar
```

או, לחלופין, קובץ `.url`:

```ini
[InternetShortcut]
URL=otzaria://open/calendar
```

### מאפליקציה אחרת

כל קוד שיכול לבצע "פתיחת URL במערכת ההפעלה" יעבוד. למשל:

```dart
// Flutter / Dart
await launchUrl(Uri.parse('otzaria://open/book/1234'));
```

```javascript
// Web
window.location.href = 'otzaria://open/calendar';
```

```csharp
// C# / .NET
System.Diagnostics.Process.Start(new ProcessStartInfo {
  FileName = "otzaria://open/calendar",
  UseShellExecute = true,
});
```

### ממגש מערכת / כפתור משולב

תשתית הקישורים זמינה — אם תרצה להוסיף קיצור דרך במגש המערכת או להטמיע כפתור באפליקציה אחרת, פשוט קרא ל‑`ShellExecute`/`launchUrl` עם הכתובת המתאימה. אין צורך בקוד מיוחד מצד אוצריא.

## איך זה עובד מאחורי הקלעים

הזרימה זהה בכל הפלטפורמות, עם הבדל אחד מרכזי בין אינסטנס יחיד לחדש:

```
            ┌──────────────────────┐
            │ Click otzaria://...  │
            └──────────┬───────────┘
                       ▼
        ┌──────────────────────────────┐
        │ OS מפעיל את אוצריא עם הארגומנט │
        └──────────────┬───────────────┘
                       ▼
            ┌──────────────────────┐
            │ אוצריא כבר רצה?      │
            └──────┬─────────┬─────┘
                  לא│        │כן
                    ▼        ▼
         ┌───────────┐   ┌────────────────────────────┐
         │ הפעלה רגילה│   │ הפרוסס המשני כותב          │
         │ + טיפול   │   │ pending_external_activations│
         │ בארגומנטים│   │ ויוצא מיד                  │
         └─────┬─────┘   └─────────────┬──────────────┘
               │                       ▼
               │       ┌─────────────────────────────────┐
               │       │ המופע הקיים זוהה את השינוי בקובץ │
               │       │ דרך file watcher                 │
               │       └─────────────┬───────────────────┘
               ▼                     ▼
         ┌────────────────────────────────────────────┐
         │ _handleExternalActivationUriString(uri)    │
         │   ↓                                        │
         │   ExternalUriRouter.parseUri               │
         │   → ExternalUriAction (sealed)             │
         └─────────────────┬──────────────────────────┘
                           ▼
                 ┌───────────────────┐
                 │ פעולה (ניווט/     │
                 │  פתיחת ספר/התקנה) │
                 └───────────────────┘
```

### Single‑instance ב‑Windows

ב‑[`windows/runner/main.cpp:104-121`](../windows/runner/main.cpp#L104-L121) משתמשים ב‑Mutex בשם `OtzariaAppSingleInstance`. אם המופע השני מזהה שהמופע הראשון כבר חי, הוא:

1. מוציא מהארגומנטים את ה‑URIs שמתחילים ב‑`otzaria:`.
2. מוסיף אותם לקובץ `%APPDATA%\otzaria\external_activations\pending_external_activations.jsonl` כשורות JSONL. התור בתיקייה ייעודית כי ניטור שורש הנתונים ב-Windows חוסם את ה-UI thread על כל כתיבה בו (#3590).
3. יוצא מיד עם `EXIT_SUCCESS`.

המופע הראשון מאזין לשינויים בקובץ דרך [`ExternalActivationQueue`](../lib/core/external_activation_queue.dart) ב־[`ExternalActivationService`](../lib/app_scope/external_activation_service.dart), שחי ברמת התהליך ומוסר את הקישור לחלון שנרשם אליו:

```dart
_watchSub = _watchDirectory(queueFile.parent).listen((event) {
  if (normalizedPath != normalizedQueuePath) return;
  unawaited(processPending());
});
```

הקובץ עובר rename ל‑`.processing` בזמן הקריאה — כך שלא נאבדים URIs אם המופע הראשון נסגר באמצע.

### פענוח URI

ראוטר יחיד — [`ExternalUriRouter`](../lib/core/external_uri_router.dart) — מנתב את כל הסכמות (`open` ו‑`plugin`) לאותו `sealed class ExternalUriAction`:

| variant | מאיפה | תוכן |
|---------|--------|------|
| `OpenLibraryAction()` | `otzaria://open/library` | חלונית הספרייה |
| `OpenScreenAction(Screen)` | `otzaria://open/search` | מסך עליון |
| `OpenToolAction(String toolId, {ToolQuery? query})` | `otzaria://open/calendar`, `/shamor_zachor`, `/measurements`, `/tikkun_korim`, `/biographies`, `/aramaic_dictionary`, `/acronyms_dictionary`, `/gematria`, `/notes`, `/tool/<id>`, ... | לשונית כלי; `query` מ-`q=`/`from=` לכלים שתומכים בו |
| `OpenPluginAction(String pluginId)` | `otzaria://open/plugin/<plugin-id>` | פתיחת תוסף ישירות (גם לא-מוצמד) |
| `SwitchToTabAction(int? index, {AppWindowId? window, String? key})` | `otzaria://open/tab/<index>`, `otzaria://open/tab?window=<id>&key=<id>` | מעבר לטאב פתוח לפי מיקום או מזהה חי (Jump List של Windows) |
| `OpenBookAction(int bookId, {bool isUserBook, int? index, String? searchQuery, bool markSection, String? markText, bool selectLine})` | `otzaria://open/book/<id>?source=user&index=<n>&q=<text>&mark&m=<text>` | ספר בעיון; `source=user` נדרש לספר אישי, וקישור ללא `source` נשאר רשמי לתאימות לאחור |
| `OpenSettingsTabAction({SettingsTab? tab, String? cardId})` | `otzaria://open/settings`, `/settings/design`, `/settings/library/attached-databases`, ... | פתיחת הגדרות, עם יעד אופציונלי ללשונית או לכרטיס קבוע |
| `OpenHistoryAction()` | `otzaria://open/history` | חלונית ההיסטוריה בפס הכותרת |
| `OpenBookmarksAction()` | `otzaria://open/bookmarks` | חלונית הסימניות בפס הכותרת |
| `RunSearchAction(String query, {SearchMode? mode, bool smart})` | `otzaria://open/search?q=<text>&mode=<advanced\|exact\|fuzzy\|smart>` | חיפוש מלא בלשונית חדשה, אופציונלית עם מצב חיפוש; `smart` פותח כרטיסיית חיפוש חכם |
| `RunDetectionAction(String query)` | `otzaria://open/detection?q=<text>`, `otzaria://open/detection` | פתיחת חלונית איתור מקורות (ריקה או עם טקסט) |
| `OpenInspectionAction()` | `otzaria://open/inspection` | מסך העיון (ספר אחרון) |
| `OpenSdkAction()` | `otzaria://open/sdk` | פתיחת דיאלוג ניהול תוספים |
| `OpenDailyPageAction()` | `otzaria://open/daily_page` | פתיחת ה-PDF של תלמוד בבלי בדף הנכון ליום |
| `OpenAppReportAction()` | `otzaria://open/report` | פתיחת טופס הדיווח על התוכנה |
| `OpenReportsManagementAction()` | `otzaria://open/reports` | פתיחת חלון ניהול הדיווחים השמורים |
| `OpenDonationAction()` | `otzaria://open/donate`, `/nedarim` | פתיחת חלונית התרומה בנדרים+ |
| `ShowInfoAction(InfoTopic topic, {int errorLimit, int fileLimit})` | `otzaria://info`, `otzaria://info/app`, `/library`, `/folders?files=<n>`, `/plugins`, `/errors?limit=<n>` | שאילתת מידע — אוסף דוח JSON ומציג בפופאפ, ללא ניווט |
| `InstallPluginAction(PluginStoreInstallRequest)` | `otzaria://plugin/install?url=...` | התקנת תוסף מהחנות |
| `InstallLocalPluginAction(String archivePath)` | `otzaria://plugin/install-local?path=<abs>` | התקנת תוסף מקובץ `.otzplugin` מקומי (לחיצה כפולה על קובץ משויך) |
| `OpenNewWindowAction()` | `otzaria://window/new` | פתיחת חלון חדש וריק |

לפענוח `plugin/install` הראוטר מעביר את ה‑URI ל‑[`PluginStoreLinkParser.parseUri`](../lib/plugins/services/plugin_store_link_parser.dart) (שמרנו אותו עצמאי כדי לא לשבור את הבדיקות הקיימות), ועוטף את התוצאה ב‑`InstallPluginAction`. אין יותר נפילה אחורה בין שני פרסרים — `ExternalUriRouter.parseUri` הוא נקודת הכניסה היחידה.

### דיספצ׳ר

ב‑[`main_window_screen.dart`](../lib/navigation/view/main_window_screen.dart) הפונקציה `_handleExternalActivationUriString`:

1. מנסה לפענח דרך `ExternalUriRouter.parseUri`. אם `null` — מתעלמת בשקט.
2. מציפה את החלון לפני־כל (`_bringWindowToFront`) ב‑Windows/Linux/macOS.
3. `_dispatchExternalUriAction` עם `switch` יחיד על ה‑sealed class:
   - **`OpenLibraryAction`** — `SidePanelsController.open(SidePanel.library)` של החלון, בלי להחליף מסך.
   - **`OpenScreenAction`** — שולח `NavigateToScreen` ל‑NavigationBloc.
   - **`OpenToolAction`** — קורא ל‑[`openToolTabById`](../lib/tools/open_tool_tab.dart), שפותח `ToolTab` דרך `OpenOrFocusTab` ומנווט ל‑`Screen.reading`. ה‑`dedupeKey` (`tool:<id>`) ממקד כרטיסיה קיימת במקום להכפיל. אין תור pending ואין retry — כשמערכת התוספים עדיין נטענת הכרטיסיה נפתחת אופטימיסטית ו‑`ToolTabScreen` מציג טעינה.
     `query` מופקד ב‑`ToolTab.queryInbox` ([`ToolQueryInbox`](../lib/tools/tool_query.dart)). כשהכלי כבר פתוח, `TabsBloc` מעביר את הבקשה מהטאב הנכנס לטאב (או לחלונית) הקיים לפני שהנכנס נזרק. מסך הכלי (`ToolQueryConsumer`) לוקח את הבקשה אחרי הפריים הראשון, או בסוף טעינת הנתונים, ובכל בקשה חדשה. הבקשה נלקחת פעם אחת ואינה נשמרת עם הטאב, כך שבנייה מחדש של המסך אינה מריצה אותה שוב.
   - **`OpenPluginAction`** — זהה ל‑`OpenToolAction`: `openToolTabById(pluginId)`. תוסף שלא נמצא, מושבת, מוסתר מהממשק או חסום במצב מנותק — מציג `UiSnack.showError` עם הסיבה המדויקת ([`lookupTool`](../lib/tools/tool_catalog_entry.dart)).
   - **`OpenToolsLauncherAction`** — פותח את פאנל הכלים דרך `ToolsLauncherController.instance.open()`, בלי לנווט.
   - **`OpenSettingsTabAction`** — שולח `NavigateToScreen(Screen.settings)`. אם `tab != null` — קורא ל‑`_settingsScreenController.openTab(tab)` לניווט לטאב הרצוי.
   - **`OpenHistoryAction`** / **`OpenBookmarksAction`** — `TitleBarFlyoutController.open` של החלון, עם `TitleBarFlyout.history` או `TitleBarFlyout.bookmarks`.
   - **`RunDetectionAction`** — [`runDetectionDeepLink`](../lib/find_ref/find_ref_deep_link.dart) ממלא את שדה האיתור, מפעיל חיפוש ופותח את `SidePanel.findRef`.
   - **`OpenBookAction`** — `await DataRepository.instance.library`, מחפש לפי `b.id`. אם נמצא — `openBook(context, book, index ?? 0, searchQuery ?? '', markSection: markSection, markText: markText)`. אם לא — `UiSnack.showError`.
   - **`RunSearchAction`** — יוצר `SearchingTab` חדש עם הקוורי, מוסיף ל‑`HistoryBloc` ול‑`TabsBloc`, ומנווט ל‑`Screen.search`. ה‑`UpdateSearchQuery` מופעל אוטומטית מ‑`TantivyFullTextSearch.initState` ברגע שהלשונית מוצגת.
   - **`OpenAppReportAction`** — `showAppReportDialog`, נדחה לפוסט‑פריים מאותה סיבה כמו `ShowInfoAction`. כל עוד טופס פתוח, קישור נוסף מתעלם.
   - **`OpenReportsManagementAction`** — `showReportsManagementDialog` (בלשונית הראשונה שיש בה דיווחים שמורים), נדחה לפוסט‑פריים כמו `OpenAppReportAction`; קישור נוסף בזמן שהחלון פתוח מתעלם.
   - **`OpenDonationAction`** — `showOfflineDonationDialog`, נדחה לפוסט‑פריים; קישור נוסף בזמן שהחלונית פתוחה מתעלם.
   - **`ShowInfoAction`** — `AppInfoService.collect` ואז `showAppInfoDialog`. אין ניווט ואין שינוי מצב. הדיאלוג נדחה לפוסט‑פריים ואינו מומתן: המתנה לסגירתו הייתה חוסמת את `ExternalActivationService.processPending` (שמתנקז רק בעקבות אירוע קובץ), ו‑URI שנכנס בזמן שהפופאפ פתוח לא היה מטופל.
   - **`InstallPluginAction`** — `InstallRemotePluginRequested` ל‑PluginSystemBloc (ללא ניווט).
   - **`InstallLocalPluginAction`** — `InstallPluginRequested(archivePath)` ל‑PluginSystemBloc. הדיאלוג נפתח אוטומטית דרך `BlocListener` כשמתקבל `PluginSystemInstallRequiresPermissions`.

## הוספת יעד חדש

נניח שרוצים להוסיף `otzaria://open/myfeature` שיבצע פעולה חדשה לגמרי.

### 1. הגדרת פעולה בראוטר

אם זו פעולה חדשה (לא מסך/כלי/ספר), צור variant חדש ב‑`sealed class ExternalUriAction`:

```dart
class OpenMyFeatureAction extends ExternalUriAction {
  const OpenMyFeatureAction();
}
```

ועדכן את `_parseOpen` ב‑[`lib/core/external_uri_router.dart`](../lib/core/external_uri_router.dart) להחזיר אותו:

```dart
if (firstLower == 'myfeature') {
  return const OpenMyFeatureAction();
}
```

אם זה כלי מובנה חדש — מספיק להוסיף alias ב‑`_toolAliases`:

```dart
'myalias': 'builtin.my_tool_id',
```

### 2. דיספצ׳ר

ב‑[`main_window_screen.dart`](../lib/navigation/view/main_window_screen.dart) ב‑`_dispatchExternalUriAction`, הוסף `case`:

```dart
case OpenMyFeatureAction():
  // לוגיקת הפתיחה כאן
  return true;
```

הקומפיילר אוכף exhaustive matching על ה‑`sealed class`, אז אם תשכח להוסיף — תקבל שגיאת קומפילציה.

### 3. בדיקות

הוסף ב‑[`test/core/external_uri_router_test.dart`](../test/core/external_uri_router_test.dart) מקרי בדיקה — כתובת תקינה, כתובות שאמורות להידחות, ובדיקת case‑insensitivity.

### 4. עדכון תיעוד

הוסף שורה לטבלת ה‑"כתובות נתמכות" במסמך זה.

## אבטחה ושיקולי שימוש

- **אין התקנה אוטומטית של תוספים ללא אישור משתמש.** גם עם `overwrite=true`, המשתמש רואה את שמות הקבצים והרשאות התוסף לפני ההתקנה בפועל.
- **`plugin/install` (הורדה מרשת)** מקבל רק `url=` בסכמת `http`/`https` — `file://` וכל סכמה אחרת נדחות בכוונה.
- **`plugin/install-local` ואסימון אמון:** אם ליד הארכיון יש `<archive>.otztrust` (אסימון חתום של החנות, ראו `PluginTrustToken`), ההתקנה קוראת אותו, ובסיום התקנה מוצלחת מסמנת לפיו את התוסף כמאומת או כבעל תוכן תורני מבינה מלאכותית. האסימון חייב להעיד על אותו מזהה, אותה גרסה ואותו SHA-256 של הארכיון שהותקן, כך ש-ZIP אחר באותו מזהה אינו מסומן. כלי העדכון הלא-מקוון כותב את הקובץ רק ליד ארכיון שהאסימון מעיד עליו. אסימון חסר, פגום, ישן או של ארכיון אחר נבלע בשקט, וההתקנה ממשיכה.
- **`plugin/install-local` (קובץ מקומי)** מקבל `path=` שחייב להיות **נתיב מוחלט**, להסתיים ב‑`.otzplugin`, ואינו נתיב UNC/התקן (`\\server\share`, `\\.\`, `\\?\`, `//host`). מאחר שקישור `otzaria://` ניתן להפעלה מדף אינטרנט, החסימה מונעת קריאת קובץ שרירותי מהדיסק, שימוש בנתיב יחסי בלתי-צפוי (הנפתר מול תיקיית העבודה), ודליפת אישורי SMB בעצם הגישה לנתיב.
- **`otzaria://info` אינו ערוץ יציאה.** הדוח נאסף ומוצג בפופאפ מקומי בלבד — הוא אינו נשלח לשום מקום, ו-`_parseInfo` קורא רק `limit=` ו-`files=` (בשונה מ-`plugin/install`, אין כאן `callback=`/`token=`). דף אינטרנט יכול לפתוח את הפופאפ אבל לא לקרוא את תוכנו; ההוצאה היחידה היא העתקה שהמשתמש יוזם בעצמו. הפעולה היא קריאה בלבד ואינה משנה שום מצב באפליקציה.
- **מקטע `folders` סורק את הדיסק, ולכן הוא היחיד ש-URI חיצוני יכול לגרום לו לעבוד קשה.** התיקיות הן אלו שהמשתמש הגדיר בלבד — אין כאן פרמטר נתיב שדף אינטרנט יכול לכוון לתיקייה שרירותית — והסריקה עצמה מוגבלת: עומק (`maxDepth`) חוסם לולאות junction, ותקרת רשומות לתיקייה (`maxEntriesPerFolder`) חוסמת תיקייה חריגה ומסמנת `scanTruncated`. `files=` נחסם ב-500 כדי שדף לא יבנה פופאפ ענק. הפעולה נשארת קריאה בלבד: אין כאן `stat`+פתיחה של תוכן קובץ, למעט חלון הכותרת של ‎.xml‎/‎.wbk‎ שנדרש כדי לא לספור קובצי הגדרות כספרים. **`--out=` של ה-CLI כן כותב לקובץ — אבל הוא אינו נגיש מכתובת `otzaria://`:** שני הפרסרים בודקים רק את הארגומנט הראשון, ובהפעלת URI הוא תמיד מתחיל ב-`otzaria:`, כך שאין כאן primitive של כתיבת קובץ שרירותי מהרשת.
- **`otzaria://info` הוא הקישור הראשון שמריץ תהליך** (`whoami`/`id` לזיהוי סוג החשבון). שמות ההרצה מוסמכים לנתיב מוחלט — `%SystemRoot%\System32\whoami.exe` ו-`/usr/bin/id` — כי `Process.run` עם שם לא מוסמך מחפש קודם בתיקיית ה-exe וב-CWD, ובהתקנה פר-משתמש התיקייה כתיבה למשתמש. כמו כן פופאפ מידע אחד פתוח חוסם פתיחת נוספים, כדי שדף לא יערים עשרות פופאפים.
- **קישור ל‑URL לא קיים** (למשל `otzaria://open/banana`) פשוט מוחזר `null` ואוצריא מתעלמת בשקט. אין הודעת שגיאה — זה עיצובית מכוון, כדי לא להפחיד משתמשים שלחצו על קישור עתידי.
- **קישור לספר עם ID לא קיים** מציג `UiSnack.showError` בעברית. זאת בכוונה כדי שהמשתמש יבין שהקישור לא תקף בספרייה שלו.

## קבצים מרכזיים

| קובץ | תפקיד |
|--------|--------|
| [`lib/core/external_uri_router.dart`](../lib/core/external_uri_router.dart) | ראוטר אחיד + sealed `ExternalUriAction` (כולל `OpenTool`/`OpenLibrary`/`OpenScreen`/`OpenSettingsTab`/`OpenHistory`/`OpenBookmarks`/`OpenBook`/`InstallPlugin`) |
| [`lib/plugins/services/plugin_store_link_parser.dart`](../lib/plugins/services/plugin_store_link_parser.dart) | פענוח פנימי של `plugin/install` (משמש את הראוטר) |
| [`lib/core/info/info_topic.dart`](../lib/core/info/info_topic.dart) | `InfoTopic` — נושאי `otzaria://info/<topic>`, ה‑aliases והפריסה של `all` |
| [`lib/core/info/app_info_service.dart`](../lib/core/info/app_info_service.dart) | `AppInfoService` — איסוף דוח המידע (`AppInfoReport`), מקטע‑מקטע ועמיד לכשלים |
| [`lib/core/info/personal_folders_info.dart`](../lib/core/info/personal_folders_info.dart) | `PersonalFoldersInfo` — מקטע `folders`: קריאת התיקיות מההגדרות וסריקת קובצי הספרים שבהן |
| [`lib/core/info/app_install_timeline.dart`](../lib/core/info/app_install_timeline.dart) | רישום/קריאה של תאריך ההתקנה, תאריך העדכון והגרסה הקודמת |
| [`lib/core/info/system_account_info.dart`](../lib/core/info/system_account_info.dart) | זיהוי סוג חשבון המשתמש (מנהל/רגיל) וריצה elevated |
| [`lib/core/info/error_log_reader.dart`](../lib/core/info/error_log_reader.dart) | קריאה ופענוח של קובצי הלוג לרשומות השגיאה האחרונות |
| [`lib/core/info/app_info_cli.dart`](../lib/core/info/app_info_cli.dart) | `otzaria info` — פקודת headless שמדפיסה את הדוח כ-JSON ל-stdout |
| [`lib/core/cli_command.dart`](../lib/core/cli_command.dart) | `normalizeCliCommand` — נרמול שם פקודת CLI, חייב להישאר זהה ל-`IsCliInvocation` |
| [`lib/core/info/settings_snapshot.dart`](../lib/core/info/settings_snapshot.dart) | קריאת הגדרות המשתמש מתצלום, בלי להתנגש במנעול Hive של המופע הגרפי |
| [`lib/core/info/view/app_info_dialog.dart`](../lib/core/info/view/app_info_dialog.dart) | הפופאפ המעוצב + `showAppInfoDialog` |
| [`lib/core/info/view/info_section_fields.dart`](../lib/core/info/view/info_section_fields.dart) | תוויות השדות בעברית, סדר התצוגה ועיצוב הערכים |
| [`lib/plugins/services/plugin_protocol_registration_service.dart`](../lib/plugins/services/plugin_protocol_registration_service.dart) | רישום דינמי של סכמת `otzaria://` ב‑Windows ובלינוקס בזמן ריצה |
| [`lib/core/external_activation_queue.dart`](../lib/core/external_activation_queue.dart) | תור JSONL להעברת URIs בין מופעים |
| [`lib/core/external_activation_channel.dart`](../lib/core/external_activation_channel.dart) | ערוץ פלטפורמה ל‑URIs שמגיעים בזמן ריצה (Android/iOS) |
| [`lib/navigation/view/main_window_screen.dart`](../lib/navigation/view/main_window_screen.dart) | מאזין, פענוח ודיספצ׳ר (ראה `_handleExternalActivationUriString` ו‑`_dispatchExternalUriAction`) |
| [`lib/settings/view/settings_screen.dart`](../lib/settings/view/settings_screen.dart) | מגדיר `SettingsTab` enum ו‑`SettingsScreenController` לניווט לטאב |
| [`lib/navigation/side_panels/side_panels_controller.dart`](../lib/navigation/side_panels/side_panels_controller.dart) | `SidePanelsController` — חלוניות הצד של החלון (ספרייה, איתור, חיפוש, כלים, הרחבות) |
| [`lib/navigation/title_bar_flyout/title_bar_flyout_controller.dart`](../lib/navigation/title_bar_flyout/title_bar_flyout_controller.dart) | `TitleBarFlyoutController` — ההיסטוריה, הסימניות ושולחנות העבודה בפס הכותרת |
| [`lib/tools/open_tool_tab.dart`](../lib/tools/open_tool_tab.dart) | `openToolTab` / `openToolTabById` — פתיחת כרטיסיית כלי בעיון |
| [`lib/tools/tool_catalog_entry.dart`](../lib/tools/tool_catalog_entry.dart) | `buildToolCatalog` / `lookupTool` — קטלוג הכלים וסיבות אי-זמינות |
| [`lib/tools/tool_query.dart`](../lib/tools/tool_query.dart) | `ToolQuery` / `ToolQueryInbox` / `ToolQueryConsumer` — העברת `q=` למסך הכלי |
| [`lib/app_report/view/app_report_dialog.dart`](../lib/app_report/view/app_report_dialog.dart) | `showAppReportDialog` — טופס הדיווח על התוכנה |
| [`lib/settings/dialogs/reports_management_dialog.dart`](../lib/settings/dialogs/reports_management_dialog.dart) | `showReportsManagementDialog` — ניהול הדיווחים השמורים |
| [`lib/settings/dialogs/offline_donation_dialog.dart`](../lib/settings/dialogs/offline_donation_dialog.dart) | `showOfflineDonationDialog` — חלונית התרומה בנדרים+ |
| [`windows/runner/main.cpp`](../windows/runner/main.cpp) | זיהוי single‑instance + העברת ארגומנטים לתור (לא רישום); `IsCliInvocation` מזהה `pack-plugin` ו‑`info` ומריץ אותם headless |
| [`test/core/external_uri_router_test.dart`](../test/core/external_uri_router_test.dart) | בדיקות הראוטר האחיד |
| [`test/tools/tool_query_test.dart`](../test/tools/tool_query_test.dart) | החלת `q=` במסכי הכלים — לפני הבנייה, בזמן הטעינה ובכלי שכבר מוצג |
| [`test/core/info/`](../test/core/info/) | בדיקות נושאי המידע, ציר הזמן, זיהוי החשבון, פענוח הלוג, חוזה ה-JSON, ה-CLI והפופאפ |
| [`test/core/cli_command_test.dart`](../test/core/cli_command_test.dart) | אכיפת שקילות הנרמול מול `IsCliInvocation` ב-`main.cpp` |
| [`test/plugins/services/plugin_store_link_parser_test.dart`](../test/plugins/services/plugin_store_link_parser_test.dart) | בדיקות פרסר התקנת תוסף |
