/// עזרי קטגוריה משותפים להגדרות פר-קטגוריה (צורת הדף והתצוגה הרגילה).
///
/// המקור לשרשרת הקטגוריות הוא `heCategories` של הספר ("הלכה, משנה תורה,
/// ספר מדע"), והסריקה תמיד מהקטגוריה הספציפית ביותר לכללית ביותר.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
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
  final allCategories = _bookCategoryParts(heCategories);
  // לספר בקטגוריה כללית שאין תחתיה יעד ספציפי, העלה עדיין יעד שמירה.
  final splitLeaf = allCategories.reversed
      .takeWhile(_isTooGeneral)
      .any(_isLegacySplitCategory);
  final keys = [
    for (var i = 0; i < allCategories.length; i++)
      if (!_isTooGeneral(allCategories[i]) ||
          (splitLeaf && i == allCategories.length - 1))
        allCategories.take(i + 1).join(', '),
  ];
  if (keys.isNotEmpty) return keys;
  return [
    for (var i = 1; i <= allCategories.length; i++)
      allCategories.take(i).join(', '),
  ];
}

/// תיקיית התצוגה לפי כללי ההשוואה שלפיהם נשמרו העדפות המיקום וסוג התצוגה.
String? viewModeCategoryPath(String? heCategories) {
  final parts = _bookCategoryParts(heCategories);
  if (parts.isEmpty) return null;

  final end =
      parts.lastIndexWhere((part) => !tooGeneralCategories.contains(part)) + 1;
  return end == 0 ? parts.join(', ') : parts.take(end).join(', ');
}

/// שם התצוגה של מפתח קטגוריה: הקטגוריה עצמה, בלי הנתיב שמעליה.
String categoryDisplayName(String category) => category.split(',').last.trim();

bool _isTooGeneral(String category) =>
    tooGeneralCategories.contains(category.replaceAll('״', '"'));

bool _isLegacySplitCategory(String category) =>
    !tooGeneralCategories.contains(category) && _isTooGeneral(category);

List<String> _categoryParts(String path) =>
    path.split(',').map((c) => c.trim()).where((c) => c.isNotEmpty).toList();

List<String> _bookCategoryParts(String? path) {
  if (path == null || path.isEmpty) return [];
  final parts = _categoryParts(path);
  // שורש הספרייה אינו קטגוריה; בלעדיו המפתח זהה בכל מקורות השרשרת.
  if (parts.firstOrNull == 'אוצריא') parts.removeAt(0);
  return parts;
}

/// הקידומות של הגדרות הקטגוריה בצורת הדף ובמפרשים הקבועים.
const pageShapeCategorySettingsPrefix = 'page_shape_category_';
const commentatorsCategorySettingsPrefix = 'commentators_category_';
const _categorySettingsPrefixes = [
  pageShapeCategorySettingsPrefix,
  commentatorsCategorySettingsPrefix,
];

const categoryHiddenColumnsSuffix = '_hidden_columns';
const categoryCommentatorsResetMarker = '__CATEGORY_SETTINGS_REMOVED__';
const _hashPrefix = 'sha256:';

/// Hive שומר את אורך המפתח בבית אחד. משאירים מקום גם לסיומת הטורים.
String categorySettingsStorageKey(String prefix, String path) {
  final key = '$prefix$path';
  const maxLength = 255 - categoryHiddenColumnsSuffix.length;
  if (!path.startsWith(_hashPrefix) &&
      !path.endsWith(categoryHiddenColumnsSuffix) &&
      (key.length * 3 <= maxLength || utf8.encode(key).length <= maxLength)) {
    return key;
  }
  return _hashedCategorySettingsKey(prefix, path);
}

String _hashedCategorySettingsKey(String prefix, String path) =>
    '$prefix$_hashPrefix${sha256.convert(utf8.encode(path))}';

/// שינוי לספרים בקטגוריה כללית עצמה לא משנה את ברירת המחדל הישנה לענפיה.
String categorySettingsWriteKey(String prefix, String category) =>
    _isLegacySplitCategory(categoryDisplayName(category))
    // פסיק בתחילת הנתיב מפריד את מפתח הכתיבה ממפתחות של נתיבים רגילים.
    ? _hashedCategorySettingsKey(prefix, ', $category')
    : categorySettingsStorageKey(prefix, category);

Iterable<String> _legacySplitCategoryPaths(String category) sync* {
  final parts = _categoryParts(category);
  for (var i = parts.length - 1; i >= 0; i--) {
    if (i < parts.length - 1 && !_isTooGeneral(parts[i])) break;
    if (_isLegacySplitCategory(parts[i])) yield parts.take(i + 1).join(', ');
  }
}

/// איפוס לענף מונע חזרה לבחירה שהייתה שמורה לפני ההפרדה.
bool hasSplitCategorySettingsFallback(String category) =>
    _legacySplitCategoryPaths(category).isNotEmpty;

/// מפתח הקריאה בפועל, כולל בחירה שהייתה שמורה לכל הקטגוריה לפני ההפרדה.
String? categorySettingsReadKey(String prefix, String category) {
  final key = categorySettingsWriteKey(prefix, category);
  final value = Settings.getValue<String>(key);
  if (value != null) {
    return value == categoryCommentatorsResetMarker ? null : key;
  }
  for (final path in _legacySplitCategoryPaths(category)) {
    final legacyKey = categorySettingsStorageKey(prefix, path);
    final legacyValue = Settings.getValue<String>(legacyKey);
    if (legacyValue != null && legacyValue != categoryCommentatorsResetMarker) {
      return legacyKey;
    }
  }
  return null;
}

final _pendingCategoryMigrations = <String, Future<void>>{};

/// שמירה ואיפוס ממתינים רק להעברה שכבר החלה עבור אותו מפתח.
Future<void>? pendingCategorySettingsMigration(String key) =>
    _pendingCategoryMigrations[key];

/// מעביר הגדרות שנשמרו לפי השם בלבד כשהשם מזהה ב-[library] קטגוריה יחידה.
Future<void> migrateNameOnlyCategorySettings(Library library) async {
  if (!Settings.isInitialized) return;
  final byName = <String, Category?>{};
  for (final category in library.getAllCategories()) {
    // הקורא הישן פיצל גם פסיקים מתוך כותרת כמו "נתיבות המשפט, ביאורים".
    // רק החלק האחרון מצביע על הקטגוריה כולה. חלקים קודמים עדיין נספרים
    // כדי שלא להעביר בחירה כזו בטעות לקטגוריה אמיתית בעלת אותו שם.
    final parts = _categoryParts(category.title);
    for (final name in parts.toSet()) {
      byName[name] = !byName.containsKey(name) && name == parts.last
          ? category
          : null;
    }
  }
  final writes = <Future<void>>[];
  for (final MapEntry(key: name, value: category) in byName.entries) {
    if (category == null) continue;
    late final path = _categoryKey(category);
    for (final prefix in _categorySettingsPrefixes) {
      final oldKey = '$prefix$name';
      if (Settings.getValue<String>(oldKey) == null) continue;
      if (path.isEmpty) break;
      final key = categorySettingsStorageKey(prefix, path);
      if (key == oldKey) continue;
      writes.add(
        _pendingCategoryMigrations[key] ??=
            _migrateCategorySetting(
              oldKey: oldKey,
              key: key,
              category: path,
              withHiddenColumns: prefix == pageShapeCategorySettingsPrefix,
            ).whenComplete(() {
              _pendingCategoryMigrations.remove(key);
            }),
      );
    }
  }
  await Future.wait(writes);
}

Future<void> _migrateCategorySetting({
  required String oldKey,
  required String key,
  required String category,
  required bool withHiddenColumns,
}) async {
  try {
    final value = Settings.getValue<String>(oldKey);
    if (value == null) return;
    final oldVisibilityKey = '$oldKey$categoryHiddenColumnsSuffix';
    final hidden = withHiddenColumns
        ? Settings.getValue<String>(oldVisibilityKey)
        : null;
    if (Settings.getValue<String>(key) == null) {
      // כותבים את הטורים לפני התצורה: התצורה היא הסימן שהיעד הושלם.
      if (hidden != null) {
        await Settings.setValue<String>(
          '$key$categoryHiddenColumnsSuffix',
          hidden,
        );
      }
      await Settings.setValue<String>(key, value);
    }
    // ייתכן שהקטלוג הנוכחי חסר שורש שעדיין משתמש במפתח כמקור לענפים.
    if (!_isLegacySplitCategory(categoryDisplayName(category))) {
      if (hidden != null) {
        await Settings.setValue<String?>(oldVisibilityKey, null);
      }
      await Settings.setValue<String?>(oldKey, null);
    }
    if (!withHiddenColumns &&
        !hasSplitCategorySettingsFallback(category) &&
        Settings.getValue<String>(key) == categoryCommentatorsResetMarker) {
      await Settings.setValue<String?>(key, null);
    }
  } catch (error, stackTrace) {
    debugPrint('Category settings migration failed: $error\n$stackTrace');
  }
}

/// מפתח ההגדרות של [category]: הנתיב שלה בקטלוג, כמו ב-[parseBookCategories].
String _categoryKey(Category category) {
  final titles = <String>[];
  for (Category? c = category; c != null && c is! Library; c = c.parent) {
    titles.add(c.title);
  }
  final parts = _categoryParts(titles.reversed.join(', '));
  if (parts.firstOrNull == 'אוצריא') parts.removeAt(0);
  return parts.join(', ');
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
