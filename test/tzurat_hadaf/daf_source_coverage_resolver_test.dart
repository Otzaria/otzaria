import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/line.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_layout_export.dart';

import '../test_helpers/memory_cache_provider.dart';

class _RetiringRepository extends SeforimRepository {
  _RetiringRepository(super.database);

  @override
  Future<List<Line>> getLines(int bookId, int startIndex, int endIndex) async {
    final lines = await super.getLines(bookId, startIndex, endIndex);
    database.retire();
    return lines;
  }
}

/// סופר את בדיקות גרסת המסד, וקורא ל-[onCheck] אחרי כל אחת.
class _CountingRepository extends SeforimRepository {
  _CountingRepository(super.database);

  int checks = 0;
  void Function(int check)? onCheck;

  @override
  Future<void Function()> captureDataVersion() async {
    final check = await super.captureDataVersion();
    return () {
      check();
      checks++;
      onCheck?.call(checks);
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const rows = [
    [4, 'source alpha'],
    [5, 'source beta'],
  ];
  DafCoveredSource source({
    int id = 1,
    String title = 'Covered source',
    int first = 4,
    int last = 5,
    String? digest,
  }) => DafCoveredSource(
    id,
    title,
    first,
    last,
    digest ?? DafSourceCoverage.textHash(jsonEncode(rows)),
  );

  Future<SeforimRepository> fixture({
    String title = 'Covered source',
    String secondLine = 'source beta',
    int level = 2,
    bool missingLastLine = false,
    bool retireAfterLines = false,
    bool legacyUnrestricted = false,
    bool wal = false,
  }) async {
    final root = await Directory.systemTemp.createTemp(
      'daf-coverage-resolver-',
    );
    addTearDown(() => root.delete(recursive: true));
    final path = '${root.path}/seforim.db';
    final db = sqlite3.open(path);
    try {
      if (wal) db.execute('PRAGMA journal_mode=WAL');
      db.execute(
        'CREATE TABLE book(id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER)',
      );
      db.execute('INSERT INTO book VALUES(1, ?, 1)', [title]);
      db.execute(
        'CREATE TABLE line(id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, content TEXT, heRef TEXT)',
      );
      db.execute("INSERT INTO line VALUES(1, 1, 4, 'source alpha', NULL)");
      if (!missingLastLine) {
        db.execute('INSERT INTO line VALUES(2, 1, 5, ?, NULL)', [secondLine]);
      }
      if (!legacyUnrestricted) {
        db.execute(
          'CREATE TABLE book_protection(bookId INTEGER PRIMARY KEY, level INTEGER)',
        );
        db.execute('INSERT INTO book_protection VALUES(1, ?)', [level]);
        db.execute('CREATE TABLE banner(id INTEGER PRIMARY KEY, text TEXT)');
        db.execute(
          'CREATE TABLE book_banner(bookId INTEGER PRIMARY KEY, bannerId INTEGER)',
        );
        db.execute("INSERT INTO banner VALUES(1, 'original credit')");
        db.execute('INSERT INTO book_banner VALUES(1, 1)');
      }
    } finally {
      db.close();
    }
    final database = MyDatabase.withPath(path, readOnly: true, official: true);
    addTearDown(database.close);
    return retireAfterLines
        ? _RetiringRepository(database)
        : SeforimRepository(database);
  }

  DafPage outputPage(String stem, DafCoveredSource covered) => DafPage(
    tract: 'volume',
    page: stem,
    width: 100,
    height: 150,
    boldEm: 1,
    leadEm: 1,
    elements: [
      DafElement(classes: ['line'], runs: [DafRun(stem, const [])]),
    ],
  );
  test('an output operation cannot mix library snapshots across sources or release after replacement', () async {
    final first = await fixture(level: 0);
    final replacement = await fixture(level: 2);
    SeforimRepository? current = first;
    final a = outputPage('a', source(first: 4, last: 4));
    final b = outputPage('b', source(first: 5, last: 5));
    final coverage = DafSourceCoverage({
      for (final page in [a, b])
        DafSourceCoverage.pageKey(page.tract, page.page): [
          DafCoveredRun(
            0,
            0,
            DafSourceCoverage.textHash(page.page),
            source: source(
              first: page == a ? 4 : 5,
              last: page == a ? 4 : 5,
              digest: DafSourceCoverage.textHash(
                jsonEncode([rows[page == a ? 0 : 1]]),
              ),
            ),
          ),
        ],
    });
    final policy = DafOutputPolicy(coverage, currentLibrary: () => current);
    await policy.include(a);
    policy.requireCopy();
    policy.requirePrint();
    current = replacement;
    await expectLater(policy.include(b), throwsStateError);
    expect(policy.requireCopy, throwsStateError);
    expect(policy.requirePrint, throwsStateError);
    expect(policy.assertCurrentLibrary, throwsStateError);
  });

  test('current selected-book protection overrides stale unrestricted state and verifies identity', () async {
    final repository = await fixture(level: 2);
    final selected = TextBook(
      id: 1,
      title: 'Covered source',
      categoryPath: 'Commentary',
    );
    final policy = DafOutputPolicy(
      const DafSourceCoverage({}),
      currentLibrary: () => repository,
    );
    await policy.includeSelectedBook(selected);
    expect(policy.protection.level, 2);
    for (final count in [40, 41]) {
      final page = DafPage(
        tract: 'volume',
        page: 'decorations',
        width: 100,
        height: 150,
        boldEm: 1,
        leadEm: 1,
        elements: [
          for (var i = 0; i < count; i++)
            DafElement(classes: ['line'], runs: [DafRun('text', const [])]),
        ],
      );
      final coverage = DafSourceCoverage({
        DafSourceCoverage.pageKey(page.tract, page.page): [
          for (var i = 0; i < count; i++)
            DafCoveredRun(
              i,
              0,
              DafSourceCoverage.textHash('text'),
              reviewedUnrestricted: true,
            ),
        ],
      });
      final copy = DafOutputPolicy(coverage, currentLibrary: () => repository);
      await copy.includeSelectedBook(selected);
      await copy.include(page);
      if (count == 40) {
        copy.requireCopy();
      } else {
        expect(copy.requireCopy, throwsStateError);
      }
    }
    policy.requirePrint(selectedBookSegments: 40);
    expect(
      () => policy.requirePrint(selectedBookSegments: 41),
      throwsStateError,
    );
    expect(() => policy.requirePrint(), throwsStateError);
    await expectLater(
      policy.includeSelectedBook(
        TextBook(id: 1, title: 'Wrong title', categoryPath: 'Commentary'),
      ),
      throwsStateError,
    );
    await expectLater(
      policy.includeSelectedBook(
        TextBook(id: 2, title: 'Covered source', categoryPath: 'Commentary'),
      ),
      throwsStateError,
    );
  });

  test(
    'current base protection also limits an otherwise unrestricted print',
    () async {
      final repository = await fixture(level: 0);
      final policy = DafOutputPolicy(
        DafSourceCoverage({}),
        currentLibrary: () => repository,
      );
      await policy.includeSelectedBook(
        TextBook(id: 1, title: 'Covered source', categoryPath: 'Commentary'),
      );
      policy.requirePrint(selectedBookSegments: 41);
      expect(
        () => policy.requirePrint(
          selectedBookSegments: 41,
          baseProtection: const BookProtection(level: 2),
        ),
        throwsStateError,
      );
      policy.requirePrint(
        selectedBookSegments: 40,
        baseProtection: const BookProtection(level: 2),
      );
    },
  );

  test(
    'a WAL commit retires an active policy and refreshes both policy reads',
    () async {
      final repository = await fixture(level: 0, wal: true);
      final writer = sqlite3.open(repository.database.path);
      addTearDown(writer.close);
      final cached = await repository.getBookProtectionTables();
      expect(cached.levels[1], 0);
      expect(cached.banners[1], 'original credit');

      final book = TextBook(
        id: 1,
        title: 'Covered source',
        categoryPath: 'Commentary',
      );
      DafOutputPolicy newPolicy() => DafOutputPolicy(
        const DafSourceCoverage({}),
        currentLibrary: () => repository,
      );
      final generating = newPolicy();
      await generating.includeSelectedBook(book);
      expect((await generating.verifySource(source())).level, 0);
      generating.assertCurrentLibrary();

      writer.execute('BEGIN');
      writer.execute('UPDATE book_protection SET level=2 WHERE bookId=1');
      writer.execute("UPDATE banner SET text='updated credit' WHERE id=1");
      writer.execute('COMMIT');

      expect(generating.assertCurrentLibrary, throwsStateError);
      await expectLater(generating.verifySource(source()), throwsStateError);
      final fresh = newPolicy();
      await fresh.includeSelectedBook(book);
      const updated = BookProtection(level: 2, bannerText: 'updated credit');
      expect(fresh.selectedProtection, updated);
      expect(await fresh.verifySource(source()), updated);
      expect(
        await resolveDafSourceProtection(
          source(),
          officialRepository: repository,
        ),
        updated,
      );
      fresh.assertCurrentLibrary();

      writer.execute("UPDATE banner SET text='final credit' WHERE id=1");
      expect(
        () => fresh.requirePrint(selectedBookSegments: 1),
        throwsStateError,
      );
    },
  );

  group('a page of many runs from few sources', () {
    const runs = 300;
    final page = DafPage(
      tract: 'volume',
      page: 'many',
      width: 100,
      height: 150,
      boldEm: 1,
      leadEm: 1,
      elements: [
        DafElement(
          classes: ['line'],
          runs: [for (var i = 0; i < runs; i++) DafRun('$i ', const [])],
        ),
      ],
    );
    DafCoveredSource line(int index) => source(
      first: 4 + index,
      last: 4 + index,
      digest: DafSourceCoverage.textHash(jsonEncode([rows[index]])),
    );
    // כמו במהדורות בפורמט 1: אובייקט מקור נפרד לכל ריצה.
    final coverage = DafSourceCoverage({
      DafSourceCoverage.pageKey(page.tract, page.page): [
        for (var i = 0; i < runs; i++)
          DafCoveredRun(
            0,
            i,
            DafSourceCoverage.textHash('$i '),
            source: line(i % 2),
          ),
      ],
    });

    test('checks the library per source, not per run', () async {
      final plain = await fixture(level: 2);
      final repository = _CountingRepository(plain.database);
      final policy = DafOutputPolicy(
        coverage,
        currentLibrary: () => repository,
      );
      await policy.include(page);
      expect(
        policy.protection,
        const BookProtection(level: 2, bannerText: 'original credit'),
      );
      expect(policy.linesOf(1), 2);
      expect(policy.baseCopySegments, 2);
      expect(repository.checks, inInclusiveRange(1, 20));
    });

    test('a write after the last source was checked is still seen', () async {
      final plain = await fixture(level: 0, wal: true);
      final writer = sqlite3.open(plain.database.path);
      addTearDown(writer.close);
      final repository = _CountingRepository(plain.database);
      DafOutputPolicy policy() =>
          DafOutputPolicy(coverage, currentLibrary: () => repository);
      // האימות של הספרייה נשמר מהמעבר הראשון, ולכן נספר רק השני.
      await policy().include(page);
      repository.checks = 0;
      final each = policy();
      await each.protectionOf(line(0));
      await each.protectionOf(line(1));
      final afterLastSource = repository.checks;

      repository.checks = 0;
      repository.onCheck = (check) {
        if (check == afterLastSource) {
          writer.execute('UPDATE book_protection SET level=2 WHERE bookId=1');
        }
      };
      await expectLater(policy().include(page), throwsStateError);
    });

    test('text of a protected source is withheld in every run', () async {
      final release = await fixedPageTextRelease(
        page,
        coverage: coverage,
        resolve: (source) async =>
            BookProtection(level: source.firstLine == 4 ? 2 : 0),
      );
      for (var i = 0; i < runs; i++) {
        expect(
          release.withheld(0, i),
          i.isEven ? FixedPageTextWithheld.protected : null,
        );
        expect(release.sourceBook(0, i)?.firstLine, 4 + i % 2);
      }
    });

    test(
      'a range that leaves out the first run of a source keeps the source',
      () async {
        final repository = await fixture(level: 2);
        final policy = DafOutputPolicy(
          coverage,
          currentLibrary: () => repository,
        );
        // '0 ' ו-'1 ' בחוץ, '2 ' בפנים: המקור הראשון נכלל רק מהמופע השני שלו.
        await policy.include(page, ranges: {0: (4, 6)});
        expect(policy.linesOf(1), 1);
        expect(policy.protection.level, 2);
        await policy.include(page, ranges: {0: (4, 8)});
        expect(policy.linesOf(1), 2);
      },
    );
  });

  test(
    'covered selection limits the base book by its own lines only',
    () async {
      final repository = await fixture(level: 2);
      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue<String>(
        SettingsRepository.keyDbEffectivePath,
        repository.database.path,
      );
      await SqliteDataProvider.instance.dispose();
      await SqliteDataProvider.instance.initialize();
      addTearDown(() async {
        await SqliteDataProvider.instance.dispose();
        DbReadWorker.disposeForTesting();
        await Settings.setValue<String>(
          SettingsRepository.keyDbEffectivePath,
          '',
        );
      });
      // 2 שורות בסיס ו-40 עיטורים: יחד מעל 40, אך הבסיס לבדו בתוך המגבלה.
      final page = DafPage(
        tract: 'volume',
        page: 'base',
        width: 100,
        height: 150,
        boldEm: 1,
        leadEm: 1,
        elements: [
          DafElement(classes: ['line', 'g'], runs: [DafRun('base', const [])]),
          for (var i = 0; i < 40; i++)
            DafElement(
              classes: ['line', 'g'],
              runs: [DafRun('text', const [])],
            ),
        ],
      );
      final coverage = DafSourceCoverage({
        DafSourceCoverage.pageKey(page.tract, page.page): [
          DafCoveredRun(
            0,
            0,
            DafSourceCoverage.textHash('base'),
            source: source(),
          ),
          for (var i = 1; i <= 40; i++)
            DafCoveredRun(
              i,
              0,
              DafSourceCoverage.textHash('text'),
              reviewedUnrestricted: true,
            ),
        ],
      });
      final selection =
          DafSelectionController(length: 1, loader: (_) async => page)
            ..register(0, page)
            ..selectPage(0);
      addTearDown(selection.dispose);
      for (final forPrint in [false, true]) {
        final covered = await coveredDafSelection(
          selection,
          (_) async => page,
          coverage,
          selectedBook: TextBook(
            id: 1,
            title: 'Covered source',
            categoryPath: 'Commentary',
          ),
          forPrint: forPrint,
        );
        expect(covered.protection.level, 2);
      }
    },
  );

  tearDown(BookProtectionRepository.instance.debugReset);

  test(
    'resolves actual source protection from the same SQLite repository',
    () async {
      final repository = await fixture();
      BookProtectionRepository.instance.debugRepositoryFor = (_) async =>
          throw StateError('A different global repository must not be read');
      final policy = await resolveDafSourceProtection(
        source(),
        officialRepository: repository,
      );
      expect(policy.level, 2);
      expect(policy.allowsPdfExport, isFalse);
      expect(policy.allowsCopyOf(41), isFalse);
    },
  );

  test(
    'rejects absent source book even when the text digest matches',
    () async {
      await expectLater(
        resolveDafSourceProtection(
          source(id: 2),
          officialRepository: await fixture(),
        ),
        throwsStateError,
      );
    },
  );

  test(
    'rejects a renamed or different book with the same numeric ID',
    () async {
      await expectLater(
        resolveDafSourceProtection(
          source(),
          officialRepository: await fixture(title: 'Other book'),
        ),
        throwsStateError,
      );
    },
  );

  test('rejects changed source text in another library snapshot', () async {
    await expectLater(
      resolveDafSourceProtection(
        source(),
        officialRepository: await fixture(secondLine: 'different text'),
      ),
      throwsStateError,
    );
  });

  test(
    'rejects missing source rows instead of treating them as unrestricted',
    () async {
      await expectLater(
        resolveDafSourceProtection(
          source(),
          officialRepository: await fixture(missingLastLine: true),
        ),
        throwsStateError,
      );
    },
  );

  test('rejects a digest for the wrong source line interval', () async {
    await expectLater(
      resolveDafSourceProtection(
        source(first: 5),
        officialRepository: await fixture(),
      ),
      throwsStateError,
    );
  });

  test('a repository retired between content and protection reads never permits output', () async {
    await expectLater(
      resolveDafSourceProtection(
        source(),
        officialRepository: await fixture(retireAfterLines: true),
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('was released'),
        ),
      ),
    );
  });

  test('a successfully read legacy library without protection tables remains unrestricted', () async {
    final policy = await resolveDafSourceProtection(
      source(),
      officialRepository: await fixture(legacyUnrestricted: true),
    );
    expect(policy.isProtected, isFalse);
  });
}
