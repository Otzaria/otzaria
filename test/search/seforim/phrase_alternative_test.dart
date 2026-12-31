import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';

import '../../support/search_engine_test_init.dart';
import '../../support/seforim_test_library.dart';

/// #6351: חלופה של כמה מילים נמצאת כביטוי צמוד במקום המילה, בדיוק בהגדרות
/// שבהן הממשק מקבל אותה ([SearchQueryBuilder.takesPhraseAlternatives]).
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  group('חלופה של כמה מילים במנוע', () {
    late SeforimTestLibrary fixture;
    const lines = [
      'פרק י"א שם',
      'פרק אחד עשר שם',
      'אחד מהם עשר',
      'עשר ואחד',
      'פרק שני',
    ];
    setUpAll(() async {
      fixture = await SeforimTestLibrary.create([
        const TestLibraryBook(1, 'ספר', lines),
      ]);
    });
    tearDownAll(() => fixture.dispose());

    Future<List<String>> found(
      String query,
      Map<int, List<String>> alternatives, {
      SearchScope scope = SearchScope.wordDistance,
      bool anyOrder = false,
    }) async {
      final config = SearchConfiguration(
        proximityScope: scope,
        anyOrder: anyOrder,
      );
      // הממשק מקבל את החלופה רק כשהמנוע מחפש אותה כביטוי
      final takes = SearchQueryBuilder.takesPhraseAlternatives(
        config,
        wordCount: SearchQueryBuilder.splitQueryWords(query).length,
        customSpacing: false,
        alternatives: alternatives.values,
      );
      final hits = await (await SeforimBackend.instance.operations())
          .searchAdvanced(
            SearchEngineRequest(
              query: query,
              facets: const ['/'],
              searchMode: SearchMode.advanced,
              distance: 2,
              alternativeWords: alternatives,
              scope: scope,
              anyOrder: anyOrder,
            ),
          );
      return [
        if (!takes) 'לא מתקבלת',
        for (final h in hits) h.text.replaceAll(RegExp('</?mark>'), ''),
      ];
    }

    test('מילה אחת: י"א או "אחד עשר" צמודות ולפי הסדר', () async {
      expect(
        await found('י"א', {
          0: ['אחד עשר'],
        }),
        unorderedEquals(['פרק י"א שם', 'פרק אחד עשר שם']),
      );
    });

    test('כמה מילים לפי הסדר: הביטוי במקום המילה', () async {
      expect(
        await found('פרק י"א', {
          1: ['אחד עשר'],
        }),
        unorderedEquals(['פרק י"א שם', 'פרק אחד עשר שם']),
      );
    });

    test('בכל סדר ובאותה פסקה החלופה אינה מתקבלת ואינה נמצאת', () async {
      for (final (scope, anyOrder) in [
        (SearchScope.wordDistance, true),
        (SearchScope.sameParagraph, false),
      ]) {
        expect(
          await found(
            'פרק י"א',
            {
              1: ['אחד עשר'],
            },
            scope: scope,
            anyOrder: anyOrder,
          ),
          ['לא מתקבלת', 'פרק י"א שם'],
        );
      }
    });

    test('חלופה של מילה אחת לא השתנתה', () async {
      expect(
        await found('י"א', {
          0: ['שני'],
        }),
        unorderedEquals(['פרק י"א שם', 'פרק שני']),
      );
    });
  }, skip: ready ? false : searchEngineSkipReason);
}
