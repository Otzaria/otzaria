import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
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

  test('pages read after an outside library change are refused', () async {
    final repository = await TalmudDafRepository.acquire(fixture.path);
    addTearDown(repository.release);
    final ref = repository.pages(repository.tracts.first.name).first;
    fixture.db.execute("INSERT INTO book VALUES(999,'ספר חדש',1)");
    await expectLater(repository.load(ref), throwsStateError);
  });

  test('memory pressure frees idle readers', () async {
    TalmudDafRepository.idleRetention = const Duration(minutes: 1);
    addTearDown(() => TalmudDafRepository.idleRetention = Duration.zero);
    final repository = await TalmudDafRepository.acquire(fixture.path);
    await repository.release();
    await TalmudDafRepository.trimMemory();
    expect(repository.isClosed, isTrue);
  });
}
