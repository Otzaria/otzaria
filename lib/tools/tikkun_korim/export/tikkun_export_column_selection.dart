/// בחירת הטורים והשורות שנכנסים לייצוא "תיקון קוראים": טור, טווח טורים,
/// פרשה, חומש או טווח פסוקים, ותחום בוררי הפסוקים.
library;

import 'dart:collection';
import 'dart:math' as math;

import 'package:otzaria/tools/tikkun_korim/engine/verse_range_slicer.dart';
import 'package:otzaria/tools/tikkun_korim/export/tikkun_export_options.dart';
import 'package:otzaria/tools/tikkun_korim/models/tikkun_models.dart';

/// בוחר מתוך [columns] את הטורים שנכללים ב-[options].
///
/// [currentColumn] הוא הטור המוצג, ומשמש רק ב-[TikkunExportScope.currentColumn].
List<List<TikkunLine>> selectTikkunExportColumns(
  List<List<TikkunLine>> columns,
  TikkunExportOptions options,
  int currentColumn,
) {
  if (columns.isEmpty) return const [];
  final last = columns.length - 1;
  return switch (options.scope) {
    TikkunExportScope.all || TikkunExportScope.wholeTorah => columns,
    TikkunExportScope.currentColumn => [columns[currentColumn.clamp(0, last)]],
    TikkunExportScope.range => _columnSpan(
      columns,
      options.fromColumn,
      options.toColumn,
    ),
    TikkunExportScope.parasha => _columnSpan(
      columns,
      options.parashaFromColumn,
      options.parashaToColumn,
    ),
    TikkunExportScope.verseRange => _sliceColumnsByVerses(columns, options),
  };
}

List<List<TikkunLine>> _columnSpan(
  List<List<TikkunLine>> columns,
  int fromColumn,
  int toColumn,
) {
  final last = columns.length - 1;
  final from = fromColumn.clamp(0, last);
  final to = toColumn.clamp(from, last);
  return columns.sublist(from, to + 1);
}

/// טווח העמודים השלמים (0-based, כולל) של [parasha]: מעמוד פתיחתה ועד העמוד
/// שלפני פתיחת הפרשה הבאה — או עמוד הפתיחה עצמו כשהיא נפתחת באמצעו.
/// `null` כשהפרשה אינה נמצאת.
({int from, int to})? tikkunParashaColumnRange(
  List<List<TikkunLine>> columns,
  String parasha,
) {
  int? from;
  for (var c = 0; c < columns.length; c++) {
    final column = columns[c];
    for (var i = 0; i < column.length; i++) {
      final name = column[i].parashaName;
      if (name == null) continue;
      if (from == null) {
        if (name == parasha) from = c;
      } else if (name != parasha) {
        return (from: from, to: i > 0 || c == from ? c : c - 1);
      }
    }
  }
  return from == null ? null : (from: from, to: columns.length - 1);
}

/// שורות [parasha] בלבד: משורת פתיחתה ועד פתיחת הפרשה הבאה; טורים ריקים נשמטים.
List<List<TikkunLine>> sliceTikkunParashaColumns(
  List<List<TikkunLine>> columns,
  String parasha,
) {
  var started = false;
  final result = <List<TikkunLine>>[];
  for (final column in columns) {
    final kept = <TikkunLine>[];
    for (final line in column) {
      final name = line.parashaName;
      if (!started && name == parasha) started = true;
      if (started && name != null && name != parasha) {
        if (kept.isNotEmpty) result.add(kept);
        return result;
      }
      if (started) kept.add(line);
    }
    if (kept.isNotEmpty) result.add(kept);
  }
  return result;
}

/// השורות שבטווח הפסוקים, לפי הפרק והפסוק הרצים; טורים שנותרו ריקים נשמטים.
List<List<TikkunLine>> _sliceColumnsByVerses(
  List<List<TikkunLine>> columns,
  TikkunExportOptions options,
) {
  var ch = 1;
  var vs = 1;
  final result = <List<TikkunLine>>[];
  for (final column in columns) {
    final kept = <TikkunLine>[];
    for (final line in column) {
      final fromCh = line.sourceFromChapter ?? line.firstChapterNum ?? ch;
      final fromVs = line.sourceFromVerse ?? line.firstVerseNum ?? vs;
      final toCh = line.sourceToChapter ?? fromCh;
      final toVs = line.sourceToVerse ?? fromVs;
      ch = toCh;
      vs = toVs;
      final startsBeforeEnd =
          compareVerse(fromCh, fromVs, options.toChapter, options.toVerse) <= 0;
      final endsAfterStart =
          compareVerse(toCh, toVs, options.fromChapter, options.fromVerse) >= 0;
      if (startsBeforeEnd && endsAfterStart) {
        kept.add(line);
      }
    }
    if (kept.isNotEmpty) result.add(kept);
  }
  return result;
}

/// חותך את טורי התורה לחומש אחד: מהשורה שבה מתחילה [firstParasha] ועד השורה
/// שבה מתחילה [nextBookFirstParasha] (או הסוף). טורים ריקים נשמטים; כשהפרשה
/// הראשונה אינה נמצאת מוחזרים כל הטורים.
List<List<TikkunLine>> sliceTikkunBookColumns(
  List<List<TikkunLine>> columns, {
  required String firstParasha,
  String? nextBookFirstParasha,
}) {
  var started = false;
  final result = <List<TikkunLine>>[];
  for (final column in columns) {
    final kept = <TikkunLine>[];
    for (final line in column) {
      if (!started && line.parashaName == firstParasha) started = true;
      if (started &&
          nextBookFirstParasha != null &&
          line.parashaName == nextBookFirstParasha) {
        if (kept.isNotEmpty) result.add(kept);
        return result;
      }
      if (started) kept.add(line);
    }
    if (kept.isNotEmpty) result.add(kept);
  }
  return started ? result : columns;
}

/// הפרקים שבטורים ומספר הפסוק הגבוה ביותר בכל אחד — תחום בוררי טווח הפסוקים.
SplayTreeMap<int, int> tikkunVerseDomain(List<List<TikkunLine>> columns) {
  final domain = SplayTreeMap<int, int>();
  var ch = 1;
  var vs = 1;
  for (final column in columns) {
    for (final line in column) {
      if (line.sourceVerseMaxByChapter.isNotEmpty) {
        for (final entry in line.sourceVerseMaxByChapter.entries) {
          domain[entry.key] = math.max(domain[entry.key] ?? 1, entry.value);
        }
        ch = line.sourceToChapter ?? ch;
        vs = line.sourceToVerse ?? vs;
        continue;
      }
      ch = line.sourceToChapter ?? line.firstChapterNum ?? ch;
      vs = line.sourceToVerse ?? line.firstVerseNum ?? vs;
      domain[ch] = math.max(domain[ch] ?? 1, vs);
    }
  }
  return domain;
}
