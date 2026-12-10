/// עזרי קטגוריה משותפים להגדרות פר-קטגוריה (צורת הדף והתצוגה הרגילה).
///
/// המקור לשרשרת הקטגוריות הוא `heCategories` של הספר ("הלכה, משנה תורה,
/// ספר מדע"), והסריקה תמיד מהקטגוריה הספציפית ביותר לכללית ביותר.
library;

import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';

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

/// מפתחות הקטגוריות של [heCategories], מהכללית לספציפית, בלי הקטגוריות
/// הכלליות מדי. כל מפתח הוא הנתיב המלא מהשורש, כולל קטגוריות־האב שסוננו,
/// כי אותו שם חוזר בענפים שונים ("אחרונים" תחת "הלכה" ותחת "קבלה",
/// issue #6986). למשל: "הלכה, משנה תורה, ספר מדע" →
/// ["הלכה, משנה תורה", "הלכה, משנה תורה, ספר מדע"].
/// אם אין קטגוריות אחרי הסינון, מחזיר את כל הקטגוריות (כולל הכלליות).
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

/// המפתחות שמהם נקראת הגדרה של [category]: הנתיב המלא, ואחריו המפתח שגרסאות
/// קודמות שמרו — השם בלבד — רק כשהשם מזהה בקטלוג קטגוריה אחת (issue #6986).
List<String> categoryStorageKeys(String category) {
  final name = categoryDisplayName(category);
  return [
    category,
    if (name != category && _catalogNameCount(name) == 1) name,
  ];
}

final _nameCounts = Expando<Map<String, int>>();

/// כמה קטגוריות בקטלוג הטעון נקראות [name]; 0 כשהקטלוג עוד לא נטען.
int _catalogNameCount(String name) {
  final library = DataRepository.instance.lastSuccessfulLibrary;
  if (library == null) return 0;
  final counts = _nameCounts[library] ??= _countCategoryNames(library);
  return counts[name] ?? 0;
}

Map<String, int> _countCategoryNames(Library library) {
  final counts = <String, int>{};
  for (final category in library.getAllCategories()) {
    counts.update(category.title, (n) => n + 1, ifAbsent: () => 1);
  }
  return counts;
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
