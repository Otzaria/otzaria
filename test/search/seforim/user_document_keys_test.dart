import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/indexing/repository/index_write_engine.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/search/seforim/seforim_index_writer.dart';
import 'package:otzaria_search/seforim_db.dart' show normalizeUserPath;

import '../../support/search_engine_test_init.dart';
import '../../support/small_seforim_library.dart';

const _posix = '/Users/x/ספרים/קובץ אישי.pdf';
const _windows = r'C:\ספרים\sub\a 100%25.pdf';
const _windowsSlashes = 'C:/ספרים/sub/a 100%25.pdf';
const _unc = r'\\server\share\b.pdf';
const _paths = [_posix, _windows, _windowsSlashes, _unc];

Future<void> _addPdf(IndexWriteEngine writer, String path, String text) async {
  final packed = utf8.encode(text);
  await writer.addPdfBookBytes(
    title: 'קובץ',
    topics: 'מדף',
    filePath: path,
    bytes: packed,
    ends: [0, packed.length],
    pageIndexes: [3],
  );
}

void main() {
  test('a stored key survives the package normalization, and comes back', () {
    for (final key in [
      ..._paths,
      '/',
      '//x',
      'a//b/',
      '%2F',
      'uid:7',
      'db:slug:3',
      'ext:https://site//x',
      r'כותרת|מדף|txt|C:\a\b.txt',
    ]) {
      final stored = storedUserKey(key);
      expect(normalizeUserPath(stored), stored, reason: key);
      expect(appUserKey(stored), key);
    }
    expect(storedUserKey('uid:7'), 'uid:7');
  });

  group('personal documents in the index', () {
    late SmallSeforimLibrary library;
    late bool engine;
    setUpAll(() async => engine = await tryInitSearchEngine());
    setUp(() async {
      if (!engine) return;
      library = await SmallSeforimLibrary.create();
      library.personal.addAll([
        for (final path in _paths)
          (shelf) => PdfBook(title: 'קובץ', path: path, category: shelf),
      ]);
      await library.loadLibrary();
    });
    tearDown(() async {
      if (engine) await library.dispose();
    });

    test('index, list, search and delete by the path of the app', () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      final writer = await SeforimBackend.instance.indexWriter();
      for (final path in _paths) {
        await _addPdf(writer, path, 'מילהאישית בעמוד');
      }
      await writer.commit();

      final listed = (await writer.getIndexedFilePaths()).toSet();
      expect(listed, containsAll(_paths));
      expect(
        {for (final s in await writer.getBookStamps()) s.filePath},
        _paths.toSet(),
      );
      for (final s in await writer.getBookStamps()) {
        expect(await writer.getBookTextHash(s.filePath), s.textHash);
      }
      expect(await writer.getBookTextHash('id:1'), isNull);
      for (final path in _paths) {
        final book = PdfBook(title: 'קובץ', path: path);
        expect(listed, contains(BookIdentity.indexedFilePath(book)));
      }

      for (final facets in [
        ['/'],
        ['/מדף'],
      ]) {
        final found = await library.search('מילהאישית', facets: facets);
        expect(
          {for (final r in found) r.filePath},
          _paths.toSet(),
          reason: '$facets',
        );
        expect(found.every((r) => r.isPdf && r.segment.toInt() == 3), isTrue);
        for (final r in found) {
          expect(
            await SeforimBackend.instance.lineText(
              r.id.toInt(),
              filePath: r.filePath,
            ),
            contains('מילהאישית'),
          );
        }
      }

      // חיפוש בתוך ספר: ה-facet של הספר עצמו
      final (_, catalog) = await SeforimBackend.instance.library();
      for (final path in _paths) {
        final found = await library.search(
          'מילהאישית',
          facets: [catalog.byKey[path]!.facets.first],
        );
        expect({for (final r in found) r.filePath}, {path});
      }

      await writer.deleteDocumentsByFilePaths(filePaths: [_windows]);
      await writer.commit();
      expect(
        {for (final s in await writer.getBookStamps()) s.filePath},
        {..._paths}..remove(_windows),
      );
    });

    test('a document whose book left the library keeps its path', () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      final writer = await SeforimBackend.instance.indexWriter();
      await _addPdf(writer, _posix, 'מילהאישית בעמוד');
      await _addPdf(writer, _unc, 'מילהאישית בעמוד');
      library.personal.clear();
      await library.loadLibrary();
      await writer.commit();

      expect(
        {for (final r in await library.search('מילהאישית')) r.filePath},
        {_posix, _unc},
      );
      final known = {
        for (final id in [1, 2, 3, 4]) 'id:$id',
      };
      final orphans = (await writer.getIndexedFilePaths()).toSet().difference(
        known,
      );
      expect(orphans, {_posix, _unc});
      await writer.deleteDocumentsByFilePaths(filePaths: [_unc]);
      await writer.commit();
      expect(
        {for (final r in await library.search('מילהאישית')) r.filePath},
        {_posix},
      );
    });
  });
}
