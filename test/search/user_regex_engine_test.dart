import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_repository.dart';

import '../support/search_engine_test_init.dart';
import '../support/seforim_test_library.dart';

/// רג'קס מהמשתמש (`/…/`) בחיפוש בספרייה, מול המנוע.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();
  const lines = [
    'וידבר משה אל העם', // 0
    'מושה כתיב מלא', // 1
    'כתב הרמב"ם בהלכות', // 2
    'שמע נא ישראל אלי', // 3
    'ספר הזכרונות', // 4
  ];
  late SeforimTestLibrary fixture;

  setUpAll(() async {
    if (!ready) return;
    fixture = await SeforimTestLibrary.create([
      const TestLibraryBook(1, 'ספר', lines),
    ]);
  });

  tearDownAll(() async {
    if (ready) await fixture.dispose();
  });

  SearchEngineRequest request(String query) =>
      SearchEngineRequest(query: query, facets: const ['/'], limit: 20);

  Future<List<int>> segments(String query) async {
    final results = await fixture.repository.searchTexts(request(query));
    return [for (final result in results) result.segment.toInt()]..sort();
  }

  group('חיפוש `/…/` בספרייה', () {
    test('מילה: התבנית מותאמת למילים שלמות', () async {
      expect(await segments('/מו?שה/'), [0, 1]);
    });

    test('בלי גרשיים מוצא את הכתיב בגרשיים', () async {
      expect(await segments('/הרמבם/'), [2]);
    });

    test('ה-stream המשולב נושא ספירה וספירה לפי ספר', () async {
      final updates = await fixture.repository
          .searchTextsStreamWithCounts(request('/מו?שה/'))
          .toList();
      final counts = updates.lastWhere((u) => u.bookCounts != null);
      expect(counts.totalCount, 2);
      expect(counts.bookCounts, {'id:1': 2});
      expect(updates.expand((u) => u.results), hasLength(2));
    });

    test('חוצה-רווחים נסרק בשורות', () async {
      expect(await segments('/שמע .* ישראל/'), [3]);
    });

    test('^ ו-\$ מעגנים לתחילת השורה ולסופה', () async {
      expect(await segments('/^ספר/'), [4]);
      expect(await segments('/ישראל\$/'), isEmpty);
      expect(await segments('/בהלכות\$/'), [2]);
      expect(await segments(r'/^\S+\s\S+$/'), [4]);
    });

    test('רג\'קס שבוטל: ספירה נכשלת וה-stream נסגר', () async {
      final id = LexicalSearchRequestIds.next();
      await fixture.repository.cancelLexicalSearch(id);
      final cancelled = request(
        r'/^\S+\s\S+$/',
      ).copyWith(cancelRequestId: id);
      await expectLater(
        const SearchEngineGateway().count(
          await SearchRepository.engineOperations(),
          cancelled,
        ),
        throwsA(predicate(isSearchCancelledError)),
      );
      expect(
        await fixture.repository
            .searchTextsStreamWithCounts(cancelled)
            .toList(),
        isEmpty,
      );
    });
  }, skip: ready ? false : searchEngineSkipReason);
}
