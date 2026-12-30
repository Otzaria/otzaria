import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_repository.dart';

import '../support/seforim_test_library.dart';

/// רענון הספרייה סוגר את המסד ופותח אותו שוב; החיפוש חייב להמשיך לעבוד.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('חיפוש אחרי סגירה ופתיחה של מסד הספרייה', () async {
    final fixture = await SeforimTestLibrary.create([
      const TestLibraryBook(1, 'ספר', ['שלום עולם']),
    ]);
    addTearDown(fixture.dispose);
    const request = SearchEngineRequest(
      query: 'שלום',
      facets: ['/'],
      limit: 10,
      order: ResultsOrder.catalogue,
    );
    expect(await fixture.repository.searchTexts(request), hasLength(1));

    await SqliteDataProvider.instance.dispose();
    await SqliteDataProvider.instance.initialize();

    expect(await fixture.repository.searchTexts(request), hasLength(1));
  });
}
