import 'dart:io';
import 'dart:typed_data';

import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/semantic_search/engine/embedded_text.dart';
import 'package:otzaria/semantic_search/engine/vector_line_resolver.dart';

/// שורת ספר במסד הבדיקה, והערות השוליים שלה (מיקום וגוף).
typedef TestLine = ({String text, List<(int, String)> notes});

TestLine line(String text, [List<(int, String)> notes = const []]) =>
    (text: text, notes: notes);

/// כותב `seforim.db` קטן: מזהה כל שורה הוא `bookId * 1000 + lineIndex`.
void writeLibrary(String path, Map<int, List<TestLine>> books) {
  final file = File(path);
  if (file.existsSync()) file.deleteSync();
  final db = sqlite3.sqlite3.open(path);
  try {
    db.execute('''
      CREATE TABLE line (
        id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, content TEXT
      );
      CREATE INDEX idx_line_book_index ON line(bookId, lineIndex);
      CREATE TABLE line_note (
        lineId INTEGER, noteIndex INTEGER, charPos INTEGER,
        hasMarker INTEGER, body TEXT
      );
    ''');
    for (final MapEntry(key: book, value: lines) in books.entries) {
      for (final (index, line) in lines.indexed) {
        final id = book * 1000 + index;
        db.execute('INSERT INTO line VALUES (?, ?, ?, ?)', [
          id,
          book,
          index,
          line.text,
        ]);
        for (final (n, (at, body)) in line.notes.indexed) {
          db.execute('INSERT INTO line_note VALUES (?, ?, ?, 0, ?)', [
            id,
            n,
            at,
            body,
          ]);
        }
      }
    }
  } finally {
    db.close();
  }
}

/// המפתחות שהסט מחזיק ל-[lines], כפי שבניית הווקטורים כותבת אותם.
List<List<(int, int)>> keysOfLines(List<TestLine> lines) {
  final texts = [
    for (final line in lines)
      EmbeddedLine.of(
        lineWithInlineNotes(line.text, [
          for (final (at, body) in line.notes)
            (lineIndex: 0, charPos: at, hasMarker: false, body: body),
        ]),
      ),
  ];
  return [
    for (var i = 0; i < texts.length; i++)
      [
        for (final (window, text) in embeddedWindows(texts, i))
          (window, embeddedTextKey(text)),
      ],
  ];
}

/// כותב קובץ מפתחות (`.olk`) של [books], לכל שורה חלונותיה ומפתחותיהם.
void writeKeyFile(
  String path,
  Map<int, List<List<(int, int)>>> books, {
  int libraryVersion = 1,
}) {
  final out = BytesBuilder();
  void u32(int v) => out.add(
    (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List(),
  );
  void u64(int v) => out.add(
    (ByteData(8)..setInt64(0, v, Endian.little)).buffer.asUint8List(),
  );
  out.add('OTZKEYS\u0000'.codeUnits);
  u32(1);
  u32(libraryVersion);
  final table = <(int, int, int, int)>[];
  var allLines = 0, allWindows = 0;
  for (final book in books.keys.toList()..sort()) {
    final lines = books[book]!;
    final windows = [for (final line in lines) ...line];
    table.add((book, out.length, lines.length, windows.length));
    for (final (_, key) in windows) {
      u64(key);
    }
    var before = 0;
    for (final (i, line) in lines.indexed) {
      if (i % 64 == 0) u32(before);
      before += line.length;
    }
    out.add([for (final line in lines) line.length]);
    out.add([for (final (window, _) in windows) window]);
    allLines += lines.length;
    allWindows += windows.length;
  }
  final tableAt = out.length;
  for (final (book, at, lines, windows) in table) {
    u64(book);
    u64(at);
    u32(lines);
    u32(windows);
    u64(0);
  }
  u64(tableAt);
  u64(allLines);
  u64(allWindows);
  u32(table.length);
  u32(libraryVersion);
  out.add(Uint8List(32));
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(out.takeBytes());
}
