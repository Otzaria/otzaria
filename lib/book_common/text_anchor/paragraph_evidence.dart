import 'dart:convert';
import 'dart:math';

import 'package:equatable/equatable.dart';

/// מה היה בפסקה המעוגנת וסביבה כשהעוגן נשמר. מבדיל בין פסקאות שהטקסט שלהן
/// זהה: המרחק ממספר השורה הישן אינו מלמד איזו מהן היא המקור.
class ParagraphEvidence extends Equatable {
  const ParagraphEvidence({
    required this.lines,
    required this.words,
    required this.before,
    required this.after,
    required this.line,
    required this.book,
    this.repeated = false,
    this.key = '',
    this.source = '',
    this.origin,
    this.estimated = false,
  });

  /// טביעות האותיות של הפסקאות המעוגנות, לפי הסדר.
  final List<String> lines;

  /// תמצית המילים של כל פסקה: כך מזוהה פסקה שנערכה.
  final List<ParagraphWords> words;

  /// טביעות הפסקאות שלפניהן ואחריהן, מהקרובה לרחוקה. [bookEdge] — הספר נגמר
  /// שם. לפחות [anchorNeighbors] מכל צד, ויותר כשהן כתובות גם סביב עותק.
  final List<String> before;
  final List<String> after;

  /// השורה (מ-0) שבה היו, בספר שטביעתו [book]. באותו ספר זהו המקום, גם כשאין
  /// שום דבר שמבדיל אותו מעותק.
  final int line;
  final String book;

  /// כשהעוגן נשמר היה בספר עוד מקום כזה, ולכן מקום יחיד שנשאר אינו בהכרח
  /// המקור.
  final bool repeated;

  /// העוגן שהראיה נשמרה בשבילו. גרסה קודמת שמשנה את העוגן אינה מכירה את
  /// הראיה ומשאירה אותה, ואז היא של מקום אחר.
  final String key;

  /// הספר שהעוגן נשמר בו, כשכמה ספרים חולקים מפתח; ריק — לא נודע.
  final String source;

  /// השורה (מ-0) שגרסה בלי ראיות שמרה, כשהראיה נלמדה אחר כך ולא נשמרה עם
  /// העוגן. null — הראיה נשמרה כשהמשתמש בחר את המקום, והיא מאומתת.
  final int? origin;

  /// הראיה נלמדה במקום שאולי אינו המקור: הטקסט כתוב בספר ביותר ממקום אחד, לא
  /// נמצא ב-[origin], או שנשמר רק חלק ממנו. היא אינה מחליפה את מה שנשמר, ומשווים אותה אליו.
  final bool estimated;

  int get span => lines.length;

  /// האם [book] הוא הספר שהעוגן נשמר בו. מזהה הוא `<id>@<מקום>`, והמקום הוא
  /// התיקייה והסוג: ספר שיובא שוב, גם במחשב אחר, מקבל id חדש באותו מקום.
  /// כש-[shared], כמה ספרים חולקים את המפתח, id שהוקצה מחדש אינו מעיד.
  bool isOf(String book, {bool shared = false}) {
    if (source.isEmpty || book.isEmpty) return !shared;
    final [id, ...place] = source.split('@');
    final [otherId, ...otherPlace] = book.split('@');
    final known = place.isNotEmpty && otherPlace.isNotEmpty;
    if (known && place.last == otherPlace.last) return true;
    return id == otherId && !(known && shared);
  }

  ParagraphEvidence of(String source) => source == this.source
      ? this
      : _with(source: source, origin: origin, estimated: estimated);

  /// הראיה שנלמדה להערה או לסימון שגרסה קודמת שמרה בשורה [origin].
  ParagraphEvidence learned({required int origin, required bool estimated}) =>
      _with(source: source, origin: origin, estimated: estimated);

  ParagraphEvidence _with({
    required String source,
    required int? origin,
    required bool estimated,
  }) => ParagraphEvidence(
    lines: lines,
    words: words,
    before: before,
    after: after,
    line: line,
    book: book,
    repeated: repeated,
    key: key,
    source: source,
    origin: origin,
    estimated: estimated,
  );

  static ParagraphEvidence? decode(Object? stored) {
    if (stored is! String || stored.isEmpty) return null;
    try {
      final json = jsonDecode(stored);
      if (json is! Map) return null;
      List<String> list(String key) => [
        for (final item in json[key] as List) item as String,
      ];
      final lines = list('l');
      final words = list('w').map(ParagraphWords.decode).toList();
      final before = list('b'), after = list('a');
      final line = json['n'] as int;
      if (lines.isEmpty ||
          words.length != lines.length ||
          before.isEmpty ||
          after.isEmpty ||
          line < 0) {
        return null;
      }
      return ParagraphEvidence(
        lines: lines,
        words: words,
        before: before,
        after: after,
        line: line,
        book: json['v'] as String,
        repeated: json['r'] == 1,
        key: json['k'] as String? ?? '',
        source: json['s'] as String? ?? '',
        origin: json['o'] as int?,
        estimated: json['o'] != null && json['e'] == 1,
      );
    } on Object {
      return null;
    }
  }

  String encode() => jsonEncode({
    'l': lines,
    'w': [for (final line in words) line.encode()],
    'b': before,
    'a': after,
    'n': line,
    'v': book,
    if (repeated) 'r': 1,
    if (key.isNotEmpty) 'k': key,
    if (source.isNotEmpty) 's': source,
    'o': ?origin,
    if (estimated) 'e': 1,
  });

  @override
  List<Object?> get props => [
    lines,
    words,
    before,
    after,
    line,
    book,
    repeated,
    key,
    source,
    origin,
    estimated,
  ];
}

/// כמה פסקאות לכל צד נשמרות כראיה, וכמה לכל היותר כשיש עותק באותה סביבה.
const int anchorNeighbors = 3;
const int anchorMaxNeighbors = 24;

/// במקום טביעה של שכנה: תחילת הספר או סופו.
const String bookEdge = '^';

/// מילות פסקה לפי הסדר, כטביעות קצרות. מפסקה ארוכה נשמר מדגם שתוכן המילה קובע
/// אותו, ולכן עריכה במקום אחד אינה מזיזה אותו במקום אחר.
class ParagraphWords extends Equatable {
  const ParagraphWords._(this._prints, this._every);

  factory ParagraphWords(Iterable<String> words) {
    final prints = [for (final word in words) _hash(word) % _range];
    for (var every = 1; ; every *= 2) {
      final kept = _sample(prints, every);
      if (kept.length <= _most) return ParagraphWords._(kept, every);
      // מילה אחת שחוזרת: אין מדגם קטן יותר.
      if (every > _range) {
        return ParagraphWords._(kept.sublist(0, _most), every);
      }
    }
  }

  factory ParagraphWords.decode(String stored) {
    final numbers = [
      for (final part in stored.split('.')) int.parse(part, radix: 36),
    ];
    if (numbers.first < 1) throw const FormatException('paragraph words');
    return ParagraphWords._(numbers.sublist(1), numbers.first);
  }

  static const int _most = 64;
  static const int _range = 36 * 36 * 36 * 36;

  final List<int> _prints;
  final int _every;

  static List<int> _sample(List<int> prints, int every) => every == 1
      ? prints
      : [
          for (final print in prints)
            if (print % every == 0) print,
        ];

  String encode() => [
    _every,
    ..._prints,
  ].map((print) => print.toRadixString(36)).join('.');

  /// איזה חלק מהמילים האלה כתוב ב-[words], באותו סדר, ואיזה חלק מ-[words] הוא
  /// המילים האלה.
  ({double kept, double same}) comparedWith(Iterable<String> words) {
    final now = _sample([
      for (final word in words) _hash(word) % _range,
    ], _every);
    if (_prints.isEmpty || now.isEmpty) return (kept: 0, same: 0);
    final common = commonInOrder(_prints, now);
    return (kept: common / _prints.length, same: common / now.length);
  }

  @override
  List<Object?> get props => [_every, _prints];
}

/// אורך הרצף המשותף הארוך ביותר.
int commonInOrder<T>(List<T> a, List<T> b) {
  var row = List.filled(b.length + 1, 0);
  for (final item in a) {
    final next = List.filled(b.length + 1, 0);
    for (var j = 1; j <= b.length; j++) {
      next[j] = item == b[j - 1] ? row[j - 1] + 1 : max(row[j], next[j - 1]);
    }
    row = next;
  }
  return row.last;
}

/// טביעה קצרה ויציבה של אותיות פסקה. ריק — פסקה בלי אותיות.
String paragraphPrint(String letters) => letters.isEmpty
    ? ''
    : '${_hash(letters).toRadixString(36)}.${letters.length.toRadixString(36)}';

/// FNV-1a: `String.hashCode` אינו מובטח בין גרסאות.
int _hash(String text, [int hash = 0x811C9DC5]) {
  for (var i = 0; i < text.length; i++) {
    hash = ((hash ^ text.codeUnitAt(i)) * 0x01000193) & 0xFFFFFFFF;
  }
  return hash;
}
