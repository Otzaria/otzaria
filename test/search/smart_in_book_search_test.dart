import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/search/view/in_book_advanced_search_dialog.dart';
import 'package:otzaria/tabs/models/reading_tab_search_state.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../support/search_engine_test_init.dart';
import '../support/seforim_test_library.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();
  const settings = InBookSearchSettings(
    searchMode: SearchMode.fuzzy,
    matchPolicy: SearchMatchPolicy.smart,
  );

  test('מדיניות חכמה נשמרת ומשוחזרת; JSON ישן נשאר רגיל', () {
    expect(
      SearchMatchPolicy.fromJson(SearchMatchPolicy.smart.toJson()),
      SearchMatchPolicy.smart,
    );
    expect(
      SearchMatchPolicy.fromJson({'proximityScope': 'wordDistance'}),
      SearchMatchPolicy.standard,
    );
    expect(
      SearchMatchPolicy.fromJson({'querySemantics': 'future'}),
      SearchMatchPolicy.standard,
    );
  });

  test('עריכת ההגדרות בדיאלוג מחזירה את משמעות המצב שנבחר', () {
    final tab = createInBookSearchDialogTab(
      query: '"ברא אלהים" ארץ',
      searchMode: SearchMode.fuzzy,
      distance: 0,
      matchPolicy: SearchMatchPolicy.smart,
      searchOptions: const {},
      alternativeWords: const {},
      spacingValues: const {},
    );
    addTearDown(tab.dispose);
    expect(
      tab.searchBloc.state.configuration.matchPolicy.querySemantics,
      SearchQuerySemantics.regular,
    );
  }, skip: !ready);

  test('טאב קריאה משמר את המדיניות החכמה בשמירה ושחזור', () {
    const original = ReadingTabSearchState(
      searchText: '"ברא אלהים" ארץ',
      searchMode: SearchMode.fuzzy,
      matchPolicy: SearchMatchPolicy.smart,
    );
    final restored = ReadingTabSearchState.fromJson(original.toJson());
    expect(restored.matchPolicy, SearchMatchPolicy.smart);
    expect(restored.searchText, original.searchText);
    expect(restored.searchMode, SearchMode.fuzzy);
  });

  test('רק ציטוט חכם מלא שומר הדגשה שחוצה שורות', () {
    for (final query in ['ברא אלהים', '"ברא אלהים"']) {
      for (final sample in [
        (line: 'ברא אלהים הארץ', next: ''),
        (line: 'שם ברא', next: 'אלהים הארץ'),
      ]) {
        final regular = utils.highLight(
          sample.line,
          query,
          isFuzzy: true,
          nextLine: sample.next,
        );
        final smart = utils.highLight(
          sample.line,
          query,
          isFuzzy: true,
          nextLine: sample.next,
          matchPolicy: SearchMatchPolicy.smart,
        );
        expect(regular, contains('color: otzaria-search-hit'));
        if (sample.next.isNotEmpty && query == 'ברא אלהים') {
          expect(smart, isNot(contains('color: otzaria-search-hit')));
        } else {
          expect(smart, regular);
        }
      }
    }
  }, skip: !ready);

  group('כוונת חיפוש חכם נשמרת בחיפוש בספר', () {
    const name = '\u05d9\u05d4\u05d5\u05d4';
    const main = 1, aliases = 2, cross = 3, large = 4, twinA = 5, twinB = 6;
    late SeforimTestLibrary fixture;

    setUpAll(() async {
      if (!ready) return;
      fixture = await SeforimTestLibrary.create([
        const TestLibraryBook(main, 'בראשית', [
          'בראשית ברא אלהים את השמים ואת הארץ',
          'ויברא אלהים את התנינם הגדלים',
          'אלהים ברא שמים',
          'הארץ היתה ברא אלהים',
          'ברא הארץ אלהים',
          'דברי הרמב"ם',
          'דברי רמב"ם',
          'יקוק',
          'יהוה',
        ]),
        const TestLibraryBook(aliases, 'חלופות', [
          '$name טוב $name',
          'יקוק טוב $name',
          '$name טוב ידוד',
          'יקוק טוב ידוד',
          '$name רחוק טוב $name',
        ]),
        const TestLibraryBook(cross, 'חוצה', [
          'אלהים סוף ברא',
          'אלהים סוף',
          'ברא אלהים סוף ברא',
          'אלהים סוף',
        ]),
        TestLibraryBook(large, 'גדול', [
          for (var i = 0; i < 5105; i++)
            i < 50 ? 'ויברא אלהים הארץ' : 'ברא אלהים הארץ',
        ]),
        const TestLibraryBook(twinA, 'תאומים', [
          'ויברא אלהים הארץ',
          'שלום',
          'שלום',
          'שלום',
        ], rootCategory: 'תאומים'),
        const TestLibraryBook(twinB, 'תאומים', [
          'ברא אלהים הארץ',
          'שלום',
          'שלום',
          'שלום',
        ], rootCategory: 'תאומים'),
      ]);
      // הספרייה כבר פתוחה; המילון נכנס לשימוש כמו מילון שהורד.
      await SeforimBackend.instance.replaceMagicDictionary(() async {
        final path = await AppPaths.getMagicDictionaryPath();
        await Directory(p.dirname(path)).create(recursive: true);
        final dictionary = sqlite3.open(path);
        dictionary.execute('''
        CREATE TABLE base (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE);
        CREATE TABLE surface (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE, base_id INTEGER NOT NULL, notes TEXT);
        CREATE TABLE variant (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE);
        CREATE TABLE surface_variant (surface_id INTEGER NOT NULL, variant_id INTEGER NOT NULL, PRIMARY KEY (surface_id, variant_id));
        INSERT INTO base VALUES (1, 'ברא'), (2, 'ארץ'), (3, 'רמב"ם');
        INSERT INTO surface VALUES (1, 'ויברא', 1, NULL), (2, 'הארץ', 2, NULL), (3, 'הרמב"ם', 3, NULL);
      ''');
        dictionary.close();
      });
    });

    tearDownAll(() async {
      if (ready) await fixture.dispose();
    });

    Future<List<SearchResult>> inBook(
      String query, {
      required int book,
      int limit = 100,
      InBookSearchSettings configuration = settings,
    }) => searchBookWithEngine(
      fixture.repository,
      query: query,
      bookPath: fixture.facetOf(book),
      limit: limit,
      settings: configuration,
    );

    Iterable<int> segments(List<SearchResult> results) =>
        results.map((result) => result.segment.toInt());

    for (final entry in <String, List<int>>{
      'ברא אלהים': [0, 1, 2, 3, 4],
      '"ברא אלהים"': [0, 3],
      '“ברא אלהים”': [0, 3],
      '"ברא אלהים" ארץ': [0, 3],
      'ארץ "ברא אלהים"': [0, 3],
      '"ברא אלהים" "השמים"': [0],
      '"ברא" אלהים': [0, 2, 3, 4],
      'רמב"ם': [5, 6],
      '“רַמְבַּ"ם”': [6],
      'יקוק': [7, 8],
      '"יקוק"': [7, 8],
      '„יקוק”': [7, 8],
    }.entries) {
      test(entry.key, () async {
        final results = await inBook(entry.key, book: main);
        expect(segments(results), entry.value);
        expect(
          results.every((result) => result.text.contains('<mark>')),
          isTrue,
        );
      });
    }

    for (final entry in {
      'יקוק טוב ידוד': [0, 1, 2, 3, 4],
      '"יקוק טוב ידוד"': [0, 1, 2, 3],
      '"יקוק טוב" ידוד': [0, 1, 2, 3],
      'יקוק "טוב ידוד"': [0, 1, 2, 3, 4],
      'יְקוק טוב ידוד': [0, 1, 2, 3, 4],
    }.entries) {
      test('חלופות בכל מיקום, תוצאות מעורבות: ${entry.key}', () async {
        final results = await inBook(entry.key, book: aliases);
        expect(segments(results), entry.value);
        expect(
          results.every((hit) => hit.text.contains('<mark>')),
          isTrue,
        );
      });
    }

    test('שאילתת regex בטאב חכם ממשיכה במסלול regex', () async {
      expect(segments(await inBook('/יקוק/', book: main)), [7]);
    });

    test('זהות המקור וגבולות השורות מסוננים לפני הגבול בכל מסלול', () async {
      for (final configuration in [
        const InBookSearchSettings(searchMode: SearchMode.exact),
        const InBookSearchSettings(searchMode: SearchMode.advanced),
        const InBookSearchSettings(searchMode: SearchMode.fuzzy),
        settings,
      ]) {
        final hits = await searchBookWithEngine(
          fixture.repository,
          query: 'שלום',
          bookPath: '/תאומים',
          bookRange: const BookLineRange(
            filePath: 'id:$twinB',
            start: 2,
            end: 3,
          ),
          limit: 1,
          settings: configuration,
        );
        expect(hits.single.filePath, 'id:$twinB');
        expect(hits.single.segment, BigInt.two);
      }
    });

    test('אותה שורה בספר אחר אינה ממלאת תנאי ציטוט של הספר הראשון', () async {
      final results = await searchBookWithEngine(
        fixture.repository,
        query: '"ברא אלהים" ארץ',
        bookPath: '/תאומים',
        limit: 1,
        settings: settings,
      );
      expect(results.map((r) => r.filePath), ['id:$twinB']);
    });

    test('תנאי ציטוט חכם אינו מסתפק בביטוי שחוצה שורות', () async {
      expect(segments(await inBook('"ברא אלהים" סוף', book: cross)), [2]);
      final quoted = await inBook('"ברא אלהים"', book: cross);
      expect(segments(quoted), [0, 2]);
      expect(quoted.first.continuesToNextLine, isTrue);
      final exact = await fixture.repository.searchTexts(
        SearchEngineRequest(
          query: 'ברא אלהים',
          facets: [fixture.facetOf(cross)],
          limit: 100,
        ),
      );
      expect(
        exact.any((r) => r.segment.toInt() == 0 && r.continuesToNextLine),
        isTrue,
      );
    });

    test('מעל 5000 התאמות: אין חיתוך לפי דירוג או לפני הציטוטים', () async {
      final results = await inBook(
        '"ברא אלהים" "הארץ"',
        book: large,
        limit: 5000,
      );
      expect(segments(results), List.generate(5000, (i) => 50 + i));
      final tail = await fixture.repository.searchSmartLexical(
        SearchEngineRequest(
          query: '"ברא אלהים" "הארץ"',
          facets: [fixture.facetOf(large)],
          limit: 100,
          offset: 5000,
          searchMode: SearchMode.fuzzy,
          order: ResultsOrder.catalogue,
        ),
      );
      expect(segments(tail), List.generate(55, (i) => 5050 + i));
    });

    test('מצב מקורב רגיל ממשיך להרחיב גם מילות ציטוט', () async {
      final results = await inBook(
        '"ברא אלהים"',
        book: main,
        configuration: const InBookSearchSettings(searchMode: SearchMode.fuzzy),
      );
      expect(segments(results), contains(1));
    });

    test('גבול התוצאות מועבר למנוע, לרבות גבול החלונית', () async {
      for (final limit in [1, 2, kInBookEngineFetchLimit]) {
        final results = await inBook('ברא אלהים', book: main, limit: limit);
        expect(results.length, limit < 5 ? limit : 5);
      }
    });
  }, skip: ready ? false : searchEngineSkipReason);
}
