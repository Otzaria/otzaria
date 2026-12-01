// מול הנתונים האמיתיים במחשב המפתח; מדלג כשהקבצים אינם.
// TZURAT_HADAF_DB - מסד צורת הדף; OTZARIA_SEFORIM_DB - seforim.db של אוצריא.
// פענוח העמודים (zstd דרך תוסף) נבדק ברתמת המדידה, לא כאן.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_index_map.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_locator.dart';
import 'package:sqlite3/sqlite3.dart' as sq;

final _dafDb = Platform.environment['TZURAT_HADAF_DB'] ?? '';
final _seforimDb =
    Platform.environment['OTZARIA_SEFORIM_DB'] ??
    '${Platform.environment['APPDATA'] ?? ''}/otzaria/books/seforim.db';

/// תוכן העניינים של מסכת מ-seforim.db, כעץ [TocEntry] כמו ב-`loadBookToc`.
List<TocEntry>? _seforimToc(sq.Database db, String title) {
  final book = db.select(
    'SELECT b.id FROM book b JOIN category c ON c.id = b.categoryId '
    "JOIN category r ON r.id = c.parentId WHERE b.title = ? AND r.title = ? AND c.title LIKE 'סדר %'",
    [title, DatabaseConstants.talmudBavliFolderName],
  );
  if (book.length != 1) return null;
  final rows = db.select(
    'SELECT e.id, e.parentId, e.level, t.text, l.lineIndex FROM tocEntry e '
    'JOIN tocText t ON t.id = e.textId LEFT JOIN line l ON l.id = e.lineId '
    'WHERE e.bookId = ? ORDER BY e.id',
    [book.first['id']],
  );
  final byId = <int, TocEntry>{};
  final roots = <TocEntry>[];
  for (final r in rows) {
    final parent = byId[r['parentId']];
    final entry = TocEntry(
      text: r['text'] as String,
      index: (r['lineIndex'] as int?) ?? 0,
      level: r['level'] as int,
      parent: parent,
    );
    byId[r['id'] as int] = entry;
    (parent?.children ?? roots).add(entry);
  }
  return roots;
}

void main() {
  final haveDaf = File(_dafDb).existsSync();
  final haveSeforim = File(_seforimDb).existsSync();

  group('real tzurat_hadaf.db', () {
    late TalmudDafRepository repository;

    setUpAll(() async {
      if (haveDaf) repository = await TalmudDafRepository.open(_dafDb);
    });
    tearDownAll(() {
      if (haveDaf) repository.close();
    });

    test('37 tracts, 5,352 pages, every stem is a daf and amud', () {
      expect(repository.tracts, hasLength(37));
      expect(repository.pageCount, 5352);
      for (final t in repository.tracts) {
        final pages = repository.pages(t.name);
        expect(pages, hasLength(t.pages));
        TalmudDafPosition? previous;
        for (final p in pages) {
          final pos = TalmudDafPosition.fromStem(p.page);
          expect(pos, isNotNull, reason: 'tract ${t.ord} page ${p.ord}');
          if (previous != null) expect(pos!.compareTo(previous), 1);
          previous = pos;
        }
      }
    });

    test('every page round trips through its TOC label', () {
      var pages = 0;
      for (final t in repository.tracts) {
        final stems = [for (final p in repository.pages(t.name)) p.page];
        final toc = [
          TocEntry(text: t.name, index: 0, level: 0)
            ..children = [
              for (final (i, s) in stems.indexed)
                TocEntry(
                  text: TalmudDafPosition.fromStem(s)!.tocLabel,
                  index: 1 + i * 7,
                ),
            ],
        ];
        final map = TalmudDafIndexMap.fromToc(stems, toc);
        expect(map.anchorCount, stems.length);
        for (var page = 0; page < stems.length; page++) {
          final target = map.textIndexOf(page)!;
          expect(target.exact, isTrue);
          expect(map.pageAt(target.index), page);
          expect(map.pageAt(target.index + 6), page);
          pages++;
        }
      }
      expect(pages, 5352);
    });
  }, skip: haveDaf ? false : 'no TZURAT_HADAF_DB');

  group('real Otzaria TOC against the real db', () {
    late TalmudDafRepository repository;
    late sq.Database seforim;

    setUpAll(() async {
      if (!haveDaf || !haveSeforim) return;
      repository = await TalmudDafRepository.open(_dafDb);
      seforim = sq.sqlite3.open(_seforimDb, mode: sq.OpenMode.readOnly);
    });
    tearDownAll(() {
      if (!haveDaf || !haveSeforim) return;
      repository.close();
      seforim.close();
    });

    test(
      'all 37 tracts: every page reachable from the text and back',
      () async {
        var exact = 0;
        final inexact = <String>[];
        for (final t in repository.tracts) {
          final toc = _seforimToc(seforim, t.name);
          expect(toc, isNotNull, reason: 'tract ${t.ord} has a text book');
          final book = TextBook(
            title: t.name,
            categoryPath: '${DatabaseConstants.talmudBavliFolderName}/סדר מועד',
          );
          final located = await locateTalmudDaf(book, 0, repository, toc: toc);
          expect(located, isNotNull, reason: 'tract ${t.ord}');
          final map = located!.map;
          expect(located.page, 0, reason: 'line 0 is the first page');
          for (var page = 0; page < map.stems.length; page++) {
            final target = map.textIndexOf(page)!;
            final back = map.pageAt(target.index)!;
            if (target.exact) {
              expect(back, page, reason: 'tract ${t.ord} page $page');
              exact++;
            } else {
              expect(back, page - 1, reason: 'tract ${t.ord} page $page');
              inexact.add('${t.ord}:$page');
            }
          }
        }
        // שלושה עמודים בלי כותרת באוצריא: יומא פח:, נזיר לג:, הוריות יד:.
        expect(inexact, ['4:173', '15:63', '26:25']);
        expect(exact, 5352 - 3);
      },
    );
  }, skip: haveDaf && haveSeforim ? false : 'no real data');
}
