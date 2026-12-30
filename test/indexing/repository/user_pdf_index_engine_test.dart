import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/repository/index_write_engine.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:path/path.dart' as p;

import '../../support/search_engine_test_init.dart';
import '../../support/seforim_test_library.dart';

/// ספרי PDF של המשתמש באינדקס האמיתי: זיהוי שינוי ופינוי נפח.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();
  late SeforimTestLibrary fixture;
  late IndexWriteEngine writer;
  late PdfBook pdf;

  setUp(() async {
    fixture = await SeforimTestLibrary.create([
      const TestLibraryBook(1, 'ספר', ['ייחודי טקסט נשמר']),
    ]);
    writer = await SeforimBackend.instance.indexWriter();
    pdf = PdfBook(title: 'סרוק', path: p.join(fixture.root.path, 'סרוק.pdf'));
  });

  tearDown(() => fixture.dispose());

  Future<void> addPdf({required int pages}) async {
    final packed = IndexingRepository.packPdfPages([
      for (var page = 0; page < pages; page++)
        (
          reference: 'עמוד $page',
          text:
              'ייחודי ${List.generate(100, (i) => 'מילה$pageתיבה$i').join(' ')}',
          pageIndex: page,
        ),
    ]);
    final added = await writer.addPdfBookBytes(
      title: pdf.title,
      topics: '/בדיקה',
      filePath: pdf.path,
      bytes: packed.bytes,
      ends: packed.ends,
      pageIndexes: packed.pageIndexes,
    );
    expect(added, greaterThan(0));
    await writer.commit();
  }

  test('PDF שנכתב ולא השתנה אינו מסומן לאינדוקס מחדש', () async {
    await addPdf(pages: 2);
    final stamps = await writer.getBookStamps();
    expect(stamps.map((stamp) => stamp.filePath), [pdf.path]);
    final repository = IndexingRepository(
      _WriterProvider(writer),
      indexPdfBooks: () => true,
    );
    final detector = StampChangeDetector(
      repository,
      metadataFingerprint: ({required title, required topics, extraFacets}) =>
          stamps.single.metadataHash,
    );

    final changed = await detector.detectChanged(
      [pdf],
      library: Library(categories: [])..books.add(pdf),
      isCancelled: () => false,
      waitWhilePaused: () async {},
    );

    expect(changed, isEmpty);
  }, skip: ready ? false : searchEngineSkipReason);

  test('מחיקת PDF מפנה את הנפח שתפס באינדקס', () async {
    Future<int> bytes() async {
      var total = 0;
      await for (final file in Directory(
        p.join(fixture.root.path, 'index'),
      ).list(recursive: true)) {
        if (file is File) total += await file.length();
      }
      return total;
    }

    final empty = await bytes();
    await addPdf(pages: 1200);
    final full = await bytes();
    await writer.deleteDocumentsByFilePaths(filePaths: [pdf.path]);
    await writer.commit();
    await writer.optimize();

    expect(await writer.getIndexedFilePaths(), isNot(contains(pdf.path)));
    expect(
      await bytes() - empty,
      lessThan((full - empty) * 0.5),
      reason: 'ריק $empty, מלא $full',
    );
  }, skip: ready ? false : searchEngineSkipReason);
}

class _WriterProvider implements TantivyDataProvider {
  _WriterProvider(this._writer);

  final IndexWriteEngine _writer;

  @override
  Future<IndexWriteEngine> indexWriter() async => _writer;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('$invocation');
}
