import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:otzaria/utils/file/page_map_builder.dart';
import 'package:otzaria/utils/text/numeral_formats.dart';

/// עמוד במסד צורת הדף: מסכת ו"גזע" העמוד, למשל `ב-א` (דף ב עמוד א).
class TalmudDafRef extends Equatable {
  const TalmudDafRef(this.tract, this.stem);

  /// שם המסכת כפי שהוא במסד, זהה לכותרת ספר הטקסט באוצריא.
  final String tract;
  final String stem;

  Map<String, String> toJson() => {'tract': tract, 'stem': stem};

  static TalmudDafRef? tryFromJson(Object? value) {
    if (value case {'tract': final String tract, 'stem': final String stem}
        when tract.isNotEmpty && stem.isNotEmpty) {
      return TalmudDafRef(tract, stem);
    }
    return null;
  }

  /// העמוד כ-[ReadingAnchor.viewHint].
  String get viewHint => 'daf:${jsonEncode(toJson())}';

  static TalmudDafRef? fromViewHint(String? hint) {
    if (hint == null || !hint.startsWith('daf:')) return null;
    try {
      return tryFromJson(jsonDecode(hint.substring(4)));
    } on FormatException {
      return null;
    }
  }

  @override
  List<Object?> get props => [tract, stem];

  @override
  String toString() => 'TalmudDafRef($stem)';
}

/// דף ועמוד, כמספרים.
class TalmudDafPosition extends Equatable
    implements Comparable<TalmudDafPosition> {
  const TalmudDafPosition(this.daf, {required this.isAmudBet});

  final int daf;
  final bool isAmudBet;

  /// מעל זה גימטריה של מילה ("תמיד" = 454) ולא מספר דף; במסכת הארוכה 176 דפים.
  static const maxDaf = 200;

  /// מפתח סדר: כל עמוד מקבל מספר עוקב.
  int get order => daf * 2 + (isAmudBet ? 1 : 0);

  /// הגזע במסד: `כה-ב`.
  String get stem => '${toHebrewNumeral(daf)}-${isAmudBet ? 'ב' : 'א'}';

  /// הכותרת בתוכן העניינים של אוצריא: `דף כה:`.
  String get tocLabel => 'דף ${toHebrewNumeral(daf)}${isAmudBet ? ':' : '.'}';

  /// מפתח [canonicalDafKey] (`25b`), שבו משתמש גם מיפוי ה-PDF.
  String get canonicalKey => '$daf${isAmudBet ? 'b' : 'a'}';

  @override
  int compareTo(TalmudDafPosition other) => order.compareTo(other.order);

  @override
  List<Object?> get props => [daf, isAmudBet];

  /// מפענח גזע עמוד (`ב-א`); null אם אינו גזע תקין.
  static TalmudDafPosition? fromStem(String stem) {
    final dash = stem.indexOf('-');
    if (dash <= 0 || dash != stem.lastIndexOf('-')) return null;
    final daf = hebrewNumeralValue(stem.substring(0, dash));
    final amud = stem.substring(dash + 1);
    if (daf == null || daf <= 0 || daf > maxDaf) return null;
    if (amud != 'א' && amud != 'ב') return null;
    return TalmudDafPosition(daf, isAmudBet: amud == 'ב');
  }

  /// מפענח כותרת "דף" מתוכן העניינים, באותו כלל של מיפוי ה-PDF.
  static TalmudDafPosition? fromTocLabel(String text) {
    final key = canonicalDafKey(normalizeRef(text));
    if (key == null) return null;
    final daf = int.parse(key.substring(0, key.length - 1));
    return TalmudDafPosition(daf, isAmudBet: key.endsWith('b'));
  }
}
