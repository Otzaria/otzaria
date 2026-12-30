import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/book_common/utils/commentator_name_matching.dart';
import 'package:otzaria/book_common/utils/category_settings_utils.dart';

/// מפרשים קבועים לקטגוריה בתצוגת הקריאה הרגילה (issue #866).
///
/// שכבת עקיפה מעל ברירת המחדל שמ-seforim.db: נשמרים שמות בסיסיים
/// ("רמב"ן" ולא "רמב"ן על ברכות"), והטעינה סורקת את שרשרת הקטגוריות של
/// הספר מהספציפית לכללית — באותה סמנטיקה של הגדרות הקטגוריה בצורת הדף.
class CategoryCommentatorsService {
  static const String _separator = '||';

  static String _key(String category) =>
      categorySettingsWriteKey(commentatorsCategorySettingsPrefix, category);

  static String? _read(String category) {
    final key = categorySettingsReadKey(
      commentatorsCategorySettingsPrefix,
      category,
    );
    return key == null ? null : Settings.getValue<String>(key);
  }

  static String _legacyKey(String category) =>
      '$commentatorsCategorySettingsPrefix${categoryDisplayName(category)}';

  /// בחירה ריקה שנשמרה במפורש (להבדיל מהיעדר קביעה).
  static const String _emptyMarker = '__EMPTY__';

  /// שומר את [selection] כמפרשים הקבועים של [category], בשמות בסיסיים.
  static Future<void> save(
    String category,
    List<String> selection, {
    required String bookTitle,
  }) async {
    final baseNames = <String>[];
    for (final name in selection) {
      final base = commentatorBaseName(
        name,
        commentedBookTitle: bookTitle,
      );
      if (base != null && base.isNotEmpty && !baseNames.contains(base)) {
        baseNames.add(base);
      }
    }
    await _save(
      category,
      baseNames.isEmpty ? _emptyMarker : baseNames.join(_separator),
    );
  }

  /// השמות הבסיסיים שנקבעו לקטגוריה הרלוונטית ביותר של הספר, או null
  /// כשאין קביעה. רשימה ריקה = המשתמש קבע במפורש "ללא מפרשים".
  static List<String>? loadBaseNames(String? heCategories) {
    final category = getActiveCategory(heCategories);
    if (category == null) return null;
    final raw = _read(category);
    if (raw == null || raw.isEmpty) return null;
    if (raw == _emptyMarker) return const [];
    return raw.split(_separator).where((name) => name.isNotEmpty).toList();
  }

  /// האם קיימת קביעה לקטגוריה [category].
  static bool hasCategorySettings(String category) {
    if (!Settings.isInitialized) return false;
    return _read(category)?.isNotEmpty ?? false;
  }

  /// הקטגוריה שממנה תיטען הקביעה עבור [heCategories], או null.
  static String? getActiveCategory(String? heCategories) =>
      findActiveCategory(heCategories, hasCategorySettings);

  /// ייתכן שהעברה מהשם תשנה את הבחירה שתיטען לספר.
  static bool hasLegacySettingsFor(String? heCategories) {
    if (!Settings.isInitialized) return false;
    for (final category in parseBookCategories(heCategories).reversed) {
      final key = _key(category);
      final fullKey = categorySettingsStorageKey(
        commentatorsCategorySettingsPrefix,
        category,
      );
      final saved =
          Settings.getValue<String>(key) ??
          (key == fullKey ? null : Settings.getValue<String>(fullKey));
      if (saved != null) {
        if (saved.isNotEmpty && saved != categoryCommentatorsResetMarker) {
          return false;
        }
        continue;
      }
      final oldKey = _legacyKey(category);
      if (fullKey != oldKey &&
          Settings.getValue<String>(oldKey)?.isNotEmpty == true) {
        return true;
      }
    }
    return false;
  }

  /// מסמן איפוס גם כשהקביעה יכולה לחזור ממפתח ישן או מקטגוריה שפוצלה.
  static Future<void> reset(String category) async {
    final key = _key(category);
    final pending = pendingCategorySettingsMigration(key);
    if (pending != null) await pending;
    final oldKey = _legacyKey(category);
    final hasLegacySetting =
        hasSplitCategorySettingsFallback(category) ||
        (oldKey != key && Settings.getValue<String>(oldKey) != null);
    await Settings.setValue<String?>(
      key,
      hasLegacySetting ? categoryCommentatorsResetMarker : null,
    );
  }

  /// "כל המפרשים" — נפתר בכל ספר לכל המפרשים הזמינים בו, ולא לשמות מפרשי
  /// הספר שממנו נקבע (issue #6583).
  static const String _allMarker = '__ALL__';

  /// קובע את "כל המפרשים" כמפרשים הקבועים של [category].
  static Future<void> saveAll(String category) => _save(category, _allMarker);

  static Future<void> _save(String category, String value) async {
    final key = _key(category);
    final pending = pendingCategorySettingsMigration(key);
    if (pending != null) await pending;
    await Settings.setValue<String>(key, value);
  }

  /// האם נקבעו "כל המפרשים" לקטגוריה הרלוונטית ביותר של הספר.
  static bool loadsAll(String? heCategories) {
    final category = getActiveCategory(heCategories);
    return category != null && _read(category) == _allMarker;
  }
}
