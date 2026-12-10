import 'package:otzaria/data/repository/data_repository.dart';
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
    final raw = Settings.getValue<String>('$_keyPrefix$category');
    if (raw == null || raw.isEmpty) return null;
    if (raw == _emptyMarker) return const [];
    return raw.split(_separator).where((name) => name.isNotEmpty).toList();
  }

  /// האם קיימת קביעה לקטגוריה [category].
  static bool hasCategorySettings(String category) {
    if (!Settings.isInitialized) return false;
    final raw = Settings.getValue<String>('$_keyPrefix$category');
    return raw != null && raw.isNotEmpty;
  }

  /// הקטגוריה שממנה תיטען הקביעה עבור [heCategories], או null.
  static String? getActiveCategory(String? heCategories) =>
      findActiveCategory(heCategories, hasCategorySettings);

  /// הסרת הקביעה של [category]. ממתינה לקטלוג, כדי שהעברת הגדרה ישנה
  /// מאותה קטגוריה לא תחזיר את הקביעה אחרי ההסרה.
  static Future<void> reset(String category) async {
    await DataRepository.instance.librarySnapshotForRefresh();
    await Settings.setValue<String?>('$_keyPrefix$category', null);
  }

  /// "כל המפרשים" — נפתר בכל ספר לכל המפרשים הזמינים בו, ולא לשמות מפרשי
  /// הספר שממנו נקבע (issue #6583).
  static const String _allMarker = '__ALL__';

  /// קובע את "כל המפרשים" כמפרשים הקבועים של [category].
  static Future<void> saveAll(String category) =>
      Settings.setValue<String>('$_keyPrefix$category', _allMarker);

  /// האם נקבעו "כל המפרשים" לקטגוריה הרלוונטית ביותר של הספר.
  static bool loadsAll(String? heCategories) {
    final category = getActiveCategory(heCategories);
    return category != null &&
        Settings.getValue<String>('$_keyPrefix$category') == _allMarker;
  }
}
