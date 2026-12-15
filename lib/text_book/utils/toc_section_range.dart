import 'package:otzaria/models/books.dart';

final RegExp _headingStart = RegExp(r'^\s*<h[2-6]\b', caseSensitive: false);

/// טווח כותרת מקור עד לכותרת הבאה באותה רמה או גבוהה יותר.
({int start, int end})? headingSectionRange({
  required List<TocEntry> tableOfContents,
  required List<String> content,
  required int index,
}) {
  if (index < 0 ||
      index >= content.length ||
      !_headingStart.hasMatch(content[index])) {
    return null;
  }
  return tocSectionRange(
    tableOfContents: tableOfContents,
    contentLength: content.length,
    index: index,
  );
}

/// הגבולות המבניים נשארים זמינים גם כשהטקסט שוחרר מזיכרון בטאב רקע.
({int start, int end})? tocSectionRange({
  required List<TocEntry> tableOfContents,
  required int contentLength,
  required int index,
}) {
  if (index < 0 || index >= contentLength) return null;
  final entries = flattenToc(tableOfContents);
  final headings = entries.where(
    (entry) => entry.index == index && !isBookTitleRoot(entry),
  );
  if (headings.length != 1) return null;
  final heading = headings.single;
  var end = contentLength - 1;
  for (final entry in entries) {
    if (entry.index > index &&
        entry.index <= end &&
        entry.level <= heading.level) {
      end = entry.index - 1;
    }
  }
  return (start: index, end: end);
}

/// טווח השורות של [heading] כולל תתי הכותרות שלו, עד הכותרת הבאה ברמה שלו או
/// גבוהה ממנה; [end] אינו כלול, ו-`null` = עד סוף הספר.
({int start, int? end}) tocHeadingLineRange(
  List<TocEntry> tableOfContents,
  TocEntry heading,
) {
  for (final entry in flattenToc(tableOfContents)) {
    if (entry.index > heading.index && entry.level <= heading.level) {
      return (start: heading.index, end: entry.index);
    }
  }
  return (start: heading.index, end: null);
}
