import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/utils/snippet_builder.dart';

import '../support/search_engine_test_init.dart';
import '../support/seforim_test_library.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();
  // קטע סינתטי; ספר זה אינו מתחזה לפסקה המקורית שבמסד הספרים.
  const source =
      'גוף<sup class="footnote-marker">12</sup>'
      '<i class="footnote">מפורשת</i> סוף';
  late SeforimTestLibrary fixture;

  setUpAll(() async {
    if (!ready) return;
    fixture = await SeforimTestLibrary.create([
      const TestLibraryBook(1, 'ספר בדיקת הערות', [source]),
    ]);
  });

  tearDownAll(() async {
    if (ready) await fixture.dispose();
  });

  for (final inBook in [false, true]) {
    for (final query in ['גוף', 'מפורשת']) {
      test('הערות native ${inBook ? 'בספר' : 'כללי'}: $query', () async {
        final results = inBook
            ? await searchBookWithEngine(
                fixture.repository,
                query: query,
                bookPath: fixture.facetOf(1),
                limit: 10,
                settings: const InBookSearchSettings(distance: 0),
              )
            : await fixture.repository.searchTexts(
                SearchEngineRequest(
                  query: query,
                  facets: const ['/'],
                  limit: 10,
                ),
              );
        expect(results, hasLength(1));
        final result = results.single;
        expect(result.filePath, 'id:1');
        expect(result.textStatus, TextStatus.ok);
        expect(result.text, contains('<otzaria-note>'));
        expect(result.text, contains('<otzaria-note-marker>'));
        expect(
          SnippetBuilder.htmlToPlainText(result.text),
          'גוף 12 מפורשת סוף',
        );
        final spans = SnippetBuilder.fromHighlightedHtml(
          html: result.text,
          defaultStyle: const TextStyle(fontSize: 20),
          highlightStyle: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
          ),
        ).cast<TextSpan>();
        expect(
          spans.map((span) => span.text).join(),
          'גוף 12 [הערה: מפורשת] סוף',
        );
        final matched = spans
            .where((span) => span.style?.fontWeight == FontWeight.bold)
            .toList();
        expect(matched.map((span) => span.text).join(), query);
        expect(
          matched.every((span) => span.style?.fontStyle == FontStyle.italic),
          query == 'מפורשת',
        );
        expect(
          spans.singleWhere((span) => span.text == '12').style!.fontSize,
          15,
        );
      }, skip: ready ? false : searchEngineSkipReason);
    }
  }
}
