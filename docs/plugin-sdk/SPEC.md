# spec.json — מפרט ה-SDK המכונה-קריא

`docs/plugin-sdk/spec.json` הוא הייצוג המכונה-קריא של ממשק התוספים: המתודות,
ההרשאה והגרסה המינימלית של כל אחת, ההרשאות התקפות, האירועים, מדיניות ההגדרות
שתוסף רשאי לקרוא, תבנית אייקוני הלשוניות, סכימת `when` וספי הגרסאות של כללי הוולידציה.

קבועי האפליקציה הם מקור הנתונים. החבילה `otzaria-plugin-validator` מממשת את
כללי ה-JS וצורכת עותק מחולל של הנתונים; אתר החנות (`Otzaria_Website`) צורך
את אותה חבילה. מדיניות החנות, כגון שדות פרסום נדרשים, נשארת באתר.

## מי מייצר, ומתי

הקובץ **מחולל** — אין לערוך אותו ביד:

```bash
dart run tool/plugins/generate_plugin_spec.dart          # כותב
dart run tool/plugins/generate_plugin_spec.dart --check   # רק בודק, יוצא 1 אם מיושן
```

המחולל מייבא את קטלוג שיטות ה-SDK ואת מודל תנאי `when`, שהם Dart טהור ללא תלות ב-Flutter.
את יתר הקבועים הוא קורא מקוד האפליקציה באמצעות AST:

| מקור | מה נלקח |
|---|---|
| `lib/plugins/models/plugin_api_catalog.dart` | שיטות מתועדות ופנימיות, הרשאות הגשר והאריזה, גרסאות מינימום ורמזי הרשאות |
| `lib/plugins/services/plugin_extended_validator.dart` | `_knownEvents`, `_whenConditionMinVersion`, `_headlessMinVersion`, `_folderAccessPermissionMinVersion` |
| `lib/plugins/services/plugin_design_rules.dart` | `designRules`: מילות המפתח המותרות ב-`font-family` ובצבע, הסלקטור של הסרגל העליון, כללי @ שאינם נבדקים, והודעות הכשל של בדיקת העיצוב |
| `lib/plugins/models/plugin_valid_permissions.dart` | `pluginValidPermissions`, `pluginBaselinePermissions`, `pluginLegacyPermissionAliases` |
| `lib/plugins/models/plugin_network_permission_mode.dart` | `pluginStrictNetworkPermissionsVersion` מתפרסם כ-`versions.strictNetworkPermissions` |
| `lib/plugins/models/plugin_when_condition.dart` | `whenConditions`: סוגי הצמתים, אופרטורי העלים ומגבלות הגודל והעומק |
| `lib/plugins/models/plugin_manifest.dart` | `toolTabIconNamePattern` מתפרסם כ-`manifest.toolTabIconNamePattern` |
| `lib/plugins/services/plugin_manifest_validator.dart` | `validStabilityValues` |
| `lib/plugins/services/plugin_settings_access_policy.dart` | `blockedSubstrings` / `blockedPrefixes` / `blockedKeys` |

**הוספת API חדש דורשת רשומה בקטלוג** — הגשר, הוולידטורים והמחולל משתמשים בה.
הרשאת הגשר גוברת במפרט; כשאין כזו, מפורסמת הרשאת האריזה. כך פעולות רשת
ממשיכות לפרסם `network.access` אף שההרשאה בפועל נבדקת לפי היעד.
מפת רמזי ההרשאות חלקית במכוון, ונקבעת בשדה `hasPermissionHint`.
אם שם קבוע משתנה, המחולל נכשל בקול (`PluginSpecError`) ולא מייצר מפרט חסר.

## מה נכשל אם שוכחים

* `test/plugins/plugin_spec_freshness_test.dart` מריץ את המחולל ומשווה לדיסק —
  `spec.json` מיושן מפיל את הבנייה.
* ב-CI (`.github/workflows/flutter_tests.yml`, job `analyze`) רץ
  `generate_plugin_spec.dart --check` לפני `flutter analyze`.

## איך המפרט נצרך

החבילה מצרפת את המפרט, ולכן בדיקותיה זמינות גם ללא רשת. האתר צורך את המפרט
ואת פונקציות הוולידציה דרך החבילה, בלי לנהל עותק נוסף של המפרט או של הכללים:

| מאגר | מקור הנתונים והכללים | רענון |
|---|---|---|
| `otzaria-plugin-validator` | `src/spec.json`, עם קומיט המקור ב-`src/spec-source.json` | `npm run sync:spec`; תהליך מתוזמן מכין PR לעדכון |
| `Otzaria_Website` | התלות `otzaria-plugin-validator` | עדכון התלות וקובץ הנעילה, עם בדיקות האתר |

`npm run test:spec-drift` משווה את כל שדות המפרט לקומיט המקור המוצמד. כך
שינוי חדש ב-`dev` אינו מכשיל PR בלתי קשור בוולידטור. בדיקה יזומה מול `dev`
זמינה באמצעות `npm run test:spec-drift -- --live`. תהליך הסנכרון בודק עדכונים
כל שש שעות, מריץ בדיקות ופותח PR אחד ממתין; הוא אינו ממזג אותו אוטומטית.

יש למזג את המפרט המחולל ל-`Otzaria/otzaria@dev` לפני סנכרון החבילה. אחרי
שחרור החבילה מעדכנים את תלות האתר. אחזור חי של קטלוג ה-API יכול להוסיף
שיטות מוכרות, אך אינו מחליף עדכון של החבילה עבור שינוי בלוגיקת הוולידציה.

## כללי העיצוב (`designRules`)

בדיקת העיצוב ("מראה תואם לאוצריא") קיימת ב-Dart (`PluginExtendedValidator`)
ובחבילת ה-JS המשותפת. כללי העיצוב נמצאים כנתונים ב-`plugin_design_rules.dart`
ומתפרסמים ב-`designRules`: `colorKeywords`, `fontFamilyKeywords`,
`topBarSelectorPattern`, `skippedAtRules` ו-`hints` (הסיומת של הודעת הכשל לכל
סוג). `plugin_design_rules_test.dart` מוודא שהפרסום שווה לקבועים. חבילת ה-JS
קוראת את `designRules` מהמפרט, והאתר משתמש במימוש שלה. בדיקת הסחיפה משווה
גם את הכללים האלה למקור המוצמד.

## סף הפרדת הרשאות רשת

`versions.strictNetworkPermissions` נגזר מאותו קבוע שמפעיל את הפרדת
`network.access` ו-`network.localhost` באפליקציה. הוולידטור משווה אליו את
`minAppVersion`: ממנו ומעלה הרשאה חסרה לסוג היעד היא שגיאה, ולפניו אזהרה.
בזמן ריצה קובעת גרסת האפליקציה המותקנת. השוואת גרסאות כוללת גם רכיב hotfix
רביעי, ולכן `0.9.98.1` חדשה מ-`0.9.98`.

## תנאים ואייקונים

`whenConditions` מפרסם את סוגי הצמתים, אופרטורי העלים ואת מגבלות הפרסור מתוך
`PluginWhenCondition`. בדיקת טיפוס הערך של כל אופרטור נשארת במימוש הוולידטור;
הוספת אופרטור דורשת עדכון המימוש ב-JS, לצד רענון המפרט.
`manifest.toolTabIconNamePattern` נגזר מהתבנית שמשמשת את המניפסט עצמו, לרבות
התחיליות `otzaria:` ו-`fluent:`. כרגע התבנית משתמשת בדגלי ברירת המחדל; הוספת
דגלים תכשיל את המחולל עד שיפורסם חוזה מתאים לצרכני ה-JS.

`permissionMinVersions` היא מפה חלקית: נכללים בה רק ספי גרסה מפורשים להרשאות
מוצהרות, כיום `fs.folder_access`. גרסת מינימום של מתודת API אינה הופכת אוטומטית
לגרסת המינימום של ההרשאה שהיא משתמשת בה.

## מדיניות ההגדרות מועברת ככללים, לא כרשימה

מ-0.9.97 `PluginSettingsAccessPolicy` הופכה ל-**blocklist**: כל הגדרה קריאה
למעט מה שחסום. לכן `settings` במפרט מכיל את שלושת הכללים
(`blockedSubstrings`, `blockedPrefixes`, `blockedKeys`) ולא רשימת היתר.
חבילת ה-JS משחזרת את `isBlocked` באותו סדר ובאותו נירמול (trim + lowercase),
והאתר משתמש בפונקציה שלה. שינוי באלגוריתם עצמו דורש עדכון בקוד החבילה;
המפרט מעביר נתונים, לא קוד.

## מה *לא* במפרט

כללים שאין להם קבוע מקביל באפליקציה נשארים מקומיים לכלי ה-JS ומסומנים שם
כ-`VALIDATOR-LOCAL`, למשל סף גרסה להרשאה שאינה מופיעה ב-`permissionMinVersions`.
כללי ניתוח הכתובות ב-`network.allowlist`
והגדרת hosts מקומיים אינם חלק מהמפרט; סף הגרסה של הפרדת ההרשאות כן מפורסם בו.
