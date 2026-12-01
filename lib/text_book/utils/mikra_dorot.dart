/// «קורא הדורות» במקרא: השנה לבריאת העולם בגליון, באותיות זהב, ברצף לאורך
/// כ"ד הספרים — לפי שיטת סדר עולם, כבסדר הדורות. הנתונים —
/// `mikra_dorot.g.dart`, רק הקטעים המאומתים.
library;

import 'package:otzaria/text_book/utils/mikra_dorot.g.dart';

/// קטע: מן הפרק והפסוק [chapter]:[verse] ואילך, עד הקטע הבא בספר.
class MikraDorotSegment {
  const MikraDorotSegment({
    required this.chapter,
    required this.verse,
    required this.years,
    required this.what,
    this.point = false,
    this.opinions,
  });

  final int chapter;
  final int verse;

  /// השנים כמות שהן מוצגות («ב׳כ״א», «ב׳רל״ח–ב׳שס״ח»).
  final String years;

  /// מה הקטע («מלחמת המלכים»).
  final String what;

  /// מאורע בודד בפסוק (מגוף «סדר הדורות» או «סדר עולם רבה»), ולא תחילת
  /// תקופה: אינו משנה את השנה המעומעמת שבראשי הפרקים שאחריו.
  final bool point;

  /// מחלוקת שהספר מביא: כל שנה ומקורה («א׳תתע״ח (לפי סדר הדורות) · א׳תתע״ט
  /// (לפי ספר היוחסין)»); null — דעה אחת.
  final String? opinions;
}

/// השנה שבגליון של שורת פסוק: בפסוק שהקטע מתחיל בו, ובראש כל פרק (פסוק א)
/// — הקטע שהפרק בתוכו, בגוון מעומעם ([start] false).
class MikraDorotLabel {
  const MikraDorotLabel({
    required this.years,
    required this.what,
    this.start = true,
    this.opinions,
  });

  final String years;
  final String what;
  final bool start;

  /// ראו [MikraDorotSegment.opinions].
  final String? opinions;

  /// השנים לתצוגה, כל אחת עם מקורה כשהספר מביא בה דעות («לפי סדר הדורות»).
  List<({String year, String? source})> get items {
    final sources = <String, String>{};
    for (final part in (opinions ?? '').split(' · ')) {
      final m = _opinion.firstMatch(part.trim());
      if (m != null) sources.putIfAbsent(m.group(1)!, () => m.group(2)!);
    }
    return [
      for (final year in years.split(' · '))
        if (year.trim().isNotEmpty)
          (year: year.trim(), source: sources[year.trim()]),
    ];
  }

  static final RegExp _opinion = RegExp(r'^(.+?)\s*\((.+)\)$');

  @override
  bool operator ==(Object other) =>
      other is MikraDorotLabel &&
      other.years == years &&
      other.what == what &&
      other.start == start &&
      other.opinions == opinions;

  @override
  int get hashCode => Object.hash(years, what, start, opinions);

  @override
  String toString() => start ? years : '($years)';
}

/// הקטעים שבספר [bookTitle], לפי סדרם; ריק לספר שאין לו תארוך.
List<MikraDorotSegment> mikraDorotOf(String? bookTitle) =>
    bookTitle == null ? const [] : kMikraDorot[bookTitle] ?? const [];

/// הקטע שהפסוק [chapter]:[verse] בתוכו, וכן אם הוא מתחיל בו; null לפני
/// הקטע הראשון. נקודה ([MikraDorotSegment.point]) — רק בפסוק שלה.
({MikraDorotSegment segment, bool start})? mikraDorotSegmentAt(
  List<MikraDorotSegment> segments,
  int chapter,
  int verse,
) {
  MikraDorotSegment? current;
  for (final s in segments) {
    if (s.point && !(s.chapter == chapter && s.verse == verse)) continue;
    if (s.chapter < chapter || (s.chapter == chapter && s.verse <= verse)) {
      current = s;
    } else {
      break;
    }
  }
  if (current == null) return null;
  return (
    segment: current,
    start: current.chapter == chapter && current.verse == verse,
  );
}
