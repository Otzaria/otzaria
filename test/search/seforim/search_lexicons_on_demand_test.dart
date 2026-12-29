import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';

import '../../support/search_engine_test_init.dart';
import '../../support/seforim_test_library.dart';

/// מילון התרגום הארמי ומילון ראשי התיבות נטענים רק לחיפוש שמבקש אותם,
/// ולא בכל פתיחה של האינדקס (בהפעלה).
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();
  final backend = SeforimBackend.instance;
  late SeforimTestLibrary fixture;

  setUp(() async {
    backend
      ..translations = null
      ..acronyms = null;
    fixture = await SeforimTestLibrary.create([
      const TestLibraryBook(1, 'ספר', ['עכשיו בא', 'אי אפשר לומר', 'מילה']),
    ]);
  });

  tearDown(() => fixture.dispose());

  Future<List<int>> lines(String query, String option) async {
    final results = await fixture.repository.searchTexts(
      SearchEngineRequest(
        query: query,
        facets: const ['/'],
        limit: 10,
        searchMode: SearchMode.advanced,
        searchOptions: {
          '${query}_0': {option: true},
        },
      ),
    );
    return [for (final result in results) result.segment.toInt()];
  }

  test('פתיחת האינדקס וחיפוש רגיל אינם טוענים את המילונים', () async {
    await backend.operations();
    expect(
      await fixture.repository.searchTexts(
        const SearchEngineRequest(query: 'מילה', facets: ['/'], limit: 10),
      ),
      hasLength(1),
    );
    expect(backend.translations, isNull);
    expect(backend.acronyms, isNull);
  }, skip: ready ? false : searchEngineSkipReason);

  test('חיפוש רג׳קס מתקדם מדלג על מילונים גם כשנבחרו', () async {
    const request = SearchEngineRequest(
      query: '/מילה/',
      facets: ['/'],
      limit: 10,
      searchMode: SearchMode.advanced,
      searchOptions: {
        '/מילה/_0': {'ראשי תיבות': true, 'תרגום ארמי': true},
      },
    );
    final operations = await backend.operations();
    expect(await operations.countUserRegex(request).then((r) => r.count), 1);
    expect(backend.translations, isNull);
    expect(backend.acronyms, isNull);
    expect(await fixture.repository.searchTexts(request), hasLength(1));
    expect(backend.translations, isNull);
    expect(backend.acronyms, isNull);
  }, skip: ready ? false : searchEngineSkipReason);

  test('החיפוש הראשון עם האפשרות טוען רק את המילון שלה', () async {
    expect(await lines('א"א', 'ראשי תיבות'), [1]);
    expect(backend.acronyms, isNotNull);
    expect(backend.translations, isNull);

    expect(await lines('השתא', 'תרגום ארמי'), [0]);
    expect(backend.translations, isNotNull);
  }, skip: ready ? false : searchEngineSkipReason);
}
