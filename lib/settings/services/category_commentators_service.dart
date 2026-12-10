import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/book_common/utils/commentator_name_matching.dart';
import 'package:otzaria/book_common/utils/category_settings_utils.dart';

/// מפרשים קבועים לקטגוריה בתצוגת הקריאה הרגילה (issue #866).
///
/// שכבת עקיפה מעל ברירת המחדל שמ-seforim.db: נשמרים שמות בסיסיים
/// ("רמב"ן" ולא "רמב"ן על ברכות"), והטעינה סורקת את שרשרת הקטגוריות של
/// הספר מהספציפית לכללית — באותה סמנטיקה של הגדרות הקטגוריה בצורת הדף.
class CategoryCommentatorsService {
  static const String _keyPrefix = 'commentators_category_';
  static const String _separator = '||';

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
    await Settings.setValue<String>(
      '$_keyPrefix$category',
      baseNames.isEmpty ? _emptyMarker : baseNames.join(_separator),
    );
  }

  /// השמות הבסיסיים שנקבעו לקטגוריה הרלוונטית ביותר של הספר, או null
  /// כשאין קביעה. רשימה ריקה = המשתמש קבע במפורש "ללא מפרשים".
  static List<String>? loadBaseNames(String? heCategories) {
    final category = getActiveCategory(heCategories);
    if (category == null) return null;
    final raw = _stored(category);
    if (raw == null) return null;
    if (raw == _emptyMarker) return const [];
    return raw.split(_separator).where((name) => name.isNotEmpty).toList();
  }

  /// האם קיימת קביעה לקטגוריה [category].
  static bool hasCategorySettings(String category) =>
      Settings.isInitialized && _stored(category) != null;

  /// הקביעה השמורה של [category], גם ממפתח של גרסה קודמת.
  static String? _stored(String category) {
    for (final key in categoryStorageKeys(category)) {
      final raw = Settings.getValue<String>('$_keyPrefix$key');
      if (raw != null && raw.isNotEmpty) return raw;
    }
    return null;
  }

  /// הקטגוריה שממנה תיטען הקביעה עבור [heCategories], או null.
  static String? getActiveCategory(String? heCategories) =>
      findActiveCategory(heCategories, hasCategorySettings);

  /// הסרת הקביעה של [category], גם ממפתח של גרסה קודמת — אחרת היא חוזרת.
  static Future<void> reset(String category) => Future.wait([
    for (final key in categoryStorageKeys(category))
      Settings.setValue<String?>('$_keyPrefix$key', null),
  ]);

  /// "כל המפרשים" — נפתר בכל ספר לכל המפרשים הזמינים בו, ולא לשמות מפרשי
  /// הספר שממנו נקבע (issue #6583).
  static const String _allMarker = '__ALL__';

  /// קובע את "כל המפרשים" כמפרשים הקבועים של [category].
  static Future<void> saveAll(String category) =>
      Settings.setValue<String>('$_keyPrefix$category', _allMarker);

  /// האם נקבעו "כל המפרשים" לקטגוריה הרלוונטית ביותר של הספר.
  static bool loadsAll(String? heCategories) {
    final category = getActiveCategory(heCategories);
    return category != null && _stored(category) == _allMarker;
  }
}
