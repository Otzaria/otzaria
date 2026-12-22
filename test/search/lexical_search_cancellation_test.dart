import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:seforim_search/seforim_search.dart'
    show SearchCancelledException;

import '../support/recording_search_engine.dart';

/// Lexical cancellation through the app's repository and gateway, over an
/// engine fake that behaves like the seforim engine: a cancelled id is
/// remembered (also before its search starts), a cancelled search returns no
/// results and a cancelled count throws [SearchCancelledException].
void main() {
  const book = '/cancellation/book';
  late _CancellingEngine engine;
  late SearchRepository repository;

  setUp(() {
    engine = _CancellingEngine();
    repository = SearchRepository(engineProvider: () async => engine);
  });

  group('cancellation through the repository', () {
    for (final mode in SearchMode.values) {
      test('paging and combined count carry the id in ${mode.name}', () async {
        final id = LexicalSearchRequestIds.next();
        await repository.cancelLexicalSearch(id);
        expect(engine.cancelled, contains(id));
        final request = SearchEngineRequest(
          query: 'moshe',
          facets: const [book],
          limit: 1,
          offset: 1,
          searchMode: mode,
          cancelRequestId: id,
        );
        expect(await repository.searchTexts(request), isEmpty);
        expect(engine.lastRequest!.cancelRequestId, id);
        expect(
          (await repository.searchTextsAndCount(request)).results,
          isEmpty,
        );
        expect(engine.lastRequest!.cancelRequestId, id);
        final fresh = SearchEngineRequest(
          query: 'moshe',
          facets: const [book],
          limit: 20,
          searchMode: mode,
          cancelRequestId: LexicalSearchRequestIds.next(),
        );
        expect(await repository.searchTexts(fresh), isNotEmpty);
        expect(
          (await repository.searchTextsAndCount(fresh)).results,
          isNotEmpty,
        );
      });
    }

    test('a cancelled lexical count fails with a cancellation error', () async {
      final id = LexicalSearchRequestIds.next();
      await repository.cancelLexicalSearch(id);
      const gateway = SearchEngineGateway();
      final request = SearchEngineRequest(
        query: 'moshe',
        facets: const [book],
        cancelRequestId: id,
      );
      await expectLater(
        gateway.count(engine, request),
        throwsA(predicate(isSearchCancelledError)),
      );
      // another id is not affected
      expect(
        await gateway.count(
          engine,
          request.withId(LexicalSearchRequestIds.next()),
        ),
        1,
      );
    });

    test('a cancelled lexical stream closes without results', () async {
      final id = LexicalSearchRequestIds.next();
      await repository.cancelLexicalSearch(id);
      final updates = await repository
          .searchTextsStreamWithCounts(
            SearchEngineRequest(
              query: 'moshe',
              facets: const [book],
              limit: 20,
              cancelRequestId: id,
            ),
          )
          .toList();
      expect(updates, isEmpty);
    });

    test('request ids are not reused', () {
      final ids = {
        for (var i = 0; i < 1000; i++) LexicalSearchRequestIds.next(),
      };
      expect(ids, hasLength(1000));
      expect(ids.every((id) => id > 0 && id <= 0xFFFFFFFF), isTrue);
    });
  });

  test('the old message form still counts as cancelled', () {
    expect(
      isSearchCancelledError(StateError('lexical search cancelled')),
      isTrue,
    );
    expect(
      isSearchCancelledError(SearchCancelledException('search cancelled')),
      isTrue,
    );
    expect(isSearchCancelledError(StateError('other failure')), isFalse);
  });
}

class _CancellingEngine extends RecordingSearchEngine {
  final cancelled = <int>{};

  bool _isCancelled(SearchEngineRequest r) =>
      r.cancelRequestId != null && cancelled.contains(r.cancelRequestId);

  static final _hit = SearchResult(
    title: 'book',
    reference: 'line 0',
    text: 'moshe',
    id: BigInt.zero,
    segment: BigInt.zero,
    isPdf: false,
    filePath: 'id:1',
    mergedCount: 1,
    merged: [],
    textStatus: TextStatus.ok,
    continuesToNextLine: false,
  );

  List<SearchResult> _results(SearchEngineRequest r) {
    lastRequest = r;
    return _isCancelled(r) ? const [] : [_hit];
  }

  @override
  Future<void> cancelLexicalSearch(int requestId) async =>
      cancelled.add(requestId);

  @override
  Future<List<SearchResult>> searchExact(SearchEngineRequest r) async =>
      _results(r);
  @override
  Future<List<SearchResult>> searchAdvanced(SearchEngineRequest r) async =>
      _results(r);
  @override
  Future<List<SearchResult>> searchFuzzy(SearchEngineRequest r) async =>
      _results(r);

  SearchPageResult _page(SearchEngineRequest r) {
    final results = _results(r);
    return SearchPageResult(
      totalCount: results.length,
      results: results,
      truncated: false,
    );
  }

  @override
  Future<SearchPageResult> searchAndCountExact(SearchEngineRequest r) async =>
      _page(r);
  @override
  Future<SearchPageResult> searchAndCountAdvanced(
    SearchEngineRequest r,
  ) async => _page(r);
  @override
  Future<SearchPageResult> searchAndCountFuzzy(SearchEngineRequest r) async =>
      _page(r);

  int _count(SearchEngineRequest r) {
    lastRequest = r;
    if (_isCancelled(r)) throw SearchCancelledException('search cancelled');
    return 1;
  }

  @override
  Future<int> countExact(SearchEngineRequest r) async => _count(r);
  @override
  Future<int> countAdvanced(SearchEngineRequest r) async => _count(r);
  @override
  Future<int> countFuzzy(SearchEngineRequest r) async => _count(r);

  @override
  Stream<SearchStreamUpdate> searchStreamWithCounts(
    SearchEngineRequest r, {
    required int chunkSize,
  }) async* {
    lastRequest = r;
    if (_isCancelled(r)) return;
    yield SearchStreamUpdate(results: [_hit], truncated: false);
  }
}

extension on SearchEngineRequest {
  SearchEngineRequest withId(int id) => SearchEngineRequest(
    query: query,
    facets: facets,
    limit: limit,
    cancelRequestId: id,
  );
}
