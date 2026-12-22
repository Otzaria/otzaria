import 'dart:io';

import 'package:otzaria/search/models/search_configuration.dart'
    show SearchMode;
import 'package:otzaria/search/models/search_match_policy.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/request_translation.dart' as tr;
import 'package:otzaria/search/seforim/seforim_highlight_prime.dart';
import 'package:otzaria/search/seforim/seforim_search_engine_operations.dart';
import 'package:otzaria_search/otzaria_search.dart' as se;

import 'recording_search_engine.dart';

/// A real seforim index of [lines] (one line per document) on a worker, for
/// tests of the engine-backed highlight prime.
class PrimeIndex {
  PrimeIndex._(this._dir, this.worker);

  final Directory _dir;
  final se.SearchWorker worker;

  static Future<PrimeIndex> create(List<String> lines) async {
    final dir = await Directory.systemTemp.createTemp('seforim-prime-');
    final index = se.SeforimIndex.create(dir.path);
    final writer = index.openWriter(heapBytes: 30000000, threads: 1);
    for (var i = 0; i < lines.length; i++) {
      writer.add(
        se.LineDocument(
          lineId: 100 + i,
          position: i,
          bookId: 1,
          text: lines[i],
        ),
      );
    }
    writer.commit();
    writer.close();
    index.close();
    return PrimeIndex._(dir, await se.SearchWorker.spawn(dir.path));
  }

  /// The request's options as the app translates them (without the app's
  /// lexicons and catalog, which a test index does not have).
  static se.SearchOptions options(SearchEngineRequest r) => tr.OtzariaSearch(
    query: r.query,
    mode: switch (r.searchMode) {
      SearchMode.exact => tr.SearchMode.exact,
      SearchMode.advanced => tr.SearchMode.advanced,
      SearchMode.fuzzy => tr.SearchMode.fuzzy,
    },
    wordOptions: SeforimSearchEngineOperations.wordOptions(r.searchOptions),
    alternativeWords: r.alternativeWords,
    distance: r.distance,
    fuzzyDistance: SeforimSearchEngineOperations.fuzzyDistanceOf(r.distance),
    anyOrder: r.anyOrder,
  ).toOptions();

  Future<void> prime(SearchEngineRequest r, SearchQuerySemantics s) =>
      SeforimHighlightPrime.prime(r, s, options: options, worker: worker);

  Future<void> dispose() async {
    await worker.close();
    try {
      await _dir.delete(recursive: true);
    } on FileSystemException {
      // Windows may still hold the index files briefly.
    }
  }
}

/// A recording engine whose primes run the real engine-backed prime.
class PrimingSearchEngine extends RecordingSearchEngine {
  PrimingSearchEngine(this.index);

  final PrimeIndex index;
  final primed = <(SearchEngineRequest, SearchQuerySemantics)>[];

  @override
  void primeHighlightPattern(SearchEngineRequest request) {
    primed.add((request, SearchQuerySemantics.regular));
    index.prime(request, SearchQuerySemantics.regular);
  }

  @override
  void primeSmartHighlightPattern(SearchEngineRequest request) {
    primed.add((request, SearchQuerySemantics.smart));
    index.prime(request, SearchQuerySemantics.smart);
  }
}
