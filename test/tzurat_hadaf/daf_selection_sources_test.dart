import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_commentary_repository.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_selection_sources.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/utils/text/ref_key.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

const address = DafTextSource(
  ref: 'same ref',
  title: 'same title',
  lineIndex: 4,
);
DafCoveredSource source(
  int id, {
  int first = 4,
  int last = 4,
  String digest = 'x',
}) => DafCoveredSource(id, 'same title', first, last, digest);

DafPage page(
  List<DafRun> runs, {
  String stem = 'a',
  List<DafTextSource> addresses = const [address],
}) => DafPage(
  tract: 'test',
  page: stem,
  width: 100,
  height: 150,
  boldEm: 1,
  leadEm: 1,
  sourceDetails: addresses,
  elements: [
    DafElement(classes: ['line', 'g'], runs: runs),
  ],
);

DafSourceCoverage cover(
  List<DafPage> pages,
  List<List<DafCoveredSource?>> sources,
) => DafSourceCoverage({
  for (var p = 0; p < pages.length; p++)
    DafSourceCoverage.pageKey('test', pages[p].page): [
      for (var r = 0; r < pages[p].elements[0].runs.length; r++)
        DafCoveredRun(
          0,
          r,
          DafSourceCoverage.textHash(pages[p].elements[0].runs[r].text),
          source: sources[p][r],
          reviewedUnrestricted: sources[p][r] == null,
        ),
    ],
});

class _TitledRepository extends SeforimRepository {
  _TitledRepository(super.database, this.title);
  final String title;

  @override
  Future<Book?> getBook(int id) async => Book(
    id: id,
    categoryId: 1,
    sourceId: 1,
    title: title,
    fileType: 'txt',
  );
}

class _Repository extends SeforimRepository {
  _Repository(super.database);

  // Metadata irrelevant to this test; the lines, hashes and refs come from the real sqlite DB.
  @override
  Future<Book?> getBook(int id) async => Book(
    id: id,
    categoryId: id + 10,
    sourceId: 1,
    title: 'same title',
    fileType: 'txt',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<List<DafCoveredTextSource>> selected(
    DafSelectionController selection,
    List<DafPage> pages,
    DafSourceCoverage coverage, {
    (int, DafHit)? mark,
  }) => coveredDafSelectionSources(
    selection,
    (i) async => pages[i],
    coverage,
    pointer: mark,
    resolve: (_) async => BookProtection.none,
    getRef: (_, _) async => 'same ref',
  );

  test('same title, ref, line and srcs slot remain distinct by covered run identity', () async {
    final p = page([
      const DafRun('alpha ', [], DafRunSource(0, 0)),
      const DafRun('beta', [], DafRunSource(0, 0)),
    ]);
    final coverage = cover(
      [p],
      [
        [source(1), source(2)],
      ],
    );
    final selection = DafSelectionController(length: 1, loader: (_) async => p);
    addTearDown(selection.dispose);
    selection.register(0, p);
    selection.selectPage(0);
    // The package cannot distinguish these two runs by its existing API.
    expect(await selection.selectedSources(), hasLength(1));
    expect(
      (await selected(selection, [
        p,
      ], coverage)).map((s) => (s.bookId, s.lineIndex)),
      [(1, 4), (2, 4)],
    );
    selection.begin(0, 0, 7);
    expect((await selected(selection, [p], coverage)).single.bookId, 2);
    final underPointer = await coveredDafSelectionSources(
      selection,
      (_) async => p,
      coverage,
      pointer: (
        0,
        const DafHit(
          element: 0,
          run: 0,
          offset: 6,
          runOffset: 6,
          isMark: false,
          isOverText: true,
        ),
      ),
      resolve: (_) async => BookProtection.none,
      getRef: (_, _) async => 'same ref',
    );
    expect(underPointer.single.bookId, 1);
    selection.begin(0, 0, 1);
    expect((await selected(selection, [p], coverage)).single.bookId, 1);
    selection.extend(0, 0, 10);
    expect((await selected(selection, [p], coverage)).map((s) => s.bookId), [
      1,
      2,
    ]);
  });

  test('report coverage rejects visible text without a source', () async {
    final p = page([
      const DafRun('alpha ', []),
      const DafRun('beta', [], DafRunSource(0, 0)),
    ]);
    final coverage = cover(
      [p],
      [
        [null, source(1)],
      ],
    );
    final selection = DafSelectionController(length: 1, loader: (_) async => p);
    addTearDown(selection.dispose);
    selection.register(0, p);
    selection.selectPage(0);
    final text = await coveredDafSelection(
      selection,
      (_) async => p,
      coverage,
      resolve: (_) async => BookProtection.none,
    );
    expect(text.text, contains('alpha'));
    expect(text.text, contains('beta'));
    expect((await selected(selection, [p], coverage)).single.bookId, 1);
    await expectLater(
      coveredDafSelectionSources(
        selection,
        (_) async => p,
        coverage,
        requireComplete: true,
        resolve: (_) async => BookProtection.none,
        getRef: (_, _) async => 'same ref',
      ),
      throwsStateError,
    );
  });

  test('report coverage permits spaces and reference marks', () async {
    final p = page([
      const DafRun('alpha', [], DafRunSource(0, 0)),
      const DafRun(' ', []),
      const DafRun('א', ['mk']),
      const DafRun('beta', [], DafRunSource(0, 0)),
    ]);
    final coverage = cover(
      [p],
      [
        [source(1), null, null, source(1)],
      ],
    );
    final selection = DafSelectionController(length: 1, loader: (_) async => p);
    addTearDown(selection.dispose);
    selection.register(0, p);
    selection.selectPage(0);
    final sources = await coveredDafSelectionSources(
      selection,
      (_) async => p,
      coverage,
      requireComplete: true,
      resolve: (_) async => BookProtection.none,
      getRef: (_, _) async => 'same ref',
    );
    expect(sources.single.bookId, 1);
  });

  test('partial selection follows the displayed run offsets; source identity does not follow the profile', () async {
    final p = page([
      const DafRun('אָב ', [], DafRunSource(0, 0)),
      const DafRun('גד', [], DafRunSource(0, 0)),
    ]);
    final shown = page([
      const DafRun('אב ', [], DafRunSource(0, 0)),
      const DafRun('גד', [], DafRunSource(0, 0)),
    ]);
    final selection = DafSelectionController(
      length: 1,
      loader: (_) async => shown,
    );
    addTearDown(selection.dispose);
    selection.register(0, shown);
    selection.begin(0, 0, 3);
    selection.extend(0, 0, 5);
    final coverage = cover(
      [p],
      [
        [source(1), source(2)],
      ],
    );
    expect((await selected(selection, [p], coverage)).single.bookId, 2);
  });

  test(
    'word, line and unloaded cross-page selections use page-local source slots',
    () async {
      final otherAddress = DafTextSource(
        ref: address.ref,
        title: address.title,
        lineIndex: address.lineIndex,
      );
      final pages = [
        page(
          [
            const DafRun('alpha ', [], DafRunSource(1, 0)),
            const DafRun('beta', [], DafRunSource(0, 0)),
          ],
          addresses: [address, otherAddress],
        ),
        page(
          [
            const DafRun('gamma ', [], DafRunSource(0, 0)),
            const DafRun('delta', [], DafRunSource(1, 0)),
          ],
          stem: 'b',
          addresses: [otherAddress, address],
        ),
        page(
          [
            const DafRun('epsilon ', [], DafRunSource(1, 0)),
            const DafRun('zeta', [], DafRunSource(0, 0)),
          ],
          stem: 'c',
          addresses: [otherAddress, address],
        ),
      ];
      final coverage = cover(pages, [
        [source(1), source(2)],
        [source(3), source(4)],
        [source(5), source(6)],
      ]);
      final selection = DafSelectionController(
        length: pages.length,
        loader: (i) async => pages[i],
      );
      addTearDown(selection.dispose);
      selection.register(0, pages[0]);
      selection.register(2, pages[2]);
      selection.selectWordAt(0, 0, 1);
      final (lo, hi) = selection.ranges(0)[0]!;
      final word = selection
          .indexOf(0)!
          .sourcesForRange(DafTextRange(0, lo, hi))
          .single;
      expect(word.sourceIndex, 1);
      expect(word.source, same(pages[0].sourceDetails[1]));
      expect((await selected(selection, pages, coverage)).single.bookId, 1);
      selection.selectLineAt(0, 0);
      final (lineStart, lineEnd) = selection.ranges(0)[0]!;
      final line = selection
          .indexOf(0)!
          .sourcesForRange(DafTextRange(0, lineStart, lineEnd));
      expect(line.map((r) => r.sourceIndex), [1, 0]);
      for (final range in line) {
        expect(range.source, same(pages[0].sourceDetails[range.sourceIndex]));
      }
      expect(
        (await selected(selection, pages, coverage)).map((s) => s.bookId),
        [1, 2],
      );
      selection.begin(0, 0, 6);
      selection.extend(2, 0, 7);
      expect(selection.indexOf(1), isNull);
      expect(
        (await selected(selection, pages, coverage)).map((s) => s.bookId),
        [2, 3, 4, 5],
      );
    },
  );

  test('cross-page selection is a snapshot; equal addresses in different books do not merge', () async {
    final a = page([const DafRun('alpha', [], DafRunSource(0, 0))]);
    final b = page([const DafRun('beta', [], DafRunSource(0, 0))], stem: 'b');
    final gate = Completer<void>();
    final pages = [a, b];
    final selection = DafSelectionController(
      length: 2,
      loader: (i) async {
        await gate.future;
        return pages[i];
      },
    );
    addTearDown(selection.dispose);
    selection.register(0, a);
    selection.register(1, b);
    selection.begin(0, 0, 0);
    selection.extend(1, 0, 4);
    final result = selected(
      selection,
      pages,
      cover(pages, [
        [source(1)],
        [source(2)],
      ]),
    );
    selection.begin(1, 0, 1);
    gate.complete();
    expect((await result).map((s) => s.bookId), [1, 2]);
  });

  test('single covered line works without srcs; ambiguous or conflicting line addresses fail closed', () async {
    final p = page([const DafRun('alpha', [])], addresses: []);
    final selection = DafSelectionController(length: 1, loader: (_) async => p);
    addTearDown(selection.dispose);
    selection.register(0, p);
    selection.selectPage(0);
    expect(
      (await selected(
        selection,
        [p],
        cover(
          [p],
          [
            [source(2)],
          ],
        ),
      )).single.bookId,
      2,
    );
    await expectLater(
      selected(
        selection,
        [p],
        cover(
          [p],
          [
            [source(2, first: 3, last: 5)],
          ],
        ),
      ),
      throwsStateError,
    );
    await expectLater(
      selected(selection, [p], const DafSourceCoverage({})),
      throwsStateError,
    );
    final withAddress = page([const DafRun('alpha', [], DafRunSource(0, 0))]);
    final other = DafSelectionController(
      length: 1,
      loader: (_) async => withAddress,
    );
    addTearDown(other.dispose);
    other.register(0, withAddress);
    other.selectPage(0);
    await expectLater(
      selected(
        other,
        [withAddress],
        cover(
          [withAddress],
          [
            [source(2, first: 5, last: 6)],
          ],
        ),
      ),
      throwsStateError,
    );
  });

  test('mark resolves to the covered run after it, even when both neighbours have identical ref', () async {
    final p = page([
      const DafRun('alpha', [], DafRunSource(0, 0)),
      const DafRun('א', ['mk']),
      const DafRun('beta', [], DafRunSource(0, 0)),
    ]);
    final selection = DafSelectionController(length: 1, loader: (_) async => p);
    addTearDown(selection.dispose);
    selection.register(0, p);
    selection.begin(0, 0, 5);
    final result = await selected(
      selection,
      [p],
      cover(
        [p],
        [
          [source(1), null, source(2)],
        ],
      ),
      mark: (
        0,
        const DafHit(element: 0, run: 1, offset: 5, runOffset: 0, isMark: true),
      ),
    );
    expect(result.single.bookId, 2);
  });

  test('changed run identity or mismatched canonical ref never returns a guessed source', () async {
    final p = page([const DafRun('alpha', [], DafRunSource(0, 0))]);
    final wrong = page([const DafRun('alpha', [], DafRunSource(0, 1))]);
    final selection = DafSelectionController(
      length: 1,
      loader: (_) async => wrong,
    );
    addTearDown(selection.dispose);
    selection.register(0, wrong);
    selection.selectPage(0);
    final coverage = cover(
      [p],
      [
        [source(1)],
      ],
    );
    await expectLater(selected(selection, [p], coverage), throwsStateError);

    final good = DafSelectionController(length: 1, loader: (_) async => p);
    addTearDown(good.dispose);
    good.register(0, p);
    good.selectPage(0);
    await expectLater(
      coveredDafSelectionSources(
        good,
        (_) async => p,
        coverage,
        resolve: (_) async => BookProtection.none,
        getRef: (_, _) async => 'wrong ref',
      ),
      throwsStateError,
    );
  });

  test('official resolver selects exact covered book ID; legacy ref alone is ambiguous', () async {
    final dir = await Directory.systemTemp.createTemp('daf-selection-id-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/library.db';
    final db = sqlite3.open(path);
    try {
      db.execute(
        'CREATE TABLE book(id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER)',
      );
      db.execute(
        'CREATE TABLE line(id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, content TEXT, heRef TEXT)',
      );
      for (final id in [1, 2]) {
        db.execute('INSERT INTO book VALUES(?,?,?)', [
          id,
          'same title',
          id + 10,
        ]);
        db.execute('INSERT INTO line VALUES(?,?,?,?,?)', [
          id,
          id,
          4,
          'content $id',
          'same ref',
        ]);
      }
    } finally {
      db.close();
    }
    final database = MyDatabase.withPath(path, readOnly: true, official: true);
    addTearDown(database.close);
    final repository = _Repository(database);
    expect(
      await DafCommentaryRepository.resolveOfficialSource(
        address,
        officialRepository: repository,
      ),
      isNull,
    );
    for (final id in [1, 2]) {
      final covered = source(
        id,
        digest: DafSourceCoverage.textHash(
          jsonEncode([
            [4, 'content $id'],
          ]),
        ),
      );
      final resolved = await DafCommentaryRepository.resolveOfficialSource(
        DafCoveredTextSource(covered, 4, 'same ref'),
        officialRepository: repository,
      );
      expect(resolved?.book.id, id);
      expect(resolved?.line, 4);
    }
    await expectLater(
      DafCommentaryRepository.resolveOfficialSource(
        DafCoveredTextSource(source(2), 4, 'same ref'),
        officialRepository: repository,
      ),
      throwsStateError,
    );
  });

  test(
    'a source address resolves through line_ref when the library has it',
    () async {
      const title = 'בראשית', ref = 'בראשית א, א';
      expect(buildLineRefKey(ref, [title]), isNotNull);
      final dir = await Directory.systemTemp.createTemp('daf-line-ref-');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/library.db';
      final db = sqlite3.open(path);
      try {
        db.execute(
          'CREATE TABLE book(id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER)',
        );
        db.execute(
          'CREATE TABLE line(id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, content TEXT, heRef TEXT)',
        );
        db.execute('INSERT INTO book VALUES(1,?,1)', [title]);
        // אותה כתובת בשתי שורות: בלי line_ref השורה אינה יחידה.
        for (final line in [4, 7]) {
          db.execute('INSERT INTO line VALUES(?,1,?,?,?)', [
            line,
            line,
            'content $line',
            ref,
          ]);
        }
      } finally {
        db.close();
      }
      Future<DafResolvedSource?> resolve({
        int? hint,
        required bool indexed,
      }) async {
        final database = MyDatabase.withPath(
          path,
          readOnly: true,
          official: true,
        );
        try {
          final result = await DafCommentaryRepository.resolveOfficialSource(
            DafTextSource(ref: ref, title: title, lineIndex: hint),
            officialRepository: _TitledRepository(database, title),
          );
          expect(
            database.lineRefDao.lastCandidatesSql,
            indexed ? isNotNull : isNull,
          );
          return result;
        } finally {
          database.close();
        }
      }

      expect(await resolve(indexed: false), isNull);
      expect((await resolve(hint: 7, indexed: false))?.line, 7);
      final writable = sqlite3.open(path);
      try {
        writable.execute(
          'CREATE TABLE line_ref(bookId INTEGER NOT NULL, refKeyHash INTEGER NOT NULL, lineIndex INTEGER NOT NULL, PRIMARY KEY(bookId, refKeyHash, lineIndex)) WITHOUT ROWID',
        );
        for (final line in [4, 7]) {
          writable.execute('INSERT INTO line_ref VALUES(1,?,?)', [
            refKeyHash(buildLineRefKey(ref, [title])!),
            line,
          ]);
        }
      } finally {
        writable.close();
      }
      expect(await resolve(indexed: true), isNull);
      final resolved = await resolve(hint: 7, indexed: true);
      expect(resolved?.book.id, 1);
      expect(resolved?.line, 7);
    },
  );
}
