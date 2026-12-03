# חיפוש בהערות אישיות — השוואת שלב 1

אותו תרחיש לפני ואחרי: שתי הערות כלליות, ובאחת מהן המילים המנוקדות „בֵּירוּר־הַסּוּגְיָה” אחרי פתיח ארוך. בשדה החיפוש מוזן „בירור הסוגיה”. הבסיס אינו מוצא את ההערה; המימוש החדש מחזיר כרטיס עם הקטע שסביב ההתאמה.

המטריצה משתמשת ב־RTL, טקסט ×1.3, גובה 800 ורוחב 360 או 1200, ובערכות בהיר, כהה ולבן. התמונות הופקו ב־Flutter widget tests במק, עם `TargetPlatformVariant.only(goldenPlatform)` של המאגר (Windows) ו־Rubik כגופן בדיקה במקום Segoe UI. זו אינה הרצה של האפליקציה ב־Windows, והתמונות אינן קובצי golden.

| ערכה ורוחב | לפני | אחרי |
|---|---|---|
| בהיר 360 | ![לפני בהיר 360](before-light-360.png) | ![אחרי בהיר 360](after-light-360.png) |
| בהיר 1200 | ![לפני בהיר 1200](before-light-1200.png) | ![אחרי בהיר 1200](after-light-1200.png) |
| כהה 360 | ![לפני כהה 360](before-dark-360.png) | ![אחרי כהה 360](after-dark-360.png) |
| כהה 1200 | ![לפני כהה 1200](before-dark-1200.png) | ![אחרי כהה 1200](after-dark-1200.png) |
| לבן 360 | ![לפני לבן 360](before-white-360.png) | ![אחרי לבן 360](after-white-360.png) |
| לבן 1200 | ![לפני לבן 1200](before-white-1200.png) | ![אחרי לבן 1200](after-white-1200.png) |

## הפקה

התרחיש נמצא ב־`test/personal_notes/personal_notes_search_manager_test.dart`. כל בדיקה יוצרת מסד זמני, משתמשת ב־MemoryCacheProvider, ומאמתת את נתיבי הפרופיל והמסד לפני פתיחת SQLite. יש להשאיר את קובץ הבדיקה תחת `test/` כדי ש־`flutter_test_config.dart` יבודד גם את נתיב הפרופיל; הפקודה רצה משורש המאגר.

```sh
flutter test --no-pub --concurrency=1 --reporter=expanded \
  --plain-name 'notes search visual' \
  --dart-define=ISSUE2167_SCREENSHOTS=docs/screenshots/issue-2167 \
  test/personal_notes/personal_notes_search_manager_test.dart
```

לתמונות „לפני” שימשו ארבעת קובצי המוצר מ־`b15bb2f9b33d42ef6371e53a8153034097fa9fa7`, עם אותו fixture ו־`--dart-define=ISSUE2167_BEFORE=true`. קובצי המוצר הנוכחיים נשמרו לפני ההחלפה ושוחזרו ב־`finally`; SHA256 אישר שחזור זהה. בתרחיש „לפני” נבדק שאין כרטיס, ובתרחיש „אחרי” נבדק שקיים כרטיס אחד ושאין שגיאת layout.
