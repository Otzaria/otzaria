import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/integrated_page_database.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/fixed_page_source_index.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'integrated_page_test_support.dart';

void main() {
  late IntegratedPageFixture fixture;
  setUp(() {
    fixture = IntegratedPageFixture();
  });
  tearDown(() {
    fixture.close();
  });

  test(
    'nested runtime reset cannot release an external library write hold',
    () async {
      await TalmudDafRepository.holdForLibraryWrite();
      try {
        await TalmudDafRepository.withLibraryReadHold(() async {
          expect(TalmudDafRepository.libraryWriting, isTrue);
        });
        expect(TalmudDafRepository.libraryWriting, isTrue);
      } finally {
        TalmudDafRepository.resumeAfterLibraryWrite();
      }
      expect(TalmudDafRepository.libraryWriting, isFalse);
    },
  );

  test('failed runtime-reset callback releases its temporary hold', () async {
    await expectLater(
      TalmudDafRepository.withLibraryReadHold(() async {
        throw StateError('reset failed');
      }),
      throwsStateError,
    );
    expect(TalmudDafRepository.libraryWriting, isFalse);
  });

  test(
    'library write drains in-flight page reads and retires cached readers',
    () async {
      final repository = await TalmudDafRepository.acquire(fixture.path);
      final ref = repository.pages(repository.tracts.first.name).first;
      final loading = repository.load(ref);
      final rejected = expectLater(loading, throwsStateError);
      await TalmudDafRepository.holdForLibraryWrite();
      try {
        await rejected;
        expect(repository.isClosed, isTrue);
        await expectLater(
          TalmudDafRepository.acquire(fixture.path),
          throwsA(isA<TalmudDafMissingDataException>()),
        );
      } finally {
        TalmudDafRepository.resumeAfterLibraryWrite();
        await repository.release();
      }
      final fresh = await TalmudDafRepository.acquire(fixture.path);
      try {
        expect(identical(fresh, repository), isFalse);
        expect((await fresh.load(ref)).page, ref.page);
      } finally {
        await fresh.release();
      }
    },
  );

  test('integrated reader supports overlapping page loads', () async {
    final repository = await TalmudDafRepository.acquire(fixture.path);
    addTearDown(repository.release);
    final ref = repository.pages(repository.tracts.first.name).first;

    final pages = await Future.wait([
      repository.load(ref),
      repository.load(ref),
    ]);
    expect(pages.map((page) => page.page), [ref.page, ref.page]);
  });

  test('runtime reset drains reads from an already released reader', () async {
    final repository = await TalmudDafRepository.acquire(fixture.path);
    final ref = repository.pages(repository.tracts.first.name).first;
    var settled = false;
    final rejected = expectLater(
      repository.load(ref).whenComplete(() => settled = true),
      throwsStateError,
    );
    await repository.release();

    await TalmudDafRepository.withLibraryReadHold(() async {
      expect(settled, isTrue);
    });
    await rejected;
  });

  test('legacy library without fixed-page tables has no integrated index', () {
    final path = '${fixture.directory.path}/legacy.db';
    final db = sqlite3.open(path);
    db.execute('CREATE TABLE book(id INTEGER PRIMARY KEY)');
    db.dispose();
    expect(readIntegratedPageIndex(path), isNull);
  });

  test(
    'official Rambam, Kesef Mishneh and future source share one indexed page',
    () {
      final index = fixture.index;
      expect(index.tracts, hasLength(1));
      final refs = index.pages.values.single;
      final sourceIndex = FixedPageSourceIndex(index.coverage, refs);
      for (final source in integratedTestSources) {
        final book = TextBook(
          id: source.$1,
          title: source.$2,
          categoryPath: 'מקור כללי',
        );
        expect(sourceIndex.forBook(book).single.page, refs.single);
      }
      final page = fixture.load(refs.single);
      expect(page.tract, refs.single.tract);
      expect(page.page, 'א');
      expect(index.coverage.verify(page), hasLength(3));
    },
  );

  test('volume identity cannot collide across editions', () {
    fixture.edition('future-edition');
    final index = fixture.index;
    expect(index.tracts, hasLength(2));
    expect(index.pages.keys.toSet(), hasLength(2));
    expect(index.hashes, hasLength(2));
    for (final entry in index.pages.entries) {
      expect(fixture.load(entry.value.single).tract, entry.key);
    }
  });

  test('an edition pinned to Frank Ruehl is drawn in it', () {
    fixture.edition(
      'mishna-berura',
      fonts: {'FrankRuehlCLM-Medium.ttf': 'digest'},
    );
    final faces = fixture.index.squareFaces;
    expect(
      faces[jsonEncode(['mishna-berura', 'הלכות תשובה'])],
      DafSquareFace.frankRuehl,
    );
    expect(faces[jsonEncode(['rambam', 'הלכות תשובה'])], isNull);
  });

  test('page ordinals determine volume page order', () {
    fixture.page(page: 'ג', ordinal: 2);
    fixture.page(page: 'ב', ordinal: 1);
    expect(fixture.index.pages.values.single.map((p) => p.page), [
      'א',
      'ב',
      'ג',
    ]);
  });

  test('unsupported edition format is excluded', () {
    fixture.db.execute('UPDATE fixed_page_edition SET formatVersion=2');
    expect(fixture.index.pages, isEmpty);
  });

  test('unsupported payload format fails when page is loaded', () {
    final payload = fixture.payload()..['v'] = 2;
    final data = jsonEncode(payload);
    fixture.db.execute('UPDATE fixed_page_page SET payload=?,payloadSha256=?', [
      data,
      DafSourceCoverage.textHash(data),
    ]);
    expect(
      () => fixture.load(fixture.ref),
      throwsA(isA<DafVersionException>()),
    );
  });

  test('stale or unbuilt edition is excluded', () {
    fixture.db.execute('UPDATE fixed_page_edition SET builtInputHash=NULL');
    expect(fixture.index.pages, isEmpty);
    fixture.db.execute("UPDATE fixed_page_edition SET builtInputHash='old'");
    expect(fixture.index.pages, isEmpty);
  });

  test('source content change or unknown hash excludes edition', () {
    for (final hash in [0, 999]) {
      fixture.db.execute('UPDATE book SET contentHash=? WHERE id=102', [hash]);
      expect(fixture.index.pages, isEmpty);
    }
  });

  test('missing source dependency excludes whole edition', () {
    fixture.db.execute('DELETE FROM fixed_page_dependency WHERE bookId=102');
    expect(fixture.index.pages, isEmpty);
  });

  test('deleted source cannot expose edition after dependency cascades', () {
    fixture.db.execute('DELETE FROM book WHERE id=102');
    expect(fixture.index.pages, isEmpty);
  });

  test('same dependency count with different identities is rejected', () {
    fixture.db.execute("INSERT INTO book VALUES(104,'אחר',1040)");
    fixture.db.execute(
      "UPDATE fixed_page_dependency SET bookId=104,contentHash='1040' WHERE bookId=102",
    );
    expect(fixture.index.pages, isEmpty);
  });

  test(
    'tampered payload bytes fail even when stored digest was not updated',
    () {
      final ref = fixture.ref;
      fixture.db.execute(
        "UPDATE fixed_page_page SET payload=replace(payload,'כל מצות שבתורה','טקסט שהוחלף')",
      );
      expect(() => fixture.load(ref), throwsStateError);
    },
  );

  test('captured digest rejects replacement page after index acquisition', () {
    final index = fixture.index;
    final ref = index.pages.values.single.single;
    final hash = index.hashes.values.single;
    final data = jsonEncode(fixture.payload()..['boldEm'] = 1.1);
    fixture.db.execute('UPDATE fixed_page_page SET payload=?,payloadSha256=?', [
      data,
      DafSourceCoverage.textHash(data),
    ]);
    expect(() => fixture.load(ref, expectedHash: hash), throwsStateError);
  });

  test('payload volume and page must match indexed identity', () {
    final data = jsonEncode(fixture.payload(volume: 'כרך זר'));
    fixture.db.execute('UPDATE fixed_page_page SET payload=?,payloadSha256=?', [
      data,
      DafSourceCoverage.textHash(data),
    ]);
    expect(() => fixture.load(fixture.ref), throwsStateError);
  });

  test('stale input after index acquisition fails at load', () {
    final index = fixture.index;
    final ref = index.pages.values.single.single;
    fixture.db.execute("UPDATE fixed_page_edition SET inputHash='next'");
    expect(
      () => fixture.load(ref, expectedHash: index.hashes.values.single),
      throwsStateError,
    );
  });

  test('source content change after index acquisition fails at load', () {
    final index = fixture.index;
    final ref = index.pages.values.single.single;
    fixture.db.execute('UPDATE book SET contentHash=999 WHERE id=102');
    expect(
      () => fixture.load(ref, expectedHash: index.hashes.values.single),
      throwsStateError,
    );
  });

  test('missing dependency after index acquisition fails at load', () {
    final index = fixture.index;
    final ref = index.pages.values.single.single;
    fixture.db.execute('DELETE FROM fixed_page_dependency WHERE bookId=102');
    expect(
      () => fixture.load(ref, expectedHash: index.hashes.values.single),
      throwsStateError,
    );
  });

  test('incomplete coverage fails at load', () {
    final coverage = fixture.coverage()..removeLast();
    fixture.db.execute('UPDATE fixed_page_page SET coverageJson=?', [
      jsonEncode(coverage),
    ]);
    expect(() => fixture.load(fixture.ref), throwsStateError);
  });

  test('duplicate coverage fails at load', () {
    final coverage = fixture.coverage();
    coverage.add(coverage.first);
    fixture.db.execute('UPDATE fixed_page_page SET coverageJson=?', [
      jsonEncode(coverage),
    ]);
    expect(() => fixture.load(fixture.ref), throwsStateError);
  });

  test('coverage hash must match actual displayed text at load', () {
    final coverage = fixture.coverage();
    coverage.first['textSha256'] = 'wrong';
    fixture.db.execute('UPDATE fixed_page_page SET coverageJson=?', [
      jsonEncode(coverage),
    ]);
    expect(() => fixture.load(fixture.ref), throwsStateError);
  });
}
