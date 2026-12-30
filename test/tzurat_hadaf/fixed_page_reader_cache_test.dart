import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/tzurat_hadaf/utils/daf_page_text_profile.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/integrated_page_reader.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_locator.dart';

import '../support/zstd_test_lib.dart';
import 'integrated_page_test_support.dart';

void main() {
  late IntegratedPageFixture fixture;
  final source = integratedTestSources.first;
  final book = TextBook(
    id: source.$1,
    title: source.$2,
    categoryPath: 'מקור כללי',
  );

  setUpAll(() {
    // ה-worker של הקורא רץ ב-isolate משלו, ושם אין את ההחלפה של LineContentCodec.
    IntegratedPageReader.debugZstdLibraryPath = zstdLibraryPathForTests();
  });
  setUp(() {
    fixture = IntegratedPageFixture();
    DafOutputPolicy.debugResolve = (_) async => BookProtection.none;
  });
  tearDown(() async {
    DafOutputPolicy.debugResolve = null;
    await TalmudDafRepository.debugCloseAll();
    fixture.close();
  });

  for (final format in [1, 2]) {
    test(
      'format $format: a page turn reads the page once for every consumer',
      () async {
        if (format == 2) {
          fixture.db.execute('DELETE FROM fixed_page_edition');
          fixture.edition('anchored', format: 2);
        }
        final repository = await TalmudDafRepository.acquire(fixture.path);
        addTearDown(repository.release);
        final location = await locateTalmudDaf(book, 0, repository);
        expect(location, isNotNull);
        final ref = repository.pages(location!.tract)[location.page];
        // המטמון, האיתור, אימות השורות הגלויות, ההגנה וההעתקה.
        final pages = await Future.wait([
          repository.load(ref),
          repository.load(ref),
          verifiedFixedPageSourceLines(book, ref, repository).then(
            (_) => repository.load(ref),
          ),
        ]);
        await dafPageProtection(pages.first, repository.coverage);
        await repository.load(ref);
        expect(repository.debugPageReads, 1);
        expect(pages.every((page) => identical(page, pages.first)), isTrue);
        expect(repository.coverage.verify(pages.first), isNotEmpty);
      },
      skip: format == 2 && openZstdForTests() == null
          ? 'libzstd אינו זמין'
          : null,
    );
  }

  test(
    'a reader released by its last user is reused, until a library write',
    () async {
      TalmudDafRepository.idleRetention = const Duration(minutes: 1);
      addTearDown(() => TalmudDafRepository.idleRetention = Duration.zero);
      final first = await TalmudDafRepository.acquire(fixture.path);
      await first.release();
      expect(first.isClosed, isFalse);
      final again = await TalmudDafRepository.acquire(fixture.path);
      expect(identical(first, again), isTrue);

      final hold = TalmudDafRepository.holdForLibraryWrite();
      expect(TalmudDafRepository.writing.value, isTrue);
      final serial = TalmudDafRepository.librarySerial;
      await hold;
      expect(again.isClosed, isTrue);
      await expectLater(
        TalmudDafRepository.acquire(fixture.path),
        throwsA(isA<TalmudDafLibraryUpdatingException>()),
      );
      TalmudDafRepository.resumeAfterLibraryWrite();
      expect(TalmudDafRepository.writing.value, isFalse);
      expect(TalmudDafRepository.librarySerial, serial + 1);
      final next = await TalmudDafRepository.acquire(fixture.path);
      addTearDown(next.release);
      expect(identical(next, again), isFalse);
      await next.load(next.pages(next.tracts.first.name).first);
      expect(next.debugPageReads, 1);
    },
  );

  test(
    'an outside library change retires the reader, and the next one reads it',
    () async {
      TalmudDafRepository.idleRetention = const Duration(minutes: 1);
      addTearDown(() => TalmudDafRepository.idleRetention = Duration.zero);
      final repository = await TalmudDafRepository.acquire(fixture.path);
      addTearDown(repository.release);
      final ref = repository.pages(repository.tracts.first.name).first;
      await repository.load(ref);
      final changes = TalmudDafRepository.libraryChanges.value;
      // כתיבה בלי holdForLibraryWrite, כמו יצירת אינדקס בעלייה.
      fixture.db.execute("INSERT INTO book VALUES(999,'ספר חדש',1)");
      await expectLater(repository.load(ref), throwsStateError);
      await pumpEventQueue();
      expect(repository.isClosed, isTrue);
      expect(TalmudDafRepository.libraryChanges.value, changes + 1);
      final fresh = await TalmudDafRepository.acquire(fixture.path);
      addTearDown(fresh.release);
      expect(identical(fresh, repository), isFalse);
      expect((await fresh.load(ref)).page, ref.page);
    },
  );

  test('the reader applies the text profile like the UI would', () async {
    final repository = await TalmudDafRepository.acquire(fixture.path);
    addTearDown(repository.release);
    final ref = repository.pages(repository.tracts.first.name).first;
    final raw = await repository.load(ref);
    List<String> texts(DafPage page) => [
      for (final element in page.elements)
        for (final run in element.runs) run.text,
    ];
    for (final profile in [
      TextDisplayProfile.defaults,
      const TextDisplayProfile(
        nikud: MarkVisibility.hide,
        punctuation: MarkVisibility.hide,
      ),
    ]) {
      final profiled = await repository.profiledPage(ref, profile, const {});
      expect(texts(profiled), texts(applyDafTextProfile(raw, profile)));
    }
  });

  test(
    'a library close before replacing the file closes held readers',
    () async {
      final repository = await TalmudDafRepository.acquire(fixture.path);
      addTearDown(repository.release);
      final changes = TalmudDafRepository.libraryChanges.value;
      // כמו SqliteDataProvider.dispose: סגירה בהשהיה, ותצוגות פתוחות נבנות מחדש.
      await TalmudDafRepository.withLibraryReadHold(
        TalmudDafRepository.closeAllReaders,
      );
      expect(repository.isClosed, isTrue);
      expect(TalmudDafRepository.libraryChanges.value, greaterThan(changes));
      final fresh = await TalmudDafRepository.acquire(fixture.path);
      addTearDown(fresh.release);
      expect(identical(fresh, repository), isFalse);
      final ref = fresh.pages(fresh.tracts.first.name).first;
      expect((await fresh.load(ref)).page, ref.page);
      // בלי קוראים פתוחים אין מה לבנות מחדש.
      await fresh.release();
      final idle = TalmudDafRepository.libraryChanges.value;
      await TalmudDafRepository.closeAllReaders();
      expect(TalmudDafRepository.libraryChanges.value, idle);
    },
  );

  test(
    'corrupt coverage of a listed edition opens the book as text',
    () async {
      fixture.db.execute(
        'CREATE TABLE fixed_page_source_book(editionId TEXT NOT NULL,bookId INTEGER NOT NULL,PRIMARY KEY(editionId,bookId)) WITHOUT ROWID',
      );
      for (final (id, _, _) in integratedTestSources) {
        fixture.db.execute(
          "INSERT INTO fixed_page_source_book VALUES('rambam',?)",
          [id],
        );
      }
      fixture.db.execute("UPDATE fixed_page_page SET coverageJson='[7]'");
      final repository = await TalmudDafRepository.acquire(fixture.path);
      addTearDown(repository.release);
      expect(await locateTalmudDaf(book, 0, repository), isNull);
      final ref = repository.pages(repository.tracts.first.name).first;
      await expectLater(
        repository.load(ref),
        throwsA(isA<TalmudDafInvalidDataException>()),
      );
    },
  );

  test(
    'memory pressure frees idle readers and the pages of used ones',
    () async {
      TalmudDafRepository.idleRetention = const Duration(minutes: 1);
      addTearDown(() => TalmudDafRepository.idleRetention = Duration.zero);
      final repository = await TalmudDafRepository.acquire(fixture.path);
      await repository.release();
      await TalmudDafRepository.trimMemory();
      expect(repository.isClosed, isTrue);

      final used = await TalmudDafRepository.acquire(fixture.path);
      addTearDown(used.release);
      final ref = used.pages(used.tracts.first.name).first;
      await used.load(ref);
      await TalmudDafRepository.trimMemory();
      expect(used.isClosed, isFalse);
      await used.load(ref);
      expect(used.debugPageReads, 2);
      await used.profiledPage(ref, TextDisplayProfile.defaults, const {});
    },
  );

  test(
    'format 1 does not retain run records by the key of every loaded page',
    () async {
      for (var i = 1; i <= 8; i++) {
        fixture.page(page: '$i', ordinal: i);
      }
      final reader = await TalmudDafRepository.acquire(fixture.path);
      addTearDown(reader.release);
      final refs = reader.pages(reader.tracts.single.name);
      final visible = await reader.load(refs.first);
      final displayed = DafPage.fromJson(
        fixture.payload()..['tract'] = visible.tract,
      );
      reader.coverage.rememberDisplay(visible, displayed);
      for (final ref in refs.skip(1)) {
        await reader.load(ref);
      }
      await TalmudDafRepository.trimMemory();
      expect(reader.coverage.pages, isEmpty);
      expect(reader.coverage.verify(visible), isNotEmpty);
      expect(
        reader.coverage.highlightRecords(displayed),
        reader.coverage.verify(visible),
      );
    },
  );
}
