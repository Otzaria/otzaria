import 'dart:io' show sleep;

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';

import '../support/search_engine_test_init.dart';
import '../support/seforim_test_library.dart';

void _occupy(Object? _) => sleep(const Duration(milliseconds: 500));

/// ביטול חיפוש לקסיקלי מול המנוע האמיתי: מזהה שבוטל אינו מחזיר תוצאות, גם
/// כשהביטול הקדים את החיפוש, ומזהה אחר אינו מושפע.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  group('ביטול במנוע', () {
    late SeforimTestLibrary fixture;

    setUpAll(() async {
      fixture = await SeforimTestLibrary.create([
        const TestLibraryBook(1, 'ספר', [
          'ויאמר משה אל אהרן',
          'וידבר משה אל העם',
          'שמע בני ישראל',
        ]),
      ]);
    });

    tearDownAll(() => fixture.dispose());

    SearchEngineRequest request(SearchMode mode, int id) => SearchEngineRequest(
      query: 'משה',
      facets: const ['/'],
      limit: 20,
      searchMode: mode,
      distance: mode == SearchMode.fuzzy ? 1 : 0,
      cancelRequestId: id,
    );

    for (final mode in SearchMode.values) {
      test('${mode.name}: זרם, עמוד וספירה מכבדים ביטול', () async {
        final cancelled = request(mode, LexicalSearchRequestIds.next());
        await fixture.repository.cancelLexicalSearch(
          cancelled.cancelRequestId!,
        );

        final streamed = await fixture.repository
            .searchTextsStreamWithCounts(cancelled, chunkSize: 1)
            .expand((update) => update.results)
            .toList();
        expect(streamed, isEmpty);
        expect(await fixture.repository.searchTexts(cancelled), isEmpty);
        await expectLater(
          const SearchEngineGateway().count(
            await SeforimBackend.instance.operations(),
            cancelled,
          ),
          throwsA(predicate(isSearchCancelledError)),
        );

        final other = request(mode, LexicalSearchRequestIds.next());
        expect(
          (await fixture.repository.searchTexts(
            other,
          )).map((result) => result.segment.toInt()),
          unorderedEquals([0, 1]),
        );
      });
    }

    test('ביטול אינו ממתין למנוע שהחיפוש מעסיק', () async {
      final (library, _) = await SeforimBackend.instance.library();
      // האפליקציה בודקת במנוע אם האינדקס השתנה לכל היותר פעם בשנייה
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      var free = false;
      final busy = library.worker.run(_occupy).then((_) => free = true);
      await fixture.repository.cancelLexicalSearch(
        LexicalSearchRequestIds.next(),
      );
      expect(free, isFalse);
      await busy;
    });
  }, skip: ready ? false : searchEngineSkipReason);
}
