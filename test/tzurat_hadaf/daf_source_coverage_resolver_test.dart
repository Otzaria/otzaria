import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/line.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';

class _RetiringRepository extends SeforimRepository {
  _RetiringRepository(super.database);

  @override
  Future<List<Line>> getLines(int bookId, int startIndex, int endIndex) async {
    final lines = await super.getLines(bookId, startIndex, endIndex);
    database.retire();
    return lines;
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
  }) async {
    final root = await Directory.systemTemp.createTemp(
      'daf-coverage-resolver-',
    );
    addTearDown(() => root.delete(recursive: true));
    final path = '${root.path}/seforim.db';
    final db = sqlite3.open(path);
    try {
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
      throwsA(anything),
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
