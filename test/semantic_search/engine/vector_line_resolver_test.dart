import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/seforim/app_sql_connection.dart';
import 'package:otzaria/semantic_search/engine/vector_line_resolver.dart';
import 'package:otzaria_search/seforim_db.dart' show SeforimSqlDb;
import 'package:path/path.dart' as p;

import 'vector_set_fixture.dart';

/// שורה ארוכה דיה לעמוד לבדה, שונה בכל [n].
TestLine _long(int n) =>
    line('שורה מספר $n שיש בה די מילים כדי לעמוד לבדה בלי הקשר');

/// שורה שנחתכת לכמה חלונות.
String _windowed(String word) =>
    [for (var i = 0; i < 260; i++) '$word$i'].join(' ');

void main() {
  late Directory dir;
  late String database, keys;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('vector-lines');
    database = p.join(dir.path, 'seforim.db');
    keys = p.join(dir.path, 'keys', 'v1.olk');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// השורה שמוצגת לכל [places] של ספר 1, כשהסט נבנה מ-[set] והמסד הוא [live].
  List<(int line, int window)?> shown(
    List<TestLine> set,
    List<TestLine> live,
    List<(int line, int window)> places,
  ) {
    writeKeyFile(keys, {1: keysOfLines(set)});
    writeLibrary(database, {1: live});
    return [
      for (final place in resolveVectorPlaces(
        database: database,
        keyFile: keys,
        places: [
          for (final (line, window) in places)
            (book: 1, line: line, window: window),
        ],
      ).places)
        if (place.match case final match?) (match.line, match.window) else null,
    ];
  }

  test('a library of the set\'s own version keeps every place', () {
    final book = [for (var i = 0; i < 40; i++) _long(i)];
    expect(
      shown(book, book, [(0, 0), (17, 0), (39, 0)]),
      [(0, 0), (17, 0), (39, 0)],
    );
  });

  test('lines that moved are found by their text, near and far', () {
    final book = [for (var i = 0; i < 300; i++) _long(i)];
    final live = [
      for (var i = 0; i < 100; i++) _long(1000 + i),
      ...book.take(150),
      _long(2000),
      ...book.skip(150),
    ];
    expect(
      shown(book, live, [(0, 0), (149, 0), (150, 0), (299, 0)]),
      [(100, 0), (249, 0), (251, 0), (400, 0)],
    );
  });

  test('a line whose text was replaced or deleted has no place', () {
    final book = [for (var i = 0; i < 40; i++) _long(i)];
    final replaced = [...book]..[10] = _long(99);
    final deleted = [...book]..removeAt(10);
    expect(shown(book, replaced, [(9, 0), (10, 0), (11, 0)]), [
      (9, 0),
      null,
      (11, 0),
    ]);
    expect(shown(book, deleted, [(9, 0), (10, 0), (11, 0)]), [
      (9, 0),
      null,
      (10, 0),
    ]);
  });

  test('a line that moved far inside its book is found', () {
    final book = [for (var i = 0; i < 100; i++) _long(i)];
    final moved = [...book]..removeAt(10);
    moved.insert(80, book[10]);
    expect(shown(book, moved, [(9, 0), (10, 0), (11, 0), (90, 0)]), [
      (9, 0),
      (80, 0),
      (10, 0),
      (90, 0),
    ]);
    // שתי שורות שהתחלפו: במקום של כל אחת עומדת שורה אחרת
    final swapped = [...book]
      ..[10] = book[80]
      ..[80] = book[10];
    expect(shown(book, swapped, [(10, 0), (80, 0)]), [(80, 0), (10, 0)]);
  });

  test('the neighbour of a line that moved far stays in place', () {
    final text = _windowed('מילה');
    final book = [
      for (var i = 0; i < 100; i++) i == 11 ? line(text) : _long(i),
    ];
    final live = [...book]
      ..[11] = line(text.replaceFirst('מילה0 ', 'אחרת '))
      ..removeAt(10)
      ..insert(80, book[10]);
    final kept = keysOfLines(book)[11].last;
    expect(keysOfLines(live)[10].map((w) => w.$2), contains(kept.$2));
    final places = shown(book, live, [(10, 0), (11, kept.$1)]);
    expect(places.map((place) => place?.$1), [80, 10]);
  });

  test('a line that moved far with its opening changed is found', () {
    final text = _windowed('מילה');
    final book = [
      for (var i = 0; i < 120; i++) i == 10 ? line(text) : _long(i),
    ];
    final live = [...book]
      ..removeAt(10)
      ..insert(95, line(text.replaceFirst('מילה0 ', 'אחרת ')));
    final kept = keysOfLines(book)[10].last;
    expect(keysOfLines(live)[95].map((w) => w.$2), contains(kept.$2));
    expect(
      shown(book, live, [(10, kept.$1), (11, 0)]).map((place) => place?.$1),
      [95, 10],
    );
  });

  group('a long line and its parts', () {
    // 64 words to a window, and a new window every 48
    List<String> words(String letter, int count) => [
      for (var i = 0; i < count; i++) '$letter${'$i'.padLeft(6, '0')}',
    ];
    final text = words('א', 260);
    final book = [
      for (var i = 0; i < 120; i++) i == 10 ? line(text.join(' ')) : _long(i),
    ];
    final windows = keysOfLines(book)[10];

    test('a line that moved far is found past one that quotes it', () {
      final live = [...book]
        ..[10] = _long(1000)
        ..[43] = line([...words('ב', 48), ...text.take(64)].join(' '))
        ..[95] = book[10];
      expect(keysOfLines(live)[43][1].$2, windows.first.$2);
      for (final (window, _) in windows) {
        expect(shown(book, live, [(10, window)]), [(95, window)]);
      }
    });

    test('each part of a line that was split up is found where it went', () {
      final live = [...book]
        ..[10] = _long(1000)
        ..[43] = line(text.take(64).join(' '))
        ..[95] = line(text.skip(48).join(' '));
      final asked = [for (final (window, _) in windows) (10, window)];
      expect(shown(book, live, asked), [
        (43, 0),
        for (final (window, _) in windows.skip(1)) (95, window - 1),
      ]);
    });

    test('an opening that two split lines share is found by each', () {
      final opening = text.take(64);
      final other = [...opening, ...words('ב', 196)];
      final two = [...book]..[110] = line(other.join(' '));
      final live = [...two]
        ..[10] = _long(1000)
        ..[40] = line(text.skip(48).join(' '))
        ..[43] = line(opening.join(' '))
        ..[110] = _long(1001)
        ..insertAll(111, [for (var i = 0; i < 40; i++) _long(2000 + i)])
        ..[145] = line(other.skip(48).join(' '))
        ..[148] = line(opening.join(' '));
      expect(shown(two, live, [(10, 0), (110, 0)]), [(43, 0), (148, 0)]);
    });
  });

  test('a book of tens of thousands of lines is not scanned for one line', () {
    final book = [for (var i = 0; i < 40001; i++) _long(i)];
    writeKeyFile(keys, {1: keysOfLines(book)});
    writeLibrary(database, {
      1: [...book]..[10] = _long(99999),
    });
    final found = resolveVectorPlaces(
      database: database,
      keyFile: keys,
      places: const [
        (book: 1, line: 10, window: 0),
        (book: 1, line: 11, window: 0),
      ],
    );
    expect(found.places.map((place) => place.match?.line), [null, 11]);
    expect(found.scanned, isEmpty);
  });

  test('a book that left the library has no lines', () {
    writeKeyFile(keys, {
      1: keysOfLines([_long(1)]),
    });
    writeLibrary(database, {
      2: [_long(1)],
    });
    final place = resolveVectorPlaces(
      database: database,
      keyFile: keys,
      places: const [(book: 1, line: 0, window: 0)],
    ).places.single;
    expect((place.here, place.match), (null, null));
  });

  test('a short line follows its context, not its own few words', () {
    final book = [
      for (var i = 0; i < 8; i++) _long(i),
      line('סליק פרקא'),
      for (var i = 8; i < 16; i++) _long(i),
      line('סליק פרקא'),
      for (var i = 16; i < 24; i++) _long(i),
    ];
    final live = [_long(77), ...book];
    expect(shown(book, live, [(8, 0), (17, 0)]), [(9, 0), (18, 0)]);
  });

  test('a changed window leaves the other windows of its line in place', () {
    final text = _windowed('מילה');
    final set = [_long(1), line(text), _long(2)];
    final live = [_long(1), line('$text סוף אחר לגמרי'), _long(2)];
    final windows = keysOfLines(set)[1];
    expect(windows.length, greaterThan(2));
    final last = windows.last.$1;
    expect(shown(set, live, [(1, 0), (1, 1), (1, last)]), [
      (1, 0),
      (1, 1),
      null,
    ]);
  });

  test('footnotes count as part of the line, where they stand', () {
    final noted = line('תחילת השורה עם הערה באמצע והמשך השורה אחריה', [
      (11, 'גוף ההערה הראשונה'),
    ]);
    final other = line(noted.text, [(11, 'גוף הערה שהוחלף')]);
    final set = [_long(1), noted, _long(2)];
    expect(shown(set, [_long(0), ...set], [(1, 0)]), [(2, 0)]);
    expect(shown(set, [_long(1), other, _long(2)], [(1, 0)]), [null]);
  });

  test('a scanned book is not scanned again with what is known of it', () {
    final book = [for (var i = 0; i < 100; i++) _long(i)];
    writeKeyFile(keys, {1: keysOfLines(book)});
    writeLibrary(database, {
      1: [for (var i = 0; i < 50; i++) _long(500 + i), ...book],
    });
    const places = [(book: 1, line: 30, window: 0)];
    final first = resolveVectorPlaces(
      database: database,
      keyFile: keys,
      places: places,
    );
    expect(first.places.single.match?.line, 80);
    expect(first.scanned.keys, [1]);
    final again = resolveVectorPlaces(
      database: database,
      keyFile: keys,
      places: places,
      known: first.scanned,
    );
    expect(again.places.single.match?.line, 80);
    expect(again.scanned, isEmpty);
  });

  group('the passage a card shows', () {
    List<String?> passages(List<TestLine> book, List<(int, int)> asked) {
      writeLibrary(database, {1: book});
      final db = SeforimSqlDb(database, openAppSeforimConnection);
      try {
        return embeddedPassagesOf(db, [
          for (final (line, window) in asked) (id: 1000 + line, window: window),
        ]);
      } finally {
        db.close();
      }
    }

    test('is the window the vector was made of, footnotes in their place', () {
      final noted = line(_windowed('מילה'), [
        (17, [for (var i = 0; i < 60; i++) 'הערה$i'].join(' ')),
      ]);
      final windows = passages([noted], [(0, 0), (0, 1), (0, 2)]);
      expect(windows[0], isNull);
      expect(windows[1], allOf(startsWith('…'), contains('הערה59 מילה')));
      expect(windows[2], allOf(startsWith('…'), isNot(contains('הערה'))));
    });

    test('is a short line together with its neighbours', () {
      final book = [_long(1), line('סליק פרקא'), _long(2)];
      expect(
        passages(book, [(1, 0), (0, 0), (1, kAliasWindow)]),
        [
          allOf(contains('מספר 1'), contains('סליק'), contains('מספר 2')),
          null,
          null,
        ],
      );
    });
  });
}
