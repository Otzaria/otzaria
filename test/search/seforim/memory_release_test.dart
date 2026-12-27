import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/search/search_engine_gateway.dart';

import '../../support/search_engine_test_init.dart';
import '../../support/seforim_test_library.dart';

/// פינוי הזיכרון במעבר לרקע אינו פותח את המנוע ואינו פוגע בחיפוש הבא.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  test('פינוי לפני פתיחת המנוע ואחריה', () async {
    final fixture = await SeforimTestLibrary.create([
      const TestLibraryBook(1, 'ספר', ['שלום עולם']),
    ]);
    addTearDown(fixture.dispose);
    final provider = TantivyDataProvider.instance..isInitialized.value = true;
    const request = SearchEngineRequest(
      query: 'שלום',
      facets: ['/'],
      limit: 10,
    );

    await provider.releaseMemoryIfInitialized();
    expect(await fixture.repository.searchTexts(request), hasLength(1));

    await provider.releaseMemoryIfInitialized();
    expect(await fixture.repository.searchTexts(request), hasLength(1));
  }, skip: ready ? false : searchEngineSkipReason);
}
