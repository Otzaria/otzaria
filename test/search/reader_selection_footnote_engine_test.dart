import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/text_book/utils/reader_menu_entries.dart';

import '../support/search_engine_test_init.dart';
import '../support/seforim_test_library.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();
  const source =
      'הרי שסמך על מקצת הודאתו<sup class="footnote-marker">3963</sup>';
  const selected = 'הודאתו\u20663963\u2069';
  late SeforimTestLibrary fixture;

  setUpAll(() async {
    if (!ready) return;
    fixture = await SeforimTestLibrary.create([
      const TestLibraryBook(8010, 'ספר בדיקה', ['פתיחה', source]),
    ]);
  });

  tearDownAll(() async {
    if (ready) await fixture.dispose();
  });

  for (final inBook in [false, true]) {
    test(
      'בחירה המסתיימת בסמן נמצאת ${inBook ? 'בתוך הספר' : 'בחיפוש הכללי'}',
      () async {
        Future<List<BigInt>> segments(String query) async {
          final results = inBook
              ? await searchBookWithEngine(
                  fixture.repository,
                  query: query,
                  bookPath: fixture.facetOf(8010),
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
          return results.map((result) => result.segment).toList();
        }

        expect(await segments(selected), isEmpty);
        final query = ReaderMenuSelection(
          selected,
          sourceLines: const [source],
          lineStart: 0,
          lineEnd: 0,
        ).cleaned;
        expect(query, 'הודאתו');
        expect(await segments(query), [BigInt.one]);
        expect(
          await segments('הרי שסמך על מקצת הודאתו'),
          [BigInt.one],
        );
      },
      skip: ready ? false : searchEngineSkipReason,
    );
  }
}
