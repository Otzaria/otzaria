// The keyed (engine-format) semantic path against the engine's own test
// vector set (dev/semantic-test-library in Otzaria/SeforimSearchEngine: mock
// embedding, a native library built with `--features semantic-test,faiss`).
// Needs SEFORIM_SEMANTIC_TEST_LIBRARY (the fixture's printed JSON) and
// SEFORIM_SEARCH_NATIVE; skipped without (flutter_tests.yml's
// "Keyed semantic search" job sets both). The fixture's texts are read from
// books 2 and 3 only.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/library_mirror_http_client.dart';
import 'package:otzaria/search/models/search_engine_types.dart'
    show ResultsOrder;
import 'package:otzaria/search/seforim/app_sql_connection.dart';
import 'package:otzaria/semantic_search/engine/keyed_semantic_backend.dart';
import 'package:otzaria/semantic_search/engine/keyed_vectors_updater.dart';
import 'package:otzaria/semantic_search/engine/resolved_result_list.dart';
import 'package:otzaria/semantic_search/engine/semantic_engine_backend.dart';
import 'package:otzaria/semantic_search/engine/vector_key_file.dart';
import 'package:otzaria/semantic_search/engine/vector_line_resolver.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_plugin_types.dart';
import 'package:otzaria/semantic_search/models/semantic_search_request.dart';
import 'package:otzaria_search/otzaria_search.dart' hide ResultsOrder;
import 'package:otzaria_search/seforim_db.dart' show SeforimSqlDb;
import 'package:otzaria_search/semantic_search.dart' show SemanticUpdateOutcome;
import 'package:path/path.dart' as p;

import 'vector_set_fixture.dart';

/// Runs in the download isolate, over the fixture's drive.
Future<SemanticUpdateOutcome> _overFixtureDrive(
  KeyedVectorsRequest request,
) async {
  final fixture = jsonDecode(
    File(
      Platform.environment['SEFORIM_SEMANTIC_TEST_LIBRARY']!,
    ).readAsStringSync(),
  ) as Map;
  final drive = await _FixtureDrive.open(fixture['mirror_dir'] as String);
  return runKeyedVectorsUpdate(
    KeyedVectorsRequest(
      vectorsDir: request.vectorsDir,
      libraryVersion: request.libraryVersion,
      catalogue: request.catalogue,
      client: drive,
      fromDrive: true,
      cancel: request.cancel,
      onProgress: request.onProgress,
    ),
  );
}

class _Host implements KeyedSemanticHost {
  _Host(
    this._worker,
    this.lines,
    this.word,
    this.database, {
    this.foundational = const {},
  });

  final SearchWorker _worker;

  /// line id -> (book, line index, text)
  final Map<int, (int, int, String)> lines;
  final String word;
  final Set<int> foundational;

  /// The library the results are checked against.
  String database;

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
  Future<List<int>?> booksFor(
    List<String> facets, {
    bool insideBook = false,
  }) async => [2, 3];

  @override
  Future<Map<int, String>> texts(List<int> lineIds) async => {
    for (final id in lineIds)
      if (lines[id] case final l?) id: l.$3,
  };

  @override
  Future<String?> lineText(int lineId, {required String filePath}) async =>
      switch (lines[lineId]) {
        (final book, _, final text) when 'id:$book' == filePath => text,
        _ => null,
      };

  @override
  Future<List<ResolvedPlace>> resolve(
    String? keyFile,
    List<HitPlace> places,
  ) async => resolveVectorPlaces(
    database: database,
    keyFile: keyFile,
    places: places,
  ).places;

  @override
  Future<List<String?>> passages(List<({int id, int window})> lines) async {
    final db = SeforimSqlDb(database, openAppSeforimConnection);
    try {
      return embeddedPassagesOf(db, lines);
    } finally {
      db.close();
    }
  }

  @override
  Future<Map<int, String>> marked(
    SemanticSearchRequest request,
    Map<int, String> texts,
    Set<int> books,
  ) async => {
    for (final MapEntry(key: id, value: text) in texts.entries)
      if (text.contains(word)) id: text.replaceAll(word, '<mark>$word</mark>'),
  };

  @override
  Future<List<({int place, ShownLine line})>> personal(
    SemanticSearchRequest request, {
    SearchCancelToken? cancel,
  }) async => const [];

  @override
  Future<List<int>> bookOrder(ResultsOrder order) async =>
      order == ResultsOrder.relevance ? const [] : const [3, 2];

  @override
  Future<Map<int, int>?> bookRanks(ResultsOrder order) async =>
      order == ResultsOrder.relevance ? null : const {3: 0, 2: 1};

  @override
  Future<Set<int>> foundationalBooks() async => foundational;

  @override
  Future<Map<int, String>> references(List<int> lineIds) async => {
    for (final id in lineIds)
      if (lines[id] case final l?) id: 'ref ${l.$1}:${l.$2}',
  };

  @override
  Future<({String title, String filePath, bool isPdf})> book(
    int bookId,
  ) async => (title: 'book $bookId', filePath: 'id:$bookId', isPdf: false);

  @override
  Future<int?> bookIdOf(String filePath) async =>
      int.tryParse(filePath.replaceFirst('id:', ''));
}

Map<int, List<TestLine>> booksOf(Map<int, (int, int, String)> lines) {
  final books = <int, List<TestLine>>{};
  for (final (book, _, text) in lines.values) {
    (books[book] ??= []).add(line(text));
  }
  return books;
}

/// The engine's fixture publishes the vectors under [_repository].
class _FixtureDrive extends http.BaseClient {
  _FixtureDrive(this._drive, this._repository);

  static Future<_FixtureDrive> open(String mirrorDir) async {
    final mirror = await LibraryMirror.open(mirrorDir);
    final index = jsonDecode(
      await File(p.join(mirrorDir, LibraryMirror.indexFileName)).readAsString(),
    ) as Map;
    return _FixtureDrive(
      LibraryMirrorHttpClient(mirror),
      (index['repositories'] as Map).keys.single as String,
    );
  }

  final http.Client _drive;
  final String _repository;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => _drive.send(
    http.Request(
        request.method,
        Uri.parse(
          '${request.url}'.replaceFirst(
            'Otzaria/SeforimLibrary',
            _repository,
          ),
        ),
      )
      ..followRedirects = request.followRedirects
      ..headers.addAll(request.headers),
  );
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
  late String query, library;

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
      final id = book * 1000 + line;
      lines[id] = (book, line, text);
      w.add(
        LineDocument(
          lineId: id,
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
    library = p.join(dir.path, 'seforim.db');
    writeLibrary(library, booksOf(lines));
    host = _Host(worker, lines, query.split(' ')[1], library);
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

  test('a damaged set is told from one that cannot be read', () async {
    final copy = Directory(p.join(dir.path, 'damaged'));
    await Process.run('cp', ['-R', vectors, copy.path]);
    final index = copy
        .listSync(recursive: true)
        .whereType<File>()
        .firstWhere((file) => file.path.endsWith('.faiss'));
    Future<void> open() => KeyedSemanticBackend(host).open(
      SemanticOpenRequest(
        vectorsDir: copy.path,
        modelPath: '',
        modelIdentityJson: '',
      ),
    );
    Matcher failsWith(SemanticFailureKind kind) =>
        throwsA(isA<SemanticFailure>().having((f) => f.kind, 'kind', kind));

    await Process.run('chmod', ['000', index.path]);
    await expectLater(open(), failsWith(SemanticFailureKind.internal));
    await Process.run('chmod', ['600', index.path]);
    index.writeAsBytesSync(index.readAsBytesSync().sublist(0, 100));
    await expectLater(open(), failsWith(SemanticFailureKind.artifactCorrupt));
  }, skip: Platform.isWindows ? 'uses chmod' : skip);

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
      expect(s.lexicalCountSkipped, isTrue);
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
      expect(first.results.first.isHighlighted, isTrue);
      expect(first.results.first.snippetHtml, contains('<mark>'));
      expect(first.lexicalCountSkipped, isFalse);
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

  test(
    'a quoted phrase is not a failure of the semantic side',
    () async {
      final backend = KeyedSemanticBackend(host);
      await backend.open(
        SemanticOpenRequest(
          vectorsDir: vectors,
          modelPath: '',
          modelIdentityJson: '',
        ),
      );
      Future<SemanticSearchOutcome> search(String query) => backend.search(
        SemanticSearchRequest(
          query: query,
          facets: const [],
          limit: 10,
          retrievalMode: SemanticRetrievalMode.hybrid,
        ),
        cancel: SemanticCancelHandle(),
      );
      try {
        final asked = (await search(query)).response;
        expect(asked.semanticAvailable, isTrue);
        final quoted = await search('"$query"');
        expect(quoted.response.semanticAvailable, isFalse);
        expect(quoted.response.results, isNotEmpty);
        expect(quoted.response.fallbackKind, isNull);
        expect(quoted.fallbackKind, isNull);
      } finally {
        await backend.disable();
      }
    },
    skip: skip,
  );

  test(
    'a result never shows another line of a library that changed',
    () async {
      final books = booksOf(host.lines);
      final changed = p.join(dir.path, 'changed.db');
      final replaced = books[2]![1].text;
      final now = {
        3: books[3]!,
        2: [
          line('שורה חדשה שנוספה בראש הספר והזיזה את כל שורותיו'),
          books[2]![0],
          line('שורה אחרת לגמרי שנכתבה במקום השורה השנייה בספר'),
        ],
      };
      writeLibrary(changed, now);
      final lines = {
        for (final MapEntry(key: book, value: texts) in now.entries)
          for (final (i, line) in texts.indexed)
            book * 1000 + i: (book, i, line.text),
      };
      final backend = KeyedSemanticBackend(
        _Host(worker, lines, host.word, changed),
      );
      await backend.open(
        SemanticOpenRequest(
          vectorsDir: vectors,
          modelPath: '',
          modelIdentityJson: '',
        ),
      );
      try {
        final found = (await backend.search(
          SemanticSearchRequest(
            query: query,
            facets: const [],
            limit: 50,
            retrievalMode: SemanticRetrievalMode.semanticOnly,
          ),
          cancel: SemanticCancelHandle(),
        )).response.results;
        final first = found.firstWhere((r) => r.filePath == 'id:2');
        expect((first.id, first.segment), (BigInt.from(2001), BigInt.one));
        // the inserted and the replaced line have no vector of their own
        expect(found.map((r) => r.id), isNot(contains(BigInt.from(2000))));
        expect(found.map((r) => r.id), isNot(contains(BigInt.from(2002))));
        expect(found.any((r) => r.snippetHtml.contains(replaced)), isFalse);
      } finally {
        await backend.disable();
      }
    },
    skip: skip,
  );

  test('a merge of the set does not hold the searches', () async {
    final copy = Directory(p.join(dir.path, 'merged'));
    await Process.run('cp', ['-R', vectors, copy.path]);
    final backend = KeyedSemanticBackend(host);
    await backend.open(
      SemanticOpenRequest(
        vectorsDir: copy.path,
        modelPath: '',
        modelIdentityJson: '',
      ),
    );
    Future<SemanticSearchOutcome> search() => backend.search(
      SemanticSearchRequest(query: query, facets: const [], limit: 5),
      cancel: SemanticCancelHandle(),
    );
    // the merge waits at the set's file, now a pipe, until it is written
    final set = copy
        .listSync(recursive: true)
        .whereType<File>()
        .firstWhere((file) => p.basename(file.path) == 'set.json');
    final saved = set.readAsBytesSync();
    set.deleteSync();
    await Process.run('mkfifo', [set.path]);
    final merge = backend.compactVectors(
      copy.path,
      cancel: SemanticCancelHandle(),
    );
    unawaited(merge.catchError((Object _) {}));
    try {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final found = await search().timeout(const Duration(seconds: 10));
      expect(found.response.results, isNotEmpty);
    } finally {
      final pipe = File(set.path).renameSync('${set.path}.pipe');
      set.writeAsBytesSync(saved);
      await pipe.writeAsBytes(saved);
    }
    await merge.catchError((Object _) {});
    expect((await search()).response.results, isNotEmpty);
    await backend.compactVectors(copy.path, cancel: SemanticCancelHandle());
    expect((await search()).response.semanticAvailable, isTrue);
    await backend.disable();
  }, skip: Platform.isWindows ? 'uses mkfifo' : skip);

  test('the books order follows the library, not the book ids', () async {
    // book 2 holds the query's text, and only book 3 holds this word
    final backend = KeyedSemanticBackend(
      _Host(worker, host.lines, 'חלון', host.database),
    );
    await backend.open(
      SemanticOpenRequest(
        vectorsDir: vectors,
        modelPath: '',
        modelIdentityJson: '',
      ),
    );
    try {
      final found = (await backend.search(
        SemanticSearchRequest(
          query: query,
          facets: const [],
          limit: 50,
          order: ResultsOrder.catalogue,
        ),
        cancel: SemanticCancelHandle(),
      )).response.results;
      final books = [for (final r in found) r.filePath];
      expect(books.toSet(), {'id:3', 'id:2'});
      expect(books.lastIndexOf('id:3'), lessThan(books.indexOf('id:2')));
    } finally {
      await backend.disable();
    }
  }, skip: skip);

  group('a mark and then "more results"', () {
    late KeyedSemanticBackend backend;
    // the lines found by one mark and by the other are different
    const before = 3003, after = 3150;

    setUp(() async {
      if (skip != null) return;
      backend = KeyedSemanticBackend(
        _Host(
          worker,
          host.lines,
          host.word,
          host.database,
          foundational: const {3},
        ),
      );
      await backend.open(
        SemanticOpenRequest(
          vectorsDir: vectors,
          modelPath: '',
          modelIdentityJson: '',
        ),
      );
    });
    tearDown(() async {
      if (skip == null) await backend.disable();
    });

    Future<SemanticSearchResponse> page(
      String id,
      int offset,
      int limit, {
      required int marked,
      ResultsOrder order = ResultsOrder.relevance,
    }) async => (await backend.search(
      SemanticSearchRequest(
        query: query,
        facets: const [],
        limit: limit,
        offset: offset,
        order: order,
        paginationSessionId: id,
        votes: [
          SemanticVote(
            filePath: 'id:3',
            id: BigInt.from(marked),
            relevant: true,
          ),
        ],
      ),
      cancel: SemanticCancelHandle(),
    )).response;

    test('only the results not shown are ranked again', () async {
      List<int> lines(SemanticSearchResponse r) => [
        for (final result in r.results) result.id.toInt(),
      ];
      final first = lines(await page('first', 0, 10, marked: before));
      final other = lines(await page('other', 0, 10, marked: after));

      final shown = lines(await page('list', 0, 5, marked: before));
      expect(shown, first.take(5));
      final unshown = [
        for (final line in other)
          if (!shown.contains(line)) line,
      ];
      var next = await page('list', 5, 5, marked: after);
      expect(next.sessionRestarted, isFalse);
      expect(lines(next), unshown.take(5));
      expect(lines(next), isNot(first.skip(5)));

      shown.addAll(lines(next));
      while (next.hasMore) {
        next = await page('list', shown.length, 5, marked: after);
        shown.addAll(lines(next));
      }
      expect(shown.toSet(), hasLength(shown.length));
      expect(shown.length, greaterThan(50));
    }, skip: skip);

    test('a list by books starts over', () async {
      Future<bool> restarted(int offset, int marked) async => (await page(
        'list',
        offset,
        5,
        marked: marked,
        order: ResultsOrder.catalogue,
      )).sessionRestarted;
      expect(await restarted(0, before), isFalse);
      expect(await restarted(5, before), isFalse);
      expect(await restarted(5, after), isTrue);
    }, skip: skip);
  });

  group('the app\'s updater over a drive', () {
    late Directory target;
    late http.Client drive;
    late String catalogue;

    setUp(() async {
      if (skip != null) return;
      final fixture = jsonDecode(File(fixturePath!).readAsStringSync()) as Map;
      target = Directory(p.join(dir.path, 'updated'))..createSync();
      drive = await _FixtureDrive.open(fixture['mirror_dir'] as String);
      catalogue = (await drive.get(
        Uri.parse(fixture['catalog_url'] as String),
      )).body;
    });
    tearDown(() {
      if (skip == null) target.deleteSync(recursive: true);
    });

    KeyedVectorsRequest request(
      int version, {
      bool checkOnly = false,
      SemanticCancelHandle? cancel,
      void Function(String phase)? onPhase,
    }) => KeyedVectorsRequest(
      vectorsDir: target.path,
      libraryVersion: version,
      catalogue: catalogue,
      client: drive,
      fromDrive: true,
      checkOnly: checkOnly,
      cancel: cancel ?? SemanticCancelHandle(),
      onProgress: (progress) => onPhase?.call(progress.phase),
    );

    test('installs a first set, then updates it', () async {
      final offered = await runKeyedVectorsUpdate(
        request(libraryVersion, checkOnly: true),
      );
      expect(offered.updated, isFalse);
      expect(offered.plan?.releases, isNotEmpty);
      expect(await isKeyedVectorsDir(target.path), isFalse);

      expect(
        (await runKeyedVectorsUpdate(request(libraryVersion))).updated,
        isTrue,
      );
      final backend = KeyedSemanticBackend(host);
      final installed = await backend.vectorsInfo(target.path);
      expect(installed.libraryVersion, libraryVersion);
      expect(installed.identityDigest, isNotEmpty);

      await runKeyedVectorsUpdate(request(libraryVersion + 1));
      expect(
        (await backend.vectorsInfo(target.path)).libraryVersion,
        libraryVersion + 1,
      );
    }, skip: skip);

    test('a set updated under an open one is opened by the search', () async {
      await runKeyedVectorsUpdate(request(libraryVersion));
      final backend = KeyedSemanticBackend(host);
      Future<SemanticBackendStatus> open() => backend.open(
        SemanticOpenRequest(
          vectorsDir: target.path,
          modelPath: '',
          modelIdentityJson: '',
        ),
      );
      Future<SemanticSearchResponse> page(int offset) async =>
          (await backend.search(
            SemanticSearchRequest(
              query: query,
              facets: const [],
              limit: 5,
              offset: offset,
              retrievalMode: SemanticRetrievalMode.semanticOnly,
              paginationSessionId: 'list',
            ),
            cancel: SemanticCancelHandle(),
          )).response;
      Future<SemanticNearestResponse> nearest() => backend.nearest(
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
      final keys = File(VectorKeyFile.pathIn(target.path, libraryVersion));
      expect(keys.existsSync(), isTrue);
      await open();
      expect((await page(0)).hasMore, isTrue);
      expect((await nearest()).vectorsLibraryVersion, libraryVersion);

      await runKeyedVectorsUpdate(request(libraryVersion + 1));
      // the update after that one removes them
      keys.deleteSync();
      final next = await page(5);
      expect(next.semanticAvailable, isTrue);
      expect(next.results, isNotEmpty);
      expect(next.sessionRestarted, isTrue);
      expect((await nearest()).vectorsLibraryVersion, libraryVersion + 1);

      // a file missing from the live version is an error, and not retried on
      final live = File(VectorKeyFile.pathIn(target.path, libraryVersion + 1));
      live.renameSync('${live.path}.away');
      await expectLater(nearest(), throwsA(isA<SemanticFailure>()));
      File('${live.path}.away').renameSync(live.path);
      await backend.disable();
    }, skip: skip);

    test('a cancelled install leaves no set, and goes on later', () async {
      final cancel = SemanticCancelHandle();
      await expectLater(
        runKeyedVectorsUpdate(
          request(
            libraryVersion,
            cancel: cancel,
            onPhase: (phase) {
              if (phase == 'download') cancel.cancel();
            },
          ),
        ),
        throwsA(
          isA<SemanticFailure>().having(
            (f) => f.kind,
            'kind',
            SemanticFailureKind.cancelled,
          ),
        ),
      );
      expect(await isKeyedVectorsDir(target.path), isFalse);
      expect(
        (await runKeyedVectorsUpdate(request(libraryVersion))).updated,
        isTrue,
      );
    }, skip: skip);

    test('the download isolate installs, and stops on a cancel', () async {
      Future<SemanticUpdateOutcome> update(KeyedVectorsRequest request) =>
          runInDownloadIsolate(request, update: _overFixtureDrive);
      final cancel = SemanticCancelHandle();
      await expectLater(
        update(
          request(
            libraryVersion,
            cancel: cancel,
            onPhase: (phase) {
              if (phase == 'download') cancel.cancel();
            },
          ),
        ),
        throwsA(isA<SemanticFailure>()),
      );
      expect(await isKeyedVectorsDir(target.path), isFalse);
      expect((await update(request(libraryVersion))).updated, isTrue);
      expect(await isKeyedVectorsDir(target.path), isTrue);
    }, skip: skip);
  });
}
