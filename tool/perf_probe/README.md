# מדידות ביצועים שחזוריות

לתרחיש WebView ייעודי בחמש מערכות, כולל הסתרה, חידוש, כמה מופעים ורקע,
ראו [WEBVIEW_RESOURCE_PROBE.md](WEBVIEW_RESOURCE_PROBE.md). הוא נפרד מתרחיש
האפליקציה הכללי המתואר כאן ומסמן במפורש מדדים שאינם זמינים.

למדידת החימום המוקדם של WebView ב־Android, ראו את
[התרחיש הייעודי בהמשך](#android--חימום-מוקדם-ועלייה-במסלול-האפליקציה).

ב־Windows הפקודה היא `run_perf_probe.ps1`, וב־Linux וב־macOS היא
`run_perf_probe_posix.py`. כל אחת בונה את יעד המדידה הנבחר פעם אחת,
מכינה ספרייה סינתטית בתהליך נפרד, ומריצה את האפליקציה בתהליכים חדשים עם
נתונים מבודדים. הקוד נמצא ביעד הבדיקה בלבד: אין טיימרים, דוגמים או איסוף
נוספים בבינארי הרגיל של משתמשי האפליקציה.

## בחירת מנגנון הפריימים של המדידה

ברירת המחדל נשארת `integration`. אפשר לבחור `framework` עבור
`pdf-reader` או `pdf-book-view`: היעד
`tool/perf_probe/framework_pdf_probe.dart` יוצר `WidgetsFlutterBinding`
רגיל ו־`LiveWidgetController` ציבורי, ומפעיל את אותו `app.main`, אותו
fixture ואותו קוד תרחיש שב־`integration_test/support/perf_resource_workload.dart`.
הקורא, תצוגת הספר, תנאי המוכנות וסגירת המשאבים משותפים לשני היעדים.

| מצב | binding | dispatcher | זהות תזמון בדוח |
|---|---|---|---|
| `integration` | `IntegrationTestWidgetsFlutterBinding` | `TestPlatformDispatcher` | `fullyLive` |
| `framework` | `WidgetsFlutterBinding` | dispatcher מקורי של המנוע | `frameworkRequested` |

`frameworkRequested` הוא תיאור של תזמון Flutter הרגיל, ולא ערך נוסף
ב־enum של test binding. אין override של scheduler ואין מעבר זמני למדיניות
אחרת. `LiveWidgetController` מבקש פריימים מפורשים רק בגבולות פעולה שדורשים
אימות UI; חלון התצפית לאחר סגירת הקורא אינו מבקש פריימים. אנימציות,
בקשות האפליקציה ואירועי מערכת נשארים פעילים ונמדדים. אין דרישה לאפס פריימים,
ל־CPU אפסי או לאיפוס כל מוני הזיכרון.

לפני שלבי PDF הנמדדים, היעד הרגיל מוודא שה־binding הוא בדיוק
`WidgetsFlutterBinding` ושה־dispatcher אינו dispatcher של בדיקות.
הוא גם ממתין לבקשת פריים מאוחרת מתוך Timer, דרך
`SchedulerBinding.scheduleFrame` ועד callback של סוף הפריים. זו בדיקת
תפקוד של המסלול המקורי, לא מקור לפריימים בחלון ההמתנה. הראיה נכתבת פעם
אחת לכל הפעלה נמדדת ב־`notes`, ברשומה ששמה `framework.scheduler_contract`; ה־host guard
דוחה ראיה חסרה, כפולה, עם זהות שגויה או עם זמן סיום שקדם לבקשה.

חמשת השדות `bindingMode`, `bindingClass`, `framePolicy`,
`platformDispatcher` ו־`probeTarget` נשמרים ב־settings של ההשוואה.
שם היעד ומצבו נשמרים גם ב־manifest ובהשלמה האטומית שנכתבת רק אחרי סגירת
ה־journal. ה־runner דורש התאמה ליעד שבנה. דוחות משני bindings שונים,
או דוחות ישנים שחסרים בהם השדות, אינם זוג baseline/candidate תואם.

```bash
python3 -B tool/perf_probe/run_perf_probe_posix.py \
  --binding-mode framework --scenario-set pdf-reader --mode profile \
  --cache-state cold --warmup 0 --repetitions 1 --launches 1 \
  --output /tmp/otzaria-perf/framework-reader
```

```powershell
pwsh -File tool/perf_probe/run_perf_probe.ps1 `
  -BindingMode framework -ScenarioSet pdf-book-view -Mode profile `
  -CacheState cold -Warmup 0 -Repetitions 1 -Launches 1 `
  -OutputDirectory C:\perf\framework-book
```

אפשר לבחור גם `release` באותם runners. ההפעלה וההשלמה אינן דורשות VM
service או `flutter drive`; מדדי Dart heap במצב release נשארים `null`
עם הסבר שהם אינם זמינים. הזיהוי הנפרד של build mode נשמר. בחירה ב־
`framework` עם תרחיש `all` או עם יעד legacy נדחית במפורש.

ה־CI מפעיל profile של reader ושל book-view ב־Windows עם `framework`,
וכן ריצת reader אחת ב־Linux וב־macOS. `integration` נשאר זמין להרצה
יזומה כאשר צריך לבדוק את השפעת סביבת הבדיקה. ה־guard שומר על דרישות מוכנות, מקור נקי, hash של ה־PDF,
תקציב תמונות וכיסוי CPU/RSS בזמן התצפית. הרצה ירוקה נדרשת עבור כל יעד
ממשי; חוזי הקלט לבדם אינם מוכיחים שהבינארי הופעל. גם במצב הרגיל זו אפליקציה
עם מכשור מדידה, ולא טענה לאפס overhead או תוצאה של הפצת release.

## הרצה ב־Linux וב־macOS

ה־runner משתמש באותו `PerfFixture`, `PerfRecorder` ומנתח protocol 2 של
Windows. דרושים Python 3.11 ומעלה ב־Linux או 3.13 ומעלה ב־macOS, Git,
Flutter הנעול, תלויות הבנייה הרגילות וסביבת desktop פעילה. ב־Linux דרושים
גם runtime ה־WPE שהאפליקציה משתמשת בו ו־X11 או Wayland. ב־CI משתמשים
בתשתית Xvfb/DBus/Openbox הקיימת; ב־macOS משתמשים ב־desktop session של ה־runner.
אין לפתוח מופע נוסף של אוצריא בזמן המדידה.

```bash
python3 -B tool/perf_probe/run_perf_probe_posix.py \
  --mode profile --scenario-set pdf-reader --cache-state cold \
  --pdf-case /tmp/pdf-cases/vector-1000.json \
  --warmup 1 --repetitions 5 --launches 3 \
  --output /tmp/otzaria-perf/baseline-cold

# באותו מחשב וב־checkout נקי של הקומיט המועמד, עם אותו קלט ותנאים:
python3 -B tool/perf_probe/run_perf_probe_posix.py \
  --mode profile --scenario-set pdf-reader --cache-state cold \
  --pdf-case /tmp/pdf-cases/vector-1000.json \
  --warmup 1 --repetitions 5 --launches 3 \
  --output /tmp/otzaria-perf/candidate-cold \
  --baseline /tmp/otzaria-perf/baseline-cold
```

להשוואת warm יש להריץ את שני הצדדים עם `--cache-state warm` ותיקיות פלט
חדשות. `--mode release` בונה ומפעיל את אותו היעד ללא תלות ב־VM service;
Dart heap נשאר חסר במצב זה. `--scenario-set` תומך ב־`all`, `pdf-reader`
ו־`pdf-book-view` כאשר התרחיש קיים בגרסת האפליקציה הנמדדת; ברירת המחדל
של runner זה היא `pdf-reader`. `--pdf-case` מקבל את אותו JSON המתועד בהמשך;
ללא קובץ נשמרת תצורת 600 העמודים. ההכנה והפעלת החימום של warm נשמרות
בתיקיות נפרדות ואינן נכנסות לדגימות. סגירה, timeout, כשל native או דוח
חסר משאירים פלט חלקי ומחזירים קוד יציאה שאינו אפס.

דוגם ה־POSIX קורא כל 500ms את **תהליך האפליקציה שנוצר בידי ה־runner בלבד**.
זהות הדגימה כוללת PID וזמן יצירה מונוטוני. ה־manifest שומר
`sampling.scope=owned-root-process-only`; עמודות `tree*` בדוח הקיים מסכמות
כאן את התהליך הזה בלבד, ואינן מייצגות את כל צאצאי WebView או את כל צריכת
האפליקציה. `private commit`, handles, GPU ונתוני הצאצאים נשארים חסרים.
אין המרה של RSS, `RssAnon` או `phys_footprint` ל־private commit.

ב־Linux המקור הוא [`/proc/<pid>/stat`](https://man7.org/linux/man-pages/man5/proc_pid_stat.5.html):
זמן user+system מחולק ב־`SC_CLK_TCK`, וה־RSS הוא מונה עמודים מקורב כפול
גודל העמוד. ב־macOS המקור הוא `proc_pid_rusage(RUSAGE_INFO_V0)`;
[מימוש XNU](https://github.com/apple-oss-distributions/xnu/blob/f6217f891ac0bb64f3d375211650a4c1ff8ca1ea/osfmk/kern/task.c#L6807-L6812)
מחזיר זמן CPU ביחידות Mach, ולכן ממירים באמצעות `mach_timebase_info`
ולא מניחים שיחידה שווה ננו־שנייה. יחידות ומקור נשמרים ב־manifest.

ה־runner משאיר את תהליך הבן במצב waitable עד עצירת קבוצת התהליכים שהוא
יצר, ורק אחר כך אוסף את קוד היציאה. הוא אינו מסיים תהליכים לפי שם, ו־PID
אינו יכול לשמש קבוצה חדשה במהלך הניקוי. `--timeout-seconds` מגביל הפעלה
בודדת ו־`--build-timeout-seconds` מגביל בנייה/התקנת תלויות; שניהם אינם ספי
ביצועים. סיכום `git status` ו־diff נשמר לפני הבנייה, אחריה ולאחר ההרצות.
עץ שהיה מלוכלך באחת הנקודות נשאר לא כשיר להשוואה גם אם נוקה אחר כך.

ב־CI, ה־jobs הקיימים `installed_plugin_probe_linux.yml` ו־`webview_apple_smoke.yml`
מריצים גם פתיחת PDF בן 600 עמודים ב־profile, הפעלה קרה אחת וחזרה אחת ללא
חימום. נשמרים דוח, נקודות המוכנות, דגימות CPU/RSS, פריימים ותצפיות תקציב
התמונות והשהייה לאחר סגירה. ה־validator מחייב את הפעולות, זהות הקלט ומקור
קוד נקי; הוא אינו קובע סף לזמני תגובה. קובצי הפלט וכלי ה־CI נכתבים מחוץ
לעץ המקור, והדוח אינו מחריג שינויים בקוד. הרצת smoke אחת מאמתת את כלי
המדידה; היא אינה השוואת לפני/אחרי או מדגם ביצועים מייצג.

## הרצה ב-Windows

דרושים PowerShell 7.4 ומעלה, Git, Flutter בגרסה הנעולה ב-CI, ותלויות הבנייה
הרגילות של האפליקציה ל-Windows x64. סגור מופע קיים של אוצריא לפני ההרצה,
בגלל מנגנון single-instance של הבינארי. אין צורך בספרייה מותקנת.

```powershell
# מתוך שורש המאגר; הנתיב לפלט חייב להיות חדש.
pwsh -File tool/perf_probe/run_perf_probe.ps1 `
  -Mode profile -CacheState cold -Warmup 1 -Repetitions 5 -Launches 3 `
  -OutputDirectory C:\perf\baseline-cold

pwsh -File tool/perf_probe/run_perf_probe.ps1 `
  -Mode profile -CacheState warm -Warmup 1 -Repetitions 5 -Launches 3 `
  -OutputDirectory C:\perf\baseline-warm
```

ברירת המחדל היא `profile`, חימום אחד, חמש חזרות לכל פעולה ושלוש הפעלות
נמדדות של התהליך. `-Launches` קובע גם את מספר דגימות העלייה; מספר דגימות
הפעולות גדול יותר. כל חימום מתועד אך אינו נכנס לאחוזוני המדידה.
פלט ברירת המחדל נשמר בתיקייה ייחודית תחת `build/perf_probe`.
`-TimeoutSeconds` מגביל כל הפעלה (ברירת מחדל: 1,200 שניות); כשל או timeout
שומרים פלט חלקי ומחזירים קוד יציאה שאינו אפס. אין סף ביצועים שמעביר או
מכשיל הרצה.

| אפשרות | משמעות |
|---|---|
| `-Mode debug` | אבחון פונקציונלי; אין להשוות את זמניו ל-profile/release |
| `-Mode profile` | מסלול המדידות הרגיל; Dart heap זמין רק אם VM service זמין בפועל |
| `-Mode release` | יעד המדידה הנבחר נבנה ב-release ומופעל ישירות; אין תלות ב-flutter drive או ב-VM service |
| `-BindingMode framework` | תזמון Flutter רגיל עם תרחיש `pdf-reader` או `pdf-book-view`; ברירת המחדל היא `integration` |
| `-CacheState cold` | שורש נתוני אפליקציה חדש לכל הפעלה, עם fixture מוכן וללא אינדקס קודם |
| `-CacheState warm` | הכנת fixture, הפעלה מלאה שאינה נספרת, ואז הפעלות חדשות על אותם נתונים ואינדקס |
| `-ScenarioSet pdf-book-view` | תצוגת ספר עם שער, קפיצות, תמונה ממוזערת גלויה, שלושה זוגות דפדוף קדימה–אחורה וסגירה; נדרשים לפחות 5 עמודים |
| `-ScenarioSet pdf-reader` | עליית אפליקציה ולאחריה רק פתיחת קורא PDF, קפיצות, זום וסגירה; ברירת המחדל `all` מריצה את כל הפעולות |
| `-PdfCase` | קובץ JSON שמגדיר PDF סינתטי או קלט חיצוני מזוהה ב־SHA-256 ואת יעדי הניווט; ללא פרמטר נשארת תצורת 600 העמודים |
| `-HardwareId` | מזהה קבוע לבעל מחשב שמנהל מדידות; כברירת מחדל נגזר fingerprint מקומי יציב |

**Cold אינו disk-cold.** הכנת הקלט עצמה קוראת וכותבת לדיסק. הכלי אינו מרוקן
מטמון מערכת הפעלה, אינו משנה power plan ואינו מדמה אתחול מחשב. Warm מתייחס
לנתונים ולמטמוני הדיסק הקיימים; כל הפעלה מקבלת Dart VM ותהליך חדשים.

הספרייה כוללת שלושה ספרים סינתטיים עם 128, 4,096 ו-65,536 שורות, שאילתת
חיפוש קבועה, תוסף HTML מקומי שאינו מבצע בקשות רשת ו-PDF וקטורי קבוע בן
600 עמודים בארבעה גדלים מתחלפים, כולל רוחב ואורך. ה-PDF נוצר באותו writer
של כלי מדידת ההדפסה, בתהליך ההכנה ומחוץ לחלון המדידה. SHA-256 של קובצי הקלט
נשמר ב-fixture marker ובמטא-נתונים. שינוי בקלט, ניסיון להשתמש בתיקייה קיימת
ללא marker, או ניסיון לערבב את תיקיית הפלט עם תיקיית הנתונים מכשילים את
ההרצה. אינדקס, הגדרות, הערות, טאבים וגיבויים מופנים לשורש המבודד. מצב
offline מופעל, עדכונים וסנכרון אוטומטיים כבויים ו-Sentry DSN ריק.

### בחירת קלט PDF ופעולות

`-PdfCase` מאפשר להריץ את אותו קורא על גדלים וקבצים שונים בלי לערוך את
קוד הבדיקה. קובץ התצורה הבא יוצר 1,000 עמודים וקטוריים בארבעה גדלים
מתחלפים, ופותח בעמוד הראשון, קופץ ל־750 ואחר כך ל־100 ומגדיל פי שניים
סביב מרכז עמוד 100:

```json
{
  "schemaVersion": 1,
  "source": {
    "kind": "generated",
    "pageCount": 1000,
    "mixedPageSizes": true
  }
}
```

```powershell
pwsh -File tool/perf_probe/run_perf_probe.ps1 `
  -Mode profile -ScenarioSet pdf-reader -CacheState cold `
  -PdfCase C:\perf\cases\vector-1000.json `
  -Warmup 1 -Repetitions 5 -Launches 3 `
  -OutputDirectory C:\perf\baseline-vector-1000
```

`pageCount` חייב להיות מספר שלם בין 1 ל־10,000. אפשר לשמור תצורות נפרדות
ל־10, 100, 1,000 ו־10,000 עמודים ולהריץ כל אחת במצבי cold ו־warm, עם אותם
פרמטרים ב־baseline ובקומיט המועמד. `mixedPageSizes: false` יוצר עמודי A4
אחידים. ברירת המחדל ללא קובץ נשארת 600 עמודים מעורבים ומסלול
1→450→60→zoom×2 במצב `regularView`.

לקלט אמיתי, חשב מראש SHA-256 וציין את מספר העמודים הצפוי. הנתיב יכול
להיות מוחלט או יחסי לתיקייה שבה נמצא קובץ התצורה. לדוגמה:

```powershell
$source = 'C:\pdf-corpus\scanned-book.pdf'
@{
  schemaVersion = 1
  source = @{
    kind = 'external'
    path = $source
    sha256 = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
    pageCount = 1824
  }
  navigation = @{
    initialPage = 1
    forwardPage = 1368
    backwardPage = 182
    zoomFactor = 2
  }
} | ConvertTo-Json -Depth 5 | Set-Content C:\perf\cases\scanned-1824.json -Encoding utf8
```

`navigation` אופציונלי. כשיעד אינו מוגדר, הפתיחה היא בעמוד 1, הקפיצה
קדימה נגזרת מ־75% מהעמודים והחזרה מ־10%, עם עיגול מטה והגבלה לעמוד קיים.
היעד קדימה אינו קודם לעמוד הפתיחה. יעד מפורש מחוץ למסמך, כיוון הפוך
לפעולה, טיפוס JSON שגוי או שדה לא מוכר מכשילים את התצורה. `zoomFactor`
מקבל מספר גדול מ־1 ועד 16; הזום נעשה סביב עמוד החזרה וערך הזום בפועל
מוגבל לטווח שהקורא מאפשר, מתועד ומאומת.

ה־runner שומר `pdf-case.json` מנורמל לפני הבנייה. הוא מאמת את ה־hash של
המקור בלי להעתיק אותו. רק בתהליך ההכנה מועתק ה־PDF לשורש הנתונים החדש
שבבעלות ה־fixture; ה־hash של המקור נבדק לפני ואחרי ההעתקה, וגם תוכן ההעתק
נבדק. המקור החיצוני אינו נכתב, אינו נפתח בקורא ואינו נדרש עוד בהרצה
הנמדדת. כל הפעלה בודקת את ההעתק מול ה־marker; אי אפשר להחליפו בקישור
סמלי או לערבב אותו עם תצורת ניווט אחרת. מספר העמודים נבדק מול PDFium
כשהקורא נפתח, בתוך שלב הפתיחה, בלי לפתוח מסמך native נוסף לפני המדידה.

זהות ה־fixture והגדרות ההשוואה כוללות את תוכן ה־PDF ואת הפעולות
המנורמלות. נתיב המקור אינו מפתח השוואה, כך שאותם bytes ואותן פעולות
יכולים להימדד בשני checkouts שונים. JSON מסודר אחרת, hash באותיות גדולות
או `2` לעומת `2.0` אינם יוצרים עומס אחר. גרסת ה־fixture היא
`synthetic-v4-pdf-cases`; יש להכין קלט חדש עבור כל ריצת cold ולא להשתמש
ב־marker של גרסת הכלי הקודמת.

## מה נמדד ובאיזה גבול

| תרחיש | תחילת וסיום המדידה |
|---|---|
| `startup.window_useful` | `app.main()` עד reveal המתועד ב-`StartupTimeline` |
| `startup.first_content` | קריאה ל-`app.main()` עד הצגת שורה בספר הקצר |
| `book.short/medium/long.open` | יצירת טאב עד טעינת השורה, חיבור ה-controller והופעתה במיקום הגלוי |
| `book.*.scroll` | 60 צעדי גלילה בני 30 פיקסלים, עם pump לכל צעד; זמן תרחיש גלילה קבוע |
| `book.*.jump_forward/jump_backward` | קפיצה ל-75% ול-10% מהספר, בנפרד, עד שהשורה המבוקשת טעונה וגלויה |
| `book.*.close` | הסרת הטאבים ועדכון העץ, כולל המתנה ל-dispose הנצפה של TextBookBloc/SearchBloc |
| `search.normal` | חיפוש exact קבוע עם עד 100 תוצאות, עד תוצאות לא ריקות וסיום טעינה וספירה |
| `search.while_indexing` | אותו חיפוש כשפעולת אינדוקס אמיתית פעילה; אין תוצאה אם לא אומתה חפיפה |
| `notes.open/edit/caret/close` | העורך האמיתי: פתיחה, שינוי תוכן ב-Quill, תנועת סמן וסגירה |
| `plugin.open/close` | תוסף מקומי דרך מסלול התוספים האמיתי, עד readiness של DOM/paint וסגירת הטאב |
| `pdf.preview_first_page/preview_close` | מסך ההדפסה האמיתי עד תמונת העמוד הראשון, ולא המתנה קבועה של 20 שניות |
| `pdf.reader.open` | יצירת `PdfBookTab` והרכבת `PdfBookScreen` עד `visibleRenderState.ready`, עם שתי נקודות מוכנות נפרדות כמפורט להלן |
| `pdf.reader.jump_forward/jump_backward` | קפיצה ליעדי התצורה (450 ו־60 בברירת המחדל), השלמת הניווט, פריים חדש ותמונה סופית של התצוגה הכוללת את עמוד היעד |
| `pdf.reader.zoom` | שינוי הזום לפי התצורה סביב מרכז עמוד החזרה (פי שניים בעמוד 60 בברירת המחדל), עד סיום הניווט, פריים חדש ותמונה סופית של התצוגה החדשה |
| `pdf.reader.close` | הסרת הטאב, ניתוק ה-controller וסגירת `PdfBookBloc`; אין בכך אישור לפינוי כל ההקצאות ב-PDFium |
| `pdf.reader.idle_after_close` | חלון תצפית קבוע של 3 שניות לאחר החזרה מתרחיש הקורא הסגור, ללא פעולות קורא, פינוי מטמון או GC כפוי |
| `lifecycle.tabs_cycle` | פתיחת ספרים, מעבר טאב וסגירה במחזורים חוזרים |
| `lifecycle.idle_after_close` | חלון תצפית קבוע של שנייה אחרי סגירה; משכו אינו latency של פעולה |

הזמנים הם עד תנאי מוכנות עסקי או UI שנבדק בקוד, עם רזולוציית polling של
16ms. הם אינם מדידת input-to-photon. זמני בנייה ורינדור של פריימים נאספים
בנפרד. גם מדדי העלייה מתחילים בתוך harness שכבר אתחל את Flutter binding;
הם **אינם** זמן מהפעלת קובץ ההפצה עד הפריים הראשון, ואינם כוללים native/engine
startup. לא מוסיפים את זמן הכנת ה-fixture לזמן העלייה.

תנאי מוכנות שלא התקיים מסתיים בכשל, עם timeout מפורש. דילוג מפורש מקבל
`status: skipped` וסיבה; הוא אינו תוצאה מהירה או מוצלחת. אינדוקס שהסתיים
לפני החיפוש או במהלכו אינו מוצג כמדידת חיפוש בזמן אינדוקס.

### מוכנות קורא PDF

בשלב `pdf.reader.open` נרשמות `details.checkpointsMs.controller_ready` ו-
`details.checkpointsMs.final_image_ready`. שתיהן מתחילות מאותה בקשה לפתיחת
הטאב. הראשונה מסתיימת כשהמסמך וה-layout מחוברים והבלוק במצב טעון; השנייה
מסתיימת כאשר `PdfViewerController.visibleRenderState` מדווח `ready` לאחר
פריים חדש, ועמוד היעד אכן נמצא בתצוגה. הטיימר המשותף מונע מהמתנות איסוף
פריימים ודגימות heap של ה-recorder להיכנס בין שתי נקודות המוכנות.

ב-pdfrx הנעול, `ready` אומר שהתמונה הסופית הנדרשת לתצוגה הנוכחית נרשמה
ל-layer tree. זה אינו אישור להצגתה ב-GPU. ה-API הציבורי אינו מבחין בציור
ה-preview הראשון: גם controller מוכן וגם page paint callback יכולים להופיע
לפני תמונה. לכן `pdf.reader.first_preview_image` נשמר כ-`skipped` עם הסיבה,
ואינו מוחלף בזמן פתיחת המסמך. אין readback של צילום מסך שמוסיף עבודה למדידה.

בקפיצות ובזום ממתינים לפעולת הניווט לפני הפריים החדש; `ready` של תצוגה
קודמת אינו מסיים את השלב. מצב `failed`, מסמך שהתחלף, עמוד יעד שאינו גלוי או
timeout מכשילים את ההרצה. הדוח מציג אחוזונים נפרדים לכל נקודת מוכנות;
נקודה שחסרה באחת החזרות המוצלחות מוצגת כחסרה, ומשאבים ופריימים משויכים
לשלב הפתיחה השלם. רשימת הפעולות נשמרת בהגדרות, כך שלא משווים הרצת
`pdf-reader` להרצת `all`.

### מדדים

- latency: דגימות גולמיות לכל שלב, `p50/p95/p99`, מינימום, ממוצע ומקסימום.
- פריימים: `buildDuration`, `rasterDuration`, `totalSpan` ומספר פריימים.
  השיוך נעשה לפי timestamps של המנוע, לא לפי זמן הגעת callback באצווה.
  ההמתנה לקבלת האצווה אינה נכללת ב-latency. איסוף שנחתך מדווח ואינו מפיק
  אחוזוני פריימים כאילו היה מלא.
- RSS: לפני ואחרי הפעולה ושיא שנדגם כל 250ms. זהו שיא דגימה, לא שיא כל
  ההקצאות שהתרחשו בין שתי דגימות.
- תקציב תמונות PDF: `imageBudgetBefore` ו-`imageBudgetAfter` קוראים את
  `pdfSharedImageBudget` הציבורי בגבולות הפעולה, לפני המתנת איסוף הפריימים.
  נשמרים `maximumBytes`, `retainedBytes`, `pendingBytes`,
  `speculativePendingBytes` ו-`estimatedBytes`. אלו אומדני בעלות של החלון
  וה-UI isolate הנוכחיים, לא RSS או הקצאות native/GPU שנמדדו. עבודה ספקולטיבית
  היא חלק מ-`pendingBytes`; אין לחבר אותה אליו שוב. עבודה גלויה ומוצמדת יכולה
  לחרוג זמנית מהתקציב הרצוי, ואין כאן סף זיכרון שמכשיל את ההרצה.
- `processPeakEstimatedBytes` הוא `peakEstimatedBytes` של אותו תקציב מאז
  יצירתו. הוא כולל warmup ופעולות קודמות ואינו מאופס בין שלבים או חזרות.
  אין להסיק ממנו שיא של שלב בודד. הפעלה חדשה מתחילה תקציב חדש; גם כשנתוני
  warmup מוצאים מהאחוזונים, השיא שכבר נצפה נשאר במונה המצטבר.
- Dart heap: שימוש, קיבולת, external memory ומספר isolates, מחוץ לחלון
  הפעולה וללא GC כפוי. `release`, שירות VM חסר או דגימה שנכשלה מניבים `null`
  עם סיבה, ולא אפס.
- Windows: CPU מצטבר, working set, private commit, handles, threads ומספר
  תהליכים בעץ; דגימה כל 500ms וגילוי עץ כל 2s. זהות תהליך היא PID יחד עם
  זמן יצירתו. אין שיוך תהליך שנולד לפני ההורה הנוכחי, ואין צירוף מוני CPU
  של תהליכים שונים שקיבלו אותו PID.
- CPU מחושב רק בין דגימות בעלות זהויות תואמות בתוך גבולות השלב. 100% הם
  ליבה אחת; ערך העץ יכול לעבור 100%. כיסוי חלקי או churn מוצגים כחסר מדידה
  מלאה. תהליכים קצרים משך הדגימה עלולים לא להיראות כלל.
- מוני אפליקציה: מספר טאבים, פריטי עבודה במצב running, האם מתבצע אינדוקס,
  ו-transient callbacks של scheduler. אלה אינם אומדן של כל העבודה הפנימית.

לאחר `pdf.reader.close` מסתיימת פונקציית תרחיש הקורא לפני חלון התצפית,
כך שהמדידה אינה שומרת משתנים מקומיים של טאב שכבר נסגר. בחלון של 3 שניות
נאספים RSS, דגימות תהליך חיצוניות ופריימים; מוני העבודה ותקציב התמונות נשמרים
לפניו ואחריו. אין בו polling של מוכנות הקורא או דרישה שכל מונה יתאפס.
`measurementKind: resource-observation` מפריד חלון קבוע מזמן פעולה:
משכו נשמר כ-`observationDurationMs`, ו-`latencyMs` נשאר חסר ואינו מושווה
כאילו התקצרה פעולה. CPU/handles, זיכרון ומוני עבודה נשארים מדידים גם בחלון זה.

במצב `integration`, זהו חלון ללא פעולות משתמש בתוך אפליקציית האינטגרציה,
ולא מדידת מנוחה של אפליקציית production. ה־binding פועל עם
`framePolicy=fullyLive` וממשיך
לתזמן פריימים גם כאשר האפליקציה אינה מבקשת פריים נוסף
([מימוש Flutter הנמדד](https://github.com/flutter/flutter/blob/abaf9c523780a608bd46686fd5e53740a07077f8/packages/flutter_test/lib/src/binding.dart#L2789-L2825)).
לכן מדידות ה־CPU והפריימים כוללות גם את עבודת סביבת הבדיקה; מספר פריימים
בחלון הזה אינו כשלעצמו ראיה לאנימציה או לעבודה שנותרה בקורא לאחר סגירתו.
במצב `framework`, חלון זה משתמש ב־binding הרגיל ללא בקשות פריים מצד
כלי המדידה. כל הפריימים והפעילות שנצפו עדיין נשמרים בדוח; אין סינון של
עבודת האפליקציה או מערכת ההפעלה. בשני המצבים אין שינוי זמני במדיניות
הפריימים או דיכוי אנימציות לצורך התצפית.

בדוח תקציב התמונות יש כיסוי נפרד לכל נקודת דגימה. אם דגימה חסרה בחזרה
מוצלחת, אחוזוני אותה נקודה נשארים חסרים והשוואת המדד אינה זמינה; אין השלמה
באפס או צירוף של מדגם חלקי. גרסת תצפיות המשאבים, תקרת התקציב, משך חלון
התצפית ומדיניות הפריימים בפועל (`settings.framePolicy`) נשמרים בהגדרות.
הבדל ביניהם חוסם השוואה בין הרצות, לרבות דוח ישן שחסרה בו מדיניות הפריימים.

Private commit הוא זיכרון פרטי של התהליך, כולל זיכרון מנוהל; אינו
native-only memory. גם הפרש RSS פחות Dart heap אינו מדד native מהימן, ולכן
הכלי אינו מחשב אותו. working set מסוכם של תהליכים יכול לספור דפים משותפים
יותר מפעם אחת. הצגת שיא handles אינה כשלעצמה הוכחה לדליפה.

האחוזונים משתמשים ב-nearest-rank: האיבר `ceil(p*n)-1` ברשימה ממוינת.
במדגם קטן, ובפרט שלוש הפעלות startup, `p95/p99` בדרך כלל הם המקסימום שנצפה;
הם אינם אומדן יציב של זנב ההתפלגות. הדוח מציג `n` ואזהרה מתאימה. אין
ממוצע של אחוזונים: אחוזוני הפריימים מחושבים מהדגימות הגולמיות.

## מגבלות מפורשות

- פתיחה וסגירה של חלונות native נוספים מסומנות `skipped`. האפליקציה דורשת
  `hasRealPlatformDispatcher()` לצורך `installWindowingOwner`; binding הבדיקה
  משתמש ב-`TestPlatformDispatcher`. עקיפת השומר יכולה להעביר engine ID מדומה
  ל-FFI ולקרוס. לצורך אבחון זה יש להריץ את האפליקציה הרגילה עם
  `--dev-diagnostics=log`; אין לערבב את נתוניה עם התרחיש האוטומטי.
- עומקי התורים הפנימיים המלאים אינם חשופים ב-API יציב. `queues.depth`
  מסומן `skipped`; מוני העבודה הפעילה נשמרים בנפרד.
- אין כאן מדידת GPU, native allocations לפי allocator, או pre-main startup.
- יש runners ל־Windows, Linux ו־macOS. היקף דגימת התהליכים שונה ונשמר
  במטא־נתונים: Windows דוגם עץ תהליכים ו־POSIX דוגם את המארח בלבד.
  אין להשוות פלטפורמות או היקפי דגימה שונים כאילו היו אותם תנאים.
- תוסף HTML סינתטי, מסד נתונים קטן ומבנה טקסט קבוע עוזרים לשחזור אך אינם
  תחליף למדידה עם קלט אמיתי כשחוקרים באג תלוי ספר או תוסף מסוים.
- תרחיש הקורא מאפשר קלט סינתטי וקובצי PDF מקומיים ב־desktop. התמיכה בקלט
  אינה מדידה של כל הקורפוס: מטריצת issue #5538 עדיין דורשת הרצות על קלט
  סרוק וגדול, עומס חיפוש והדפסה במקביל, מכשירים ופלטפורמות נוספות, וכן
  מדידות לפני/אחרי על אותה חומרה.

## שתי גרסאות באותו מחשב CI

`Paired PDF measurements` מריץ את שני הצדדים ברצף בתוך **אותו job ומחשב**
ב־Windows, Linux וב־macOS, במצב cold או warm שנבחר להפעלה;
אין השוואה מספרית בין jobs, מערכות הפעלה או מצבי מטמון. בכל צד
נוצרים checkout מנותק ונקי ונתוני אפליקציה מבודדים. ה־SDK נשאר מוצמד ל־SHA
שב־`.github/otzaria-sdk.json`, והכלי דורש זהות של הפין ועזר האימות, עצי כלי המדידה, integration tests, driver,
diagnostics וקובצי `pubspec.yaml`/`pubspec.lock`. הוא מריץ `pub get
--enforce-lockfile`, ניתוח מלא ובדיקות PDF רלוונטיות בשני הצדדים לפני
בנייה והרצה של האפליקציה דרך `run_perf_probe.ps1` או
`run_perf_probe_posix.py` הקיימים. Linux משתמש באותו recipe של Debian/WPE
וב־Xvfb/Openbox; זהות תצוגת התוכנה נשמרת בדוח ואינה מייצגת GPU פיזי.
ב־macOS נדרשים Python 3.13 ומעלה ו־`lsof`, המותקן במערכת.

הרצת השוואה דורשת בחירה מפורשת של שני המקורות ב־SHA מלא: `--baseline`
ו־`--candidate` ב־CLI, או אותם inputs ב־`workflow_dispatch`. אין זוג
ברירת מחדל. רשימת הקבצים שבין שני המקורות נשמרת ב־receipt; כלי המדידה
והתלויות חייבים להיות זהים. ה־runner אינו משנה את המקור הנמדד בזמן ההרצה.
ב־PR רצות רק בדיקות החוזה המהירות של הכלי, דרך `ci_gate.yml` ו־`run-ci`;
בניית שני המקורות והמדידות בכל שלוש המערכות מופעלות רק ב־`workflow_dispatch`.

ברירת המחדל היא `pdf-book-view` עם binding רגיל, profile, קובץ סינתטי
בעל 1,000 עמודים וגדלים מעורבים, שלוש הפעלות וחמש חזרות לכל פעולה בכל
הפעלה, אחרי חזרת חימום אחת שאינה נמדדת. אלו 15 דגימות לפעולה; p95/p99
במדגם כזה אינם הוכחה ליציבות הזנב. סדר ההרצות נשמר בדוח, ואפשר להפוך
אותו ב־`workflow_dispatch` כדי לחקור הטיה של סדר וחימום מערכת. cold מאפס
את נתוני האפליקציה, ולא את מטמון הקבצים של מערכת ההפעלה.

אפשר להעביר `--pdf-case /path/to/case.json` במקום `--pages`. זהו אותו
manifest של `PerfPdfCase` המתואר לעיל, עם SHA-256, מספר עמודים והגדרות
ניווט לקובץ חיצוני. `prepare_pdf_case.dart` הקיים מאמת את הסכמה ומיישם את
ברירות המחדל; נתיב יחסי נפתר ביחס ל־manifest המקורי. הכלי מעתיק את הקובץ
לתיקיית הפלט הפרטית ומעביר לשני ה־runners את אותו manifest קנוני ואותו PDF.
ב־POSIX תיקיית הפלט החדשה נוצרת בהרשאות `0700`; ב־Windows חלים ה־ACL
המקומיים. הרשאות ובעלות הקלט המקורי נשארות כפי שהיו.
כל runner מאמת גם את העותק שהוא צורך בפועל, והדוחות חייבים להתאים לקלט
המבוקש במספר העמודים, ב־hash ובניווט. הסכמה והשוואת שני הדוחות אינן מספיקות
אם שניהם מתארים קלט אחר.

ה־manifest המקורי, הקובץ המקורי והעותקים בבעלות הריצה נבדקים שוב בין שלבי
העבודה ואחרי כל צד: שינוי תוכן, החלפת קובץ או שינוי זהות/זמני כתיבה מכשילים
את ההשוואה; החזרת בתים אינה מסתירה שינוי זהות או חותמות כתיבה שנצפה.
הקלט של המשתמש נקרא בלבד.
ההעתקה וה־hash נעשים מחוץ לחלונות המדידה; cold עדיין מאפס רק נתוני אפליקציה,
ומטמון הקבצים של מערכת ההפעלה עשוי להיות חם לאחר הקריאה הזאת.

בהרצה יזומה ב־CI, אותו generator דטרמיניסטי של הפרויקט מכין קובץ עם מספר העמודים שנבחר
וגדלים מעורבים, ו־`prepare_pair_ci_case.dart` כותב לו manifest חתום. ה־jobs
הקיימים מודדים אותו במסלול `external` כדי לבדוק את החיבור גם ב־Windows,
Linux ו־macOS. זהו קלט בדיקת שילוב סינתטי; הוא אינו מדידת corpus אמיתי של
סריקות או OCR. קובצי ה־PDF נשארים בדיסק של הריצה; רשימת ה־artifacts כוללת
רק manifest, זהויות, לוגים ותוצאות. corpus פרטי מורץ מקומית באמצעות ה־CLI.

ב־POSIX ה־runner מחשב hash של ספריית Flutter מתוך ה־bundle לפני ההפעלות
ואחריהן. לאחר השלמת כל journal, לפני סיום התהליך, הוא מאמת שה־PID שבבעלותו
מיפה את אותה ספרייה: `/proc/<pid>/maps` עם inode/device ב־Linux, ו־`lsof`
בפורמט NUL ב־macOS. הבדיקה נעשית מחוץ לגבולות השלבים הנמדדים; פלט המקור
נשמר גם כשאימות המיפוי נכשל. ה־orchestrator בודק שוב את ה־hash והראיות,
ומחייב זהות בינארית מלאה בשני הצדדים. אין השוואת hash של framework חתום
ל־SDK cache, ואין שינוי או הסרה של חתימת הקובץ שנמדד. אם החתימה מייצרת
בתים שונים בין שני bundles, ההשוואה תיכשל עד שייבדק ההבדל.

תהליך POSIX דוגם CPU ו־RSS של המארח בלבד, ללא צאצאים. private memory,
handles, הקצאות GPU ומדדים שלא נחשפו נשארים חסרים; אי אפשר לפרש שדה ריק
כאפס או להשוות אותו למדד שנאסף ב־Windows.

`workflow_dispatch` מקבל שני SHAs מלאים מתוך רשת המאגר, את מצב הבנייה,
מצב הנתונים, התרחיש, גודל ה־PDF, מספרי החזרות וסדר ההרצות. release משתמש
בפעולה הקיימת להתקנת מנוע Windows המותאם ומחייב את hash ה־DLL המאומת.
אפשר להריץ גם מקומית אחרי הבאת שני הקומיטים למאגר:

```powershell
python tool/perf_probe/run_pdf_pair.py `
  --baseline <full-baseline-commit-sha> --candidate <full-candidate-commit-sha> `
  --output C:\perf\pdf-pair-cold --cache-state cold `
  --launches 3 --repetitions 5 --order baseline-first
```

הפלט נשמר מחוץ ל־checkouts. `pair.json` כולל SHA ועץ של כל מקור, זהויות
כלי המדידה והתלויות, Flutter/Dart/engine בפועל, מזהה session של המחשב,
פרטי workflow, סדר וזמני שלבים. תחת `results/baseline` ו־`results/candidate`
נשמרים ה־manifests, היומנים, דגימות המשאבים והדוחות המקוריים; תיקיית `logs`
שומרת ניתוח ובדיקות. שני ה־worktrees הזמניים נמחקים גם בכשל, והתוצאות
החלקיות נשמרות. artifacts של ה־workflow זמינים 14 יום.

קוד יציאה תקין של המנתח אינו מספיק: הכלי מחייב ששתי ההרצות הושלמו והן
כשירות להשוואה, `comparison.comparable=true`, וכל הפעולות הנדרשות הופיעו
בשני הצדדים, במספר החזרות המבוקש ובמצב `compared`. שלוש התצפיות שהכלי
הקיים מסמן במפורש כחסרות — עומק תורים, פתיחת חלון native ותמונת preview
ראשונה — נשארות `unavailable` עם סיבה תואמת וללא מספרי השוואה. אין היתר
לדלג על פעולת PDF נדרשת. מקור מלוכלך, שינוי SDK/מנוע/חומרה, מדידה חסרה או
מספר חזרות שונה מכשילים את הזוג. זמן או זיכרון גבוהים יותר נשמרים בדוח
ואינם כשלעצמם כשל CI; ספי רגרסיה ידרשו תחילה מדידה של הרעש.

## דוחות ו-baseline בין commits

כל הרצה שומרת `manifest.json`, יומן `phases.jsonl`, דגימות `samples.csv`,
דוחות `report.json` ו-`report.md`, לוגי build והרצה, ותיקיות נפרדות לכל
launch. פלטי הכנת הנתונים והפעלת החימום של warm נשמרים לצורכי חקירה, אך
אינם מצורפים לנתונים הנמדדים. שגיאות דגימה נשמרות ב-
`samples.csv.errors.jsonl`. פלט חסר או הרצה שנכשלה נשארים זמינים לאבחון.

להשוואה, הרץ את שני הקומיטים על אותו מחשב, עם אותו SDK, מצב בנייה,
מצב cache, viewport, הגדרות, קלט ומספר חזרות. השתמש ב-checkouts נקיים
ובגרסת protocol זהה. אפשר להשתמש בשני `git worktree` או להחליף קומיט אחרי
סיום כל הרצה. שמור את תוצאות ה-baseline מחוץ לתיקייה שתחליף.

```powershell
# לאחר מעבר לקומיט המועמד, עם אותה תצורה כמו baseline-cold:
pwsh -File tool/perf_probe/run_perf_probe.ps1 `
  -Mode profile -CacheState cold -Warmup 1 -Repetitions 5 -Launches 3 `
  -OutputDirectory C:\perf\candidate-cold `
  -Baseline C:\perf\baseline-cold

# ניתוח מחדש אינו מפעיל את האפליקציה ואינו דורש ספרייה או native build.
dart tool/perf_probe/analyze.dart C:\perf\candidate-cold `
  --baseline C:\perf\baseline-cold\report.json
```

מותר להריץ על עץ עם שינויים לצורכי פיתוח, אך הוא מסומן `dirty` ואינו baseline
תקין להשוואה אוטומטית. `manifest.json` שומר תחת `sourceProvenance` את פלט
`git status --porcelain` וסיכום ההבדלים בקבצים מנוהלים לפני הבנייה ואחריה,
ללא תוכן הקבצים. שינוי שנצפה באחד השלבים משאיר את `dirty=true`, גם אם העץ
חזר להיות נקי אחר כך. כשל, העדר סיום של launch, סתירה במטא-נתונים, שינוי
חומרה/SDK/fixture/protocol/תצורה או שגיאות sampler חוסמים השוואה מספרית.
הדוח מסביר את הסיבה. מדד חסר אינו מוחלף באפס, ושינוי באחוזים אינו מחושב
מ-baseline ששווה אפס. הבדלי זמני ריצה אינם גורמים לקוד יציאה של כשל.

ה-baseline נוצר מהרצה אמיתית ונשמר מחוץ למקורות. אין במאגר baseline מספרי
מומצא, ואין מספרי ביצועים אוניברסליים שאמורים להתאים לכל חומרה.

### מוכנות בתצוגת ספר

`pdf-book-view` משתמש ב־`PdfBookScreen` האמיתי, בפריסה `bookView` (שער נפרד)
ובקובץ וביעדי הקפיצות של `PdfCase`. גם `all` כולל את תרחיש הספר.
מוכנות ה־PdfViewer לבדה אינה מספיקה בזמן אנימציה: צילום הכפולה הקודמת
יכול עדיין לכסות אותו. תצפית קריאה בלבד מהמסך בודקת את כפולת היעד הגלויה,
מוכנות התמונה במציג, העדר צילום מעבר, אנימציה, דפדוף פעיל ותור דפדופים.
לאחר הסרת השכבות נדרש פריים חדש ואימות חוזר. אין כאן קריאת פיקסלים,
מדידת חדות של צילום המעבר או הבטחה להצגה על ה־GPU.

התרחיש פותח את לשונית הדפים ומחכה ל־RawImage מפוענח שחופף לחלונית הגלויה,
וכן למוכנות הקורא לאחר שינוי גודל החלון הפנימי. המדד הוא **התמונה הממוזערת
הראשונה**, ואינו טוען שכל התמונות מוכנות. קפיצות משתמשות ב־callback הניווט
של החלונית כדי לשמור את נעילת הכפולה של האפליקציה.

היפוכי הכיוון מתחילים בכפולה 2–3. שלוש פעמים נשלחת פעולת קדימה ואחריה
אחורה לאחר 20 מילישניות, וממתינים לחזרה לכפולה 2–3 לפני הזוג הבא. ההפעלה
עוברת דרך handlers של כפתורי הדפדוף האמיתיים; זהו מדד למסלול הטיפול
והרינדור באפליקציה, ללא זמן העברת קלט פיזי מהמערכת. שלב הכנת הכפולה
נמדד בנפרד. פרטי הפרוטוקול נשמרים במפת ההגדרות שחייבת להתאים בהשוואות.
קובץ קטן מ־5 עמודים נתמך בתרחיש `pdf-reader` בלבד.

## CI ובדיקות

ה-workflow `Performance probe tools` משתמש ב-`ci_gate.yml` ובתווית `run-ci`.
לצד בדיקות החוזה ותרחיש WebView, ה-job הקיים של Windows מריץ ב-PR בדיקת
קורא קצרה במצב `profile`: נתונים קרים, הפעלה אחת, חזרה אחת, ללא warmup,
בשני jobs נפרדים עם `framework`: `pdf-reader` ו־`pdf-book-view`.
תרחיש רב־החלונות רץ בנפרד ב־profile וב־release. אין ספי זמן או זיכרון; הכשל הוא פונקציונלי או
timeout מפורש. זו בדיקת הפעלה של המדידה, ולא בסיס לאחוזונים יציבים.
ה-job דורש גם דגימות תקציב מלאות לפני פתיחה/סגירה/idle ואחריהן, ואת חלון
השקט המסומן כחלון תצפית. שלב או דגימה חסרים מכשילים אותו; ערך גבוה של
אומדן הזיכרון אינו כשלעצמו כשל.

`workflow_dispatch` שומר את ברירות המחדל של המדידה המלאה ומאפשר לבחור
`scenario_set`, מצב build, מצב cache, מספר הפעלות וחזרות. `pdf_page_count`
בוחר PDF סינתטי בן 10, 100, 600, 1,000 או 10,000 עמודים. גם בדיקת ה־PR
עוברת דרך `-PdfCase`, עם 600 עמודים ופעולות ברירת המחדל. קובצי PDF חיצוניים
נשארים קלט מקומי שסיפק מפעיל הכלי; ה־CI אינו מוריד קורפוס. שתי הדרכים שומרות
artifact של manifest, דגימות, דוח ולוגים, כולל פלט חלקי בכשל. בדיקות Dart
בודקות בנוסף PDFium אמיתי בתוך `PdfBookScreen`, גדלי עמודים וקלט חתום,
מוכנות אחרי ניווט, timeout והפרדת האחוזונים בדוח.
מחשבי GitHub hosted מקבלים מזהה שונה בכל run, כך שלא תוצג השוואה מטעה בין
שתי מכונות אירוח שונות. עבור השוואת commits השתמש באותו מחשב מקומי או
ב־workflow הזוגי שמריץ את שתי הגרסאות בתוך אותו job.

```powershell
# אותה הרצה קצרה כמו ב-PR, ללא ספי ביצועים:
pwsh -File tool/perf_probe/run_perf_probe.ps1 `
  -Mode profile -CacheState cold -BindingMode framework -ScenarioSet pdf-reader `
  -Warmup 0 -Repetitions 1 -Launches 1

pwsh -File tool/perf_probe/test_sample_resources.ps1
flutter test test/tool/perf_probe/
flutter analyze --no-pub
```

### התאמה לתשתיות שכבר קיימות

| תשתית קיימת | תפקידה |
|---|---|
| `StartupTimeline` | מקור reveal/phases של bootstrap; נעשה בו שימוש בלי לשנות production |
| `DeveloperDiagnostics` | אבחון opt-in של האפליקציה הרגילה: context, פריימים, startup וזיכרון |
| `reader_scroll_probe_test.dart` | חקירת גלילה עם ספרייה מותקנת ומוני SmartText |
| `memory_retention_probe_test.dart` | חקירת הקצאות ו-GC; אינו אותו ניסוי latency ללא GC |
| `pdf_real_file_open_probe.dart` | בדיקת פתיחת PDF אמיתי; נשאר כלי נפרד |
| `perf_resource_probe_test.dart` | התרחיש השחזורי המבודד המתואר כאן |

העברת `-Target` מפורש ליעד ישן ב-`run_perf_probe.ps1` משאירה את מסלול האבחון
הישן לצורכי תאימות. הוא משתמש בספרייה המותקנת, חולק קובצי temp, ומגבה רק
חלק מקובצי Hive; אין להריצו במקביל או על פרופיל שלא ניתן לשחזר מגיבוי מלא.
קלט זה מזוהה כ-legacy במנתח ואינו baseline. ברירת המחדל החדשה אינה משתמשת
במסלול זה או בנתוני המשתמש.

מקורות להגדרות המדידה: [Flutter profiling](https://docs.flutter.dev/cookbook/testing/integration/profiling),
[FrameTiming](https://api.flutter.dev/flutter/dart-ui/FrameTiming-class.html),
[batching של addTimingsCallback](https://api.flutter.dev/flutter/scheduler/SchedulerBinding/addTimingsCallback.html),
[Windows PrivateMemorySize64](https://learn.microsoft.com/en-us/dotnet/api/system.diagnostics.process.privatememorysize64).

## Android — חימום מוקדם ועלייה במסלול האפליקציה

`android_startup_probe.py` בונה APK אחד ומפעיל אותו שוב בתהליכים חדשים, עם
תצורה שנמסרת ל־Dart באמצעות `dart_entrypoint_args`. נדרשים Python 3.11 ומעלה,
Flutter בגרסת ה־CI, כלי הבנייה הרגילים ל־Android, Rust וה־target המתאים
למכשיר, `adb` ו־`aapt2` מתוך Android SDK. למדידות משתמשים במכשיר פיזי
וב־`profile`; `debug` באמולטור מיועד לבדיקת התרחיש בלבד.

```sh
# מתוך checkout נקי; הפלט חייב להיות בתיקייה חדשה או ריקה.
python3 tool/perf_probe/android_startup_probe.py \
  --device DEVICE_SERIAL --mode profile --repetitions 5 --observation-ms 5000 \
  --output build/android-startup-profile

# בדיקת חוזים באמולטור — אינה ראיית ביצועים של מכשיר פיזי.
python3 tool/perf_probe/android_startup_probe.py \
  --device emulator-5554 --mode debug --repetitions 2 --observation-ms 1000 \
  --output build/android-startup-debug
```

הכלי בונה את ה־flavor `direct` עם מאפיין Gradle הייעודי
`otzariaStartupProbe=true`. לפני התקנה, הכלי בודק ב־APK עצמו
שה־application ID הוא בדיוק `org.otzaria.otzaria.startupprobe`, שה־Activity
תואם ושהבנייה מאפשרת `run-as`. הוא מפעיל ועוצר רק חבילה קבועה זו; אין
פרמטר לבחירת חבילת משתמש ואין `pm clear`. גם יעד ה־Dart בודק את זהות החבילה
לפני כתיבה. `release` אינו מסלול נתמך כאן, משום שקריאת הדוחות נעשית דרך
`run-as` בלי לשנות הרשאות של אפליקציה רגילה. נתוני התרחיש נשארים בתיקייה
ייחודית בתוך החבילה הייעודית, כך שניתן לבדוק אותם גם לאחר כשל.

### קלט, תרחישים וסדר הרצה

ה־fixture מכין ספרייה סינתטית והגדרות offline בתהליך הכנה נפרד. הוא רושם
תוסף מקומי והרשאותיו במסד התוספים **לפני** הקריאה ל־`app.main()` בתהליך
הנמדד. הכנת הרישום ואימותו רצים ב־isolate קצר שסוגר Hive ו־SQLite, כדי לא
לאתחל מראש את `Settings` של ה־isolate הראשי. המסד נפתח מחדש דרך נתיב
האפליקציה הרגיל; אין רישום תוסף מאוחר
שמפספס את בדיקת `hasEnabledPlugin`. לתוסף אירוע הפעלה ייעודי, ללא
`app.startup`, ולכן תרחישי אי־פתיחה אינם יוצרים WebView ברקע. ה־fixture
מסרב לנתיב לא מוכן, תוכן שהשתנה, תווית שימוש שגויה או symlink.

גרסת `android-startup-v2` מאפסת, אחרי האימות ולפני המדידה, רק סשנים של
חלונות במשבצות חיוביות. כך `force-stop` קודם אינו משחזר לשונית תוסף לפני
הפתיחה המתוזמנת. האיפוס נעשה במסדי `user_state.db` קיימים בלבד, הן בתיקיית
המסדים המוגדרת של ה־fixture והן בתיקיית ה־fallback הפנימית שלו; מסד חסר
אינו נוצר מראש. היסטוריה, הרשאות, רישום התוסף, מטמונים ומונה ההפעלות
נשמרים. הבדיקה דורשת אפס מופעים לפני הפתיחה ובדיוק מופע קדמה אחד אחרי
מוכנותו בתרחישי `foreground` ו־`overlap`. fixture מגרסת `android-startup-v1`
נדחה ומחייב הכנה חדשה.

הספרייה הסינתטית משתמשת ב־`synthetic-v2` ובסימון `settings_initialized`
מהתיקון הציבורי של [#4417](https://github.com/Otzaria/otzaria/pull/4417).
הסימון משמר את הגדרות המדידה בעת טעינת `SettingsRepository` האמיתית,
לרבות ביטול עדכונים ואינדוקס אוטומטי. הכנת הקבצים אינה מאתחלת את
`Settings` ב־isolate הראשי. נתונים מהגרסה הקודמת נדחים ומחייבים הכנה חדשה.

| תרחיש | פעולה נמדדת |
|---|---|
| `noEnabled` | עלייה ללא תוסף פעיל, ללא פתיחת WebView; שער הזכאות האמיתי צריך לדלג על החימום |
| `noOpen` | עלייה עם תוסף פעיל, ללא פתיחה; מאפשר השוואת עלות זיכרון host של חימום מוקדם |
| `foreground` | פתיחת לשונית התוסף דרך `TabsBloc` ו־`PluginTabPage`, עד SDK אמיתי ושני callbacks של rAF |
| `background` | מסירת אירוע ייעודי דרך ה־dispatcher וההפעלה העצלה, עד SDK אמיתי וקבלת `runId` של ההרצה |
| `overlap` | בקשת פתיחה מיד כשנתיב החימום האמיתי נצפה; `notObserved` אם כבר הסתיים, בלי לעכב אותו מלאכותית |

כל תרחיש רץ פעם עם `native` ופעם עם `bypass`, בסדר AB ואחריו BA לסירוגין.
בשני המצבים פועלים `main.dart`, שער התוספים, ה־coordinator ומחסומי ההמתנה
של המארח הקיימים. `native` עוטף את קריאת `WebViewEnvironment.prewarm`
האמיתית לצורכי תיעוד; `bypass` משתמש בנקודת הבדיקה הקיימת לדילוג מתועד
על הקריאה בלבד, ואינו מתואר כחימום מוצלח. אין שינוי ב־ProcessGlobalConfig,
ב־AndroidX WebKit 1.14.0, בברירת המחדל של הגדרות Android, או ב־timeout של
30 שניות. אין השהיה או ביטול של פעולת החימום כדי לייצר חפיפה.

ולידטור המארח דורש בתרחישי foreground/overlap חשיפה ראשונית ללא לשונית,
ובסיום בקר foreground יחיד התואם למופע שנפתח, ללא בקרי רקע. דוח עם
לשונית משוחזרת או בקר נוסף נדחה גם אם מסגרת הבדיקה דיווחה הצלחה.

ההפעלה הראשונה של כל fixture מסומנת `prepared`, והבאות `reused`. אלו
תוויות היסטוריית הנתונים המבודדים בלבד: אימות SHA-256 וקריאת רישום התוסף
מחממים מטמון קבצים עוד לפני `app.main()`. מטמוני מערכת ההפעלה, ה־provider
ונתוני WebView של החבילה הייעודית משותפים בין ההפעלות ואינם נמחקים.
הפסקת התהליך הקודם, PID ו־boot ID נבדקים ונשמרים; תהליך חדש אינו דיסק או
provider קרים. להכנה אין `app.main()` ואין קריאה לחימום מוקדם.

### משמעות הדוח ומגבלות המדידה

`StartupTimeline.revealMs` מתחיל בתוך `main` ומסתיים ב־reveal. הוא אינו כולל
את כל הזמן מלפני Dart או עבודה אחרי reveal. `revealObservedAtUs` נמדד
בנפרד מהקריאה ל־`app.main`, באמצעות polling; אין לאחד את שני השעונים.
הדוח שומר גם את מצב reveal ברגע כניסת החימום, כדי לזהות מסלול fallback
שהחל לפני reveal. `am start -W` נשמר כנתון Android נפרד ואינו מדד למוכנות
התוסף. מדדי controller/SDK הם זמן עד **תצפית** במוכנות, עם polling של 16ms
ופקודות JavaScript רק במהלך הפתיחה. בתרחישי אי־פתיחה אין polling ב־JS
ונבדק שמספר מארחי foreground/background הוא אפס.

לפני תחילת המדידה נפתח חיבור TCP יחיד דרך `adb reverse` עם פורט שהוקצה
להרצה. אותו מספר פורט מפורש משמש ב־listener של המארח ובמכשיר, עם
`--no-rebind`, כך שמפתח הבעלות תואם גם לרשימת ההרשאות של ADB. התנגשות
בפורט גורמת לבחירת listener חדש, עד שמונה ניסיונות לפני הפעלת האפליקציה;
מיפוי קיים נשאר שלם. הפורט המפורש מונע השארת מפתח `tcp:0`
ב־[רשימת ההרשאות של ADB](https://android.googlesource.com/platform/packages/modules/adb/+/1cf2f017d312f73b3dc53bda85ef2610e35a80e9/transport.cpp).
גרסת ADB נשמרת מראש ב־`adb-version.txt` ובקמפיין.
בזמן המדידה המארח ממתין בחסימה; האפליקציה שולחת אות רק לאחר כתיבה
אטומית של `ready.json` ושל `completion.json`, ואז המארח קורא את הדוח פעם
אחת דרך `run-as`. האותות כוללים campaign/run/boot/PID; דוח זר, אות כפול,
ניתוק מוקדם או חריגה מהזמן המוקצב מכשילים את ההרצה. אין תשאול קבצים
ב־ADB בזמן המדידה. החיבור הסרק והפורט מוסרים בניקוי של כל הרצה.

`campaign.json` שומר את הכשל הראשון ואת המחסנית שלו. כשלי איסוף logcat,
עצירת התהליך או הסרת החיבור נשמרים בנפרד ב־`cleanupErrors`; הם מכשילים
הרצה שהצליחה, אך אינם מחליפים כשל מדידה קודם.

דגימות Flutter FrameTiming הן הפריימים שנמסרו בתוך החלון, עם מונה חיתוך;
callbacks שמגיעים לאחר הגבול אינם נכללים. הן אינן זמני presentation של
WebView. heartbeat של 100ms מודד את Dart isolate בלבד. ה־rAF של התוסף אינו
input-to-photon. CPU native ותגובתיות thread ה־UI של Android מסומנים
`notCollected`; כדי לאשר אותן נדרשת מדידה נוספת במכשיר, למשל trace מתאים
ב־Perfetto. בדיקת יחידה, Node או אמולטור אינה מחליפה זאת.

לאחר גבול המדידה האפליקציה נשארת חיה וממתינה לאישור ייחודי. בזמן זה הכלי
שומר פלט גולמי של `adb shell dumpsys meminfo -d PID` ומחלץ `TOTAL PSS` רק
כשכותרת הפלט תואמת ל־PID ולחבילה, וה־PID נותר חי. המדד הוא KiB של תהליך
ה־host, עם זמני הדגימה וההשהיה מההשקה. אין שיוך ניחושי של renderer ואין
טענת זיכרון כולל של המנוע. פלט חסר, עמום או זהות שהשתנתה נשמרים כ־`null`
וסיבה; אפס אמיתי נשמר כאפס. הזיכרון יכול להשתנות בין הגבול לדגימת `adb`,
ובפרט כשהחימום עדיין pending. אישור הדגימה נכתב ומפורסם באופן אטומי.

רק **לאחר** המדידה ודגימת הזיכרון נקרא `dumpsys webviewupdate`. אין שאילתת
provider, גרסת UA או feature של WebView לפני המדידה. הדוח שומר גרסת
provider שנצפתה בסוף, fingerprint/ABI/SDK של המכשיר, viewport, גרסאות
Flutter/Dart, commit ומצב העץ, hash של אותו APK, זהות קלט ופלט logcat של
התהליך הנוכחי. אין מנגנון לשינוי provider או לכוונון ספי production.

`campaign.json` כולל את הנתונים הגולמיים וזוגות ההשוואה. `comparableInputs`
חסום כשמקור/חומרה/provider/קלט שונים או לא ידועים, העץ מלוכלך, התהליך
אינו חדש, החימום התחיל לפני reveal, לא נצפתה הצלחה native עד סוף החלון,
או שבתרחיש חפיפה לא נצפתה חפיפה. `hostPssComparableInputs` דורש בנוסף שתי
דגימות host PSS זמינות. כשל provider, `timeout` או API חסר יכולים לשחרר את
ה־coordinator כמתוכנן, אך נשמרים כתוצאות אלו וחוסמים הסקת תועלת מחימום.
אין כאן סף זמן, baseline מספרי או אישור ביצועים אוטומטי;
`physicalDeviceAcceptance` ו־`performanceAcceptance` נשארים `false`.

כל שמונה חבילות ה־WebView נעולות לאותו commit של ה־fork, הכולל את
[תיקון בעלות ה־GlobalKey ב־Android](https://github.com/Otzaria/flutter_inappwebview/pull/56)
ואת [ממשק תצפיות Apple](https://github.com/Otzaria/flutter_inappwebview/pull/55).
כך widget המעטפת וה־PlatformView הילד אינם נרשמים עם אותו GlobalKey,
ותצורת החבילות נשארת אחידה בין הפלטפורמות. אימות האמולטור ב־workflow
נדרש גם לאחר עדכון ה־pin; הצלחת בדיקות החבילה אינה תוצאת ביצועים של האפליקציה.

### בדיקות ו־CI של Android

```sh
python3 -m unittest tool/perf_probe/test_android_startup_probe.py
flutter test --concurrency=1 \
  test/tool/perf_probe/android_startup_protocol_test.dart \
  test/tool/perf_probe/android_startup_fixture_test.dart \
  test/tool/perf_probe/perf_fixture_test.dart \
  test/tool/perf_probe/perf_fixture_startup_settings_test.dart \
  test/plugins/view/webview_android_prewarm_test.dart \
  test/plugins/view/webview_environment_holder_test.dart
```

בדיקות ה־fixture דורשות Node ובודקות גם את קוד JavaScript של התוסף עם
ה־stub וה־SDK הקיימים. בדיקות חוזה נפרדות מאמתות unsupported/error/timeout
ושחרור מחסומי המתנה; הן אינן תוצאות provider במכשיר. ה־workflow
`Android WebView startup contracts` מריץ את חמשת התרחישים בבניית `debug`
על אמולטור API 34 x86_64, בשני סבבי AB/BA, ושומר גם פלט חלקי כ־artifact.
זהו אימות אינטגרציה של הנתיב האמיתי, ללא קבלה של טענות ביצועים במכשיר.

מקורות: [Android: Optimize WebView startup](https://developer.android.com/develop/ui/views/layout/webapps/optimize-webview-startup),
[WebViewStartUpConfig](https://developer.android.com/reference/androidx/webkit/WebViewStartUpConfig),
[ניהול זיכרון WebView](https://developer.android.com/develop/ui/views/layout/webapps/manage-webview-memory),
[מימוש החימום ב־fork הנעול](https://github.com/Otzaria/flutter_inappwebview/blob/ce3a8ba720081d9f0ad1f5dcf77e80a354b97cd8/flutter_inappwebview_android/android/src/main/java/com/pichillilorenzo/flutter_inappwebview_android/webview_environment/WebViewEnvironmentManager.java),
[FlutterActivity: ארגומנטים ל־Dart](https://github.com/flutter/flutter/blob/3.47.7/engine/src/flutter/shell/platform/android/io/flutter/embedding/android/FlutterActivity.java),
[Flutter Gradle: תצורת profile](https://github.com/flutter/flutter/blob/3.47.7/packages/flutter_tools/gradle/src/main/kotlin/FlutterPlugin.kt).
דוגמאות Android העדכניות עשויות להשתמש ב־API חדש יותר; המדידה כאן משתמשת
ב־API הנעול במאגר, עם `setShouldRunUiThreadStartUpTasks(false)`.

## PDF בכמה חלונות native — תרחיש Q02

התרחיש `pdf-multi-window` זמין רק עם `framework`: אותו `app.main`, אותו
`PdfBookScreen`, ופתיחת חלון דרך `WindowOpener` של האפליקציה. אין החלפה של
`hasRealPlatformDispatcher`, הזרקת engine ID, reader חלופי או שינוי ב־SDK.

הכינו case דטרמיניסטי קטן בקובץ שמחוץ לעץ המקור:

```json
{"schemaVersion":1,"source":{"kind":"generated","pageCount":10,"mixedPageSizes":true}}
```

ב־Linux או macOS, מתוך checkout נקי ובסשן desktop:

```bash
python3 tool/perf_probe/run_perf_probe_posix.py \
  --mode profile --binding-mode framework --scenario-set pdf-multi-window \
  --pdf-case /absolute/path/multi-window-case.json --cache-state cold \
  --warmup 0 --repetitions 1 --launches 1 --timeout-seconds 600 \
  --output /absolute/path/fresh-multi-window-run
```

ב־Windows:

```powershell
./tool/perf_probe/run_perf_probe.ps1 -Mode profile -BindingMode framework `
  -ScenarioSet pdf-multi-window -PdfCase C:/fixtures/multi-window-case.json `
  -CacheState cold -Warmup 0 -Repetitions 1 -Launches 1 `
  -TimeoutSeconds 600 -OutputDirectory C:/results/fresh-multi-window-run
```

נבדקים שני paths נפרדים עם תוכן PDF זהה ו־SHA-256 מאומת, כך ש־document cache
משותף לפי path אינו מתחזה לשני מסמכים. כל חלון חייב להציג את עמוד היעד
ולשמור את זהות ה־view, ה־native handle והמסמך. ניווט בשני הקוראים מתבצע בזמן
עבודה שהוגשה לאינדוקס וליצירת פלט PDF דרך ה־APIs הקיימים. האינדקס חייב להחזיר
את עמודים 2 ו־4; פלט N-up חייב לשמור את עמודים 2 ו־3 כטקסט וקטורי, בסדר RTL,
ולהפיק bitmap אמיתי באמצעות Printing.raster.

לאחר מכן נבדקים minimize/restore, סגירת החלון הנוסף ופתיחתו מחדש. בזמן כל
מעבר מוגשת גם עבודת raster native. חפיפת האינטרוולים מתארת עבודה שהוגשה
והמתנה להשלמתה; היא אינה הוכחה שמנועים native רצו בו־זמנית על CPU.
כל מסמך וקבוצת futures נשארים בבעלות התרחיש עד להשלמת העבודה. בסגירה נדרשת
גם סגירת events וגם המתנה ל־document.dispose. ב־Linux מחכים בנפרד להסרת
ה־view מ־PlatformDispatcher, לאחר הסרתו מה־registry של האפליקציה.

נשמרים journal, report, receipt נפרד לכל חזרה, PDF ה־N-up ו־PNG של הרסטר.
כל receipt מתאר גם כשל חלקי וניסיונות cleanup. אין סגירת חלון לפי שם,
ואין הכרזת הצלחה כאשר נשארו חלונות, מסמכים או futures של התרחיש.
PDF חיצוני מתאים למדידות הקורא הרגילות, אך אינו נתמך בתרחיש זה: בדיקות
האינדקס והפלט תלויות בתוכן הדטרמיניסטי של ה־fixture.

תקציב התמונות נדגם מהאובייקט `pdfSharedImageBudget` המשותף לכל ה־views
באותו Dart isolate. מזהה ה־schema ההיסטורי `current-window-ui-isolate` נשמר
לתאימות הדוחות; אין פירושו שהמונה מבודד לפי חלון. `settings.pdfMultiWindowProtocol`
מתעד במפורש את ההיקף המשותף ואת היעדר הייחוס לכל חלון. השיא נשאר מאז
יצירת התקציב, בלי reset בתחילת שלב או חלון.

### Windows release והמנוע שבאמת מופץ

ב־CI מתווספות הרצות profile ו־release נפרדות של התרחיש. הרצת release בלבד
משתמשת בפעולה הקיימת `.github/actions/patched-flutter-engine`, שדורשת מנוע
מאומת התואם לפין ה־SDK. ה־runner מאמת את `flutter_windows.dll` שבתוך ה־bundle מול
`PATCHED_FLUTTER_DLL_SHA256` לפני כל launch; `engineRevision`, build mode
ושני ה־hashes נשמרים ב־manifest וב־settings של ההשוואה. הוא אינו מסתפק
בבדיקת קובץ המנוע שב־SDK cache.

לשחזור מקומי לאחר התקנת אותה גרסת מנוע מאומתת, העבירו
`-Mode release -ExpectedEngineSha256 <verified-sha256>`. אי־התאמה, קובץ חסר
או שינוי DLL בין הבנייה להפעלה מכשילים את הריצה. ב־profile נשמר hash של
ה־bundle שנמדד, בלי לייחס לו את תיקון ה־release. במצב release אין צורך
ב־VM service או flutter drive; heap נשאר unavailable והשלמה נקראת מהפרוטוקול
הקיים של האפליקציה.

בדיקת ה־smoke המפורשת דורשת case בן 10 עמודים, launch קר אחד, חזרה אחת
וללא warmup. היא משווה את הראיות, מקור Git נקי לפני/אחרי הבנייה ואחרי ההרצה,
hashes של קובצי ה־PDF בפועל, זהות scheduler ו־engine, וכל שלבי החלונות:

```bash
dart tool/perf_probe/validate_pdf_multi_window.dart \
  --root /absolute/path/fresh-multi-window-run \
  --commit <measured-checkout-sha> --platform linux --mode profile
```

ב־Windows release יש להוסיף גם `--expected-engine-sha256 <verified-sha256>`.
גם workflow_dispatch מאפשר לבחור `pdf-multi-window` עם `binding_mode=framework`.
בחירה זו מפעילה במפורש smoke קבוע: cold, עשרה עמודים, launch אחד, חזרה אחת
וללא warmup. `mode=release` מתקין את אותו patched engine ומחייב את אותו hash;
הפרמטרים לשינוי כמות חזרות ו־warm/cold נשארים זמינים בהרצה ישירה של ה־runner.
ה־runner עצמו ממשיך לתמוך בחזרות וב־cold/warm; validator זה ממוקד להרצת
ה־CI הקצרה, ואין בו סף שיפור CPU, זיכרון או latency. readiness מתייחס לתמונה
הסופית ב־layer tree, לא לרגע ההצגה ב־GPU. תרחיש זה אינו מפעיל שינה פיזית
של המחשב ואינו שולח עבודה למדפסת פיזית.

### מטריצת חיפוש עד ציור כרטיס התוצאה הראשון

מתוך עותק שמכיל את שני הקומיטים, עם ה־Flutter SDK המוצמד על ה־PATH:

```bash
python3 tool/perf_probe/run_search_matrix.py --base <baseline-sha> --candidate <candidate-sha> --output ../search-matrix
```

הכלי מריץ באותו מחשב את האפליקציה הישנה עם המנוע המקורי ועם המנוע החדש, ואת האפליקציה החדשה עם המנוע החדש. האפליקציה החדשה משתמשת בחתימות Dart שנוספו ב־7.6. הקלט, הקטלוג והבדיקה זהים בשלוש הריצות. נמדד הזמן משליחת החיפוש ל־SearchBloc ועד לסיום הפריים הראשון שבו אפשר ללחוץ על כרטיס תוצאה. הרצת חימום מקדימה את המדידה כדי להוציא את עלות הציור הראשון של Flutter משתי הדגימות. השאילתה הנמדדת הראשונה רצה עם השהיה מבוקרת של 150ms בטעינת הקטלוג, והשנייה מול קטלוג זמין. יש להשוות את אותו תרחיש בין התאים. סדר הריצות מתהפך לסירוגין. התוצאה כוללת דגימות גולמיות, SHA-256 של הספרייה הנייטיבית שנטענה, וחתימת תוכן וסדר שמחויבת להיות זהה. זוהי בדיקת Flutter במצב debug עם אינדקס בדיקה. מדידות ממחשב משתמש או מגרסת הפצה יש לאסוף בנפרד.

באפליקציה עצמה, במצב אבחון מפתחים, `search_first_paint` כולל את מזהה הבקשה, זמן הגעת הספירות, הגעת המנה הראשונה וציור הכרטיס הראשון במיקרושניות. לחיצה על צילום מצב שומרת את רשומות המנוע שהושלמו מאז הצילום הקודם, עם אותו מזהה בבקשות לקסיקליות נתמכות. תחת `searchEngine.build` מופיעים זהות ה־crate, התכונות ויעד הבנייה של הבינארי הטעון.

באותו צילום, `searchEngine.highlightPatterns` מציג מהפתיחה הנוכחית של האינדקס כמה הכנות הדגשה התחילו, הסתיימו, בוטלו או נענו מהמטמון. הנתון נקרא רק אם האינדקס כבר פתוח.
