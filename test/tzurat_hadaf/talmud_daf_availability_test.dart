import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';

import 'talmud_daf_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  TextBook book(String title, {BookSource source = BookSource.official}) =>
      TextBook(
        title: title,
        source: source,
        categoryPath: 'תלמוד בבלי/סדר זרעים',
      );
  setUp(() async {
    root = await Directory.systemTemp.createTemp('daf-catalog-');
    AppPaths.debugOverrideDataRootPath(root.path);
    TalmudDafAvailability.invalidate();
    await Directory('${root.path}/page_layouts').create();
  });
  tearDown(() async {
    TalmudDafAvailability.invalidate();
    TalmudDafRepository.debugApprovedCoverage = null;
    await TalmudDafRepository.debugCloseAll();
    AppPaths.debugOverrideDataRootPath(null);
    root.deleteSync(recursive: true);
  });
  test('availability follows installed books, cached until refresh, without a compiled list of book names', () async {
    final path = '${root.path}/page_layouts/tzurat_hadaf.db';
    writeTestDb(path, {
      'ברכות': ['ב-א'],
      'ספר חדש': ['א-א'],
    });
    await trustTestDb(path);
    await Future.wait(
      List.generate(20, (_) => TalmudDafAvailability.ensureLoaded()),
    );
    expect(TalmudDafAvailability.supports(book('ספר חדש')), isTrue);
    expect(TalmudDafAvailability.supports(book('שבת')), isFalse);
    expect(
      TalmudDafAvailability.supports(
        TextBook(title: 'ברכות', categoryPath: 'משנה/סדר זרעים'),
      ),
      isFalse,
    );
    expect(
      TalmudDafAvailability.supports(book('ספר חדש', source: BookSource.user)),
      isFalse,
    );
    // Rename proves repeated book checks use memory and hold no SQLite handle.
    File(path).renameSync('$path.old');
    writeTestDb(path, {
      'שבת': ['ב-א'],
    });
    expect(TalmudDafAvailability.supports(book('ספר חדש')), isTrue);
    await trustTestDb(path);
    TalmudDafAvailability.invalidate();
    await TalmudDafAvailability.ensureLoaded();
    expect(TalmudDafAvailability.supports(book('ספר חדש')), isFalse);
    expect(TalmudDafAvailability.supports(book('שבת')), isTrue);
  });
  test(
    'valid source-free v1 remains readable without enabling integration',
    () async {
      final path = '${root.path}/page_layouts/tzurat_hadaf.db';
      writeTestDb(path, {
        'ברכות': ['ב-א'],
      });
      await TalmudDafAvailability.ensureLoaded();
      expect(TalmudDafAvailability.supports(book('ברכות')), isFalse);
      final source = await TalmudDafRepository.acquire(
        path,
        decompressor: identityDecompressor,
      );
      try {
        expect(source.coverage, isNull);
        expect(
          (await source.load(source.pages('ברכות').first)).elements,
          isNotEmpty,
        );
      } finally {
        await source.release();
      }
      await trustTestDb(path);
      TalmudDafAvailability.invalidate();
      await TalmudDafAvailability.ensureLoaded();
      expect(TalmudDafAvailability.supports(book('ברכות')), isTrue);
    },
  );
  test('missing database can be installed later and data-root switch clears previous catalog', () async {
    await TalmudDafAvailability.ensureLoaded();
    expect(TalmudDafAvailability.supports(book('ברכות')), isFalse);
    writeTestDb('${root.path}/page_layouts/tzurat_hadaf.db', {
      'ברכות': ['ב-א'],
    });
    await trustTestDb('${root.path}/page_layouts/tzurat_hadaf.db');
    TalmudDafAvailability.invalidate();
    await TalmudDafAvailability.ensureLoaded();
    expect(TalmudDafAvailability.supports(book('ברכות')), isTrue);
    final other = Directory('${root.path}/other/page_layouts')
      ..createSync(recursive: true);
    writeTestDb('${other.path}/tzurat_hadaf.db', {
      'שבת': ['ב-א'],
    });
    await trustTestDb('${other.path}/tzurat_hadaf.db');
    AppPaths.debugOverrideDataRootPath('${root.path}/other');
    await TalmudDafAvailability.ensureLoaded();
    expect(TalmudDafAvailability.supports(book('ברכות')), isFalse);
    expect(TalmudDafAvailability.supports(book('שבת')), isTrue);
  });
}
