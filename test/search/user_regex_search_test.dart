import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/user_regex_query.dart';
import 'package:seforim_search/seforim_search.dart'
    show SearchCancelledException, UserRegexKind;

import '../support/recording_search_engine.dart';
import '../support/search_engine_test_init.dart';

/// User regex (`/.../`): detection and the app's matcher on the native
/// library; routing, counts and cancellation through the app's gateway and
/// repository over a regex engine fake.
Future<void> main() async {
  final ready = await tryInitSearchEngine();
  const book = '/regex/book';
  const lines = [
    'ויאמר משה אל אהרן', // 0
    'וידבר מושה אל העם', // 1
    'כתב הרמב"ם בהלכות', // 2
    'שמע בני ישראל את הדברים', // 3
    'ספר הזכרונות', // 4
  ];

  /// The lines the app's regex matcher (book highlighting) finds.
  List<int> matching(String query) {
    final matcher = UserRegexQuery.matcher(query)!;
    return [
      for (var i = 0; i < lines.length; i++)
        if (matcher.findMatches(lines[i]).isNotEmpty) i,
    ];
  }

  group('זיהוי `/…/`', () {
    test('רק עטיפה שהמנוע מקבל היא רג\'קס', () {
      expect(UserRegexQuery.plan('/מש.ה/')?.kind, UserRegexKind.singleWord);
      expect(
        UserRegexQuery.plan(' /שמע .* ישראל/ ')?.kind,
        UserRegexKind.crossSpace,
      );
      // עוגן בקצה הופך גם מילה בודדת לתבנית שורה.
      expect(UserRegexQuery.plan('/^ספר/')?.kind, UserRegexKind.crossSpace);
      for (final raw in [
        '/^\$/',
        'מש.ה',
        '/(/',
        '/שמע',
        '//',
        '/   /',
        '/תורה/ /משה/',
        '/תורה /משה/',
      ]) {
        expect(UserRegexQuery.plan(raw), isNull, reason: raw);
        expect(UserRegexQuery.matcher(raw), isNull, reason: raw);
      }
    });

    test('engineQuery: רג\'קס נשאר כפי שהוקלד, רג\'קס פסול מנוקה', () {
      expect(SearchQueryBuilder.engineQuery(' /מש.ה|אהרן/ '), '/מש.ה|אהרן/');
      expect(
        SearchQueryBuilder.engineQuery('/(/'),
        SearchQueryBuilder.sanitizeQuery('/(/'),
      );
      expect(
        SearchQueryBuilder.engineQuery('/תורה/ /משה/'),
        SearchQueryBuilder.sanitizeQuery('/תורה/ /משה/'),
      );
      expect(
        SearchQueryBuilder.engineQuery('משה־רבנו'),
        SearchQueryBuilder.sanitizeQuery('משה־רבנו'),
      );
    });
  }, skip: ready ? false : searchEngineSkipReason);

  group('חיפוש `/…/` בספרייה', () {
    test('מילה: התבנית מותאמת למילים שלמות', () {
      expect(matching('/מו?שה/'), [0, 1]);
    });

    test('בלי גרשיים מוצא את הכתיב בגרשיים', () {
      expect(matching('/הרמבם/'), [2]);
    });

    test('חוצה-רווחים נסרק בשורות', () {
      expect(matching('/שמע .* ישראל/'), [3]);
    });

    test('^ ו-\$ מעגנים לתחילת השורה ולסופה', () {
      expect(matching('/^ספר/'), [4]);
      expect(matching('/ישראל\$/'), isEmpty);
      expect(matching('/בהלכות\$/'), [2]);
    });
  }, skip: ready ? false : searchEngineSkipReason);

  group('routing through the gateway', () {
    late _RegexEngine engine;
    late SearchRepository repository;

    setUp(() {
      engine = _RegexEngine();
      repository = SearchRepository(engineProvider: () async => engine);
    });

    test('a regex query reaches the regex API as typed', () async {
      const request = SearchEngineRequest(
        query: '/a b/',
        facets: [book],
        limit: 20,
      );
      final results = await repository.searchTexts(request);
      expect(results.map((r) => r.text), ['a b']);
      expect(engine.regexRequests.single.query, '/a b/');
      expect(engine.lastRequest, isNull, reason: 'no lexical call');
      final page = await repository.searchTextsAndCount(request);
      expect(page.totalCount, 1);
      expect(page.results, hasLength(1));
    });

    test('the combined stream carries the count and per-book count', () async {
      final updates = await repository
          .searchTextsStreamWithCounts(
            const SearchEngineRequest(
              query: '/a b/',
              facets: [book],
              limit: 20,
            ),
          )
          .toList();
      final counts = updates.lastWhere((u) => u.bookCounts != null);
      expect(counts.totalCount, 1);
      expect(counts.bookCounts, {'id:1': 1});
      expect(updates.expand((u) => u.results).map((r) => r.text), ['a b']);
      expect(
        updates.whereType<SearchCountProgress>().map((u) => u.totalCount),
        [1],
      );
    });

    test('count and per-book count', () async {
      const gateway = SearchEngineGateway();
      const request = SearchEngineRequest(query: '/a b/', facets: [book]);
      expect(await gateway.count(engine, request), 2);
      expect(await gateway.countByBook(engine, request), {'id:1': 2});
    });

    test('a cancelled regex: the count fails and the stream closes', () async {
      final id = LexicalSearchRequestIds.next();
      await repository.cancelLexicalSearch(id);
      final request = SearchEngineRequest(
        query: '/a b/',
        facets: const [book],
        limit: 20,
        cancelRequestId: id,
      );
      await expectLater(
        const SearchEngineGateway().count(engine, request),
        throwsA(predicate(isSearchCancelledError)),
      );
      expect(
        await repository.searchTextsStreamWithCounts(request).toList(),
        isEmpty,
      );
      // another id is not affected
      expect(
        await repository.searchTexts(
          const SearchEngineRequest(query: '/a b/', facets: [book], limit: 20),
        ),
        hasLength(1),
      );
    });
  }, skip: ready ? false : searchEngineSkipReason);
}

/// A regex engine fake: one hit, a progress event, then the totals; a
/// cancelled id ends the stream with a cancelled update and fails counts as
/// the seforim engine does.
class _RegexEngine extends RecordingSearchEngine {
  final cancelled = <int>{};
  final regexRequests = <SearchEngineRequest>[];

  bool _isCancelled(SearchEngineRequest r) =>
      r.cancelRequestId != null && cancelled.contains(r.cancelRequestId);

  @override
  Future<void> cancelLexicalSearch(int requestId) async =>
      cancelled.add(requestId);

  UserRegexStreamUpdate _update({
    List<SearchResult> results = const [],
    int? totalCount,
    Map<String, int>? bookCounts,
    int progressTotal = 0,
    int foundSoFar = 0,
    bool done = false,
    bool cancelled = false,
  }) => UserRegexStreamUpdate(
    kind: UserRegexKind.crossSpace,
    results: results,
    matchRanges: const [],
    totalCount: totalCount,
    bookCounts: bookCounts,
    foundSoFar: foundSoFar,
    progressDone: progressTotal == 0 ? 0 : 1,
    progressTotal: progressTotal,
    truncated: false,
    done: done,
    cancelled: cancelled,
  );

  @override
  Stream<UserRegexStreamUpdate> searchUserRegexStream(
    SearchEngineRequest request, {
    required int chunkSize,
  }) async* {
    regexRequests.add(request);
    if (_isCancelled(request)) {
      yield _update(done: true, cancelled: true);
      return;
    }
    yield _update(progressTotal: 2, foundSoFar: 1);
    yield _update(
      results: [
        SearchResult(
          title: 'book',
          reference: 'line 3',
          text: 'a b',
          id: BigInt.from(3),
          segment: BigInt.from(3),
          isPdf: false,
          filePath: 'id:1',
          mergedCount: 1,
          merged: const [],
          textStatus: TextStatus.ok,
          continuesToNextLine: false,
        ),
      ],
    );
    yield _update(totalCount: 1, bookCounts: const {'id:1': 1}, done: true);
  }

  void _check(SearchEngineRequest r) {
    regexRequests.add(r);
    if (_isCancelled(r)) throw SearchCancelledException('search cancelled');
  }

  @override
  Future<CountResult> countUserRegex(SearchEngineRequest r) async {
    _check(r);
    return const CountResult(count: 2, truncated: false);
  }

  @override
  Future<BookCountResult> countByBookUserRegex(SearchEngineRequest r) async {
    _check(r);
    return const BookCountResult(counts: {'id:1': 2}, truncated: false);
  }
}
