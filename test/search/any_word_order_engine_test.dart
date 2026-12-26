import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';

import '../support/search_engine_test_init.dart';
import '../support/seforim_test_library.dart';

/// issue #2006: "שמור על סדר המילים המקורי" מבוטל מוצא את המילים בכל סדר
/// בתוך חלון המרווח — גם בחיפוש הרגיל.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();
  const lines = [
    'בראשית ברא אלהים את השמים', // 0: לפי הסדר
    'ויאמר אלהים יהי אור ברא', // 1: בסדר הפוך, מרחק 2
    'אלהים ברא', // 2: בסדר הפוך, צמודות
    'ברא דבר אחר', // 3: מילה אחת בלבד
  ];

  late SeforimTestLibrary fixture;
  late String book;

  setUpAll(() async {
    if (!ready) return;
    fixture = await SeforimTestLibrary.create([
      const TestLibraryBook(1, 'ספר', lines),
    ]);
    book = fixture.facetOf(1);
  });

  tearDownAll(() async {
    if (ready) await fixture.dispose();
  });

  Future<List<int>> segments(SearchEngineRequest request) async {
    final results = await fixture.repository.searchTexts(request);
    return results.map((result) => result.segment.toInt()).toList()..sort();
  }

  group('חיפוש בכל סדר מול המנוע', () {
    test('חיפוש רגיל: לפי הסדר מול בכל סדר', () async {
      final ordered = SearchEngineRequest(
        query: 'אלהים ברא',
        facets: [book],
        limit: 10,
      );
      expect(await segments(ordered), [2]);
      expect(await segments(ordered.copyWith(anyOrder: true)), [0, 2]);
      expect(await segments(ordered.copyWith(anyOrder: true, distance: 3)), [
        0,
        1,
        2,
      ]);
    });

    test('מרווח ידני גובר על בכל סדר', () async {
      final request = SearchEngineRequest(
        query: 'אלהים ברא',
        facets: [book],
        limit: 10,
        searchMode: SearchMode.advanced,
        anyOrder: true,
        customSpacing: const {'0-1': '0'},
      );
      expect(await segments(request), [2]);
    });

    test('חיפוש בתוך ספר נושא את המדיניות', () async {
      final results = await searchBookWithEngine(
        fixture.repository,
        query: 'אלהים ברא',
        bookPath: book,
        limit: 10,
        settings: const InBookSearchSettings(
          distance: 3,
          matchPolicy: SearchMatchPolicy(anyOrder: true),
        ),
      );
      expect(results.map((result) => result.segment.toInt()).toList()..sort(), [
        0,
        1,
        2,
      ]);
    });
  }, skip: ready ? false : searchEngineSkipReason);
}
