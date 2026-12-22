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

/// קטגוריות כלליות מדי שלא כדאי לשמור עליהן הגדרות. ההשוואה מנורמלת:
/// ב-seforim.db השמות בגרשיים עבריים ("תנ״ך", "שו״ת", issue #7834).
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
  final allCategories = _categoryParts(heCategories);
  // שורש הספרייה אינו קטגוריה; בלעדיו המפתח זהה בכל מקורות השרשרת.
  if (allCategories.firstOrNull == 'אוצריא') allCategories.removeAt(0);

  final keys = [
    for (var i = 0; i < allCategories.length; i++)
      if (!_isTooGeneral(allCategories[i]))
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

final _tooGeneralCategoryTitles = tooGeneralCategories
    .map(normalizeBookTitle)
    .toSet();

bool _isTooGeneral(String category) =>
    _tooGeneralCategoryTitles.contains(normalizeBookTitle(category));

List<String> _categoryParts(String path) =>
    path.split(',').map((c) => c.trim()).where((c) => c.isNotEmpty).toList();

/// הקידומות של הגדרות הקטגוריה בצורת הדף ובמפרשים הקבועים.
const pageShapeCategorySettingsPrefix = 'page_shape_category_';
const commentatorsCategorySettingsPrefix = 'commentators_category_';
const _categorySettingsPrefixes = [
  pageShapeCategorySettingsPrefix,
  commentatorsCategorySettingsPrefix,
];

const categoryHiddenColumnsSuffix = '_hidden_columns';
const categoryCommentatorsResetMarker = '__CATEGORY_SETTINGS_REMOVED__';

/// Hive שומר את אורך המפתח בבית אחד. משאירים מקום גם לסיומת הטורים.
String categorySettingsStorageKey(String prefix, String path) {
  const hashPrefix = 'sha256:';
  final key = '$prefix$path';
  const maxLength = 255 - categoryHiddenColumnsSuffix.length;
  if (!path.startsWith(hashPrefix) &&
      !path.endsWith(categoryHiddenColumnsSuffix) &&
      (key.length * 3 <= maxLength || utf8.encode(key).length <= maxLength)) {
    return key;
  }
  return '$prefix$hashPrefix${sha256.convert(utf8.encode(path))}';
}

final _pendingCategoryMigrations = <String, Future<void>>{};

/// שמירה ואיפוס ממתינים רק להעברה שכבר החלה עבור אותו מפתח.
Future<void>? pendingCategorySettingsMigration(String key) =>
    _pendingCategoryMigrations[key];

/// מעביר הגדרות קטגוריה שגרסאות קודמות שמרו לפי השם בלבד אל הנתיב המלא,
/// כשהשם מזהה ב-[library] קטגוריה אחת. המפתח הישן נמחק.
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
              withHiddenColumns: prefix == pageShapeCategorySettingsPrefix,
            ).whenComplete(() {
              _pendingCategoryMigrations.remove(key);
            }),
      );
    }
  }
  await Future.wait(writes);
  await _splitTooGeneralCategorySettings(library);
}

/// גרסאות קודמות שמרו בחירה לכל "תנ״ך" או "שו״ת", כי הגרשיים העבריים לא זוהו
/// כקטגוריה כללית מדי (issue #7834). הבחירה עוברת לכל ענף שאין לו בחירה משלו,
/// ומשם כל ענף נשמר לחוד. המפתח הישן נמחק רק כשכל הענפים קיבלו אותה.
/// קטגוריה שיש בה ספרים ישירות (למשל "קבלה") נשארת: זה יעד השמירה שלהם.
Future<void> _splitTooGeneralCategorySettings(Library library) async {
  for (final category in library.getAllCategories()) {
    if (tooGeneralCategories.contains(category.title) ||
        !_isTooGeneral(category.title) ||
        category.books.isNotEmpty) {
      continue;
    }
    final path = _categoryKey(category);
    if (path.isEmpty || category.subCategories.isEmpty) continue;
    for (final prefix in _categorySettingsPrefixes) {
      final oldKey = categorySettingsStorageKey(prefix, path);
      final value = Settings.getValue<String>(oldKey);
      if (value == null) continue;
      final withHiddenColumns = prefix == pageShapeCategorySettingsPrefix;
      final keys = [
        if (value != categoryCommentatorsResetMarker)
          for (final child in category.subCategories)
            categorySettingsStorageKey(prefix, _categoryKey(child)),
      ];
      for (final key in keys) {
        await (_pendingCategoryMigrations[key] ??=
            _migrateCategorySetting(
              oldKey: oldKey,
              key: key,
              withHiddenColumns: withHiddenColumns,
              keepOld: true,
            ).whenComplete(() {
              _pendingCategoryMigrations.remove(key);
            }));
      }
      if (keys.any((key) => Settings.getValue<String>(key) == null)) continue;
      try {
        if (withHiddenColumns) {
          await Settings.setValue<String?>(
            '$oldKey$categoryHiddenColumnsSuffix',
            null,
          );
        }
        await Settings.setValue<String?>(oldKey, null);
      } catch (error, stackTrace) {
        debugPrint('Category settings migration failed: $error\n$stackTrace');
      }
    }
  }
}

Future<void> _migrateCategorySetting({
  required String oldKey,
  required String key,
  required bool withHiddenColumns,
  bool keepOld = false,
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
    if (!keepOld) {
      if (hidden != null) {
        await Settings.setValue<String?>(oldVisibilityKey, null);
      }
      await Settings.setValue<String?>(oldKey, null);
    }
    if (!withHiddenColumns &&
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
