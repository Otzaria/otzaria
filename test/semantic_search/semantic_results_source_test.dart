import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search_feedback/search_feedback_api.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/repository/semantic_results_source.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart'
    show kSemanticWarmUpQuery;
import 'package:otzaria/semantic_search/services/semantic_fallback_log.dart';
import 'package:otzaria/semantic_search/services/semantic_slow_search_log.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../support/search_engine_test_init.dart';
import 'semantic_test_support.dart';

/// מנוע מילולי שמחזיר [total] תוצאות, בעמודים לפי הבקשה.
class _LexicalEngine extends Fake implements SearchEngineOperations {
  _LexicalEngine(this.total, {this.groupCount});

  final int total;
  final int? groupCount;
  final requests = <SearchEngineRequest>[];

  @override
  void primeHighlightPattern(SearchEngineRequest request) {}

  @override
  Future<SearchPageResult> searchAndCountExact(
    SearchEngineRequest request,
  ) async {
    requests.add(request);
    final shown = (groupCount ?? total) - request.offset;
    return SearchPageResult(
      totalCount: total,
      groupCount: groupCount,
      truncated: false,
      results: [
        for (var i = 0; i < shown.clamp(0, request.limit); i++)
          SearchResult(
            title: 'ספר',
            reference: 'ספר, א',
            text: 'טקסט',
            id: BigInt.from(request.offset + i),
            segment: BigInt.from(request.offset + i),
            isPdf: false,
            filePath: 'id:${request.offset + i}',
            mergedCount: 1,
            merged: const [],
            textStatus: TextStatus.ok,
            continuesToNextLine: false,
          ),
      ],
    );
  }
}

SemanticSearchResult _result(int n, {int matchedWindow = 0}) =>
    SemanticSearchResult(
      title: 'ספר $n',
      reference: 'ספר $n, א',
      snippetHtml: 'טקסט $n',
      isHighlighted: false,
      id: BigInt.from(n),
      segment: BigInt.from(n),
      isPdf: false,
      filePath: 'id:$n',
      mergedCount: 1,
      merged: const [],
      semanticScore: 0.6,
      fusedScore: 0.01,
      source: SemanticResultSource.semantic,
      needsHydration: false,
      textStatus: TextStatus.ok,
      matchedWindow: matchedWindow,
    );

SemanticSearchResponse _response({
  required int results,
  required int totalCount,
  int? groupCount,
  required bool hasMore,
  bool sessionRestarted = false,
  bool lexicalCountSkipped = false,
}) => SemanticSearchResponse(
  results: [for (var i = 1; i <= results; i++) _result(i)],
  totalCount: totalCount,
  lexicalTotalCount: lexicalCountSkipped ? 0 : 7,
  lexicalCountSkipped: lexicalCountSkipped,
  groupCount: groupCount,
  countsAreExact: false,
  requestedMode: SemanticRetrievalMode.hybrid,
  executedMode: SemanticExecutedMode.hybrid,
  semanticAvailable: true,
  latencyMs: BigInt.one,
  candidateWindowTruncated: false,
  truncated: false,
  hasMore: hasMore,
  sessionRestarted: sessionRestarted,
);

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();
  late Directory root;
  late FakeBackend backend;
  late EngineSemanticResultsSource source;

  setUp(() {
    root = Directory.systemTemp.createTempSync('semantic_source_');
    installModelFiles(root);
    backend = FakeBackend()..vectors = installedV30;
    source = EngineSemanticResultsSource(
      buildRepository(root: root, backend: backend),
    );
  });
  tearDown(() async {
    for (var attempt = 0; attempt < 5 && root.existsSync(); attempt++) {
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  test('סדר דורות נשלח למנוע בכל עמוד באותו סשן', () async {
    const options = SemanticQueryOptions(
      query: 'הלכות שבת',
      order: ResultsOrder.generation,
    );
    await source.fetch(options, offset: 0, limit: 30);
    await source.fetch(options, offset: 30, limit: 30);
    final requests = backend.searchRequests
        .where((request) => request.query == options.query)
        .toList();
    expect(requests, hasLength(2));
    expect(requests.map((request) => request.order), [
      ResultsOrder.generation,
      ResultsOrder.generation,
    ]);
    expect(requests.map((request) => request.offset), [0, 30]);
    expect(requests.first.paginationSessionId, isNotEmpty);
    expect(
      requests.last.paginationSessionId,
      requests.first.paginationSessionId,
    );
  });

  test('צמצום לכותרת נשלח למנוע כטווח שורות בכל עמוד (#2445)', () async {
    const range = BookLineRange(filePath: 'id:7', start: 5, end: 40);
    const options = SemanticQueryOptions(
      query: 'הלכות שבת',
      facets: ['/הלכה/id:7'],
      lineRange: range,
    );
    await source.fetch(options, offset: 0, limit: 30);
    await source.fetch(options, offset: 30, limit: 30);
    final requests = backend.searchRequests
        .where((request) => request.query == options.query)
        .toList();
    expect(requests.map((request) => request.lineRanges), [
      [range],
      [range],
    ]);

    await source.fetch(
      const SemanticQueryOptions(query: 'הלכות שבת'),
      offset: 0,
      limit: 30,
    );
    expect(backend.searchRequests.last.lineRanges, isNull);
  });

  test('כשל החלק הסמנטי נרשם ליומן פעם אחת לכל סוג, ומגיע לעמוד', () async {
    final written = <(SemanticFailure, Map<String, String?>)>[];
    source = EngineSemanticResultsSource(
      buildRepository(root: root, backend: backend),
      fallbackLog: SemanticFallbackLog(
        write: (failure, details) => written.add((failure, details)),
      ),
    );
    backend
      ..fallbackKind = SemanticFailureKind.queryFailed
      ..response = SemanticSearchResponse(
        results: const [],
        totalCount: 0,
        lexicalTotalCount: 0,
        countsAreExact: false,
        requestedMode: SemanticRetrievalMode.semanticOnly,
        executedMode: SemanticExecutedMode.lexicalOnly,
        semanticAvailable: false,
        fallbackReason: 'embedding failed',
        fallbackKind: SemanticErrorKind.queryFailed,
        latencyMs: BigInt.one,
        candidateWindowTruncated: false,
        truncated: false,
      );

    const options = SemanticQueryOptions(query: 'א ב', includeLexical: false);
    final page = await source.fetch(options, offset: 0, limit: 30);
    await source.fetch(options, offset: 0, limit: 30);

    expect(page!.fallbackKind, 'queryFailed');
    expect(written, hasLength(1));
    expect(written.single.$1.kind, SemanticFailureKind.queryFailed);
    expect(written.single.$1.message, 'embedding failed');
    expect(written.single.$2['Executed mode'], 'lexicalOnly');
  });

  test('חיפוש איטי נרשם עם זמן ההכנה, זמני המנוע וההיקף', () async {
    final written = <Map<String, String?>>[];
    late Duration total;
    source = EngineSemanticResultsSource(
      buildRepository(root: root, backend: backend),
      slowSearchLog: SemanticSlowSearchLog(
        threshold: Duration.zero,
        write: (elapsed, details) {
          total = elapsed;
          written.add(details);
        },
      ),
    );
    backend.response = _response(results: 2, totalCount: 2, hasMore: false);

    final searching = Completer<void>();
    backend.searchGate = Completer<void>();
    final fetch = source.fetch(
      const SemanticQueryOptions(query: ' דעת  תליא מילתא ', facets: ['/א']),
      offset: 30,
      limit: 30,
      onSearching: searching.complete,
    );

    await searching.future;
    expect(written, isEmpty);
    const engineWait = Duration(milliseconds: 20);
    await Future<void>.delayed(engineWait);
    backend.searchGate!.complete();
    await fetch;

    final details = written.single;
    final prepare = Duration(milliseconds: int.parse(details['Prepare ms']!));
    expect(total - prepare, greaterThan(const Duration(milliseconds: 10)));
    expect(details['Stages'], 'not reported');
    expect(details['Scope'], '1 facets');
    expect(details['Query words'], '3');
    expect(details['Page offset'], '30');
    expect(details['Results'], '2');
  });

  test('חיפוש על כל הספרייה נרשם כך, גם כשה-facet הוא "/"', () async {
    final written = <Map<String, String?>>[];
    source = EngineSemanticResultsSource(
      buildRepository(root: root, backend: backend),
      slowSearchLog: SemanticSlowSearchLog(
        threshold: Duration.zero,
        write: (_, details) => written.add(details),
      ),
    );
    backend.response = _response(results: 0, totalCount: 0, hasMore: false);

    await source.fetch(
      const SemanticQueryOptions(query: 'א'),
      offset: 0,
      limit: 30,
    );

    expect(written.single['Scope'], 'all books');
  });

  test('הצד המילולי של החיפוש החכם: fuzzy במרחק 0', () async {
    await source.fetch(
      const SemanticQueryOptions(query: 'תפילין'),
      offset: 0,
      limit: 30,
    );

    final request = backend.searchRequests.last;
    expect(request.query, 'תפילין');
    expect(request.lexicalMode, SemanticLexicalMode.fuzzy);
    expect(request.effectiveFuzzyMaxDistance, 0);
  });

  test(
    'semantic-only skips the lexical count and releases only its own list',
    () async {
      const semantic = SemanticQueryOptions(
        query: 'זמנים',
        includeLexical: false,
      );
      const hybrid = SemanticQueryOptions(query: 'זמנים');
      final other = EngineSemanticResultsSource(
        buildRepository(root: root, backend: backend),
      );
      backend.response = _response(
        results: 2,
        totalCount: 4,
        hasMore: true,
        lexicalCountSkipped: true,
      );
      final first = await source.fetch(semantic, offset: 0, limit: 2);
      final firstId = backend.searchRequests.last.paginationSessionId!;
      expect(first!.lexicalTotalCount, isNull);
      expect(backend.searchRequests.last.lexicalCount, isFalse);
      expect(
        backend.searchRequests
            .singleWhere((r) => r.query == kSemanticWarmUpQuery)
            .lexicalCount,
        isFalse,
      );
      await other.fetch(hybrid, offset: 0, limit: 2);
      final otherId = backend.searchRequests.last.paginationSessionId!;
      expect(backend.searchRequests.last.lexicalCount, isTrue);
      await source.fetch(semantic, offset: 2, limit: 2);
      expect(backend.searchRequests.last.paginationSessionId, firstId);
      source.cancel(); // Cancelling a continuation allows a retry from the same list.
      expect(backend.endedSessions, isEmpty);
      await source.fetch(semantic, offset: 0, limit: 2);
      final replacement = backend.searchRequests.last.paginationSessionId!;
      expect(backend.endedSessions, [firstId]);
      expect(replacement, isNot(firstId));
      await source.endSession();
      await source.endSession();
      expect(backend.endedSessions, [firstId, replacement]);
      expect(backend.endedSessions, isNot(contains(otherId)));
      await other.endSession();
      expect(backend.endedSessions.last, otherId);
    },
  );

  test('יש עוד עמוד לפי hasMore של המנוע, לא לפי הספירות', () async {
    // הספירה מתארת חלון מועמדים: קטנה מהעמוד, ובכל זאת יש המשך.
    backend.response = _response(results: 3, totalCount: 3, hasMore: true);
    final more = await source.fetch(
      const SemanticQueryOptions(query: 'א'),
      offset: 0,
      limit: 3,
    );
    expect(more!.hasMore, isTrue);
    expect(more.totalCount, 3);

    backend.response = _response(
      results: 3,
      totalCount: 500,
      groupCount: 400,
      hasMore: false,
    );
    final last = await source.fetch(
      const SemanticQueryOptions(query: 'א'),
      offset: 3,
      limit: 3,
    );
    expect(last!.hasMore, isFalse);
    expect(last.totalCount, 500);
    expect(last.groupCount, 400);
  });

  test('התחלה מחדש של דפדוף מועברת מהמנוע למקור', () async {
    backend.response = _response(
      results: 3,
      totalCount: 40,
      hasMore: true,
      sessionRestarted: true,
    );
    final page = await source.fetch(
      const SemanticQueryOptions(query: 'שבת'),
      offset: 30,
      limit: 30,
    );
    expect(page!.sessionRestarted, isTrue);
  });

  test('סימון הקטע: יעד לכל פריט, בסדרם, והביטול מגיע למנוע', () async {
    await source.fetch(
      const SemanticQueryOptions(query: 'כבוד אב'),
      offset: 0,
      limit: 30,
    );
    final items = [
      SemanticResultItem.fromEngine(_result(4, matchedWindow: 3)),
      SemanticResultItem.fromEngine(_result(2)),
    ];
    final cancel = SemanticCancelHandle();

    final marked = await source.passageHighlights('כבוד אב', items, cancel);

    // אחרי הפתיחה רץ ברקע גם פינוי הגיבוי (#2467); בודקים את קריאת הסימון.
    expect(
      backend.calls.lastWhere((call) => call.startsWith('highlight:')),
      'highlight:כבוד אב:2',
    );
    expect(backend.highlightTargets.map((t) => t.window), [3, 0]);
    expect(identical(backend.highlightHandles.single, cancel), isTrue);
    expect(marked.map((h) => h.id), [BigInt.from(4), BigInt.from(2)]);
    expect(marked.map((h) => h.filePath), ['id:4', 'id:2']);

    cancel.cancel();
    await expectLater(
      source.passageHighlights('כבוד אב', items, cancel),
      throwsA(
        isA<SemanticFailure>().having(
          (f) => f.kind,
          'kind',
          SemanticFailureKind.cancelled,
        ),
      ),
    );
  });

  group('תצוגה מקדימה בפיתוח', () {
    Future<List<bool>> pages(
      _LexicalEngine engine,
      int limit, {
      ResultsOrder order = ResultsOrder.relevance,
    }) async {
      final preview = DebugLexicalPreviewSource(
        engineSnapshot: () async => const SemanticEngineSnapshot(),
        searchRepository: SearchRepository(engineProvider: () async => engine),
      );
      final more = <bool>[];
      for (var offset = 0; ; offset += limit) {
        final page = await preview.fetch(
          SemanticQueryOptions(query: 'שלום', order: order),
          offset: offset,
          limit: limit,
        );
        more.add(page!.hasMore);
        if (!page.hasMore) return more;
      }
    }

    test('hasMore לפי הספירה, עד העמוד האחרון', () async {
      expect(await pages(_LexicalEngine(7), 3), [true, true, false]);
      expect(await pages(_LexicalEngine(6), 3), [true, false]);
    }, skip: engineReady ? false : searchEngineSkipReason);

    test('עם איחוד — לפי מספר הקבוצות', () async {
      expect(await pages(_LexicalEngine(50, groupCount: 4), 3), [true, false]);
    }, skip: engineReady ? false : searchEngineSkipReason);

    test('תצוגת הפיתוח מעבירה את אותו סדר לפני עימוד מילולי', () async {
      final engine = _LexicalEngine(7);
      expect(await pages(engine, 3, order: ResultsOrder.generation), [
        true,
        true,
        false,
      ]);
      expect(engine.requests.map((request) => request.order), [
        ResultsOrder.generation,
        ResultsOrder.generation,
        ResultsOrder.generation,
      ]);
      expect(engine.requests.map((request) => request.offset), [0, 3, 6]);
    }, skip: engineReady ? false : searchEngineSkipReason);

    test('תצוגת הפיתוח מצמצמת גם היא לכותרת שנבחרה (#2445)', () async {
      final engine = _LexicalEngine(2);
      const range = BookLineRange(filePath: 'id:7', start: 5, end: 40);
      await DebugLexicalPreviewSource(
        engineSnapshot: () async => const SemanticEngineSnapshot(),
        searchRepository: SearchRepository(engineProvider: () async => engine),
      ).fetch(
        const SemanticQueryOptions(query: 'שלום', lineRange: range),
        offset: 0,
        limit: 3,
      );
      expect(engine.requests.single.lineRanges, [range]);
    }, skip: engineReady ? false : searchEngineSkipReason);
  });
}
