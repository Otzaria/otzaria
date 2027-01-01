/// אפשרויות הייצוא של "תיקון קוראים" ל-PDF: היקף, מצב עימוד, טורים וגודל דף.
library;

import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;

/// מצב העימוד של הייצוא.
enum TikkunExportMode {
  /// כל טור של השיטה (42/51 שורות) מוקטן לדף PDF אחד.
  originalPages,

  /// השורות זורמות וממלאות כל דף עד סופו; מעבר דף רק בין שורות.
  flow,
}

/// אילו טורים ייכללו בייצוא.
enum TikkunExportColumns { both, stamOnly, nikudOnly }

/// היקף הייצוא.
enum TikkunExportScope {
  /// הטור המוצג כרגע.
  currentColumn,

  /// כל הטורים של הקריאה הנוכחית (פרשה / הפטרה / פרק); בתורה — החומש.
  all,

  /// כל חמשת החומשים.
  wholeTorah,

  /// טווח טורים שנבחר.
  range,

  /// טווח פרקים ופסוקים.
  verseRange,

  /// העמודים השלמים של הפרשה הנוכחית — [TikkunExportOptions.parashaFromColumn]
  /// עד [TikkunExportOptions.parashaToColumn].
  parasha,
}

@immutable
class TikkunExportOptions {
  final TikkunExportScope scope;
  final TikkunExportMode mode;
  final PdfPageFormat pageFormat;
  final TikkunExportColumns columns;

  /// טווח הטורים (0-based, כולל) — רלוונטי רק ב-[TikkunExportScope.range].
  final int fromColumn;
  final int toColumn;

  /// טווח הפסוקים (כולל) — רלוונטי רק ב-[TikkunExportScope.verseRange].
  final int fromChapter;
  final int fromVerse;
  final int toChapter;
  final int toVerse;

  /// טווח העמודים של הפרשה (0-based, כולל) — רלוונטי רק ב-[TikkunExportScope.parasha].
  final int parashaFromColumn;
  final int parashaToColumn;

  const TikkunExportOptions({
    this.scope = TikkunExportScope.currentColumn,
    this.mode = TikkunExportMode.originalPages,
    this.pageFormat = PdfPageFormat.a4,
    this.columns = TikkunExportColumns.both,
    this.fromColumn = 0,
    this.toColumn = 0,
    this.fromChapter = 1,
    this.fromVerse = 1,
    this.toChapter = 1,
    this.toVerse = 1,
    this.parashaFromColumn = 0,
    this.parashaToColumn = 0,
  });

  TikkunExportOptions copyWith({
    TikkunExportScope? scope,
    TikkunExportMode? mode,
    PdfPageFormat? pageFormat,
    TikkunExportColumns? columns,
    int? fromColumn,
    int? toColumn,
    int? fromChapter,
    int? fromVerse,
    int? toChapter,
    int? toVerse,
    int? parashaFromColumn,
    int? parashaToColumn,
  }) => TikkunExportOptions(
    scope: scope ?? this.scope,
    mode: mode ?? this.mode,
    pageFormat: pageFormat ?? this.pageFormat,
    columns: columns ?? this.columns,
    fromColumn: fromColumn ?? this.fromColumn,
    toColumn: toColumn ?? this.toColumn,
    fromChapter: fromChapter ?? this.fromChapter,
    fromVerse: fromVerse ?? this.fromVerse,
    toChapter: toChapter ?? this.toChapter,
    toVerse: toVerse ?? this.toVerse,
    parashaFromColumn: parashaFromColumn ?? this.parashaFromColumn,
    parashaToColumn: parashaToColumn ?? this.parashaToColumn,
  );

  bool get hideStam => columns == TikkunExportColumns.nikudOnly;
  bool get hideNikud => columns == TikkunExportColumns.stamOnly;
}
