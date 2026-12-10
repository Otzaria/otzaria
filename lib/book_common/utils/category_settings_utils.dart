/// עזרי קטגוריה משותפים להגדרות פר-קטגוריה (צורת הדף והתצוגה הרגילה).
///
/// המקור לשרשרת הקטגוריות הוא `heCategories` של הספר ("הלכה, משנה תורה,
/// ספר מדע"), והסריקה תמיד מהקטגוריה הספציפית ביותר לכללית ביותר.
library;

import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

/// קטגוריות כלליות מדי שלא כדאי לשמור עליהן הגדרות.
const List<String> tooGeneralCategories = [
  'אוצריא',
  'הלכה',
  'מדרש',
  'תנ"ך',
  'תלמוד',
  'קבלה',
  'מוסר',
  'מחשבה',
  'שו"ת',
];

/// שרשרת הקטגוריות של [book]: heCategories, ובהיעדרו categoryPath (אותו
/// פורמט פסיקים). ה-fallback חיוני לספרי PDF — heCategories מועשר ברקע רק
/// בספרי טקסט.
String? bookCategoriesSource(Book book) {
  final heCategories = book.heCategories;
  if (heCategories != null && heCategories.trim().isNotEmpty) {
    return heCategories;
  }
  return book.categoryPath;
}

/// מפתחות הקטגוריות של [heCategories], מהכללית לספציפית, בלי הכלליות מדי.
/// כל מפתח הוא הנתיב המלא מהשורש, כי אותו שם חוזר בענפים שונים.
List<String> parseBookCategories(String? heCategories) {
  if (heCategories == null || heCategories.isEmpty) {
    return [];
  }
  final allCategories = heCategories
      .split(',')
      .map((c) => c.trim())
      .where((c) => c.isNotEmpty)
      .toList();
  // שורש הספרייה אינו קטגוריה; בלעדיו המפתח זהה בכל מקורות השרשרת.
  if (allCategories.firstOrNull == 'אוצריא') allCategories.removeAt(0);

  final keys = [
    for (var i = 0; i < allCategories.length; i++)
      if (!tooGeneralCategories.contains(allCategories[i]))
        allCategories.take(i + 1).join(', '),
  ];
  if (keys.isNotEmpty) return keys;
  return [
    for (var i = 1; i <= allCategories.length; i++)
      allCategories.take(i).join(', '),
  ];
}

/// שם התצוגה של מפתח קטגוריה: הקטגוריה עצמה, בלי הנתיב שמעליה.
String categoryDisplayName(String category) => category.split(',').last.trim();

/// הקידומות של הגדרות הקטגוריה בצורת הדף ובמפרשים הקבועים.
const _categorySettingsPrefixes = [
  'page_shape_category_',
  'commentators_category_',
];

/// הסיומות שנשמרות לצד הגדרת קטגוריה (הטורים המוסתרים של צורת הדף).
const _categorySettingsSuffixes = ['', '_hidden_columns'];

/// מעביר הגדרות קטגוריה שגרסאות קודמות שמרו לפי השם בלבד אל הנתיב המלא,
/// כשהשם מזהה ב-[library] קטגוריה אחת. המפתח הישן נמחק.
Future<void> migrateNameOnlyCategorySettings(Library library) async {
  if (!Settings.isInitialized) return;
  final byName = <String, List<Category>>{};
  for (final category in library.getAllCategories()) {
    (byName[category.title] ??= []).add(category);
  }
  final writes = <Future<void>>[];
  for (final MapEntry(key: name, value: categories) in byName.entries) {
    if (categories.length != 1) continue;
    final path = _categoryKey(categories.single);
    if (path == name) continue;
    for (final prefix in _categorySettingsPrefixes) {
      if (Settings.getValue<String>('$prefix$name') == null) continue;
      // שמירה בנתיב המלא שקדמה לטעינת הקטלוג גוברת על ההגדרה הישנה.
      final keepNew = Settings.getValue<String>('$prefix$path') != null;
      for (final suffix in _categorySettingsSuffixes) {
        final value = Settings.getValue<String>('$prefix$name$suffix');
        if (!keepNew && value != null) {
          writes.add(Settings.setValue<String>('$prefix$path$suffix', value));
        }
        writes.add(Settings.setValue<String?>('$prefix$name$suffix', null));
      }
    }
  }
  await Future.wait(writes);
}

/// מפתח ההגדרות של [category]: הנתיב שלה בקטלוג, כמו ב-[parseBookCategories].
String _categoryKey(Category category) {
  final titles = <String>[];
  for (Category? c = category; c != null && c is! Library; c = c.parent) {
    titles.add(c.title);
  }
  return titles.reversed.where((t) => t != 'אוצריא').join(', ');
}

/// קבלת קטגוריית האב הראשית (למשל "משנה תורה" מתוך "הלכה, משנה תורה, ספר מדע").
String? parentBookCategory(String? heCategories) {
  final categories = parseBookCategories(heCategories);
  return categories.isNotEmpty ? categories.first : null;
}

/// הקטגוריה הראשונה בשרשרת (ספציפי→כללי) ש-[hasSettings] מחזיר עליה true.
String? findActiveCategory(
  String? heCategories,
  bool Function(String category) hasSettings,
) {
  final categories = parseBookCategories(heCategories);
  for (var i = categories.length - 1; i >= 0; i--) {
    if (hasSettings(categories[i])) {
      return categories[i];
    }
  }
  return null;
}
