import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/search/settings_search_index.g.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/shortcuts/shortcut_query.dart';
import 'package:otzaria/settings/shortcuts/shortcut_search_entries.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';

/// אינדקס חיפוש בהגדרות. הפריטים עצמם מוצהרים בכל טאב/פנל בנפרד
/// (כ-`static const List<SettingsSearchEntry> searchEntries`),
/// והאיחוד נוצר אוטומטית אל קובץ `settings_search_index.g.dart`
/// (gitignored — לא נדחף לרפו).
///
/// **שתי דרכים לייצור הקובץ:**
/// 1. אוטומטית — `hook/build.dart` רץ על `flutter run` / `flutter build`.
/// 2. ידנית / CI — `dart run tool/generate_search_index.dart`.
///
/// **CI workflow** — הוסף לפני `flutter analyze` / `flutter test`:
/// ```yaml
/// - run: flutter pub get
/// - run: dart run tool/generate_search_index.dart
/// - run: flutter analyze
/// ```
///
/// **כדי להוסיף פריט חיפוש**: ערוך את `static const searchEntries`
/// שבטאב הרלוונטי. הקובץ המאוחד יתעדכן אוטומטית בבנייה הבאה. פריטי הקיצורים
/// נגזרים מקטלוג הפעולות ([ShortcutSearchEntries]) ואינם מוצהרים בטאב.
class SettingsSearchIndex {
  /// הציון הנמוך ביותר של התאמה בכותרת ([SettingsSearchEntry.matchScore]).
  static const int _titleMatch = 40;
  static const int _settingFirst = 1000;

  static final List<SettingsSearchEntry> allEntries = [
    ...kGeneratedSettingsSearchEntries,
    ...ShortcutSearchEntries.all,
  ];

  /// מחפש לפי שאילתה ומחזיר תוצאות מסודרות לפי ציון התאמה.
  ///
  /// [language] היא שפת התצוגה של ההגדרות; בשפה שאינה עברית מחפשים גם
  /// בטקסטים המתורגמים, והמקור העברי נשאר בר-חיפוש.
  /// [extraEntries] הם פריטים שנקבעים בזמן ריצה, כמו התוספים המותקנים.
  static List<SettingsSearchEntry> search(
    String query, {
    SettingsLanguage language = SettingsLanguage.source,
    List<SettingsSearchEntry> extraEntries = const [],
  }) {
    final normalized = SettingsSearchEntry.normalize(query);
    if (normalized.isEmpty) return const [];

    final keys = ShortcutQuery(query);
    final shortcuts = keys.isKeys && Settings.isInitialized
        ? ShortcutTable.read()
        : null;
    final scored = <(int, SettingsSearchEntry)>[];
    for (final entry in [...allEntries, ...extraEntries]) {
      var score = entry.matchScoreIn(normalized, language);
      if (ShortcutSearchEntries.isRow(entry)) {
        if (shortcuts != null &&
            ShortcutSearchEntries.usesKeys(entry, keys, shortcuts)) {
          score += _titleMatch;
        }
      } else if (score >= _titleMatch) {
        // הגדרה שמתאימה בכותרת קודמת לקיצורים של פעולות.
        score += _settingFirst;
      }
      if (score > 0) scored.add((score, entry));
    }
    scored.sort((a, b) => b.$1.compareTo(a.$1));
    return scored.map((p) => p.$2).toList();
  }
}
