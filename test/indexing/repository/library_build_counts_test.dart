import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/indexing/services/indexing_failure_reporter.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';

import '../../support/search_engine_test_init.dart';
import '../../support/small_seforim_library.dart';

/// אחרי עדכון מ-0.9.98.3 האינדקס הישן נמחק והספרייה נבנית מחדש (e34af2750).
/// הריצה החזירה 0/0, וכך נכתב ב-errors.txt ("Processed: 0/0, Indexed: 0")
/// אחרי בנייה של 8,270 ספרים: הספירה של הבנייה לא הגיעה לתוצאה.
void main() {
  final backend = SeforimBackend.instance;
  late SmallSeforimLibrary library;
  late IndexingRepository repository;
  late bool engine;
  setUpAll(() async => engine = await tryInitSearchEngine());
  setUp(() async {
    if (!engine) return;
    library = await SmallSeforimLibrary.create(books: 4);
    final provider = TantivyDataProvider.instance =
        TantivyDataProvider.forTesting(
          open: false,
          loadIndexed: () async =>
              (await backend.indexWriter()).getIndexedFilePaths(),
        );
    await provider.reopenIndex();
    repository = IndexingRepository(provider);
  });
  tearDown(() async {
    if (!engine) return;
    repository.resumeIndexing();
    await library.dispose();
  });

  test('a first build of the library reports the books it built', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    final result = await repository.runIndexing(
      library.library,
      onProgress: (_, _) {},
    );
    expect(result.completed, isTrue);
    final report = IndexingFailureReporter.formatReport(
      result,
      elapsed: const Duration(minutes: 25),
    );
    expect(report, isNot(contains('Processed: 0/0')));
    expect(result.totalBooks, greaterThan(0));
    expect(result.processedBooks, result.totalBooks);
    expect(result.indexedBooks, result.totalBooks);
  });
}
