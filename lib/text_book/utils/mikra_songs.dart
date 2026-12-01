/// צורות השירה במקרא (שירת הים, האזינו, דבורה, דוד ועוד), כ«מקרא על פי
/// המסורה»: שורות של תאים, כל תא ביישור וברוחב שלו. הנתונים —
/// `mikra_songs.g.dart`; כאן המודל, וחיתוך שורת המסד לפי מספרי האותיות.
///
/// תצוגה בלבד: התאים הם קטעים של שורות המסד, וכל קטע נושא את מספר השורה
/// שלו — המפרשים, ההערות והבחירה ממשיכים לעבוד על אותן שורות.
library;

import 'package:otzaria/text_book/utils/mikra_songs.g.dart';

enum MikraSongAlign { right, center, left }

/// תא בשורת שירה: [from] עד [to] (לא כולל), כל אחד (שורה, אות); בלי
/// [from] — תא ריק, לריווח. [width] — אחוז מרוחב השורה; null — חלק שווה
/// מן הנותר.
class MikraSongCell {
  const MikraSongCell({
    required this.align,
    this.width,
    this.from,
    this.to,
  });

  final MikraSongAlign align;
  final int? width;
  final (int, int)? from;
  final (int, int)? to;
}

class MikraSong {
  const MikraSong({
    required this.name,
    required this.from,
    required this.to,
    required this.rows,
  });

  final String name;
  final (int, int) from;
  final (int, int) to;
  final List<List<MikraSongCell>> rows;

  int get firstLine => from.$1;
  int get lastLine => to.$2 == 0 ? to.$1 - 1 : to.$1;
}

/// השירות שבספר [bookTitle], לפי סדרן; ריק לספר שאין בו שירה.
List<MikraSong> mikraSongsOf(String? bookTitle) =>
    bookTitle == null ? const [] : kMikraSongs[bookTitle] ?? const [];

final RegExp _versePrefix = RegExp(
  "^((?:\\s*<[^>]+>)*)\\s*\\([\\u05D0-\\u05EA'\"\\u05F3\\u05F4]{1,5}\\)\\s*",
);

/// תחומים בשורה שאותיותיהם אינן נספרות: הערות המהדורה (הסימן והגוף), וסימוני
/// {פ}, {ס} ו«נון הפוכה».
final RegExp _notCounted = RegExp(
  r'<sup class="footnote-marker">[^<]*</sup>'
  r'|<i class="footnote">(?:(?!</i>)[\s\S])*</i>'
  r'|<span class="mam-spi-(?:pe|samekh|invnun)">[^<]*</span>',
);

final RegExp _tag = RegExp(r'<(/?)([a-zA-Z][a-zA-Z0-9]*)\b[^>]*?(/?)>');
const Set<String> _voidTags = {'br', 'img', 'hr', 'wbr'};

bool _isLetter(int c) => c >= 0x05D0 && c <= 0x05EA;

/// [html] (שורת מסד) חתוך לפי מספרי אותיות [cuts] (בסדר עולה) — cuts.length+1
/// קטעים. החיתוך לפני האות; רווח בשולי החיתוך נגזם. תגית פתוחה בשעת החיתוך
/// נסגרת בסוף הקטע ונפתחת מחדש בראש הקטע הבא, כך שכל קטע HTML שלם.
List<String> mikraSplitByLetters(String html, List<int> cuts) {
  if (cuts.isEmpty) return [html];
  // תחומים שאינם נספרים, ומספר הפסוק בראש השורה.
  final skip = <(int, int)>[
    for (final m in _notCounted.allMatches(html)) (m.start, m.end),
  ];
  final prefix = _versePrefix.firstMatch(html);
  if (prefix != null) skip.add((prefix.group(1)!.length, prefix.end));
  bool skipped(int i) => skip.any((r) => i >= r.$1 && i < r.$2);

  final pieces = <String>[];
  final open = <String>[]; // התגיות הפתוחות, כמות שהן
  final current = StringBuffer();
  var letters = 0;
  var next = 0;
  var i = 0;
  while (i < html.length) {
    final c = html.codeUnitAt(i);
    if (c == 0x3C) {
      final m = _tag.matchAsPrefix(html, i);
      if (m != null) {
        final name = m.group(2)!.toLowerCase();
        if (m.group(1)!.isNotEmpty) {
          final at = open.lastIndexWhere((t) => _tagName(t) == name);
          if (at >= 0) open.removeAt(at);
        } else if (m.group(3)!.isEmpty && !_voidTags.contains(name)) {
          open.add(m.group(0)!);
        }
        current.write(m.group(0));
        i = m.end;
        continue;
      }
    }
    if (_isLetter(c) && !skipped(i)) {
      if (next < cuts.length && letters == cuts[next]) {
        pieces.add(_closeAll(current.toString(), open));
        current
          ..clear()
          ..writeAll(open);
        next++;
        // כמה חיתוכים באותה אות — קטעים ריקים.
        while (next < cuts.length && cuts[next] == letters) {
          pieces.add('');
          next++;
        }
      }
      letters++;
    }
    current.writeCharCode(c);
    i++;
  }
  pieces.add(current.toString());
  while (pieces.length < cuts.length + 1) {
    pieces.add('');
  }
  return [for (final p in pieces) _trimEdges(p)];
}

String _tagName(String tag) =>
    _tag.matchAsPrefix(tag)?.group(2)?.toLowerCase() ?? '';

String _closeAll(String piece, List<String> open) {
  final out = StringBuffer(piece);
  for (final tag in open.reversed) {
    out.write('</${_tagName(tag)}>');
  }
  return out.toString();
}

/// רווח רגיל בשולי הקטע (מחוץ לתגיות) — נגזם; רווח קשיח נשאר.
String _trimEdges(String piece) {
  final lead = RegExp(r'^((?:<[^>]+>)*) +');
  final trail = RegExp(r' +((?:<[^>]+>)*)$');
  return piece
      .replaceFirstMapped(lead, (m) => m.group(1)!)
      .replaceFirstMapped(trail, (m) => m.group(1)!);
}

/// קטע של שורה בתא: [line] — שורת המסד, [html] — הקטע, [fromStart] — הקטע
/// פותח את השורה (שם יש לשורה ציון פסוק).
typedef MikraSongPiece = ({int line, String html, bool fromStart});

/// תא מוכן לתצוגה.
typedef MikraSongCellPieces = ({
  MikraSongAlign align,
  double width,
  List<MikraSongPiece> pieces,
});

/// שורות השירה [song], כל אחת רשימת תאים, ובכל תא קטעי השורות שבו. לפני
/// השירה ואחריה — מה שבשורת הקצה מחוץ לשירה, כשורה של תא אחד.
List<List<MikraSongCellPieces>> mikraSongRows(
  MikraSong song,
  List<String> content,
) {
  // החיתוכים בכל שורה.
  final cuts = <int, Set<int>>{};
  void cut((int, int)? at) {
    if (at == null || at.$2 <= 0) return;
    (cuts[at.$1] ??= <int>{}).add(at.$2);
  }

  cut(song.from);
  cut(song.to);
  for (final row in song.rows) {
    for (final cell in row) {
      cut(cell.from);
      cut(cell.to);
    }
  }
  final split = <int, (List<int>, List<String>)>{};
  (List<int>, List<String>) piecesOf(int line) => split[line] ??= () {
    final ks = (cuts[line] ?? const <int>{}).toList()..sort();
    final html = line >= 0 && line < content.length ? content[line] : '';
    return (ks, mikraSplitByLetters(html, ks));
  }();

  // הקטע של השורה [line] מן האות [a] עד [b] (null — עד הסוף).
  String slice(int line, int a, int? b) {
    final (ks, parts) = piecesOf(line);
    final ia = a > 0 ? ks.indexOf(a) + 1 : 0;
    final ib = b == null ? parts.length : ks.indexOf(b) + 1;
    if (ia < 0 || ib <= ia) return '';
    return parts.sublist(ia, ib).where((p) => p.isNotEmpty).join(' ');
  }

  List<MikraSongPiece> range((int, int) from, (int, int) to) {
    final out = <MikraSongPiece>[];
    for (var line = from.$1; line <= to.$1; line++) {
      final a = line == from.$1 ? from.$2 : 0;
      final b = line == to.$1 ? to.$2 : null;
      if (b == 0) break;
      final html = slice(line, a, b);
      if (html.isEmpty) continue;
      out.add((line: line, html: html, fromStart: a == 0));
    }
    return out;
  }

  final rows = <List<MikraSongCellPieces>>[];
  if (song.from.$2 > 0) {
    rows.add([
      (
        align: MikraSongAlign.right,
        width: 1,
        pieces: range((song.from.$1, 0), song.from),
      ),
    ]);
  }
  for (final row in song.rows) {
    final given = row.fold<int>(0, (sum, c) => sum + (c.width ?? 0));
    final open = row.where((c) => c.width == null).length;
    final share = open == 0 ? 0.0 : (100 - given).clamp(0, 100) / open;
    rows.add([
      for (final cell in row)
        (
          align: cell.align,
          width: (cell.width?.toDouble() ?? share) / 100,
          pieces: cell.from == null ? const [] : range(cell.from!, cell.to!),
        ),
    ]);
  }
  final endLine = song.to.$1;
  if (song.to.$2 > 0 &&
      endLine < content.length &&
      slice(endLine, song.to.$2, null).isNotEmpty) {
    rows.add([
      (
        align: MikraSongAlign.right,
        width: 1,
        pieces: [
          (
            line: endLine,
            html: slice(endLine, song.to.$2, null),
            fromStart: false,
          ),
        ],
      ),
    ]);
  }
  return rows;
}
