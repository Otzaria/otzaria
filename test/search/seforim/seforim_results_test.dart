// What a search gives back and how it is shown, on a small generated library:
// in-book search, headings, smart search, lines of one text.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/semantic_search/engine/keyed_semantic_backend.dart';
import 'package:otzaria/semantic_search/models/semantic_search_request.dart';
import 'package:otzaria/search/seforim/identical_text_groups.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria_search/otzaria_search.dart' as se;
import 'package:otzaria_search/seforim_db.dart' show userBookOf;

import '../../support/search_engine_test_init.dart';
import '../../support/small_seforim_library.dart';

const _verse = 'וידבר משה אל כל קהל עדת ישראל';

/// A line of an imported document, with its footnotes in it.
const _noted =
    'מאמר ראשון<sup class="footnote-marker">2</sup>'
    '<i class="footnote">ביאור <b>רחב</b> &amp; קצר</i> אחרון'
    '<sup class="footnote-marker">3</sup><i class="footnote">מקור</i> סוף';

/// Book 1: headings and a footnote. Book 2: the same words, more of them.
/// Books 3-4: one verse in several spellings, and 700 lines of their own.
void _fill(SmallSeforimLibrary library) => library.edit((db) {
  db.execute('''
CREATE TABLE line_note (lineId INTEGER NOT NULL, noteIndex INTEGER NOT NULL,
  charPos INTEGER NOT NULL, hasMarker INTEGER NOT NULL, body TEXT NOT NULL,
  PRIMARY KEY (lineId, noteIndex)) WITHOUT ROWID;
CREATE TABLE tocText (id INTEGER PRIMARY KEY NOT NULL, text TEXT NOT NULL);
CREATE TABLE tocEntry (id INTEGER PRIMARY KEY NOT NULL, bookId INTEGER NOT NULL,
  parentId INTEGER, textId INTEGER NOT NULL, level INTEGER NOT NULL,
  lineId INTEGER, isLastChild INTEGER NOT NULL DEFAULT 0,
  hasChildren INTEGER NOT NULL DEFAULT 0);
CREATE TABLE line_toc (lineId INTEGER PRIMARY KEY, tocEntryId INTEGER NOT NULL);
INSERT INTO tocText VALUES (1,'ספר1'),(2,'פרק א'),(3,'פרק ב');
INSERT INTO tocEntry (id, bookId, parentId, textId, level) VALUES
  (1,1,NULL,1,1),(2,1,1,2,2),(3,1,1,3,2);
''');
  SmallSeforimLibrary.writeBook(db, 1, [
    '<h1>ספר1</h1>',
    '<h2>פרק א</h2>',
    'חכמה ראשונה ובינה',
    'חכמה שנייה ובינה',
    '<h2>פרק ב</h2>',
    'חכמה שלישית ובינה',
    'שורה עם הערה',
  ]);
  for (final (line, entry) in [
    (0, 1),
    (1, 2),
    (2, 2),
    (3, 2),
    (4, 3),
    (5, 3),
    (6, 3),
  ]) {
    db.execute('INSERT INTO line_toc VALUES (?, ?)', [
      SmallSeforimLibrary.lineId(1, line),
      entry,
    ]);
  }
  db.execute(
    'INSERT INTO line_note VALUES (?, 0, 8, 1, ?)',
    [SmallSeforimLibrary.lineId(1, 6), 'חכמה בהערה'],
  );
  SmallSeforimLibrary.writeBook(db, 2, [
    for (var i = 0; i < 40; i++) 'חכמה ועוד ובינה $i',
  ]);
  SmallSeforimLibrary.writeBook(db, 3, [
    _verse,
    'וידבר משה, אל כל־קהל עדת ישראל:',
    '<b>וַיְדַבֵּר</b> מֹשֶׁה אל כל קהל עדת ישראל.',
    '$_verse לאמר',
    'משה דיבר',
    'משה דיבר',
  ]);
  SmallSeforimLibrary.writeBook(db, 4, [
    for (var i = 0; i < 700; i++)
      'משפט ארוך של אוצר המילים ${_number(i)} ${i.isEven ? '.' : ''}',
  ]);
});

/// 350 different texts, each twice.
String _number(int i) => [
  for (var n = i ~/ 2 + 10; n > 0; n ~/= 10) 'אבגדהוזחטי'[n % 10],
].join();

SearchEngineRequest _request(
  String query, {
  SearchMode mode = SearchMode.advanced,
  int distance = 2,
  int offset = 0,
  int limit = 100,
  List<BookLineRange>? ranges,
  ResultGrouping? grouping,
  ResultsOrder order = ResultsOrder.catalogue,
}) => SearchEngineRequest(
  query: query,
  facets: const ['/'],
  offset: offset,
  limit: limit,
  order: order,
  searchMode: mode,
  distance: distance,
  lineRanges: ranges,
  grouping: grouping,
);

void main() {
  late bool engine;
  late SmallSeforimLibrary library;
  late Book text, pdf, numbered;

  Future<SearchEngineOperations> operations() =>
      SeforimBackend.instance.operations();

  setUpAll(() async {
    engine = await tryInitSearchEngine();
    if (!engine) return;
    library = await SmallSeforimLibrary.create();
    _fill(library);
    library.personal.addAll([
      (shelf) => text = TextBook(
        title: 'אישי',
        filePath: '/אישי/טקסט.txt',
        category: shelf,
      ),
      (shelf) => pdf = PdfBook(
        title: 'סרוק',
        path: '/אישי/סרוק.pdf',
        category: shelf,
      ),
      (shelf) => numbered = PdfBook(
        title: 'ממוספר',
        path: '/אישי/ממוספר.pdf',
        category: shelf,
      ),
    ]);
    await library.loadLibrary();
    await library.buildIndex();
    final writer = await SeforimBackend.instance.indexWriter();
    await writer.addTextBookBytes(
      title: text.title,
      topics: 'מדף',
      filePath: BookIdentity.indexedFilePath(text),
      text: utf8.encode(
        '<h1>אישי</h1>\nתבונה לפני\n<h2>שער <b>א</b></h2>\nתבונה בשער\n'
        '<h3>סימן&nbsp;ג</h3>\nתבונה בסימן\n<h2>שער ב</h2>\nתבונה אחרונה\n'
        '<h2>סיום<sup class="footnote-marker">1</sup></h2>\n$_noted\n'
        'המשך <b title="א&quot;ב">רמב&quot;ם</b> רש&#34;י תוס&#x27; &#1488;בגד &amp;',
      ),
      textStorage: TextStorage.inIndex,
    );
    final pages = IndexingRepository.packPdfPages([
      (reference: 'סרוק, עמוד 1', text: 'דעה ראשונה\nדעה שנייה', pageIndex: 0),
      (
        reference: 'סרוק, שער "א" <ב> & ג, עמוד 2',
        text: 'דעה שלישית',
        pageIndex: 1,
      ),
      (
        reference: 'סרוק, שער "א" <ב> & ג, עמוד 5',
        text: 'דעה רביעית',
        pageIndex: 4,
      ),
    ]);
    await writer.addPdfBookBytes(
      title: pdf.title,
      topics: 'מדף',
      filePath: BookIdentity.indexedFilePath(pdf),
      bytes: pages.bytes,
      ends: pages.ends,
      pageIndexes: pages.pageIndexes,
    );
    final numberedPages = IndexingRepository.packPdfPages([
      (
        reference: 'ממוספר, עמוד 1',
        text: '(א) ואת הארץ\n(ב) והארץ היתה {פ}\nוחשך (כתיב) [קרי]',
        pageIndex: 0,
      ),
      (reference: 'ממוספר, עמוד 2', text: '(ג) ויאמר אלהים', pageIndex: 1),
    ]);
    await writer.addPdfBookBytes(
      title: numbered.title,
      topics: 'מדף',
      filePath: BookIdentity.indexedFilePath(numbered),
      bytes: numberedPages.bytes,
      ends: numberedPages.ends,
      pageIndexes: numberedPages.pageIndexes,
    );
    await writer.commit();
  });
  tearDownAll(() async {
    if (engine) await library.dispose();
  });

  void libraryTest(String name, Future<void> Function() body) =>
      test(name, () async {
        if (!engine) return markTestSkipped(searchEngineSkipReason);
        await body();
      });

  group('in one book', () {
    BookLineRange range(int start, [int? end]) =>
        BookLineRange(filePath: 'id:1', start: start, end: end);

    Future<List<int>> lines(SearchEngineRequest r) async => [
      for (final x in await (await operations()).searchAdvanced(r))
        x.segment.toInt(),
    ];

    libraryTest('the limit counts the hits of the book', () async {
      final r = _request('חכמה ובינה', limit: 2, ranges: [range(0)]);
      expect(await lines(r), [2, 3]);
      expect(
        await lines(
          _request('חכמה ובינה', limit: 2, offset: 2, ranges: [range(0)]),
        ),
        [5],
      );
      final ops = await operations();
      expect(await ops.countAdvanced(r), 3);
      expect(await ops.countByBookAdvanced(r), {'id:1': 3});
    });

    libraryTest('a range of lines, a range past the end, no book', () async {
      expect(await lines(_request('חכמה ובינה', ranges: [range(3, 5)])), [3]);
      expect(await lines(_request('חכמה ובינה', ranges: [range(3)])), [3, 5]);
      expect(await lines(_request('חכמה ובינה', ranges: [range(90)])), isEmpty);
      expect(
        await lines(_request('חכמה ובינה', ranges: [range(0, 0)])),
        isEmpty,
      );
      // a whole book beside a part of another one
      const part = BookLineRange(filePath: 'id:1', start: 3, end: 5);
      expect(
        await lines(
          _request(
            'חכמה ובינה',
            ranges: const [
              BookLineRange(filePath: 'id:3', start: 0),
              part,
            ],
          ),
        ),
        [3],
      );
      expect(
        await lines(
          _request(
            'חכמה ובינה',
            ranges: const [BookLineRange(filePath: 'id:77', start: 0)],
          ),
        ),
        isEmpty,
      );
    });

    libraryTest('a range past its book takes no line of the next', () async {
      const next = BookLineRange(filePath: 'id:2', start: 0, end: 1);
      Future<List<int>> found(BookLineRange past) =>
          lines(_request('חכמה ובינה', ranges: [past, next]));
      expect(await found(range(90, 5000)), [0]);
      expect(await found(range(3, 5000)), [3, 5, 0]);
    });

    libraryTest('a match that continues onto the next line', () async {
      for (final order in [ResultsOrder.catalogue, ResultsOrder.relevance]) {
        final r = _request(
          'דיבר משה',
          mode: SearchMode.exact,
          distance: 0,
          order: order,
          ranges: const [BookLineRange(filePath: 'id:3', start: 0)],
        );
        expect(await lines(r), [4]);
        expect(await (await operations()).countAdvanced(r), 1);
      }
    });

    libraryTest('a footnote is a hit of its source line', () async {
      expect(
        await lines(_request('חכמה', distance: 0, ranges: [range(6, 7)])),
        [6],
      );
    });

    libraryTest(
      'a smart result shows a footnote as this search does',
      () async {
        final id = SmallSeforimLibrary.lineId(1, 6);
        final host = AppKeyedSemanticHost();
        final shown = await host.marked(
          const SemanticSearchRequest(query: 'חכמה', facets: ['/']),
          await host.texts([id]),
          {1},
        );
        final hits = await (await operations()).searchAdvanced(
          _request('חכמה', distance: 0, ranges: [range(6, 7)]),
        );
        expect(shown[id], contains('<otzaria-note>'));
        expect(shown[id], hits.single.text);
      },
    );

    libraryTest('a personal text and a personal PDF', () async {
      final ops = await operations();
      final inText = await ops.searchAdvanced(
        _request(
          'תבונה',
          ranges: [
            BookLineRange(
              filePath: BookIdentity.indexedFilePath(text),
              start: 2,
              end: 6,
            ),
          ],
        ),
      );
      expect([for (final r in inText) r.segment.toInt()], [3, 5]);
      final inPdf = await ops.searchAdvanced(
        _request(
          'דעה',
          ranges: [
            BookLineRange(
              filePath: BookIdentity.indexedFilePath(pdf),
              start: 0,
            ),
          ],
        ),
      );
      expect([for (final r in inPdf) r.segment.toInt()], [0, 1, 4]);
      expect(inPdf.every((r) => r.isPdf), isTrue);
    });

    Future<List<int>> pages(
      String query, {
      SearchScope scope = SearchScope.wordDistance,
      SearchMode mode = SearchMode.advanced,
    }) async => [
      for (final r in await (await operations()).searchAdvanced(
        _request(query, distance: 0, mode: mode).copyWith(scope: scope),
      ))
        r.segment.toInt(),
    ];

    libraryTest('a phrase holds in a page of a personal PDF', () async {
      expect(await pages('ראשונה דעה שנייה', mode: SearchMode.exact), [0]);
      // it continues onto the next page, not over missing pages
      expect(await pages('שנייה דעה שלישית', mode: SearchMode.exact), [0]);
      expect(await pages('שלישית דעה רביעית', mode: SearchMode.exact), isEmpty);
    });

    libraryTest('a page of a personal PDF is one paragraph', () async {
      const paragraph = SearchScope.sameParagraph;
      expect(await pages('שנייה ראשונה', scope: paragraph), [0]);
      expect(await pages('שנייה שלישית', scope: paragraph), isEmpty);
      expect(
        await pages('שנייה שלישית', scope: SearchScope.sameSection),
        isEmpty,
      );
    });
  });

  group('headings', () {
    Future<Map<int, String>> headings(String query, String book) async => {
      for (final r in await (await operations()).searchAdvanced(
        _request(query, distance: 0),
      ))
        if (r.title == book) r.segment.toInt(): r.reference,
    };

    libraryTest('a library line and its footnote: the heading path', () async {
      expect(await headings('חכמה', 'ספר1'), {
        2: 'ספר1, פרק א',
        3: 'ספר1, פרק א',
        5: 'ספר1, פרק ב',
        6: 'ספר1, פרק ב',
      });
    });

    libraryTest('a personal text: the headings above the line', () async {
      expect(await headings('תבונה', 'אישי'), {
        1: 'אישי',
        3: 'אישי, שער א',
        5: 'אישי, שער א, סימן ג',
        7: 'אישי, שער ב',
      });
    });

    libraryTest('a personal PDF: its bookmark and page', () async {
      expect(await headings('דעה', 'סרוק'), {
        0: 'סרוק, עמוד 1',
        1: 'סרוק, שער "א" <ב> & ג, עמוד 2',
        4: 'סרוק, שער "א" <ב> & ג, עמוד 5',
      });
    });

    libraryTest('a personal line with footnotes', () async {
      final ops = await operations();
      final key = BookIdentity.indexedFilePath(text);
      Future<List<SearchResult>> find(String query, {bool inBook = false}) =>
          ops.searchAdvanced(
            _request(
              query,
              distance: 0,
              ranges: inBook ? [BookLineRange(filePath: key, start: 0)] : null,
            ),
          );
      const shown =
          'מאמר ראשון <otzaria-note-marker>2</otzaria-note-marker> '
          '<otzaria-note>ביאור רחב &amp; קצר</otzaria-note> אחרון '
          '<otzaria-note-marker>3</otzaria-note-marker> '
          '<otzaria-note>מקור</otzaria-note> סוף';
      for (final (query, inBook) in [
        ('ראשון אחרון סוף', false),
        ('ראשון אחרון סוף', true),
        ('ביאור רחב', false),
        ('מקור', true),
      ]) {
        final hit = (await find(query, inBook: inBook)).single;
        expect(
          (hit.segment.toInt(), hit.text.replaceAll(RegExp('</?mark>'), '')),
          (9, shown),
          reason: query,
        );
        expect(hit.text, contains('<mark>'));
        expect(hit.reference, 'אישי, סיום1');
      }
      expect(await find('אחרון ביאור'), isEmpty);

      final id = (await find('מאמר')).single.id.toInt();
      expect(
        await SeforimBackend.instance.lineText(id, filePath: key),
        _noted,
      );
      final host = AppKeyedSemanticHost();
      final marked = await host.marked(
        const SemanticSearchRequest(
          query: 'ראשון אחרון',
          facets: ['/'],
          limit: 1,
        ),
        await host.texts([id]),
        {userBookOf(id)},
      );
      expect(
        marked[id]!.replaceAll(RegExp('</?mark>'), ''),
        shown,
      );
    });

    libraryTest('a match that goes on past a footnote or a number', () async {
      final ops = await operations();
      Future<String> shown(String query) async => (await ops.searchAdvanced(
        _request(query, distance: 0),
      )).single.text;

      expect(
        await shown('סוף המשך'),
        'מאמר ראשון <otzaria-note-marker>2</otzaria-note-marker> '
        '<otzaria-note>ביאור רחב &amp; קצר</otzaria-note> אחרון '
        '<otzaria-note-marker>3</otzaria-note-marker> '
        '<otzaria-note>מקור</otzaria-note> <mark>סוף</mark><br>'
        '<mark>המשך</mark> רמב"ם רש"י תוס\' אבגד &amp;',
      );
      const page = '(א) ואת הארץ (ב) והארץ היתה {פ} וחשך (כתיב) [קרי]';
      for (final (query, text) in [
        ('הארץ והארץ', page),
        ('היתה וחשך', page),
        ('וחשך קרי', page),
        ('פ', page),
        ('קרי ויאמר', '$page<br>(ג) ויאמר אלהים'),
      ]) {
        final html = await shown(query);
        expect(html.replaceAll(RegExp('</?mark>'), ''), text, reason: query);
        expect('<mark>'.allMatches(html), hasLength(query.split(' ').length));
      }
    });

    libraryTest('a quote written as an entity stays in its word', () async {
      final ops = await operations();
      for (final word in ['רמבם', 'רמב"ם', 'רשי', "תוס'", 'אבגד']) {
        final hits = await ops.searchAdvanced(_request(word));
        expect(hits.map((r) => r.segment.toInt()), [10], reason: word);
      }
    });

    libraryTest('the combined smart search names every line so', () async {
      final results = [
        for (final query in ['חכמה', 'תבונה', 'דעה'])
          ...await (await operations()).searchAdvanced(
            _request(query, distance: 0),
          ),
      ];
      expect(
        await AppKeyedSemanticHost().references([
          for (final r in results) r.id.toInt(),
        ]),
        {for (final r in results) r.id.toInt(): r.reference},
      );
    });

    libraryTest('the kept bookmarks are not text', () async {
      final ops = await operations();
      Future<int> count(
        String query, {
        WordMatchMode match = WordMatchMode.all,
        SearchScope scope = SearchScope.wordDistance,
        String negative = '',
      }) => ops.countAdvanced(
        _request(query, distance: 0).copyWith(
          wordMatchMode: match,
          scope: scope,
          negativeQuery: negative,
          negativeScope: SearchScope.sameParagraph,
        ),
      );
      expect(await count('bookmarks'), 0);
      expect(await count('data'), 0);
      expect(await count('/[a-z]+/'), 0);
      expect(await count('דעה'), 3);
      expect(await count('דעה bookmarks', match: WordMatchMode.anyWord), 3);
      expect(await count('דעה', negative: 'bookmarks'), 3);
      for (final scope in [
        SearchScope.sameParagraph,
        SearchScope.sameSection,
      ]) {
        expect(await count('דעה bookmarks', scope: scope), 0);
      }

      final (lib, _) = await SeforimBackend.instance.library();
      final document = (await lib.documents()).singleWhere(
        (d) => d.key.contains('סרוק.pdf'),
      );
      Future<int> lines(String regex) async => (await lib.counts(
        se.SearchOptions(lineRegex: regex, books: [document.bookId]),
      )).total;
      expect(await lines('/^דעה /'), 3);
      expect(await lines(r'/^.*$/'), 3);
      for (final regex in ['/^</', '/^[^ד]/', '/^.*=/', '/^.*[a-z]/']) {
        expect(await lines(regex), 0, reason: regex);
      }

      final first = (await ops.searchAdvanced(
        _request('דעה ראשונה', distance: 0),
      )).single;
      expect(first.text, '<mark>דעה</mark> <mark>ראשונה</mark> דעה שנייה');
      final writer = await SeforimBackend.instance.indexWriter();
      final stamp = (await writer.getBookStamps()).singleWhere(
        (s) => s.filePath.contains('סרוק.pdf'),
      );
      expect(stamp.documents, 4);
    });
  });

  group('lines of one text', () {
    Future<List<SearchStreamUpdate>> grouped(SearchEngineRequest r) async =>
        (await operations()).searchStreamWithCounts(r, chunkSize: 50).toList();

    libraryTest('are one result, whatever the marks and signs', () async {
      final updates = await grouped(
        _request('משה', distance: 0, grouping: ResultGrouping.identicalText),
      );
      final results = [for (final u in updates) ...u.results];
      expect(
        [for (final r in results) (r.segment.toInt(), r.mergedCount)],
        // a line of fewer than 12 letters is never merged
        [(0, 3), (3, 1), (4, 1), (5, 1)],
      );
      expect(
        [for (final m in results.first.merged) m.segment.toInt()],
        [1, 2],
      );
      final counts = updates.firstWhere((u) => u.totalCount != null);
      expect((counts.totalCount, counts.groupCount), (6, 4));
      expect(counts.bookCounts, {'id:3': 6});
    });

    libraryTest('are in the order of the search', () async {
      Future<List<int>> lines(ResultGrouping? grouping) async => [
        for (final u in await grouped(
          _request(
            'דיבר',
            mode: SearchMode.fuzzy,
            order: ResultsOrder.relevance,
            ranges: const [BookLineRange(filePath: 'id:3', start: 0)],
            grouping: grouping,
          ),
        ))
          for (final r in u.results) r.segment.toInt(),
      ];
      final groups = await lines(ResultGrouping.identicalText);
      expect(groups, [4, 5, 0, 3], reason: 'the word itself comes first');
      expect((await lines(null)).where(groups.contains), groups);
    });

    for (final order in [ResultsOrder.catalogue, ResultsOrder.relevance]) {
      libraryTest(
        'pages of groups follow each other (${order.name})',
        () async {
          Future<List<int>> page(int offset, int limit) async => [
            for (final u in await grouped(
              _request(
                'אוצר המילים',
                offset: offset,
                limit: limit,
                order: order,
                grouping: ResultGrouping.identicalText,
              ),
            ))
              for (final r in u.results) r.segment.toInt(),
          ];
          final all = await page(0, 1000);
          expect(all, hasLength(350));
          expect(all.every((line) => line.isEven), isTrue);
          expect([...await page(0, 30), ...await page(30, 30)], all.take(60));
          expect(await page(340, 30), all.skip(340));
        },
      );
    }

    test('the fingerprint reads letters and digits alone', () {
      int of(String line) => textFingerprint(utf8.encode(line));
      expect(of('<b data-x="1">$_verse</b>'), of(_verse));
      expect(of('$_verse&nbsp;(א)'), of('$_verse א'));
      expect(of('$_verse 1'), isNot(of('$_verse 2')));
      expect(of('שורה קצרה'), 0);
    });
  });

  group('smart search', () {
    Future<List<(String, int)>> smart(
      String query, {
      List<BookLineRange>? ranges,
      SearchMode mode = SearchMode.fuzzy,
    }) async => [
      for (final r in await (await operations()).searchSmartLexical(
        _request(query, mode: mode, ranges: ranges),
      ))
        (r.title, r.segment.toInt()),
    ];

    libraryTest(
      'finds the words anywhere in the line, near forms too',
      () async {
        expect(await smart('בינה ראשונה'), [('ספר1', 2)]);
        expect(
          await smart(
            'בינה חכמה',
            ranges: const [BookLineRange(filePath: 'id:1', start: 0)],
          ),
          [('ספר1', 2), ('ספר1', 3), ('ספר1', 5)],
        );
      },
    );

    libraryTest('a quoted query is one phrase as written', () async {
      expect(await smart('"חכמה ראשונה"'), [('ספר1', 2)]);
      expect(await smart('"ראשונה חכמה"'), isEmpty);
      expect(await smart('חכמה ראשונה', mode: SearchMode.exact), [('ספר1', 2)]);
    });
  });

  group('the words marked in an opened book', () {
    const text = 'חכמה ראשונה ובינה, חכמות ועוד חכמה';

    List<String> marked(String query, {bool fuzzy = false}) => [
      for (final range in computeHighlightRanges(text, query, isFuzzy: fuzzy))
        text.substring(range[0], range[1]),
    ];

    libraryTest('a searched phrase marks no word of it alone', () async {
      final ops = await operations();
      await ops.searchAndCountExact(
        _request('חכמה ראשונה', mode: SearchMode.exact, distance: 0),
      );
      expect(marked('חכמה ראשונה').join(' '), 'חכמה ראשונה');
    });

    libraryTest('a wider search of the same text leaves no marks', () async {
      final ops = await operations();
      final before = marked('חכמה');
      await ops.searchAndCountFuzzy(
        _request('חכמה', mode: SearchMode.fuzzy, distance: 2),
      );
      expect(before, ['חכמה', 'חכמה']);
      expect(marked('חכמה'), before);
    });
  });
}
