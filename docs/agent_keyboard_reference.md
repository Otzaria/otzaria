# מקלדת, קיצורים ומיקוד: מדריך למפתחים

המסמך מרכז את הכללים. החוזה המחייב של דיאלוגים הוא ב־`docs/design-system/DESIGN_SYSTEM.md` ‏§3.1, ושל ניווט ופוקוס ב־§6.2 שם.

## 1. מי מקבל את המקש

מקש עובר לפי הסדר הזה, והראשון שמחזיר `handled` עוצר אותו:

1. **`EscapeLayers`** (`lib/widgets/misc/escape_layers.dart`): שכבות צפות בלי פוקוס משלהן: תפריט הקשר, תצוגה מקדימה של קישור, גלילה בלחצן האמצעי, הסיור. השכבה שנרשמה אחרונה ראשונה.
2. **עץ הפוקוס**: הרכיב הממוקד, ואז הוריו עד השורש. כאן פועלים `Focus.onKeyEvent`, ‏`CallbackShortcuts` ו־`Shortcuts` של המסך, כולל קיצורי הספר.
3. **הקיצורים הכלליים** (`lib/shortcuts/keyboard_shortcuts.dart`): רק מקש שאיש לא טיפל בו. לכן קיצור מקומי גובר על קיצור כללי עם אותו צירוף, ושדה שמקלידים בו גובר על שניהם.

- כשהפוקוס בתוך תוסף, הדף ראשון. אוצריא מקבלת רק את הקיצורים שב־`lib/plugins/services/plugin_host_shortcuts.dart`, ו־Escape רק אם הדף לא השתמש בו.
- `HardwareKeyboard.instance.addHandler` רק **צופה** במקש. גם כשהוא מחזיר `true` המקש ממשיך לרכיב הממוקד. לשכבה שצריכה לבלוע מקש משתמשים ב־`EscapeLayers`.
- קיצורים כלליים לא פועלים כשדיאלוג או חלונית צפה פתוחים. זו כוונה, לא תקלה.

## 2. קיצור שהמשתמש יכול לשנות

המקור היחיד לשמות, לברירות המחדל ולרשימה הוא `lib/shortcuts/shortcut_validator.dart`. הנושא, ההסבר ומילות החיפוש במסך הקיצורים הם ב־`lib/shortcuts/catalog/shortcut_catalog.dart`.

- קוראים את הערך דרך `ShortcutValidator.getShortcutValue(key)`, או מ־`SettingsBloc` כשהמסך צריך להיבנות מחדש בשינוי. **ערך ריק פירושו שהמשתמש כיבה את הקיצור**, ואין לחזור ממנו לברירת המחדל.
- משווים אירוע עם `ShortcutHelper.matchesShortcut(event, value)`. לרישום במפה משתמשים ב־`ShortcutHelper.activatorsFromShortcut(value)` ורושמים את **כל** המפעילים: יש בהם גם את הלוח הנומרי ואת `+` של השורה הראשית. בתוך `build` של מסך: `configuredActivators(context, key)`.
- לא כותבים `SingleActivator(..., control: true)` לפעולה שיש לה מפתח בהגדרות.
- מפתח חדש נכנס ל־`shortcutKeys`, ל־`_defaultShortcuts` ול־`shortcutNames`, ולקטלוג. אם הוא צריך לפעול גם מתוך תוסף, גם ל־`PluginHostShortcuts.forwardedSettingKeys`.
- בטקסט שמוצג למשתמש: `formatShortcutForDisplay`. כשהקיצור כבוי לא מציגים סוגריים ריקים.

## 3. מקשי צירוף ומערכות הפעלה

| צורך | משתמשים ב־ |
|---|---|
| מקש חשוף (חץ, Enter, רווח, Page Down) שהרכיב מטפל בו | `ShortcutHelper.hasNoModifiers`. בלי זה הרכיב בולע `Alt+חץ` ודומיו שהמשתמש הגדיר |
| תו שמעביר את ההקלדה לשדה | `ShortcutHelper.isTypingInput` |
| Ctrl במחשב ו־Command ב־Mac וב־iPad (גלגלת, לחיצה) | `ShortcutHelper.isCtrlOrMacCmdOnly`; בלי Shift ו־Alt: `isCtrlOrMacCmdAlone` |
| החלטה לפי משפחת המקלדת של Apple | `ShortcutHelper.usesMacModifiers`, לא `Platform.isMacOS` |

- הערך `ctrl` בהגדרות הוא Command ב־macOS וב־iPad.
- ב־Windows ‏AltGr מגיע כ־Ctrl+Alt. השיטות שבטבלה כבר מבחינות בזה; בדיקה ידנית של `isControlPressed` לא.
- האותיות מזוהות גם בפריסה עברית. סימנים מזוהים לפי המיקום הפיזי ב־macOS וב־Linux.
- `ShortcutValidator.macReservedShortcuts` הם צירופים של מערכת Mac שאין להציע.
- פועלים על `KeyDownEvent`. על `KeyRepeatEvent` פועלים רק בניווט ובגלילה, ולא בפעולה שפותחת, שולחת, מוחקת או סוגרת.

## 4. הספר הפעיל

בתצוגה מפוצלת `TabsState.currentTab` הוא הכרטיסייה כולה (`CombinedTab`), ו־`TabsState.activePane` הוא הספר שהמשתמש עובד בו.

- פעולה על **ספר** (חיפוש, מפרשים, ניווט, הדפסה, קיצור דינמי): `activePane`.
- פעולה על **הכרטיסייה** (מעבר, סגירת הכול): `currentTab`.
- אחרי `await` בודקים שוב `identical(state.activePane, tab)`.

## 5. מיקוד

- **מסך או כרטיסייה** רושמים יעד ב־`FocusRepository.registerTabContentFocusRequester` ומבטלים ב־`dispose`. בלי יעד רשום המקלדת נשארת אצל המסך הקודם.
- **מה שלא רואים לא מקבל פוקוס.** `Opacity(0)`, ‏`IgnorePointer`, ‏`Offstage` ורוחב 0 לא חוסמים את Tab. מוסיפים `ExcludeFocus(excluding: ...)` באותו תנאי. זה נכון גם לפקד שנראה מושבת.
- **חלונית** (`AdaptiveSidePane`, ‏`ContextOverlayPanel`) חוסמת את תוכנה בעצמה כשהיא סגורה. **לשוניות של חלונית** נכנסות ל־`PanelTabView`, לא ל־`TabBarView`.
- שדה בחלונית או בלשונית שנפתחה **באותו אירוע** עדיין לא יכול לקבל פוקוס: `NavPanelSearch.focusField(node)`.
- `Focus` שנועד רק להאזין למקשים מקבל `canRequestFocus: false, skipTraversal: true`. אחרת הוא תחנת Tab ריקה.
- חזרה לכרטיסיית כלי ממקדת את הרכיב שהיה ממוקד בה. קיצורי הכלי רשומים מתחת לעוטף שלו, ולכן מיקוד העוטף לבדו לא מפעיל אותם.
- פעולה שמעלימה את הרכיב הממוקד (נסה שוב, פתיחת ערך) מעבירה את הפוקוס ליעד גלוי.
- לא מבקשים פוקוס בבנייה מחדש, בגלילה או כשהגיעו תוצאות, ולא מחלון שאינו פעיל (`AppWindowKeys.isActiveWindow`).

## 6. דיאלוגים, תפריטים ו־Escape

בונים ב־`AppDialogFrame` או ב־`AppDialog`, וכל החוזה מגיע איתם (`DialogKeyboardNavigator`):

- **Enter** מפעיל את הרכיב הממוקד. משדה חד־שורתי, או כשאין רכיב ממוקד, הוא מפעיל את הפעולה הראשית. Enter עם מקש צירוף או באמצע הרכבת טקסט ב־IME לא מאשר. גוף מותאם משתמש ב־`DialogKeyboardNavigator.isConfirmKey` וב־`focusedControlOwnsEnter`.
- **Escape** סוגר שכבה אחת, גם כשמחזיקים את המקש. תיאור צף (`Tooltip`) פתוח הוא שכבה כזו, והוא בולע Escape בכל התוכנה עד שהוא נסגר. תוכן שמוסתר ונשאר חי נעטף ב־`HiddenContentTickerMode` ולא ב־`TickerMode`, אחרת התיאור נשאר פתוח בלי סוף.
- דיאלוג שמסתכן באובדן נפתח על הבחירה הבטוחה.
- דיאלוג לקריאה בלבד שעלול להיגלל: `scrollBodyWithKeys: true`. לא בטופס או ברשימה לבחירה.
- תפריטים בונים ב־`AppPopupMenuButton` וב־`AppContextMenuRegion`. החץ הראשון נוחת על הפריט הנבחר, ו־Home/End על הקצוות.

## 7. רשימות

| סוג | רכיב | התנהגות |
|---|---|---|
| חיפוש ובחירה בדיאלוג | `SearchSelectionList` | הפוקוס בשדה, חיצים מזיזים סימון, Enter מפעיל את המסומן. בלי סימון, רק כשנשארה התאמה אחת |
| רשימה משלך עם סימון | `MarkedListRow` בתוך `MarkedListFocusGroup` | Tab נוחת על השורה המסומנת, ומקש התפריט או Shift+F10 פותחים את התפריט שלה |
| עץ או רשימה עם פריט נבחר | `NavTreeFocusGroup` | Tab נוחת על הנבחר |
| גלילה אל פריט ברשימה עצלה | `revealListItem` | הזזה מינימלית, אחרי שהפריט נבנה |
| גוף של כלי | `ToolScaffold`, ‏`handleToolPageKey` | מקשי הדפדוף, חץ כשהמיקוד על המסך, רווח |

**מקשי הדפדוף** (`lib/widgets/misc/page_keys.dart`): Flutter ממפה Page Up/Down רק לרשימה שמעל הפוקוס, ולא ממפה Home/End כלל. מסך ראשי יושב ב־`PageView` שאינו נגלל, ולכן מקש שהגיע אליו נבלע.
- אזור עם רשימה ופוקוס מחוץ לה (שדה חיפוש, כותרת, המסך עצמו) נעטף ב־`PageKeysRegion` או קורא ל־`handlePageKeys`. חלונית (`AdaptiveSidePane`, ‏`ContextOverlayPanel`), ‏`ToolScaffold`, דיאלוג והגדרות כבר כוללים את זה.
- `handleLineKeys`: חץ למעלה או למטה כשהפוקוס על המסך עצמו. שניהם יחד: `handleScreenScrollKeys`.
- ברשימה עם סימון Page Up/Down מזיזים את הסימון במספר השורות הגלויות. Home/End נשארים לסמן שבשדה, ו־Ctrl+Home/End הולכים לקצות הרשימה.
- בדיקה של מסך שלם עוטפת אותו ב־`PageView` כזה. בלעדיו היא עוברת גם כשהמקש מת.

הסימון אינו פוקוס. פעולה שיש לשורה בעכבר (לחיצה, תפריט, כפתורים שמופיעים בריחוף) צריכה גם דרך מהמקלדת.

## 8. עריכת טקסט

בשדה טקסט החיצים, Home/End, רווח, Backspace, העתקה והדבקה שייכים לשדה. הורה שמטפל באחד מהם בודק קודם `ShortcutHelper.isEditingText`, וקיצור כללי בודק `ShortcutHelper.shouldIgnoreWhileEditing(event)`. `Option` ב־Mac ו־`AltGr` מקלידים תו; `Alt` ב־Windows וב־Linux לא, ולכן קיצור עם `Alt` פועל גם מתוך שדה.

## 9. הקיצורים

הרשימה המלאה שהמשתמש רואה היא בהגדרות › קיצורים. `Ctrl` הוא Command ב־Mac וב־iPad, אלא אם כתוב אחרת. לפעולות שאינן בטבלה אין ברירת מחדל.

### ניתנים לשינוי

| תחום | ברירות המחדל |
|---|---|
| מסכים | ספרייה `Ctrl+L`, איתור `Ctrl+O`, עיון `Ctrl+R`, חיפוש `Ctrl+Shift+F`, הגדרות `Ctrl+,`, כלים `Ctrl+M` (ב־Mac ‏`Cmd+Shift+M`), סימניות `Ctrl+Shift+B`, היסטוריה `Ctrl+H` (ב־Mac ‏`Cmd+Y`), שולחן עבודה `Ctrl+K`, חלון חדש `Ctrl+Alt+N` |
| כרטיסיות | סגירה `Ctrl+W`, סגירת הכול `Ctrl+Shift+W`, שחזור `Ctrl+Shift+T`, חיפוש כרטיסיות `Ctrl+Shift+A` |
| חלוניות | ניווט `Ctrl+Shift+L`, מפרשים `Ctrl+Shift+C` |
| ספר | חיפוש `Ctrl+F`, התוצאה הבאה והקודמת `F3` ו־`Shift+F3`, הדפסה `Ctrl+P`, סימניה `Ctrl+B`, הערה `Ctrl+N`, דיווח על טעות `Ctrl+Shift+R`, מעבר בין PDF לטקסט `Ctrl+Shift+P`, גודל `Ctrl+=`, `Ctrl+-` ו־`Ctrl+0`, התאמת עמוד `Ctrl+Shift+0`, רענון `F5`, גלילה אוטומטית `Alt+S` |
| ניווט בספר | קטע `Alt+↑/↓`, פרק או דף `Alt+Page Up/Down`, מיקום קודם `Alt+←`. באזור הקריאה: קטע `←/→`, פרק `Ctrl+←/→` |
| לוח שנה | זמנים `Ctrl+T`, אירועים `Ctrl+E`, היום `Ctrl+D`, אירוע חדש `Ctrl+Shift+N`, תצוגה `Ctrl+Shift+E` |
| כלים | סינון בשמור וזכור `Ctrl+S`, עמוד בתיקון קוראים `Ctrl+Page Up/Down` |

### קבועים

| מקום | מקשים |
|---|---|
| כל התוכנה | `Ctrl+Tab` ו־`Ctrl+Shift+Tab` (Control גם ב־Mac), `Ctrl+1` עד `Ctrl+9`, `F11` מסך מלא, `F9` הצמדת הסרגל במסך מלא, `Escape`, `Ctrl`+גלגלת, מקש התפריט או `Shift+F10` |
| ספר טקסט | `Alt+1` ו־`Alt+Shift+1` לכותרת הראשית, `Home`/`End`, חיצים ו־`Page Up/Down`; בצורת הדף רווח ו־`Shift`+רווח |
| PDF | `←/→` ו־`Page Up/Down` לעמוד, `↑/↓` לגלילה, `Home`/`End` לתחילה ולסוף, גם עם `Ctrl` |
| תוצאות חיפוש, רגיל וחכם | `↑/↓`, `Page Up/Down`, `Enter`; בחיפוש החכם גם `Home`/`End` |
| לוח שנה | חצים ליום ולשבוע, `Ctrl`+חצים לחודש ולשנה, `Page Up/Down` לחודש ועם `Shift` לשנה |
| עורך הערה | `Ctrl+Enter` או `Alt+Enter` לשמירה, `Escape` לביטול |

## 10. לפני שמסיימים מסך או רכיב

- [ ] הכול עובד בלי עכבר: פתיחה, מעבר, הפעלה, תפריט, סגירה. אחרי סגירה הפוקוס חוזר למקום הגיוני.
- [ ] Tab לא נעצר על משהו שלא רואים, וגם לא פעמיים על אותו דבר.
- [ ] מקש חשוף נבדק עם Ctrl, Shift, Alt ו־Meta: הוא לא נבלע.
- [ ] החזקת Enter או Escape לא מפעילה פעמיים ולא עוברת לשכבה הבאה.
- [ ] קיצור מההגדרות נבדק אחרי שינוי, אחרי כיבוי, ובמשתנה של macOS.
- [ ] הפעולה נבדקה בתצוגה מפוצלת, בכל אחת מהחלוניות.
- [ ] הבדיקה שולחת מקשים אמיתיים (`tester.sendKeyEvent`, ‏`test/helpers/key_chords.dart`) ולא קוראת ל־callback.
- [ ] בדיקה עם `TargetPlatformVariant` היא הדמיה. היא לא תחליף לריצה על המערכת עצמה.

החוזים נבדקים ב־`test/design_system/contracts/dialog_keyboard_contract_test.dart`, ‏`keyboard_navigation_contract_test.dart` ו־`anchored_popover_contract_test.dart` שבאותה תיקייה, והקיצורים ב־`test/shortcuts/`.
