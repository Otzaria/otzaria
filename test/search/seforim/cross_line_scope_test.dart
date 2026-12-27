import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';

import '../../support/search_engine_test_init.dart';
import '../../support/seforim_test_library.dart';

/// רק ביטוי לפי הסדר ממשיך מסוף שורה לתחילת הבאה. חיפוש בלי סדר, חיפוש
/// מקורב, "באותה פסקה" וחלק מהמילים נשארים בתוך שורה אחת.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();
  late SeforimTestLibrary fixture;

  setUpAll(() async {
    if (!ready) return;
    fixture = await SeforimTestLibrary.create([
      const TestLibraryBook(1, 'ספר', [
        'השמים ואת הארץ',
        'והארץ היתה תהו ובהו',
        'חושך על פני תהום',
      ]),
    ]);
  });
  tearDownAll(() async {
    if (ready) await fixture.dispose();
  });

  Future<List<int>> lines(SearchEngineRequest request) async =>
      (await fixture.repository.searchTexts(request))
          .map((hit) => hit.segment.toInt())
          .toList()
        ..sort();

  const base = SearchEngineRequest(
    query: 'השמים היתה',
    facets: ['/'],
    limit: 10,
    searchMode: SearchMode.advanced,
    order: ResultsOrder.catalogue,
  );

  group('חציית שורה', () {
    test('ביטוי לפי הסדר ממשיך לשורה הבאה', () async {
      expect(await lines(base.copyWith(distance: 3)), [0]);
      expect(await lines(base.copyWith(distance: 2)), isEmpty);
    });

    test('בלי סדר נשאר בתוך שורה אחת', () async {
      expect(await lines(base.copyWith(distance: 3, anyOrder: true)), isEmpty);
    });

    test('באותה פסקה אינו מצרף שתי שורות', () async {
      expect(
        await lines(base.copyWith(scope: SearchScope.sameParagraph)),
        isEmpty,
      );
    });

    test('חיפוש מקורב אינו מצרף שתי שורות', () async {
      expect(
        await lines(base.copyWith(searchMode: SearchMode.fuzzy, distance: 0)),
        isEmpty,
      );
    });

    test('לפחות שתי מילים נספרות באותה שורה', () async {
      expect(
        await lines(
          base.copyWith(
            query: 'השמים היתה תהום',
            wordMatchMode: WordMatchMode.atLeast,
            wordMatchCount: 2,
          ),
        ),
        isEmpty,
      );
    });
  }, skip: ready ? false : searchEngineSkipReason);
}
