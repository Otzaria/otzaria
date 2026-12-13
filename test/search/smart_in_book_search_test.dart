import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/sqlite/sqlite_auto_extension.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/view/in_book_advanced_search_dialog.dart';
import 'package:otzaria/tabs/models/reading_tab_search_state.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/search_engine_test_init.dart';

Future<void> main() async {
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
    late Directory temporary;
    late SearchEngine engine;
    late SearchRepository repository;
    const lines = [
      'בראשית ברא אלהים את השמים ואת הארץ',
      'ויברא אלהים את התנינם הגדלים',
      'אלהים ברא שמים',
      'הארץ היתה ברא אלהים',
      'ברא הארץ אלהים',
      'דברי הרמב"ם',
      'דברי רמב"ם',
      'יקוק',
      'יהוה',
    ];

    setUpAll(() async {
      final sqliteEntry = sqliteHostEntryAddress();
      if (sqliteEntry != BigInt.zero) {
        registerSqliteAutoExtension(sqliteEntry.toInt());
      }
      temporary = await Directory.systemTemp.createTemp('smart-in-book-');
      final databasePath = '${temporary.path}/lexical.db';
      final dictionary = sqlite3.open(databasePath);
      dictionary.execute('''
        CREATE TABLE base (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE);
        CREATE TABLE surface (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE, base_id INTEGER NOT NULL, notes TEXT);
        CREATE TABLE variant (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE);
        CREATE TABLE surface_variant (surface_id INTEGER NOT NULL, variant_id INTEGER NOT NULL, PRIMARY KEY (surface_id, variant_id));
        INSERT INTO base VALUES (1, 'ברא'), (2, 'ארץ'), (3, 'רמב"ם');
        INSERT INTO surface VALUES (1, 'ויברא', 1, NULL), (2, 'הארץ', 2, NULL), (3, 'הרמב"ם', 3, NULL);
      ''');
      dictionary.close();
      await Directory('${temporary.path}/index').create();
      engine = await SearchEngine.newInstance(path: '${temporary.path}/index');
      expect(await engine.setMagicDictionaryPath(path: databasePath), isTrue);
      for (var i = 0; i < lines.length; i++) {
        await engine.addDocument(
          ordinal: i,
          title: 'בראשית',
          reference: 'שורה $i',
          topics: '/smart/book',
          text: lines[i],
          segment: BigInt.from(i),
          isPdf: false,
          filePath: 'id:1',
        );
      }
      await engine.commit();
      repository = SearchRepository(
        engineProvider: () async => RustSearchEngineOperations(engine),
      );
    });

    tearDownAll(() async {
      engine.dispose();
      if (Platform.isWindows) return;
      // תהליכוני המיזוג של המנוע עשויים עוד לכתוב לתיקייה; ניקוי תיקייה
      // זמנית אינו סיבה להפיל את הקובץ.
      try {
        await temporary.delete(recursive: true);
      } on FileSystemException {
        // ignore
      }
    });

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
        final global = await repository.searchSemantic(
          SemanticSearchRequest(
            query: entry.key,
            facets: const ['/smart/book'],
            limit: 100,
            lexicalMode: SemanticLexicalMode.fuzzy,
            retrievalMode: SemanticRetrievalMode.lexicalOnly,
          ),
        );
        final inBook = await searchBookWithEngine(
          repository,
          query: entry.key,
          bookPath: '/smart/book',
          limit: 100,
          settings: settings,
        );
        expect(inBook.map((result) => result.segment.toInt()), entry.value);
        expect(
          inBook.map((result) => result.id).toSet(),
          global.results.map((result) => result.id).toSet(),
        );
        expect(
          inBook.every((result) => result.text.contains('<font color=red>')),
          isTrue,
        );
      });
    }

    test('חלופות בכל מיקום נשמרות גם בתוצאות מעורבות ובציטוט חלקי', () async {
      const name = '\u05d9\u05d4\u05d5\u05d4';
      const mixed = [
        '$name טוב $name',
        'יקוק טוב $name',
        '$name טוב ידוד',
        'יקוק טוב ידוד',
        '$name רחוק טוב $name',
      ];
      await engine.addDocumentsBatch(
        docs: [
          for (var i = 0; i < mixed.length; i++)
            DocumentInput(
              ordinal: i,
              title: 'חלופות',
              reference: 'שורה $i',
              topics: '/aliases',
              text: mixed[i],
              segment: BigInt.from(i),
              isPdf: false,
              filePath: 'aliases',
            ),
        ],
      );
      await engine.commit();
      for (final entry in {
        'יקוק טוב ידוד': [0, 1, 2, 3, 4],
        '"יקוק טוב ידוד"': [0, 1, 2, 3],
        '"יקוק טוב" ידוד': [0, 1, 2, 3],
        'יקוק "טוב ידוד"': [0, 1, 2, 3, 4],
        'יְקוק טוב ידוד': [0, 1, 2, 3, 4],
      }.entries) {
        final global = await repository.searchSemantic(
          SemanticSearchRequest(
            query: entry.key,
            facets: const ['/aliases'],
            limit: 100,
            lexicalMode: SemanticLexicalMode.fuzzy,
            retrievalMode: SemanticRetrievalMode.lexicalOnly,
          ),
        );
        final inBook = await searchBookWithEngine(
          repository,
          query: entry.key,
          bookPath: '/aliases',
          limit: 100,
          settings: settings,
        );
        expect(inBook.map((hit) => hit.segment.toInt()), entry.value);
        expect(
          inBook.map((hit) => hit.id).toSet(),
          global.results.map((hit) => hit.id).toSet(),
        );
        expect(
          inBook.every((hit) => hit.text.contains('<font color=red>')),
          isTrue,
        );
      }
    });

    test('שאילתת regex בטאב חכם ממשיכה במסלול regex', () async {
      final results = await searchBookWithEngine(
        repository,
        query: '/יקוק/',
        bookPath: '/smart/book',
        limit: 100,
        settings: settings,
      );
      expect(results.map((hit) => hit.segment.toInt()), [7]);
    });

    test('זהות המקור וגבולות השורות מסוננים לפני הגבול בכל מסלול', () async {
      // Same title and parent facet, different sources. Only a late line of
      // the second source belongs in this page of one result.
      await engine.addDocumentsBatch(
        docs: [
          for (final path in ['id:121', 'db:other:121'])
            for (var i = 0; i < 4; i++)
              DocumentInput(
                ordinal: i,
                title: 'זהות',
                reference: 'שורה $i',
                topics: '/range/book',
                text: 'שלום',
                segment: BigInt.from(i),
                isPdf: false,
                filePath: path,
              ),
        ],
      );
      await engine.commit();
      for (final configuration in [
        const InBookSearchSettings(searchMode: SearchMode.exact),
        const InBookSearchSettings(searchMode: SearchMode.advanced),
        const InBookSearchSettings(searchMode: SearchMode.fuzzy),
        settings,
      ]) {
        final hits = await searchBookWithEngine(
          repository,
          query: 'שלום',
          bookPath: '/range',
          bookRange: const BookLineRange(
            filePath: 'db:other:121',
            start: 2,
            end: 3,
          ),
          limit: 1,
          settings: configuration,
        );
        expect(hits.single.filePath, 'db:other:121');
        expect(hits.single.segment, BigInt.two);
      }
    });

    test('הקטלוג ממוין לפי מקום השורה גם כשמספרי השורות בסדר אחר', () async {
      await engine.addDocumentsBatch(
        docs: [
          for (final entry in {901: 3, 899: 7, 900: 1}.entries)
            DocumentInput(
              ordinal: entry.key - 899,
              title: 'סדר',
              reference: 'שורה',
              topics: '/order',
              text: 'ברא אלהים הארץ',
              segment: BigInt.from(entry.value),
              isPdf: false,
              filePath: 'order',
            ),
        ],
      );
      await engine.commit();
      final results = await searchBookWithEngine(
        repository,
        query: '"ברא אלהים" "הארץ"',
        bookPath: '/order',
        limit: 2,
        settings: settings,
      );
      expect(results.map(_ordinal), [0, 1]);
      expect(results.map((r) => r.segment.toInt()), [7, 1]);
    });

    test('אותו id בספר אחר אינו ממלא תנאי ציטוט של הספר הראשון', () async {
      await engine.addDocumentsBatch(
        docs: [
          for (final path in ['a', 'b'])
            DocumentInput(
              ordinal: 998,
              title: 'תאומים',
              reference: path,
              topics: '/twins',
              text: path == 'a' ? 'ויברא אלהים הארץ' : 'ברא אלהים הארץ',
              segment: BigInt.zero,
              isPdf: false,
              filePath: path,
            ),
        ],
      );
      await engine.commit();
      final results = await searchBookWithEngine(
        repository,
        query: '"ברא אלהים" ארץ',
        bookPath: '/twins',
        limit: 1,
        settings: settings,
      );
      expect(results.map((r) => r.filePath), ['b']);
    });

    test('תנאי ציטוט חכם אינו מסתפק בביטוי שחוצה שורות', () async {
      await engine.addTextBook(
        title: 'חוצה',
        topics: '/cross',
        filePath: 'cross',
        textStorage: TextStorage.inIndex,
        text: 'אלהים סוף ברא\nאלהים סוף\nברא אלהים סוף ברא\nאלהים סוף',
      );
      await engine.commit();
      final results = await searchBookWithEngine(
        repository,
        query: '"ברא אלהים" סוף',
        bookPath: '/cross',
        limit: 100,
        settings: settings,
      );
      expect(results.map((r) => r.segment.toInt()), [2]);
      final quoted = await searchBookWithEngine(
        repository,
        query: '"ברא אלהים"',
        bookPath: '/cross',
        limit: 100,
        settings: settings,
      );
      expect(quoted.map((r) => r.segment.toInt()), [0, 2]);
      expect(quoted.first.continuesToNextLine, isTrue);
      final exact = await repository.searchTexts(
        const SearchEngineRequest(
          query: 'ברא אלהים',
          facets: ['/cross'],
          limit: 100,
        ),
      );
      expect(
        exact.any((r) => r.segment.toInt() == 0 && r.continuesToNextLine),
        isTrue,
      );
    });

    test('מעל 5000 התאמות: אין חיתוך לפי דירוג או לפני הציטוטים', () async {
      await engine.addDocumentsBatch(
        docs: [
          for (var i = 0; i < 5105; i++)
            DocumentInput(
              ordinal: i,
              title: 'גדול',
              reference: 'שורה $i',
              topics: '/large',
              text: i < 50 ? 'ויברא אלהים הארץ' : 'ברא אלהים הארץ',
              segment: BigInt.from(5105 - i),
              isPdf: false,
              filePath: 'large',
            ),
        ],
      );
      await engine.commit();
      final results = await searchBookWithEngine(
        repository,
        query: '"ברא אלהים" "הארץ"',
        bookPath: '/large',
        limit: 5000,
        settings: settings,
      );
      expect(results, hasLength(5000));
      expect(_ordinal(results.first), 50);
      expect(_ordinal(results.last), 5049);
      expect(
        results.map(_ordinal),
        orderedEquals(List.generate(5000, (i) => 50 + i)),
      );
      final tail = await repository.searchSmartLexical(
        SearchEngineRequest(
          query: '"ברא אלהים" "הארץ"',
          facets: const ['/large'],
          limit: 100,
          offset: 5000,
          searchMode: SearchMode.fuzzy,
          order: ResultsOrder.catalogue,
        ),
      );
      expect(
        tail.map(_ordinal),
        orderedEquals(List.generate(55, (i) => 5050 + i)),
      );
    });

    test('מצב מקורב רגיל ממשיך להרחיב גם מילות ציטוט', () async {
      final results = await searchBookWithEngine(
        repository,
        query: '"ברא אלהים"',
        bookPath: '/smart/book',
        limit: 100,
        settings: const InBookSearchSettings(searchMode: SearchMode.fuzzy),
      );
      expect(results.map((result) => result.segment.toInt()), contains(1));
    });

    test('גבול התוצאות מועבר למנוע, לרבות גבול החלונית', () async {
      for (final limit in [1, 2, kInBookEngineFetchLimit]) {
        final results = await searchBookWithEngine(
          repository,
          query: 'ברא אלהים',
          bookPath: '/smart/book',
          limit: limit,
          settings: settings,
        );
        expect(results.length, limit < 5 ? limit : 5);
      }
    });
  }, skip: ready ? false : searchEngineSkipReason);
}

/// מקום השורה בספר לפי מזהה המסמך (המנוע מקצה את חציו העליון לספר).
int _ordinal(SearchResult result) =>
    (result.id & BigInt.from(0xFFFFFFFF)).toInt() - 1;
