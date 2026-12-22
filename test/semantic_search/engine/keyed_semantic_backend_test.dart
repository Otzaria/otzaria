// The keyed (engine-format) semantic path against the engine's own test
// vector set (dev/semantic-test-library in Otzaria/SeforimSearchEngine: mock
// embedding, a native library built with `--features semantic-test,faiss`).
// Needs SEFORIM_SEMANTIC_TEST_LIBRARY (the fixture's printed JSON) and
// SEFORIM_SEARCH_NATIVE; skipped without (flutter_tests.yml's
// "Keyed semantic search" job sets both). The fixture's texts are read from
// books 2 and 3 only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/engine/keyed_semantic_backend.dart';
import 'package:otzaria/semantic_search/engine/semantic_engine_backend.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_plugin_types.dart';
import 'package:otzaria/semantic_search/models/semantic_search_request.dart';
import 'package:otzaria_search/otzaria_search.dart';

class _Host implements KeyedSemanticHost {
  _Host(this._worker, this.lines, this.word);

  final SearchWorker _worker;

  /// line id -> (book, line index, text)
  final Map<int, (int, int, String)> lines;
  final String word;

  @override
  Future<SearchWorker> worker() async => _worker;

  @override
  int generation = 0;

  @override
  Future<SearchOptions?> fullText(SemanticSearchRequest request) async =>
      request.retrievalMode == SemanticRetrievalMode.semanticOnly
      ? null
      : SearchOptions(terms: [WordSpec(word)], books: [2, 3]);

  @override
  Future<List<int>?> booksFor(List<String> facets) async => [2, 3];

  @override
  Future<Map<int, String>> texts(List<int> lineIds) async => {
    for (final id in lineIds)
      if (lines[id] case final l?) id: l.$3,
  };

  @override
  Future<Map<(int, int), int>> lineIdsAt(List<(int, int)> places) async {
    final want = places.toSet();
    return {
      for (final e in lines.entries)
        if (want.contains((e.value.$1, e.value.$2)))
          (e.value.$1, e.value.$2): e.key,
    };
  }

  @override
  Future<Map<int, String>> references(List<int> lineIds) async => {
    for (final id in lineIds)
      if (lines[id] case final l?) id: 'ref ${l.$1}:${l.$2}',
  };

  @override
  Future<({String title, String filePath})> book(int bookId) async =>
      (title: 'book $bookId', filePath: 'id:$bookId');

  @override
  Future<int?> bookIdOf(String filePath) async =>
      int.tryParse(filePath.replaceFirst('id:', ''));
}

void main() {
  final fixturePath = Platform.environment['SEFORIM_SEMANTIC_TEST_LIBRARY'];
  final native = Platform.environment['SEFORIM_SEARCH_NATIVE'];
  final skip = fixturePath == null || native == null
      ? 'set SEFORIM_SEMANTIC_TEST_LIBRARY and SEFORIM_SEARCH_NATIVE'
      : null;

  late String vectors;
  late int libraryVersion;
  late Directory dir;
  late SearchWorker worker;
  late _Host host;
  late String query;

  setUpAll(() async {
    if (skip != null) return;
    SeforimNative.load(native);
    final fixture = jsonDecode(File(fixturePath!).readAsStringSync()) as Map;
    vectors = fixture['vectors_dir'] as String;
    libraryVersion = fixture['library_version'] as int;
    dir = Directory.systemTemp.createTempSync('keyed-semantic');
    final index = SeforimIndex.create(dir.path);
    final lines = <int, (int, int, String)>{};
    final at = <int, int>{};
    final w = index.openWriter(heapBytes: 30000000, threads: 1);
    var n = 0;
    for (final l in fixture['lines'] as List) {
      final book = (l as List)[0] as int;
      final text = l[1] as String;
      final line = at[book] ?? 0;
      at[book] = line + 1;
      if (book == 1) continue;
      lines[1000 + n] = (book, line, text);
      w.add(
        LineDocument(
          lineId: 1000 + n,
          position: 1000 + n,
          bookId: book,
          text: text,
        ),
      );
      n++;
    }
    w.commit();
    w.close();
    index.close();
    query = lines.values.firstWhere((l) => l.$1 == 2 && l.$2 == 0).$3;
    worker = await SearchWorker.spawn(dir.path, nativePath: native);
    host = _Host(worker, lines, query.split(' ')[1]);
  });

  tearDownAll(() async {
    if (skip != null) return;
    await worker.close();
    dir.deleteSync(recursive: true);
  });

  test(
    'one decision: a keyed folder goes to the engine, any other stays',
    () async {
      expect(await isKeyedVectorsDir(vectors), isTrue);
      final empty = Directory.systemTemp.createTempSync('not-keyed');
      try {
        expect(await isKeyedVectorsDir(empty.path), isFalse);
        expect(await isKeyedVectorsDir('${empty.path}_none'), isFalse);
        final routing = RoutingSemanticBackend(
          keyed: KeyedSemanticBackend(host),
          other: const UnavailableSemanticEngineBackend(),
        );
        final info = await routing.vectorsInfo(vectors);
        expect(info.present, isTrue);
        expect(info.libraryVersion, libraryVersion);
        expect((await routing.vectorsInfo(empty.path)).present, isFalse);
        // the OXV install path never reaches a keyed folder
        await expectLater(
          routing.installVectors(
            SemanticInstallRequest(
              vectorsDir: vectors,
              segmentPath: '',
              manifestJson: '{}',
              publishedManifestSha256: null,
              modelIdentityJson: '{}',
            ),
            cancel: SemanticCancelHandle(),
          ),
          throwsA(isA<Object>()),
        );
      } finally {
        empty.deleteSync(recursive: true);
      }
    },
    skip: skip,
  );

  test(
    'semantic and combined search, paging, votes, highlights, nearest',
    () async {
      final backend = RoutingSemanticBackend(
        keyed: KeyedSemanticBackend(host),
        other: const UnavailableSemanticEngineBackend(),
      );
      // nothing open: the other backend's answer (not in this build)
      expect((await backend.status()).state, SemanticBackendState.notInBuild);
      final status = await backend.open(
        SemanticOpenRequest(
          vectorsDir: vectors,
          modelPath: '',
          modelIdentityJson: '',
        ),
      );
      expect(status.state, SemanticBackendState.ready);
      expect(status.vectorsLibraryVersion, libraryVersion);

      // semantic only
      final semantic = await backend.search(
        SemanticSearchRequest(
          query: query,
          facets: const [],
          limit: 10,
          retrievalMode: SemanticRetrievalMode.semanticOnly,
        ),
        cancel: SemanticCancelHandle(),
      );
      final s = semantic.response;
      expect(s.semanticAvailable, isTrue);
      expect(s.executedMode, SemanticExecutedMode.semanticOnly);
      expect(s.results, isNotEmpty);
      expect(s.results.first.filePath, 'id:2');
      expect(s.results.first.segment, BigInt.zero);
      expect(s.results.first.snippetHtml, isNotEmpty);
      expect(s.results.first.reference, 'ref 2:0');
      expect(
        s.results.every((r) => r.source == SemanticResultSource.semantic),
        isTrue,
      );

      // combined, Otzaria's ranking, paged in one result list
      SemanticSearchRequest combined(
        int offset, {
        List<SemanticVote> votes = const [],
      }) => SemanticSearchRequest(
        query: query,
        facets: const [],
        limit: 5,
        offset: offset,
        paginationSessionId: 'list-1',
        votes: votes,
      );
      final first = (await backend.search(
        combined(0),
        cancel: SemanticCancelHandle(),
      )).response;
      expect(first.semanticAvailable, isTrue);
      expect(first.executedMode, SemanticExecutedMode.hybrid);
      expect(first.results.first.source, SemanticResultSource.both);
      expect(first.results.first.filePath, 'id:2');
      expect(first.lexicalTotalCount, greaterThanOrEqualTo(1));
      final second = (await backend.search(
        combined(5),
        cancel: SemanticCancelHandle(),
      )).response;
      final seen = {for (final r in first.results) (r.filePath, r.segment)};
      expect(
        second.results.any((r) => seen.contains((r.filePath, r.segment))),
        isFalse,
      );

      // a vote moves the lines not yet shown
      final voted = (await backend.search(
        combined(
          10,
          votes: [
            SemanticVote(
              filePath: 'id:2',
              id: first.results.first.id,
              relevant: true,
            ),
          ],
        ),
        cancel: SemanticCancelHandle(),
      )).response;
      expect(voted.sessionRestarted, isFalse);
      await backend.endResultSession('list-1');

      // a cancelled search ends as cancelled
      final cancelled = SemanticCancelHandle()..cancel();
      await expectLater(
        backend.search(combined(0), cancel: cancelled),
        throwsA(isA<Object>()),
      );

      // the passage nearest the query, one answer per target, in order
      final marks = await backend.passageHighlights(
        query,
        [
          for (final r in s.results.take(3))
            SemanticHighlightTarget(filePath: r.filePath, id: r.id),
        ],
        cancel: SemanticCancelHandle(),
      );
      expect(marks, hasLength(3));
      expect(marks.first.id, s.results.first.id);

      final near = await backend.nearest(
        SemanticNearestInput(
          points: [SemanticPoint(text: query, asPassage: false)],
          topK: 5,
          facets: const [],
          exclude: const [],
          pool: SemanticPool.best,
          maxCandidates: 50,
          rescore: false,
        ),
        cancel: SemanticCancelHandle(),
      );
      expect(near.hits, isNotEmpty);
      expect(near.vectorsLibraryVersion, libraryVersion);

      final embedded = await backend.embed(
        [query],
        asPassage: false,
        cancel: SemanticCancelHandle(),
      );
      expect(embedded.vectors.single.length, embedded.embeddingDim);
      // the test set's mock embedding reports no token counts: the call
      // reaches the engine and fails there, as a SemanticFailure
      await expectLater(
        backend.queryTokens([query]),
        throwsA(isA<SemanticFailure>()),
      );

      final coverage = await backend.coverage(
        vectors,
        cancel: SemanticCancelHandle(),
      );
      expect(coverage.booksCovered, greaterThan(0));

      await backend.disable();
      expect((await backend.status()).state, SemanticBackendState.notInBuild);
    },
    skip: skip,
  );
}
