// בדיקות מול seforim.db אמיתי עם מהדורות משולבות, דרך OTZARIA_SEFORIM_DB.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_index_map.dart';
import 'package:sqlite3/sqlite3.dart' as sq;

final _seforimDb =
    Platform.environment['OTZARIA_SEFORIM_DB'] ??
    '${Platform.environment['APPDATA'] ?? ''}/otzaria/books/seforim.db';

bool _hasFixedPages() {
  if (!File(_seforimDb).existsSync()) return false;
  final db = sq.sqlite3.open(_seforimDb, mode: sq.OpenMode.readOnly);
  try {
    return db
            .select(
              "SELECT 1 FROM sqlite_master WHERE type='table' AND name='fixed_page_page'",
            )
            .isNotEmpty &&
        db.select('SELECT 1 FROM fixed_page_page LIMIT 1').isNotEmpty;
  } finally {
    db.close();
  }
}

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
  final hasFixedPages = _hasFixedPages();
  test(
    'a real library without fixed-page data falls back to text',
    () async {
      await expectLater(
        TalmudDafRepository.open(_seforimDb),
        throwsA(isA<TalmudDafMissingDataException>()),
      );
    },
    skip: !File(_seforimDb).existsSync() || hasFixedPages,
  );
  group('real integrated editions', () {
    late TalmudDafRepository repository;
    late sq.Database db;

    setUpAll(() async {
      repository = await TalmudDafRepository.open(_seforimDb);
      db = sq.sqlite3.open(_seforimDb, mode: sq.OpenMode.readOnly);
    });
    tearDownAll(() async {
      await repository.close();
      db.close();
    });

    test('each indexed volume has its own page identities and order', () {
      expect(repository.tracts, isNotEmpty);
      var total = 0;
      for (final tract in repository.tracts) {
        final pages = repository.pages(tract.name);
        expect(pages, hasLength(tract.pages));
        for (final (ordinal, page) in pages.indexed) {
          expect(page.tract, tract.name);
          expect(page.ord, ordinal);
        }
        total += pages.length;
      }
      expect(repository.pageCount, total);
    });

    test('Bavli page names and their text TOC round trip', () {
      var volumes = 0;
      for (final tract in repository.tracts) {
        final [_, String title] = jsonDecode(tract.name) as List;
        final toc = _seforimToc(db, title);
        if (toc == null) continue;
        volumes++;
        final stems = [
          for (final page in repository.pages(tract.name)) page.page,
        ];
        final positions = stems.map(TalmudDafPosition.fromStem).toList();
        expect(positions, everyElement(isNotNull), reason: title);
        for (var i = 1; i < positions.length; i++) {
          expect(positions[i]!.compareTo(positions[i - 1]!), 1, reason: title);
        }

        final syntheticToc = [
          TocEntry(text: title, index: 0, level: 0)
            ..children = [
              for (final (i, position) in positions.indexed)
                TocEntry(text: position!.tocLabel, index: 1 + i * 7, level: 1),
            ],
        ];
        final synthetic = TalmudDafIndexMap.fromToc(stems, syntheticToc);
        expect(synthetic.anchorCount, stems.length, reason: title);
        final real = TalmudDafIndexMap.fromToc(stems, toc);
        expect(real.anchorCount, greaterThan(0), reason: title);
        final realTargets = [
          for (final (page, _) in stems.indexed) real.textIndexOf(page)!,
        ];
        final anchors = [
          for (final (page, target) in realTargets.indexed)
            if (target.exact) page,
        ];
        for (final (page, _) in stems.indexed) {
          final target = synthetic.textIndexOf(page)!;
          expect(target.exact, isTrue, reason: title);
          expect(synthetic.pageAt(target.index), page, reason: title);
          expect(synthetic.pageAt(target.index + 6), page, reason: title);
          final expected = anchors.lastWhere(
            (anchor) => anchor <= page,
            orElse: () => anchors.first,
          );
          expect(real.pageAt(realTargets[page].index), expected, reason: title);
        }
      }
      if (volumes == 0) markTestSkipped('no Bavli fixed-page volumes');
    });
  }, skip: hasFixedPages ? false : 'no seforim.db with fixed-page data');
}
