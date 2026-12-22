import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria_search/otzaria_text.dart' as se;

import '../support/search_engine_test_init.dart';
import '../support/seforim_prime_engine.dart';

const _name = '\u05d9\u05d4\u05d5\u05d4';

List<String> _paintedWords(
  String text,
  String query, {
  SearchMatchPolicy policy = SearchMatchPolicy.smart,
  int distance = 0,
  bool resultLine = false,
}) => [
  for (final range in utils.computeHighlightRanges(
    text,
    query,
    isFuzzy: true,
    searchDistance: distance,
    matchPolicy: policy,
    isSearchResultLine: resultLine,
  ))
    text.substring(range[0], range[1]),
];

Future<void> main() async {
  final ready = await tryInitSearchEngine();
  group('הדגשת חיפוש חכם בספר פתוח', () {
    // The words of the index the old test built (one line per document);
    // the engine's index patterns are made from the terms it matched there.
    const lines = ['$_name טוב ידוד', 'אב גד הו אבב טוב', 'יקוק', _name];
    final vocabulary = {for (final line in lines) ...line.split(' ')};

    int distanceOf(String a, String b) {
      var previous = List<int>.generate(b.length + 1, (i) => i);
      for (var i = 1; i <= a.length; i++) {
        final current = [i, ...List<int>.filled(b.length, 0)];
        for (var j = 1; j <= b.length; j++) {
          final cost = a[i - 1] == b[j - 1] ? 0 : 1;
          current[j] = [
            previous[j] + 1,
            current[j - 1] + 1,
            previous[j - 1] + cost,
          ].reduce((x, y) => x < y ? x : y);
        }
        previous = current;
      }
      return previous[b.length];
    }

    List<String> termsNear(String word, int distance) => [
      for (final term in vocabulary)
        if (distanceOf(term, word) <= distance) term,
    ];

    Future<HighlightPattern?> indexSmart(String query, int distance) async =>
        HighlightPattern.of(
          se.generateIndexSmartHighlightPattern(
            query: query,
            exact: false,
            terms: {
              for (final word in se.smartIndexHighlightWords(
                query,
                exact: false,
              ))
                word: termsNear(word, distance),
            },
          ),
        );

    Future<HighlightPattern?> indexFuzzy(String query, int distance) async =>
        HighlightPattern.of(
          se.generateIndexFuzzyHighlightPattern(
            query: query,
            perTokenTerms: [
              for (final token
                  in se.fuzzyIndexHighlightTokens(query) ?? const <String>[])
                termsNear(token, distance),
            ],
          ),
        );

    Future<void> prime(
      String query,
      SearchQuerySemantics semantics, {
      int distance = 0,
      Future<HighlightPattern?> Function()? fetch,
    }) => utils.primeHighlightPattern(
      searchQuery: query,
      searchOptions: const {},
      alternativeWords: const {},
      spacingValues: const {},
      searchDistance: distance,
      isFuzzy: true,
      querySemantics: semantics,
      fetch:
          fetch ??
          () => semantics == SearchQuerySemantics.smart
              ? indexSmart(query, distance)
              : indexFuzzy(query, distance),
    );

    test('לפני priming הכינוי החכם מדגיש כתיב קנוני מנוקד בלבד במצב חכם', () {
      const text = '😀 <b>יְהֹוָה</b>';
      for (final query in ['יקוק', 'ידוד']) {
        expect(_paintedWords(text, query), ['יְהֹוָה']);
        expect(
          _paintedWords(text, query, policy: SearchMatchPolicy.standard),
          isEmpty,
        );
        expect(
          utils.highLight(
            text,
            query,
            isFuzzy: true,
            matchPolicy: SearchMatchPolicy.smart,
          ),
          contains('color: otzaria-search-hit'),
        );
      }
    });

    test('fallback שומר ציטוט חלקי בתוך שורה גם לפני priming', () {
      const query = '"אב גד" הו';
      expect(
        utils.highLight(
          'אב',
          query,
          isFuzzy: true,
          matchPolicy: SearchMatchPolicy.smart,
          nextLine: 'גד הו',
        ),
        isNot(contains('color: otzaria-search-hit')),
      );
      expect(_paintedWords('אב רחוק גד הו', query), isEmpty);
      expect(_paintedWords('אב גד הו', query), ['אב', 'גד', 'הו']);
    });

    test(
      'כשל priming משאיר fallback חיובי ששומר ציטוטים וגבולות שורה',
      () async {
        const query = '"ידוד אמת" סוף';
        await prime(
          query,
          SearchQuerySemantics.smart,
          fetch: () async =>
              throw StateError('index is temporarily unavailable'),
        );
        expect(_paintedWords('$_name אמת סוף', query), [_name, 'אמת', 'סוף']);
        expect(_paintedWords('$_name רחוק אמת סוף', query), isEmpty);
        expect(
          utils.highLight(
            _name,
            query,
            isFuzzy: true,
            matchPolicy: SearchMatchPolicy.smart,
            nextLine: 'אמת סוף',
          ),
          isNot(contains('color: otzaria-search-hit')),
        );
      },
    );

    test('מטמוני smart ו־regular נפרדים בשני סדרי ההזנה', () async {
      for (final entry in {'יקוק': false, 'ידוד': true}.entries) {
        final modes = entry.value
            ? [SearchQuerySemantics.smart, SearchQuerySemantics.regular]
            : [SearchQuerySemantics.regular, SearchQuerySemantics.smart];
        for (final mode in modes) {
          await prime(entry.key, mode);
          expect(_paintedWords(_name, entry.key), [_name]);
          expect(
            _paintedWords(_name, entry.key, policy: SearchMatchPolicy.standard),
            isEmpty,
          );
        }
      }
    });

    test('בקשת regular ממתינה אינה חוסמת priming חכם לאותה שאילתה', () async {
      const query = 'בידוד';
      final pending = Completer<HighlightPattern?>();
      final regular = prime(
        query,
        SearchQuerySemantics.regular,
        fetch: () => pending.future,
      );
      await prime(query, SearchQuerySemantics.smart);
      expect(_paintedWords('ב$_name', query), ['ב$_name']);
      pending.complete(
        await indexFuzzy(query, 0),
      );
      await regular;
      expect(_paintedWords('ב$_name', query), ['ב$_name']);
      expect(
        _paintedWords('ב$_name', query, policy: SearchMatchPolicy.standard),
        isEmpty,
      );
    });

    test('ציטוטים וחלופות מעורבות מודגשים בטקסט הפתוח ובטווחים', () async {
      const query = '"יקוק טוב" ידוד';
      const text = '😀 <b>$_name טוב</b> $_name';
      await prime(query, SearchQuerySemantics.smart);
      expect(_paintedWords(text, query), [_name, 'טוב', _name]);
      final html = utils.highLight(
        text,
        query,
        isFuzzy: true,
        matchPolicy: SearchMatchPolicy.smart,
      );
      expect('color: otzaria-search-hit'.allMatches(html), hasLength(3));
    });

    test('אותה מילה מחוץ לציטוט מתרחבת בלי לפרק את הציטוט', () async {
      const query = '"אב גד" אב';
      await prime(query, SearchQuerySemantics.smart, distance: 1);
      expect(_paintedWords('אב גד אבב', query, distance: 1), [
        'אב',
        'גד',
        'אבב',
      ]);
      expect(_paintedWords('גד אבב', query, distance: 1), isEmpty);
      expect(_paintedWords('גד אבב', query, distance: 1, resultLine: true), [
        'אבב',
      ]);
    });

    test('ציטוטים חופפים שומרים כל מילה פעם אחת והיסטי emoji ו־HTML', () async {
      const query = '"אב גד" "גד הו"';
      const text = '😀 <b>אב גד הו</b>';
      await prime(query, SearchQuerySemantics.smart);
      expect(_paintedWords(text, query), ['אב', 'גד', 'הו']);
      expect(
        utils.computeHighlightRanges(
          text,
          query,
          isFuzzy: true,
          matchPolicy: SearchMatchPolicy.smart,
        ),
        [
          [6, 8],
          [9, 11],
          [12, 14],
        ],
      );
    });

    test('רק ציטוט מלא יכול להשלים הדגשה מהשורה הסמוכה', () async {
      const full = '"יקוק שמו"';
      const partial = '"יקוק שמו" לעולם';
      await prime(full, SearchQuerySemantics.smart);
      await prime(partial, SearchQuerySemantics.smart);
      expect(
        utils.highLight(
          'שם $_name',
          full,
          isFuzzy: true,
          matchPolicy: SearchMatchPolicy.smart,
          nextLine: 'שמו לעולם',
        ),
        contains('color: otzaria-search-hit'),
      );
      expect(
        utils.highLight(
          'שם $_name',
          partial,
          isFuzzy: true,
          matchPolicy: SearchMatchPolicy.smart,
          nextLine: 'שמו לעולם',
        ),
        isNot(contains('color: otzaria-search-hit')),
      );
      expect(_paintedWords('$_name שמו לעולם', partial), [
        _name,
        'שמו',
        'לעולם',
      ]);
    });

    test('engine smart prime through the operations needs no fetch', () async {
      const tov = '\u05d8\u05d5\u05d1';
      const query = '"\u05d9\u05d3\u05d5\u05d3 $tov"';
      final index = await PrimeIndex.create(lines);
      addTearDown(index.dispose);
      final prepared = Completer<void>();
      void changed() {
        if (!prepared.isCompleted) prepared.complete();
      }

      utils.highlightPatternRevision.addListener(changed);
      try {
        PrimingSearchEngine(index).primeSmartHighlightPattern(
          const SearchEngineRequest(
            query: query,
            facets: [],
            searchMode: SearchMode.fuzzy,
          ),
        );
        await prepared.future.timeout(const Duration(seconds: 30));
      } finally {
        utils.highlightPatternRevision.removeListener(changed);
      }
      expect(_paintedWords('$_name $tov', query), [_name, tov]);
    });

    test('engine advanced prime paints the walk\'s matched terms', () async {
      // a prefix walk: the index term that extends the typed word
      const query = '\u05d0\u05d1';
      final index = await PrimeIndex.create(lines);
      addTearDown(index.dispose);
      final prepared = Completer<void>();
      void changed() {
        if (!prepared.isCompleted) prepared.complete();
      }

      utils.highlightPatternRevision.addListener(changed);
      try {
        PrimingSearchEngine(index).primeHighlightPattern(
          const SearchEngineRequest(
            query: query,
            facets: [],
            searchMode: SearchMode.advanced,
            searchOptions: {
              '${query}_0': {
                '\u05e7\u05d9\u05d3\u05d5\u05de\u05d5\u05ea': false,
                '\u05e1\u05d9\u05d5\u05de\u05d5\u05ea': true,
              },
            },
          ),
        );
        await prepared.future.timeout(const Duration(seconds: 30));
      } finally {
        utils.highlightPatternRevision.removeListener(changed);
      }
      expect(
        utils.highLight(
          '\u05d0\u05d1\u05d1',
          query,
          searchOptions: const {
            '${query}_0': {
              '\u05e7\u05d9\u05d3\u05d5\u05de\u05d5\u05ea': false,
              '\u05e1\u05d9\u05d5\u05de\u05d5\u05ea': true,
            },
          },
        ),
        contains('color: otzaria-search-hit'),
      );
    });

    test('מדיניות smart שנשמרה במצב לא מקורב משתמשת במטמון הרגיל', () async {
      const query = 'מדיניותשמורה';
      await utils.primeHighlightPattern(
        searchQuery: query,
        searchOptions: const {},
        alternativeWords: const {},
        spacingValues: const {},
        searchDistance: 0,
        isFuzzy: false,
        anyOrder: true,
        fetch: () async => HighlightPattern(
          combinedPattern: 'חלופה',
          wordPatterns: ['חלופה'],
          wordBoundaryEligible: [true],
        ),
      );
      const policy = SearchMatchPolicy(
        querySemantics: SearchQuerySemantics.smart,
        anyOrder: true,
      );
      expect(
        utils.highLight(
          'חלופה',
          query,
          matchPolicy: policy,
          isSearchResultLine: true,
        ),
        contains('color: otzaria-search-hit'),
      );
      expect(
        utils.computeHighlightRanges(
          'חלופה',
          query,
          matchPolicy: policy,
          isSearchResultLine: true,
        ),
        [
          [0, 5],
        ],
      );
    });
  }, skip: ready ? false : searchEngineSkipReason);
}
