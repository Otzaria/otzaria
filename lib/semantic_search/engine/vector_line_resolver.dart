import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:collection/collection.dart' show lowerBound;
import 'package:otzaria/migration/database/line_content_codec.dart'
    show isZstdFrame;
import 'package:otzaria/search/seforim/app_sql_connection.dart';
import 'package:otzaria/semantic_search/engine/embedded_text.dart';
import 'package:otzaria/semantic_search/engine/vector_key_file.dart';
import 'package:otzaria_search/otzaria_text.dart'
    show BookNoteRow, rehydrateInlineNotes;
import 'package:otzaria_search/seforim_db.dart' show SeforimSqlDb;

/// "חלון" של שורה קצרה שנמצאה דרך הווקטור של שכנתה.
const int kAliasWindow = 255;

/// מקום שהמנוע החזיר. עם [window] — השורה לפי הספירה של גרסת הסט, שאינה
/// בהכרח המסד שמותקן; בלעדיו — שורה שהחיפוש המילולי מצא במסד עצמו.
typedef HitPlace = ({int book, int line, int? window});

/// שורה במסד. [key] הוא מפתח הטקסט שלה, ו-`null` כשאין לה (שורה כמעט ריקה).
typedef LiveLine = ({int id, int line, int window, int? key});

/// [here] — השורה שבמקום הזה במסד. [match] — השורה שמחזיקה את הטקסט שממנו
/// חושב הווקטור; `null` כשהטקסט כבר אינו בספר.
typedef ResolvedPlace = ({LiveLine? here, LiveLine? match});

/// ספר שנסרק כולו. `shifts`: מהשורה `from` של הסט והלאה, השורה במסד רחוקה ממנה
/// `shift`. `strays`: לשורה ולמפתח שבסט, השורה במסד כשאינה זו שההיסט מוליך אליה.
typedef ScannedBook = ({
  List<(int from, int shift)> shifts,
  Map<(int line, int key), int> strays,
});

/// השורה במסד של כל אחד מ-[places], לפי מפתח הטקסט ולא לפי המספר, ולכן שורה
/// שהוחלפה או נמחקה אינה חוזרת. סינכרוני וקורא מהדיסק: רק ב-isolate נפרד.
///
/// בלי [keyFile] אין וקטורים, וכל המקומות הם מהמסד עצמו.
/// [known] הוא מה שקריאה קודמת החזירה ב-`scanned`, כדי לא לסרוק ספר שוב.
({List<ResolvedPlace> places, Map<int, ScannedBook> scanned})
resolveVectorPlaces({
  required String database,
  required String? keyFile,
  required List<HitPlace> places,
  Map<int, ScannedBook> known = const {},
}) {
  final db = SeforimSqlDb(database, openAppSeforimConnection);
  try {
    final keys = keyFile == null ? null : VectorKeyFile.open(keyFile);
    try {
      final books = <int, _LiveBook>{};
      return (
        places: [
          for (final place in places)
            (books[place.book] ??= _LiveBook(
              db,
              keys,
              place.book,
              known[place.book],
            )).resolve(place),
        ],
        scanned: {
          for (final book in books.values)
            if (book.scanned case final scanned?
                when !known.containsKey(book.id))
              book.id: scanned,
        },
      );
    } finally {
      keys?.close();
    }
  } finally {
    db.close();
  }
}

/// מה להציג לכל אחת מ-[lines]: הקטע שהווקטור של [window] מייצג, או `null` כשהוא
/// השורה כולה.
List<String?> embeddedPassagesOf(
  SeforimSqlDb db,
  List<({int id, int window})> lines,
) {
  final asked = {
    for (final line in lines)
      if (line.window != kAliasWindow) line.id,
  };
  final places = {
    for (final id in asked)
      for (final row in db.connection.select(
        'SELECT bookId, lineIndex FROM line WHERE id = ?',
        [id],
      ))
        id: (row[0]! as int, row[1]! as int),
  };
  final books = <int, _LiveBook>{};
  return [
    for (final (:id, :window) in lines)
      if (places[id] case (final book, final line) when window != kAliasWindow)
        (books[book] ??= _LiveBook(db, null, book, null)).passage(line, window)
      else
        null,
  ];
}

class _LiveBook {
  _LiveBook(this._db, this._set, this.id, this.scanned);

  /// עד כמה שורות מהמקום הצפוי מחפשים לפני שסורקים את הספר.
  static const _reach = 16;

  /// ספר עד הגודל הזה נסרק תמיד, בכשנייה: שורה שאינה במקומה אולי עברה רחוק.
  static const _alwaysScanned = 40000;

  final SeforimSqlDb _db;
  final VectorKeyFile? _set;
  final int id;

  /// `null` כל עוד הספר לא נסרק כולו.
  ScannedBook? scanned;

  int _lastShift = 0;
  final _rows = <int, (int id, EmbeddedLine text)?>{};
  final _keys = <int, List<(int window, int key)>>{};

  ResolvedPlace resolve(HitPlace place) {
    _load(place.line - kContextLines, place.line + kContextLines);
    final here = _live(place.line, 0);
    if (place.window == null) return (here: here, match: null);
    final wanted = _wanted(place.line, place.window!);
    final found = wanted == null ? null : _find(place.line, wanted);
    return (
      here: here,
      match: found == null || place.window != kAliasWindow
          ? found
          : (
              id: found.id,
              line: found.line,
              window: kAliasWindow,
              key: found.key,
            ),
    );
  }

  String? passage(int line, int window) {
    final around = _around(line);
    return around == null
        ? null
        : embeddedPassage(around.lines, around.index, window);
  }

  /// המפתח של החלון בסט; לשורה שנמצאה דרך שכנתה — המפתח של עצמה.
  int? _wanted(int line, int window) {
    final keys = _set!.keysOf(id, line, line + 1);
    if (keys.isEmpty || keys.first.isEmpty) return null;
    for (final (ordinal, key) in keys.first) {
      if (ordinal == window) return key;
    }
    return keys.first.first.$2;
  }

  LiveLine? _find(int line, int wanted) {
    if (scanned == null) {
      final near = _near(line, line + _lastShift, wanted);
      if (near != null || _isReplaced(line)) return near;
      _scan();
    }
    final (:shifts, :strays) = scanned!;
    final next = lowerBound(shifts, (line + 1, 0), compare: _byLine);
    final shift = next == 0 ? 0 : shifts[next - 1].$2;
    return _match(line + shift, wanted) ??
        switch (strays[(line, wanted)]) {
          final stray? => _match(stray, wanted),
          null => null,
        };
  }

  LiveLine? _match(int line, int wanted) {
    for (final (window, key) in _keysAt(line)) {
      if (key == wanted) return _live(line, window);
    }
    return null;
  }

  LiveLine? _near(int line, int at, int wanted) {
    if (_match(at, wanted) case final found?) return found;
    _load(at - _reach - kContextLines, at + _reach + kContextLines);
    for (var distance = 1; distance <= _reach; distance++) {
      for (final candidate in [at + distance, at - distance]) {
        if (_match(candidate, wanted) case final found?) {
          _lastShift = candidate - line;
          return found;
        }
      }
    }
    return null;
  }

  /// בספר ענק שסריקתו נמשכת שניות: השורות שלפניה ואחריה בסט נמצאות במסד באותו
  /// סדר, והיא אינה ביניהן, ולכן מניחים שהטקסט שלה הוחלף או נמחק.
  bool _isReplaced(int line) {
    if (_set!.linesOf(id) <= _alwaysScanned) return false;
    final at = line + _lastShift;
    final live = <int, int>{
      for (var i = at + _reach; i >= at - _reach; i--)
        if (_keysAt(i) case [(_, final key), ...]) key: i,
    };
    final set = _set;
    final count = set.linesOf(id);
    int? neighbour(int step) {
      for (var i = line + step; (i - line).abs() <= _reach; i += step) {
        if (i < 0) return at - _reach <= 0 ? -1 : null;
        if (i >= count) return _row(at + _reach) == null ? at + _reach : null;
        if (set.keysOf(id, i, i + 1).first case [(_, final key), ...]) {
          if (live[key] case final found?) return found;
        }
      }
      return null;
    }

    final before = neighbour(-1), after = neighbour(1);
    return before != null && after != null && before < after;
  }

  static int _byLine((int, int) a, (int, int) b) => a.$1.compareTo(b.$1);

  void _scan() {
    final set = _set!;
    final last = _db.connection
        .select(
          'SELECT max(lineIndex) FROM line WHERE bookId = ?',
          [id],
        )
        .first
        .first;
    final live = <int, List<int>>{};
    if (last is int) {
      _load(0, last);
      for (var line = 0; line <= last; line++) {
        for (final (_, key) in _keysAt(line)) {
          final lines = live[key] ??= [];
          if (lines.lastOrNull != line) lines.add(line);
        }
      }
    }

    /// השורות שיש בהן הכי הרבה מהחלונות [keys]: חלון בודד של השורה עשוי
    /// להופיע גם בשורה אחרת.
    List<int> mostShared(List<(int, int)> keys) {
      final shared = <int, int>{};
      for (final (_, key) in keys) {
        for (final line in live[key] ?? const <int>[]) {
          shared[line] = (shared[line] ?? 0) + 1;
        }
      }
      final most = shared.values.fold(0, math.max);
      return [
        for (final MapEntry(key: line, value: count) in shared.entries)
          if (count == most) line,
      ]..sort();
    }

    int nearest(List<int> lines, int to) {
      final next = lowerBound(lines, to);
      return next == lines.length ||
              next > 0 && to - lines[next - 1] < lines[next] - to
          ? lines[next - 1]
          : lines[next];
    }

    final shifts = <(int, int)>[];
    final strays = <(int, int), int>{};
    var shift = 0;
    for (final (line, keys) in set.keysOf(id, 0, set.linesOf(id)).indexed) {
      final lines = keys.length == 1 ? live[keys.first.$2] : mostShared(keys);
      if (lines == null || lines.isEmpty) continue;
      final at = nearest(lines, line + shift);
      if (at - line != shift) {
        shift = at - line;
        shifts.add((line, shift));
      }
      if (keys.length == 1) continue;
      for (final (_, key) in keys) {
        if (live[key] case final others? when !others.contains(at)) {
          strays[(line, key)] = nearest(others, at);
        }
      }
    }
    scanned = (shifts: shifts, strays: strays);
    // הטקסט של ספר שלם כבד מכדי להחזיק עד סוף הקריאה
    _rows.clear();
    _keys.clear();
  }

  LiveLine? _live(int line, int window) {
    final row = _row(line);
    if (row == null) return null;
    return (
      id: row.$1,
      line: line,
      window: window,
      key: _keysAt(line).firstOrNull?.$2,
    );
  }

  List<(int, int)> _keysAt(int line) => _keys[line] ??= _keysOf(line);

  List<(int, int)> _keysOf(int line) {
    final around = _around(line);
    if (around == null) return const [];
    return [
      for (final (window, text) in embeddedWindows(around.lines, around.index))
        (window, embeddedTextKey(text)),
    ];
  }

  /// השורה, ועם שכנותיה כשהיא קצרה ונשענת עליהן.
  ({List<EmbeddedLine> lines, int index})? _around(int line) {
    final row = _row(line);
    if (row == null) return null;
    if (!borrowsContext(row.$2.text)) return (lines: [row.$2], index: 0);
    _load(line - kContextLines, line + kContextLines);
    Iterable<EmbeddedLine> neighbours(int step) sync* {
      for (var i = 1; i <= kContextLines; i++) {
        final neighbour = _row(line + i * step);
        if (neighbour == null) return;
        yield neighbour.$2;
      }
    }

    final before = neighbours(-1).toList();
    return (
      lines: [...before.reversed, row.$2, ...neighbours(1)],
      index: before.length,
    );
  }

  (int, EmbeddedLine)? _row(int line) {
    if (!_rows.containsKey(line)) _load(line, line);
    return _rows[line];
  }

  /// קורא מהמסד את השורות שבין [from] ל-[to] שעוד לא נקראו.
  void _load(int from, int to) {
    from = math.max(0, from);
    while (from <= to && _rows.containsKey(from)) {
      from++;
    }
    while (to >= from && _rows.containsKey(to)) {
      to--;
    }
    if (from > to) return;
    for (var i = from; i <= to; i++) {
      _rows.putIfAbsent(i, () => null);
    }
    final notes = <int, List<BookNoteRow>>{};
    if (_db.hasNotes) {
      for (final row in _db.connection.select(
        'SELECT l.lineIndex, n.charPos, n.hasMarker, CAST(n.body AS BLOB)'
        ' FROM line l JOIN line_note n ON n.lineId = l.id'
        ' WHERE l.bookId = ? AND l.lineIndex BETWEEN ? AND ?'
        ' ORDER BY l.lineIndex, n.noteIndex',
        [id, from, to],
      )) {
        final line = row[0]! as int;
        if (_text(row[3]) case final body?) {
          (notes[line] ??= []).add((
            lineIndex: line,
            charPos: row[1] as int? ?? -1,
            hasMarker: row[2] == 1,
            body: body,
          ));
        }
      }
    }
    for (final row in _db.connection.select(
      _db.splitContent
          ? 'SELECT l.id, l.lineIndex, CAST(c.content AS BLOB) FROM line l'
                ' JOIN line_content c ON c.id = l.id'
                ' WHERE l.bookId = ? AND l.lineIndex BETWEEN ? AND ?'
          : 'SELECT id, lineIndex, CAST(content AS BLOB) FROM line'
                ' WHERE bookId = ? AND lineIndex BETWEEN ? AND ?',
      [id, from, to],
    )) {
      final line = row[1]! as int;
      if (_text(row[2]) case final text?) {
        _rows[line] = (
          row[0]! as int,
          EmbeddedLine.of(lineWithInlineNotes(text, notes[line])),
        );
      }
    }
  }

  /// הטקסט של [value], או `null` כשאינו קריא. הסט חושב עם ה-BOM שבראש שורה,
  /// ו-`utf8.decode` מסיר אותו.
  String? _text(Object? value) {
    if (value is! Uint8List) return null;
    try {
      final bytes = isZstdFrame(value)
          ? _db.connection.decodeFrame(value)
          : value;
      var at = 0;
      while (at + 2 < bytes.length &&
          bytes[at] == 0xEF &&
          bytes[at + 1] == 0xBB &&
          bytes[at + 2] == 0xBF) {
        at += 3;
      }
      return '\uFEFF' * (at ~/ 3) +
          utf8.decode(Uint8List.sublistView(bytes, at), allowMalformed: true);
    } on FormatException {
      return null;
    }
  }
}

/// [text] כפי שהסט רואה אותה: גוף כל הערת שוליים במקומו בתוך השורה.
String lineWithInlineNotes(String text, List<BookNoteRow>? notes) =>
    notes == null ? text : rehydrateInlineNotes(text, notes) ?? text;
