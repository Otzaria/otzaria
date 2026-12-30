import 'dart:convert';

import 'package:otzaria/settings/engine/app_settings_store.dart';

/// הבחירות שמתארות איך המשתמש מדפיס, כפי שבחר אותן בפעם האחרונה (#8476).
///
/// נשמרות כמו יעד ההדפסה — ערך אחד ב-[Settings], בלי פריט במסך ההגדרות. מה
/// ששייך לספר (טווח, המפרשים שנבחרו, ניקוד וטעמים לפי תצוגת הספר) אינו נשמר.
/// שדה חסר או פגום הוא null, והמסך נשאר בברירת המחדל שלו.
class PrintChoices {
  static const settingsKey = 'key-print-choices';

  final String? font;
  final double? fontSize;
  final double? margin;
  final String? pageFormat;
  final String? orientation;
  final int? pagesPerSheet;
  final bool? includeCommentaries;
  final bool? includeCommentaryMarkers;
  final bool? includePersonalNotes;

  const PrintChoices({
    this.font,
    this.fontSize,
    this.margin,
    this.pageFormat,
    this.orientation,
    this.pagesPerSheet,
    this.includeCommentaries,
    this.includeCommentaryMarkers,
    this.includePersonalNotes,
  });

  factory PrintChoices.load() {
    final raw = Settings.getValue<String>(settingsKey);
    Object? decoded;
    try {
      decoded = raw == null ? null : jsonDecode(raw);
    } on FormatException {
      decoded = null;
    }
    if (decoded is! Map) return const PrintChoices();
    T? field<T>(String key) {
      final value = decoded is Map ? decoded[key] : null;
      return value is T ? value : null;
    }

    double? finiteNumber(String key) {
      final value = field<num>(key)?.toDouble();
      return value != null && value.isFinite ? value : null;
    }

    return PrintChoices(
      font: field<String>('font'),
      fontSize: finiteNumber('fontSize'),
      margin: finiteNumber('margin'),
      pageFormat: field<String>('pageFormat'),
      orientation: field<String>('orientation'),
      pagesPerSheet: field<int>('pagesPerSheet'),
      includeCommentaries: field<bool>('includeCommentaries'),
      includeCommentaryMarkers: field<bool>('includeCommentaryMarkers'),
      includePersonalNotes: field<bool>('includePersonalNotes'),
    );
  }

  /// שומר את השדות שניתנו מעל הבחירה השמורה כרגע. נקראת מחדש בכל שמירה:
  /// חלונות חולקים את אותן [Settings], ושדה שבחרו בחלון אחר נשאר.
  static void remember({
    String? font,
    double? fontSize,
    double? margin,
    String? pageFormat,
    String? orientation,
    int? pagesPerSheet,
    bool? includeCommentaries,
    bool? includeCommentaryMarkers,
    bool? includePersonalNotes,
  }) {
    final current = PrintChoices.load();
    final next = PrintChoices(
      font: font ?? current.font,
      fontSize: fontSize ?? current.fontSize,
      margin: margin ?? current.margin,
      pageFormat: pageFormat ?? current.pageFormat,
      orientation: orientation ?? current.orientation,
      pagesPerSheet: pagesPerSheet ?? current.pagesPerSheet,
      includeCommentaries: includeCommentaries ?? current.includeCommentaries,
      includeCommentaryMarkers:
          includeCommentaryMarkers ?? current.includeCommentaryMarkers,
      includePersonalNotes:
          includePersonalNotes ?? current.includePersonalNotes,
    );
    Settings.setValue<String>(
      settingsKey,
      jsonEncode({
        'font': ?next.font,
        'fontSize': ?next.fontSize,
        'margin': ?next.margin,
        'pageFormat': ?next.pageFormat,
        'orientation': ?next.orientation,
        'pagesPerSheet': ?next.pagesPerSheet,
        'includeCommentaries': ?next.includeCommentaries,
        'includeCommentaryMarkers': ?next.includeCommentaryMarkers,
        'includePersonalNotes': ?next.includePersonalNotes,
      }),
    );
  }
}
