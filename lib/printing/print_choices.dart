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

    return PrintChoices(
      font: field<String>('font'),
      fontSize: field<num>('fontSize')?.toDouble(),
      margin: field<num>('margin')?.toDouble(),
      pageFormat: field<String>('pageFormat'),
      orientation: field<String>('orientation'),
      pagesPerSheet: field<int>('pagesPerSheet'),
      includeCommentaries: field<bool>('includeCommentaries'),
      includeCommentaryMarkers: field<bool>('includeCommentaryMarkers'),
      includePersonalNotes: field<bool>('includePersonalNotes'),
    );
  }

  /// עותק עם השדות שניתנו, שנשמר מיד כבחירה האחרונה.
  PrintChoices remember({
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
    final next = PrintChoices(
      font: font ?? this.font,
      fontSize: fontSize ?? this.fontSize,
      margin: margin ?? this.margin,
      pageFormat: pageFormat ?? this.pageFormat,
      orientation: orientation ?? this.orientation,
      pagesPerSheet: pagesPerSheet ?? this.pagesPerSheet,
      includeCommentaries: includeCommentaries ?? this.includeCommentaries,
      includeCommentaryMarkers:
          includeCommentaryMarkers ?? this.includeCommentaryMarkers,
      includePersonalNotes: includePersonalNotes ?? this.includePersonalNotes,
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
    return next;
  }
}
