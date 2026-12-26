import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/search/search_engine_gateway.dart';

import '../support/search_engine_test_init.dart';
import '../support/seforim_test_library.dart';

/// עדכון הספרייה כותב ל-seforim.db כשהאפליקציה פתוחה; המנוע מוחזק סגור עד
/// שהכתיבה האחרונה מסתיימת, ואז החיפוש חוזר לעבוד בלי הפעלה מחדש.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  test('החיפוש חוזר אחרי שתי כתיבות חופפות', () async {
    final fixture = await SeforimTestLibrary.create([
      const TestLibraryBook(1, 'ספר', ['שלום עולם']),
    ]);
    addTearDown(fixture.dispose);
    const request = SearchEngineRequest(
      query: 'שלום',
      facets: ['/'],
      limit: 10,
    );
    expect(await fixture.repository.searchTexts(request), hasLength(1));

    final provider = SqliteDataProvider.instance;
    await provider.closeForExternalWrite();
    await provider.closeForExternalWrite();
    await provider.reopenAfterExternalWrite();
    expect(
      provider.isInitialized,
      isFalse,
      reason: 'עוד כתיבה חיצונית פעילה',
    );
    await provider.reopenAfterExternalWrite();

    expect(await fixture.repository.searchTexts(request), hasLength(1));
  }, skip: ready ? false : searchEngineSkipReason);
}
