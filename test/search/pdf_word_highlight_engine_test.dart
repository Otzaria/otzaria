import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/pdf_book/view/pdf_search_screen.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';

import '../support/search_engine_test_init.dart';
import '../support/seforim_test_library.dart';

List<(int, String)> _highlighted(Pattern pattern, String page) => [
  for (final match in pattern.allMatches(page))
    (
      '\n'.allMatches(page.substring(0, match.start)).length,
      match.group(0)!,
    ),
];

/// הדגשת מילים בעמוד PDF לפי המילים שהמנוע התאים בו בפועל.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();
  const page = 'Hello world\nhello word\nhello לבד';
  const splitPage = '😀 hello לבד\nword נמצא בשורה אחרת';

  group('PDF באינדקס אמיתי', () {
    late SeforimTestLibrary fixture;

    setUpAll(() async {
      fixture = await SeforimTestLibrary.create([
        const TestLibraryBook(1, 'ספר', ['טקסט אחר']),
      ]);
      final writer = await SeforimBackend.instance.indexWriter();
      final packed = IndexingRepository.packPdfPages(const [
        (reference: 'עמוד א', text: page, pageIndex: 0),
        (reference: 'עמוד ב', text: splitPage, pageIndex: 1),
        (
          reference: 'עמוד ג',
          text: 'hello ראשונה\nשנייה\nשלישית\nרביעית\nחמישית',
          pageIndex: 2,
        ),
      ]);
      await writer.addPdfBookBytes(
        title: 'בדיקת כתיבים',
        topics: '/test',
        filePath: 'case.pdf',
        bytes: packed.bytes,
        ends: packed.ends,
        pageIndexes: packed.pageIndexes,
      );
      await writer.commit();
    });

    tearDownAll(() => fixture.dispose());

    Future<Pattern> patternOf(
      String query,
      InBookSearchSettings settings,
    ) async {
      final request = inBookSearchRequest(
        query: query,
        bookPath: '/',
        limit: 20,
        settings: settings,
      );
      final hits = await fixture.repository.searchTexts(request);
      expect({for (final hit in hits) hit.segment.toInt()}, {0, 1});
      return PdfBookSearchView.buildAdvancedHighlightPattern(
        hits.map((hit) => hit.text),
        query: query,
        settings: settings,
        indexPattern: await fixture.repository.preparePdfWordHighlightPattern(
          request,
          indexedFilePath: 'case.pdf',
        ),
      )!;
    }

    test('מקורב: שני כתיבים נשארים מודגשים', () async {
      const query = 'hello world';
      final pattern = await patternOf(
        query,
        const InBookSearchSettings(
          searchMode: SearchMode.fuzzy,
          distance: 1,
        ).forQuery(query),
      );

      expect(_highlighted(pattern, page), [
        (0, 'Hello'),
        (0, 'world'),
        (1, 'hello'),
        (1, 'word'),
      ]);
      expect(_highlighted(pattern, splitPage), [(0, 'hello'), (1, 'word')]);
      expect(_highlighted(pattern, 'hello בלבד\nhello שוב'), isEmpty);
    });

    test('עמוד הוא תוצאה אחת', () async {
      final hits = await fixture.repository.searchTexts(
        inBookSearchRequest(
          query: 'hello',
          bookPath: '/',
          limit: 20,
          settings: const InBookSearchSettings(searchMode: SearchMode.exact),
        ),
      );
      expect(hits.map((hit) => hit.segment.toInt()), [0, 1, 2]);
    });

    test('מילים בשורות רחוקות באותו עמוד נמצאות בטווח פסקה', () async {
      final hits = await fixture.repository.searchTexts(
        inBookSearchRequest(
          query: 'ראשונה חמישית',
          bookPath: '/',
          limit: 20,
          settings: const InBookSearchSettings(
            searchMode: SearchMode.advanced,
            matchPolicy: SearchMatchPolicy(
              proximityScope: SearchScope.sameParagraph,
            ),
          ),
        ),
      );
      expect(hits.map((hit) => hit.segment.toInt()), [2]);
    });

    for (final (name, query, policy) in [
      (
        'טווח פסקה',
        'hello word',
        const SearchMatchPolicy(proximityScope: SearchScope.sameParagraph),
      ),
      (
        'לפחות שתי מילים',
        'hello hello word missing',
        const SearchMatchPolicy(
          wordMatchMode: WordMatchMode.atLeast,
          wordMatchCount: 2,
        ),
      ),
    ]) {
      test('$name: המילים מודגשות גם כשהן בשורות שונות', () async {
        final pattern = await patternOf(
          query,
          InBookSearchSettings(
            searchMode: SearchMode.advanced,
            matchPolicy: policy,
          ).forQuery(query),
        );

        expect(_highlighted(pattern, page), [(1, 'hello'), (1, 'word')]);
        expect(_highlighted(pattern, splitPage), [(0, 'hello'), (1, 'word')]);
      });
    }
  }, skip: ready ? false : searchEngineSkipReason);
}
