# מקור החבילה והתיקון המקומי

החבילה מבוססת על `super_native_extensions 0.10.0-dev.2` מ־Pub, תחת רישיון MIT.
כל 213 קובצי המקור והרשאותיהם נשמרים, למעט חמשת קובצי המוצר וגרסת Rust
המפורטים בהמשך.
`super_clipboard` מגיע מ־Pub באותה גרסה; כל קובצי ה־Dart הציבוריים שלו זהים
ל־0.9.1. גרסה זו מעבירה את בניית Rust מ־Cargokit ל־native assets.

- מקור: <https://github.com/superlistapp/super_native_extensions>
- ארכיון: <https://pub.dev/api/archives/super_native_extensions-0.10.0-dev.2.tar.gz>
- SHA-256: `cb633ce1150acb2c43e3457f2659a06a77f620f125bf73e15b9217483faf9ec3`
- קומיט השחרור במקור: `7670ae92d78776089291709896a753882cdb62f6`

## ההבדל המקומי

היסטוריית הלוח של Windows יכולה להציע תמונה דרך `IDataObject` כ־
`CF_BITMAP / TYMED_GDI` בלבד. הקורא המקורי מסנן פורמט זה ולכן לא מציע
אותו ל־Flutter כתמונה. התיקון מוגבל לקבצי Windows הבאים:

- `rust/src/win32/reader.rs`: זיהוי הפורמט, העתקת התמונה מאובייקט המקור,
  שחרור ה־`STGMEDIUM` והמרה ב־worker עם אתחול COM. אין קריאה מחדש מהלוח
  הגלובלי. נשמרת הקדימות PNG, ‏DIBV5, ‏DIB ולבסוף BITMAP.
  מעטפת BMP של DIB מקבלת היסט פיקסלים לפי הכותרת, מסכות וטבלת צבעים.
  נתמכות כותרות CORE, ‏INFO, ‏V4 ו־V5; מבנה לא מוכר או חתוך נדחה.
  פרופיל V5 ארוז נבדק אחרי הפיקסלים ואינו נוסף להיסט.
- `rust/src/win32/reader.rs` (קורא הלוח): הקריאות `GetData` של קורא שנוצר
  מהלוח רצות ב־thread נפרד. ה-thread מאתחל OLE משלו, פותח את הלוח מחדש
  ב־`OleGetClipboard`, ובודק את `GetClipboardSequenceNumber` לפני הקריאה ואחריה.
  כך זה עובד גם בסינתזת PNG. בעלים איטי של הלוח (למשל פריט מהיסטוריית הלוח,
  ‏Win+V) עיכב קודם את `GetClipboardData` עד כ־30 שניות על הת'רד הראשי
  (Otzaria#6938). אם הלוח התחלף אחרי פתיחת הקורא, הקריאה נכשלת במקום להחזיר
  תוכן אחר. ספירת הפריטים, הפורמטים, HDROP וקבצים וירטואליים (`CFSTR_FILECONTENTS`)
  נשארים על הת'רד הראשי. קוראי
  גרירה לא השתנו.
- `rust/src/win32/image_conversion.rs`: המרת עותק ה־HBITMAP ל־PNG דרך WIC.
  התעלמות מאלפא מוגבלת ל־CF_BITMAP, שאינו מגדיר ערוץ אלפא.
- `rust/src/win32/bitmap_reader_tests.rs`: בדיקות Windows של פיקסלים, בעלות,
  שחרור משאבים, קדימות, אלפא, GIF וטקסט.

- `rust/src/win32/drag.rs`: לפני `DoDragDrop` נבדק מצב הכפתור הראשי עם
  `GetAsyncKeyState`, בהתאם ל־`SM_SWAPBUTTON`. אם שוחרר בזמן הכנת/סריאליזציית
  הבקשה, הגרירה מסתיימת ב־`UserCancelled` במסלול הניקוי הרגיל, בלי drop.
  ה־`DataObject` וה־provider handles משתחררים כרגיל. אין שינוי ב־API של Dart.
  מיפוי הכפתור הפיזי לפי תיעוד Microsoft:
  <https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getasynckeystate>.

- `rust/src/win32/data_object.rs`: בקשת `CFSTR_FILECONTENTS` מפריט בלי קובץ
  וירטואלי מחזירה `DV_E_FORMATETC`. המקור החזיר `S_OK` עם `IStream` ריק, ויעד
  גרירה מבוסס Chromium (Chrome, ‏Edge, ‏WebView2) קרא ל־`Stat` של הזרם וקרס
  ב־`DragEnter`; תמונת הגרירה נשארה על המסך (Otzaria#6938). הטסט ב־`bitmap_reader_tests.rs`.

- `lib/src/native/drag.dart`: ביטול session בהכנה נבדק שוב אחרי סריאליזציה
  ולפני מסירת הבקשה ל־native. `dragStarted` מציין שהבקשה כבר נמסרה;
  `cancelSession` אינו משחרר session אחרי נקודת העברת הבעלות. זו הרחבת
  סמנטיקת `dragStarted` במימוש native בלבד; אין קורא קיים אחר של getter זה
  בקוד המשובץ. מימוש web ללא שינוי והמחווה מוגבלת ל־Windows native.
  כך גם שחרור ולחיצה מחדש או פירוק widget בזמן ההכנה מבטלים את הגרירה הישנה.
  אין שינוי בחתימות ה־API.

## אימות ובנייה

`python3 tool/verify_super_native_extensions.py` מאמת את הארכיון ואת כל
הקבצים המנוהלים, ומרשה שינויים רק בחמשת קובצי המוצר שלעיל.
ה־hook וקובצי הבנייה נשארים זהים לארכיון המקור. בקובץ ה־toolchain האימות
מרשה רק את החלפת גרסת Rust מ־1.97.1 ל־1.99.0; רשימת היעדים נשמרת במדויק.
תיקון Dart זה נבדק ב־`flutter analyze packages/super_native_extensions/lib/src/native/drag.dart`
ובבדיקות transport של האפליקציה. שאר קוד Dart
המקורי מוחרג מה־formatter ומה־analyzer של האפליקציה; קוד האפליקציה ממשיך
לעבור אותם, וקוד Rust המתוקן עובר rustfmt ובדיקות Windows ב־CI.
אפשר להעביר `--archive /path/to/archive.tar.gz` לצורך אימות ללא הורדה נוספת.

מתוך `packages/super_native_extensions/rust`, ב־Windows:

```powershell
cargo +1.99.0 test --locked bitmap_reader_tests -- --test-threads=1 --nocapture
```

בדיקת החלפת הלוח דורשת לוח ריק, מאמתת זאת לפני כל שינוי ומנקה את נתוני
הבדיקה גם כשבדיקת הפיקסלים נכשלת. לוח שאינו ריק גורם לכישלון ללא החלפתו.

תיקון Cargokit עבור AGP 9 ו־Gradle 9 אינו נדרש: הספרייה נבנית דרך
`hook/build.dart` המקורי עם `native_toolchain_rust`, ו־Cargokit הוסר במקור
ב־superlistapp/super_native_extensions#595. החבילה דורשת Flutter ‏3.44 ומעלה;
אין צורך לשנות את Flutter ‏3.47.9 של האפליקציה.

ה־hook בונה את Rust מהמקור בכל הפלטפורמות, לרבות `flutter test` ו־`dart run`.
נדרש Rust toolchain גם כשבדיקת Dart משתמשת בתעבורה מדומה. העותק המקומי מקבע
Rust ‏1.99.0, לפי [תיקון המקור המוצע #605](https://github.com/superlistapp/super_native_extensions/pull/605):
Rust ‏1.97.1 עלול להפיק ספריות עם טבלת LINKEDIT לא מיושרת, ש־dyld ב־macOS 27
וב־iOS 27 מסרב לטעון. התיקון אושר ב־[rust-lang/rust#158410](https://github.com/rust-lang/rust/pull/158410).
בדיקת `test/dependencies/super_native_extensions_native_assets_test.dart` טוענת
את הספרייה האמיתית דרך מפת הנכסים ומאתרת את סמל האתחול שלה, בלי לאתחל לוח
ב־Flutter Tester. היא רצה גם ב־CI של Windows ו־macOS.

ב־Linux נדרשות גם חבילות הפיתוח של GTK 3, המותקנות ב־setup-flutter אם חסרות.

לאחר שחרור חבילה רשמית עם תמיכה זו, אפשר להסיר יחד את ה־override, העותק,
החרגת הניתוח והאימות הייעודי, ולעדכן את ה־lockfile. יש להריץ שוב את בדיקות
הלוח והבניות הנתמכות לפני ההחלפה.
