// Records what the app shows for every query of tool/search_compare/queries.json,
// so two search engines can be compared on the same library:
//
//   OTZARIA_COMPARE_LIBRARY=<folder with seforim.db and lexical.db> \
//   OTZARIA_COMPARE_INDEX=<index folder> \
//   OTZARIA_COMPARE_OUT=<results.json> \
//   tool/flutter_test_in_ram.sh --concurrency=1 --timeout none \
//     test/manual/search_compare_test.dart
//   dart tool/search_compare/compare.dart <old.json> <new.json>
//
// OTZARIA_COMPARE_ONLY=<comma-separated groups or case ids> records a part.
// The index is cloned next to the results file; the given folders stay unchanged.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bridge/plugin_search_api.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/search_repository.dart';
// On the new engine this line becomes
// `import 'package:otzaria/search/models/search_engine_types.dart';`.
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show BookLineRange, SearchResult;

import 'search_compare_environment.dart';

final _env = Platform.environment;

void main() {
  final out = _env['OTZARIA_COMPARE_OUT'];
  test(
    'records the search results of every comparison query',
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      final work = Directory('$out.work');
      if (work.existsSync()) work.deleteSync(recursive: true);
      work.createSync(recursive: true);
      SearchCompareEnvironment? environment;
      try {
        environment = await SearchCompareEnvironment.open(
          libraryPath: _env['OTZARIA_COMPARE_LIBRARY']!,
          sourceIndexPath: _env['OTZARIA_COMPARE_INDEX']!,
          work: work,
        );
        await _Recorder(environment, File(out!)).run();
      } finally {
        await environment?.close();
        work.deleteSync(recursive: true);
      }
    },
    skip: out == null ? 'set OTZARIA_COMPARE_OUT to record' : false,
    timeout: Timeout.none,
  );
}

typedef _Case = Map<String, dynamic>;

/// מה שנצפה בהרצה אחת של מקרה: [data] משווים בין מנועים, [firstPageMs] נמדד.
class _Observation {
  _Observation(this.data, {this.firstPageMs, this.once = false});
  final Map<String, Object?> data;
  final double? firstPageMs;

  /// חזרה על המקרה תפגוש תשובה שמורה, ולא תבדוק אותו שוב.
  final bool once;
}

class _Recorder {
  _Recorder(this.environment, this.out);

  final SearchCompareEnvironment environment;
  final File out;

  static const _phases = ['base', 'userDocs', 'hidden', 'restored'];
  static const _warmRuns = 5;
  static const _warmBudget = Duration(seconds: 3);
  static const _caseLimit = Duration(minutes: 3);

  late final _Case _defaults;

  SearchRepository get _repository => environment.repository;

  Future<void> run() async {
    final file = jsonDecode(
      File('tool/search_compare/queries.json').readAsStringSync(),
    ) as _Case;
    _defaults = file['defaults'] as _Case;
    final only = _env['OTZARIA_COMPARE_ONLY']?.split(',').toSet();
    final cases = [
      for (final c in (file['cases'] as List).cast<_Case>())
        if (only == null || only.contains(c['id']) || only.contains(c['group']))
          {..._defaults, ...c},
    ];
    expect(cases.map((c) => c['id']).toSet(), hasLength(cases.length));

    final started = DateTime.now();
    final opened = {
      'openMs': environment.openMs,
      'rssMb': _mb(ProcessInfo.currentRss),
      'index': environment.indexIdentity(_env['OTZARIA_COMPARE_INDEX']!),
    };
    final results = <String, Object?>{};
    // קריסה של הספרייה הטבעית מפילה את התהליך; מה שכבר נמדד נשמר כאן.
    final partial = File('${out.path}.partial.jsonl').openWrite();
    for (final phase in _phases) {
      final inPhase = cases.where((c) => c['phase'] == phase).toList();
      if (inPhase.isEmpty) continue;
      await environment.enterPhase(phase);
      final seen = <String, String>{};
      for (final c in inPhase) {
        final id = c['id'] as String;
        final request = jsonEncode(
          Map.of(c)..removeWhere(
            (key, _) => const {'id', 'group', 'note'}.contains(key),
          ),
        );
        final twin = seen[request];
        final result = twin == null ? await _measure(c) : {'sameAs': twin};
        seen.putIfAbsent(request, () => id);
        results[id] = {'group': c['group'], ...result};
        partial.writeln(jsonEncode({id: results[id]}));
        await partial.flush();
        // ignore: avoid_print
        print(
          '${results.length}/${cases.length} $id '
          'total=${(result['data'] as Map?)?['total']} ${result['timing']}',
        );
      }
    }
    await partial.close();
    out.writeAsStringSync(
      jsonEncode({
        'environment': {
          ...opened,
          'os': Platform.operatingSystemVersion,
          'cores': Platform.numberOfProcessors,
          'started': started.toUtc().toIso8601String(),
          'seconds': DateTime.now().difference(started).inSeconds,
          'peakRssMb': _mb(ProcessInfo.maxRss),
        },
        'cases': results,
      }),
    );
    File('${out.path}.partial.jsonl').deleteSync();
  }

  static int _mb(int bytes) => bytes ~/ (1024 * 1024);

  Future<Map<String, Object?>> _measure(_Case c) async {
    var peak = ProcessInfo.currentRss;
    final sampler = Timer.periodic(const Duration(milliseconds: 20), (_) {
      final now = ProcessInfo.currentRss;
      if (now > peak) peak = now;
    });
    try {
      final spent = Stopwatch()..start();
      final first = await _observe(c);
      final expected = jsonEncode(first.data);
      final warm = <double>[];
      var stable = true;
      while (!first.once &&
          first.firstPageMs != null &&
          warm.length < _warmRuns &&
          (warm.isEmpty || spent.elapsed < _warmBudget)) {
        final again = await _observe(c);
        if (again.firstPageMs case final ms?) warm.add(ms);
        if (jsonEncode(again.data) != expected) stable = false;
        if (again.firstPageMs == null) break;
      }
      warm.sort();
      return {
        'data': first.data,
        // תוצאה שמשתנה בין הרצות זהות אינה בסיס להשוואה.
        if (!stable) 'unstable': true,
        'timing': {
          'coldMs': first.firstPageMs,
          if (warm.isNotEmpty) 'warmMs': warm[warm.length ~/ 2],
          'warmRuns': warm.length,
          'peakRssMb': _mb(peak),
        },
      };
    } finally {
      sampler.cancel();
    }
  }

  Future<_Observation> _observe(_Case c) async {
    final id = LexicalSearchRequestIds.next();
    var timedOut = false;
    final limit = Timer(_caseLimit, () {
      timedOut = true;
      unawaited(_repository.cancelLexicalSearch(id));
    });
    try {
      return await switch (c['path'] as String) {
        'stream' when c['offset'] == null => _stream(_request(c, id)),
        'stream' || 'page' => _page(_request(c, id)),
        'smart' => _smart(_request(c, id)),
        'inBook' => _inBook(c, id),
        'pages' => _pages(c, id),
        'export' => _export(c, id),
        'wrongSnapshot' => _page(
          _request(c, id).copyWith(expectedSnapshot: 'another-snapshot'),
        ),
        'cancel' => _cancelled(_request(c, id)),
        'cancelBeforeStart' => _cancelledBeforeStart(_request(c, id)),
        'cancelThenSearch' => _cancelThenSearch(c, id),
        'parallel' => _parallel(c),
        'abandon' => _abandoned(c, id),
        final other => throw ArgumentError.value(other, 'path'),
      };
    } catch (error) {
      final outcome = timedOut
          ? 'timeout'
          : isSearchCancelledError(error)
          ? 'cancelled'
          : 'error';
      return _Observation({
        'outcome': outcome,
        if (outcome == 'error') 'error': '${error.runtimeType}',
        if (outcome == 'error') 'message': '$error',
      });
    } finally {
      limit.cancel();
    }
  }

  /// הבקשה כפי ש-SearchBloc בונה אותה מהבחירות של המשתמש.
  SearchEngineRequest _request(_Case c, int cancelId, {String? query}) {
    final text = query ?? c['query'] as String;
    final negative = c['negative'] as _Case? ?? const {};
    final negativeText = negative['query'] as String? ?? '';
    final mode = PluginSearchApi.searchModes[c['mode']]!;
    final parameters = _parameters(c, text, mode);
    final negativeParameters = _parameters(negative, negativeText, mode);
    final scope =
        PluginSearchApi.proximityScopes[c['scope'] ?? 'wordDistance']!;
    final configuration = SearchConfiguration(
      searchMode: mode,
      distance: c['distance'] as int,
      proximityScope: scope,
      wordMatchMode: PluginSearchApi.wordMatchModes[c['match'] ?? 'all']!,
      anyOrder: c['anyOrder'] == true,
    );
    return SearchEngineRequest(
      query: SearchQueryBuilder.engineQuery(text),
      facets: _facets(c),
      limit: c['limit'] as int,
      offset: c['offset'] as int? ?? 0,
      distance: configuration.distance,
      negativeQuery: SearchQueryBuilder.sanitizeQuery(negativeText),
      negativeDistance: c['negativeDistance'] as int? ?? configuration.distance,
      scope: scope,
      negativeScope: scope,
      searchMode: mode,
      order: PluginSearchApi.resultOrders[c['order']]!,
      customSpacing: parameters.customSpacing,
      alternativeWords: parameters.alternativeWords,
      searchOptions: parameters.searchOptions,
      negativeCustomSpacing: negativeParameters.customSpacing,
      negativeAlternativeWords: negativeParameters.alternativeWords,
      negativeSearchOptions: negativeParameters.searchOptions,
      grouping: PluginSearchApi
          .groupingModes[c['grouping'] ?? 'none']!
          .engineGrouping,
      wordMatchMode: configuration.wordMatchMode,
      wordMatchCount: c['matchCount'] as int? ?? 2,
      anyOrder: configuration.appliesAnyOrder(
        customSpacing: parameters.customSpacing,
        query: text,
      ),
      cancelRequestId: cancelId,
    );
  }

  /// `options` חלות על כל המילים; `wordOptions` לפי מספר המילה.
  SearchModeScopedParameters _parameters(_Case c, String text, mode) {
    final words = SearchQueryBuilder.splitQueryWords(text);
    final perWord = (c['wordOptions'] as _Case? ?? const {}).map(
      (index, options) => MapEntry(
        SearchQueryBuilder.buildWordKey(
          words[int.parse(index)],
          int.parse(index),
        ),
        {for (final option in options as List) option as String: true},
      ),
    );
    final alternatives = c['alternatives'] as _Case? ?? const {};
    return SearchQueryBuilder.normalizeParametersForMode(
      mode,
      customSpacing: (c['spacing'] as _Case? ?? const {}).cast(),
      alternativeWords: alternatives.map(
        (index, words) => MapEntry(int.parse(index), (words as List).cast()),
      ),
      searchOptions: {
        ...SearchQueryBuilder.expandGlobalOptionsToWords(text, {
          for (final option in c['options'] as List? ?? const [])
            option as String: true,
        }),
        ...perWord,
      },
    );
  }

  /// `books` לבדן מחליפות את "כל הספרייה"; לצד קטגוריות הן מצטרפות אליהן.
  List<String> _facets(_Case c) {
    final books = (c['books'] as List? ?? const []).cast<String>();
    final facets = (c['facets'] as List).cast<String>();
    return [
      if (books.isEmpty || facets.join() != '/') ...facets,
      ...books.map(environment.bookFacet),
    ];
  }

  /// `[ספר, שורה, מצב הטקסט, כמה תוצאות אוחדו]`, ולמספר שורות ראשונות גם מה
  /// שמוצג בכרטיס.
  Map<String, Object?> _rows(List<SearchResult> results) => {
    'rows': [
      for (final r in results)
        [
          environment.stableKey(r.filePath),
          r.segment.toInt(),
          r.textStatus.name,
          r.mergedCount,
        ],
    ],
    'cards': [
      for (final r in results.take(10))
        {
          'title': r.title,
          'reference': r.reference,
          'pdf': r.isPdf,
          'continues': r.continuesToNextLine,
          'merged': r.merged.length,
          'highlights': [
            for (final m in RegExp(
              '<font color=red>(.*?)</font>',
              dotAll: true,
            ).allMatches(r.text))
              m[1],
          ],
        },
    ],
  };

  Future<_Observation> _stream(
    SearchEngineRequest request, {
    void Function(String snapshot)? onSnapshot,
  }) async {
    final watch = Stopwatch()..start();
    double? firstPageMs;
    final results = <SearchResult>[];
    int? total;
    int? groups;
    var truncated = false;
    Map<String, int>? counts;
    await for (final event in _repository.searchTextsStreamWithCounts(
      request,
      chunkSize: 50,
    )) {
      if (event is SearchSnapshotUpdate) onSnapshot?.call(event.snapshot);
      final update = event is SearchSnapshotUpdate ? event.update : event;
      if (update is SearchCountProgress) continue;
      if (update.totalCount != null) {
        total = update.totalCount;
        groups = update.groupCount;
        counts = update.bookCounts;
      }
      truncated |= update.truncated;
      results.addAll(update.results);
      if (results.isNotEmpty) {
        firstPageMs ??= watch.elapsedMicroseconds / 1000;
      }
    }
    firstPageMs ??= watch.elapsedMicroseconds / 1000;
    final entries =
        (counts ?? const <String, int>{}).entries
            .map((e) => MapEntry(environment.stableKey(e.key), e.value))
            .toList()
          ..sort((a, b) {
            final byCount = b.value.compareTo(a.value);
            return byCount != 0 ? byCount : a.key.compareTo(b.key);
          });
    return _Observation({
      'outcome': 'ok',
      'total': total,
      'groupCount': groups,
      'truncated': truncated,
      'bookCounts': Map.fromEntries(entries),
      ..._rows(results),
    }, firstPageMs: firstPageMs);
  }

  Future<_Observation> _timedList(
    Future<List<SearchResult>> Function() search, {
    List<SearchResult> Function(List<SearchResult>)? shown,
  }) async {
    final watch = Stopwatch()..start();
    final results = await search();
    final ms = watch.elapsedMicroseconds / 1000;
    return _Observation({
      'outcome': 'ok',
      'fetched': results.length,
      ..._rows(shown == null ? results : shown(results)),
    }, firstPageMs: ms);
  }

  Future<_Observation> _page(SearchEngineRequest request) =>
      _timedList(() => _repository.searchTexts(request));

  Future<_Observation> _smart(SearchEngineRequest request) =>
      _timedList(() => _repository.searchSmartLexical(request));

  /// חלונית החיפוש בספר: טקסט לפי טווח שורות, PDF לפי הספר כולו.
  Future<_Observation> _inBook(_Case c, int cancelId) {
    final key = environment.indexKey(c['book'] as String);
    final isPdf = c['book'] == 'pdf';
    final range = c['range'] as List?;
    final start = range?[0] as int? ?? 0;
    final end = range?[1] as int?;
    final text = c['query'] as String;
    final mode = PluginSearchApi.searchModes[c['mode']]!;
    final scope =
        PluginSearchApi.proximityScopes[c['scope'] ?? 'wordDistance']!;
    final smart = c['smart'] == true;
    final parameters = _parameters(c, text, mode);
    // כמו בחלונית: ביטוי שמתחיל בשורה האחרונה של הסעיף ממשיך לשורה הבאה.
    final widen =
        scope.name == 'wordDistance' && (c['mode'] != 'fuzzy' || smart);
    return _timedList(
      () => searchBookWithEngine(
        _repository,
        query: text,
        bookPath: isPdf ? environment.bookFacet('pdf') : null,
        limit: kInBookEngineFetchLimit,
        settings: InBookSearchSettings(
          searchMode: mode,
          distance: c['distance'] as int,
          searchOptions: parameters.searchOptions,
          alternativeWords: parameters.alternativeWords,
          spacingValues: parameters.customSpacing,
          matchPolicy: smart
              ? SearchMatchPolicy.smart
              : SearchConfiguration(
                  searchMode: mode,
                  proximityScope: scope,
                  wordMatchMode:
                      PluginSearchApi.wordMatchModes[c['match'] ?? 'all']!,
                  anyOrder: c['anyOrder'] == true,
                ).matchPolicy,
        ),
        bookRange: BookLineRange(
          filePath: key,
          start: start,
          end: end != null && widen ? end + 1 : end,
        ),
        cancelRequestId: cancelId,
      ),
      shown: (results) {
        final inRange = [
          for (final r in results)
            if (r.isPdf == isPdf &&
                r.filePath == key &&
                r.segment.toInt() >= start &&
                (end == null || r.segment.toInt() < end))
              r,
        ]..sort((a, b) => a.segment.compareTo(b.segment));
        return limitInBookResults(inRange).shown;
      },
    );
  }

  /// גלילה: העמוד הראשון מהזרם, והבאים עם ה-snapshot שלו.
  Future<_Observation> _pages(_Case c, int cancelId) async {
    final request = _request(c, cancelId);
    String? snapshot;
    final first = await _stream(request, onSnapshot: (s) => snapshot = s);
    final rows = [...first.data['rows']! as List];
    final watch = Stopwatch()..start();
    final pages = c['pages'] as int;
    for (var page = 1; page < pages; page++) {
      final next = await _repository.searchTexts(
        request.copyWith(
          offset: page * request.limit,
          expectedSnapshot: snapshot,
        ),
      );
      rows.addAll(_rows(next)['rows']! as List);
    }
    return _Observation({
      ...first.data,
      'rows': rows,
      'repeatedRows': _repeated(rows),
    }, firstPageMs: watch.elapsedMicroseconds / 1000 / (pages - 1));
  }

  Future<_Observation> _export(_Case c, int cancelId) async {
    final request = _request(c, cancelId);
    final wanted = c['rows'] as int;
    final pageSize = c['pageSize'] as int;
    final rows = <Object?>[];
    final watch = Stopwatch()..start();
    while (rows.length < wanted) {
      final page = await _repository.searchTexts(
        request.copyWith(limit: pageSize, offset: rows.length),
      );
      if (page.isEmpty) break;
      rows.addAll(_rows(page)['rows']! as List);
    }
    return _Observation({
      'outcome': 'ok',
      'rows': rows,
      'repeatedRows': _repeated(rows),
    }, firstPageMs: watch.elapsedMicroseconds / 1000);
  }

  static int _repeated(List rows) =>
      rows.length - rows.map((r) => '${(r as List)[0]}#${r[1]}').toSet().length;

  Future<String> _outcomeOf(Future<_Observation> search) async {
    try {
      final total = (await search).data['total'];
      return total == null ? 'stopped' : 'completed';
    } catch (error) {
      return isSearchCancelledError(error) ? 'stopped' : '${error.runtimeType}';
    }
  }

  Future<String> _startAndCancel(SearchEngineRequest request) async {
    final outcome = _outcomeOf(_stream(request));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await _repository.cancelLexicalSearch(request.cancelRequestId!);
    return outcome;
  }

  Future<_Observation> _cancelled(SearchEngineRequest request) async {
    final watch = Stopwatch()..start();
    final outcome = await _startAndCancel(request);
    return _Observation(
      {
        'outcome': outcome,
      },
      firstPageMs: watch.elapsedMicroseconds / 1000 - 60,
      once: true,
    );
  }

  Future<_Observation> _cancelledBeforeStart(
    SearchEngineRequest request,
  ) async {
    await _repository.cancelLexicalSearch(request.cancelRequestId!);
    return _Observation({
      'outcome': await _outcomeOf(_stream(request)),
    }, once: true);
  }

  Future<_Observation> _cancelThenSearch(_Case c, int cancelId) async {
    final slow = _request(
      c,
      LexicalSearchRequestIds.next(),
      query: c['slow'] as String,
    );
    final cancelled = _startAndCancel(slow);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    final next = await _stream(_request(c, cancelId));
    return _Observation(
      {
        ...next.data,
        'cancelled': await cancelled,
      },
      firstPageMs: next.firstPageMs,
      once: true,
    );
  }

  Future<_Observation> _parallel(_Case c) async {
    final queries = (c['queries'] as List).cast<String>();
    final watch = Stopwatch()..start();
    final all = await Future.wait([
      for (final query in queries)
        _stream(_request(c, LexicalSearchRequestIds.next(), query: query)),
    ]);
    return _Observation({
      'outcome': 'ok',
      'searches': {
        for (final (index, query) in queries.indexed) query: all[index].data,
      },
    }, firstPageMs: watch.elapsedMicroseconds / 1000);
  }

  Future<_Observation> _abandoned(_Case c, int cancelId) async {
    await for (final event in _repository.searchTextsStreamWithCounts(
      _request(c, cancelId),
      chunkSize: 50,
    )) {
      if (event.results.isNotEmpty) break;
    }
    return _stream(
      _request(c, LexicalSearchRequestIds.next(), query: c['then'] as String),
    );
  }
}
