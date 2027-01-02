// Semantic and combined search on the otzaria_search engine, for a vector
// set in the engine's own (keyed) format. Which backend serves a vectors
// folder is decided in one place, [isKeyedVectorsDir]: a keyed folder goes
// to [KeyedSemanticBackend], any other (Otzaria's OXV sets) stays on the
// app's existing backend ([createSemanticEngineBackend]).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/models/books.dart' show PdfBook;
import 'package:otzaria/search/models/search_configuration.dart'
    show SearchMode;
import 'package:otzaria/search/models/search_engine_types.dart'
    show ResultsOrder;
import 'package:otzaria/search/search_engine_gateway.dart'
    show SearchEngineRequest;
import 'package:otzaria/search/seforim/app_seforim_db.dart' show AppSeforimDb;
import 'package:otzaria/search/seforim/noted_line.dart'
    show noteBreak, notedLinesOf;
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/search/seforim/seforim_snippet.dart' show snippetHtml;
import 'package:otzaria/semantic_search/engine/embedded_text.dart'
    show kEmbeddedTextRecipe;
import 'package:otzaria/semantic_search/engine/resolved_result_list.dart';
import 'package:otzaria/semantic_search/engine/semantic_engine_backend.dart';
import 'package:otzaria/semantic_search/engine/vector_key_file.dart';
import 'package:otzaria/semantic_search/engine/vector_line_resolver.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart'
    show readSemanticChunkingIdentity;
import 'package:otzaria/semantic_search/models/semantic_plugin_types.dart';
import 'package:otzaria/semantic_search/models/semantic_search_request.dart';
import 'package:otzaria_search/async_search.dart' show SearchWorker;
import 'package:otzaria_search/async_semantic.dart';
import 'package:otzaria_search/otzaria_search.dart'
    show
        PlacedHit,
        SearchCancelToken,
        SearchCancelledException,
        SearchOptions,
        SeforimEngineException,
        linePartBreak;
import 'package:otzaria_search/semantic_search.dart';
import 'package:otzaria_search/seforim_db.dart' show SearchHit;
import 'package:path/path.dart' as p;

/// The one decision between the two semantic backends: true when [dir] holds
/// a vector set in the engine's format (`keyed`). Anything else, a missing
/// folder or an engine that cannot be loaded, is false: the app's existing
/// backend keeps it.
Future<bool> isKeyedVectorsDir(String dir) => _holdsFormat(dir, 'keyed');

/// True when [dir] holds a set of Otzaria's earlier format (`oxv`, as the
/// engine reads it): the engine does not open it, an update replaces it.
Future<bool> isPreviousFormatVectorsDir(String dir) => _holdsFormat(dir, 'oxv');

Future<bool> _holdsFormat(String dir, String format) async {
  if (dir.isEmpty || !await Directory(dir).exists()) return false;
  try {
    return await Isolate.run(
      () => SemanticEngine.vectorsFormat(dir) == format,
    );
  } catch (_) {
    return false;
  }
}

/// What the keyed backend needs from the app: the library index's worker,
/// the full-text side of a combined search, and where a line opens.
abstract interface class KeyedSemanticHost {
  /// The worker of the library index (full-text and semantic calls share it).
  Future<SearchWorker> worker();

  /// Bumped when the library index is reopened (open result lists restart).
  int get generation;

  /// The full-text side of [request] (null: semantic only).
  Future<SearchOptions?> fullText(SemanticSearchRequest request);

  /// The engine books in the order [order] shows them; empty for relevance.
  Future<List<int>> bookOrder(ResultsOrder order);

  /// The place of each book in the order [order] shows them, personal books
  /// too; null for relevance.
  Future<Map<int, int>?> bookRanks(ResultsOrder order);

  /// The library's foundational books, which relevance prefers slightly.
  Future<Set<int>> foundationalBooks();

  /// The engine books of the app's facets (null: every book). [insideBook]: see
  /// [SearchEngineRequest.insideBook].
  Future<List<int>?> booksFor(List<String> facets, {bool insideBook = false});

  /// The lines of personal and attached books the words of [request] find,
  /// each with its place among all the lines they find (0 first).
  Future<List<({int place, ShownLine line})>> personal(
    SemanticSearchRequest request, {
    SearchCancelToken? cancel,
  });

  /// The texts of these lines (absent: unknown).
  Future<Map<int, String>> texts(List<int> lineIds);

  /// The text of a line, null when it is not of the book [filePath].
  Future<String?> lineText(int lineId, {required String filePath});

  /// The live lines of these places ([resolveVectorPlaces]).
  Future<List<ResolvedPlace>> resolve(String? keyFile, List<HitPlace> places);

  /// The passage each vector stands for ([embeddedPassagesOf]).
  Future<List<String?>> passages(List<({int id, int window})> lines);

  /// The snippet of each of [texts] (by line id, all in [books]) with the
  /// words of [request] marked; absent when they are not found in it.
  Future<Map<int, String>> marked(
    SemanticSearchRequest request,
    Map<int, String> texts,
    Set<int> books,
  );

  /// The reference (heRef) of these lines.
  Future<Map<int, String>> references(List<int> lineIds);

  /// A book's title, the key the app's results carry for it, and whether its
  /// lines are named by their page.
  Future<({String title, String filePath, bool isPdf})> book(int bookId);

  /// The engine book id of a result key (null: not a library book).
  Future<int?> bookIdOf(String filePath);
}

/// [KeyedSemanticHost] over the app's open library ([SeforimBackend]).
class AppKeyedSemanticHost implements KeyedSemanticHost {
  AppKeyedSemanticHost();

  SeforimBackend get _b => SeforimBackend.instance;

  @override
  Future<SearchWorker> worker() async => (await _b.library()).$1.worker;

  @override
  int get generation => _b.generation;

  @override
  Future<SearchOptions?> fullText(SemanticSearchRequest r) async {
    if (r.retrievalMode == SemanticRetrievalMode.semanticOnly) return null;
    final ops = await _b.operations();
    return ops.smartOptions(
      SearchEngineRequest(
        query: r.query,
        facets: r.facets,
        insideBook: r.insideBook,
        searchMode: r.lexicalMode == SemanticLexicalMode.fuzzy
            ? SearchMode.fuzzy
            : SearchMode.exact,
        distance: r.effectiveFuzzyMaxDistance,
        matchNikud: r.matchNikud,
        matchTaamim: r.matchTaamim,
        order: r.order,
      ),
    );
  }

  @override
  Future<List<int>?> booksFor(
    List<String> facets, {
    bool insideBook = false,
  }) async {
    final (_, catalog) = await _b.library();
    return catalog.booksFor(
      facets,
      hidden: insideBook ? null : const HiddenLibraryStore().load(),
    );
  }

  /// כמה מהשורות שנמצאו במילים משתתפות בדירוג, כמו במנוע.
  static const _rankedLines = 10000;

  @override
  Future<List<({int place, ShownLine line})>> personal(
    SemanticSearchRequest request, {
    SearchCancelToken? cancel,
  }) async {
    final (lib, catalog) = await _b.library();
    if (catalog.byUserBookId.isEmpty) return const [];
    final options = await fullText(request);
    if (options == null) return const [];
    final scope = options.books;
    final books = [
      for (final id in scope ?? catalog.byUserBookId.keys)
        if (catalog.byUserBookId.containsKey(id)) id,
    ];
    if (books.isEmpty) return const [];

    Future<List<PlacedHit>> found(List<int>? among) async {
      final session = await lib.worker.searchStreaming(
        options..books = among,
        cancel: cancel,
      );
      try {
        await session.pull(_rankedLines);
        return await session.hits(0, _rankedLines);
      } finally {
        await session.close();
      }
    }

    var hits = await found(books);
    if (hits.isEmpty) return const [];
    // בסדר ספרים המקום נקבע לפי הספר, ולא לפי שאר מה שנמצא
    if (request.order == ResultsOrder.relevance &&
        (scope == null || scope.length > books.length)) {
      hits = await found(scope);
    }
    final placed = [
      for (final (place, hit) in hits.indexed)
        if (catalog.byUserBookId.containsKey(hit.bookId)) (place, hit),
    ];
    final sources = await lib.lineSources([
      for (final (_, hit) in placed) hit.lineId,
    ]);
    return [
      for (final (i, (place, hit)) in placed.indexed)
        if (sources[i] case final source?)
          (
            place: place,
            line: (
              book: hit.bookId,
              line: catalog.of(hit.bookId)?.book is PdfBook
                  ? source.locator
                  : source.line,
              id: hit.lineId,
            ),
          ),
    ];
  }

  @override
  Future<Map<int, String>> texts(List<int> lineIds) async {
    if (lineIds.isEmpty) return const {};
    final (lib, _) = await _b.library();
    // a line with its footnotes when the index holds them as its parts
    final texts = await lib.withNotes(
      Map.of(await lib.source.lineTexts(lineIds)),
    );
    final others = [
      for (final id in lineIds)
        if (!texts.containsKey(id)) id,
    ];
    if (others.isNotEmpty) {
      final personal = await lib.userLineTexts(others);
      for (final (i, id) in others.indexed) {
        if (personal[i] case final text?) texts[id] = text;
      }
    }
    return texts;
  }

  @override
  Future<String?> lineText(int lineId, {required String filePath}) =>
      _b.lineText(lineId, filePath: filePath);

  @override
  Future<List<int>> bookOrder(ResultsOrder order) async {
    if (order == ResultsOrder.relevance) return const [];
    final entries = [
      ...await IndexingRepository.buildBookOrder(
        await DataRepository.instance.library,
      ),
    ];
    final byGeneration = order == ResultsOrder.generation;
    entries.sort((a, b) {
      final c = byGeneration
          ? a.generationOrder.compareTo(b.generationOrder)
          : 0;
      return c != 0 ? c : a.catalogueOrder.compareTo(b.catalogueOrder);
    });
    return [
      for (final e in entries)
        if (e.filePath.startsWith('id:'))
          ?int.tryParse(e.filePath.substring(3)),
    ];
  }

  @override
  Future<Map<int, int>?> bookRanks(ResultsOrder order) async =>
      order == ResultsOrder.relevance
      ? null
      : (await _b.library()).$2.ranks(order);

  (int, Set<int>)? _foundational;

  @override
  Future<Set<int>> foundationalBooks() async {
    final (lib, _) = await _b.library();
    final db = lib.source;
    if (db is! AppSeforimDb) return const {};
    final cached = _foundational;
    if (cached != null && cached.$1 == generation) return cached.$2;
    final books = db.baseBooks();
    _foundational = (generation, books);
    return books;
  }

  (String?, int)? _scannedOf;
  final _scanned = <int, ScannedBook>{};

  @override
  Future<List<ResolvedPlace>> resolve(
    String? keyFile,
    List<HitPlace> places,
  ) async {
    final (lib, _) = await _b.library();
    final db = lib.source;
    if (db is! AppSeforimDb) {
      return List.filled(places.length, (here: null, match: null));
    }
    final of = (keyFile, generation);
    if (_scannedOf != of) {
      _scannedOf = of;
      _scanned.clear();
    }
    final found = await _resolve(db.path, keyFile, places, {
      for (final place in places) place.book: ?_scanned[place.book],
    });
    if (_scannedOf == of) _scanned.addAll(found.scanned);
    return found.places;
  }

  static Future<({List<ResolvedPlace> places, Map<int, ScannedBook> scanned})>
  _resolve(
    String database,
    String? keyFile,
    List<HitPlace> places,
    Map<int, ScannedBook> known,
  ) => Isolate.run(
    () => resolveVectorPlaces(
      database: database,
      keyFile: keyFile,
      places: places,
      known: known,
    ),
  );

  @override
  Future<List<String?>> passages(List<({int id, int window})> lines) async {
    if (lines.isEmpty) return const [];
    final (lib, _) = await _b.library();
    final db = lib.source;
    return db is AppSeforimDb
        ? embeddedPassagesOf(db.sql, lines)
        : List.filled(lines.length, null);
  }

  @override
  Future<Map<int, String>> marked(
    SemanticSearchRequest request,
    Map<int, String> texts,
    Set<int> books,
  ) async {
    final options = await fullText(request);
    if (options == null || texts.isEmpty) return const {};
    final (lib, _) = await _b.library();
    // הסימון נקבע לפי הטקסטים; צמצום הספרים חוסך חיפוש חוזר בכל הספרייה
    final session = await lib.worker.searchStreaming(
      options..books = books.toList(),
    );
    try {
      final snippets = await session.locateBatch(texts.values.toList());
      final notedLines = notedLinesOf(lib.source as AppSeforimDb, texts);
      return {
        for (final (i, MapEntry(key: id, value: text)) in texts.entries.indexed)
          if (snippets[i] case final snippet?)
            id: snippetHtml(
              SearchHit(
                hitIndex: 0,
                lineId: id,
                bookId: 0,
                bookTitle: '',
                lineIndex: 0,
                reference: '',
                text: text,
                snippet: snippet,
              ),
              notedLines[id],
            ),
      };
    } finally {
      await session.close();
    }
  }

  @override
  Future<Map<int, String>> references(List<int> lineIds) async {
    if (lineIds.isEmpty) return const {};
    final (lib, _) = await _b.library();
    final sources = await lib.lineSources(lineIds);
    final personal = {
      for (final (i, id) in lineIds.indexed) id: ?sources[i],
    };
    return {
      ...await lib.source.heRefs([
        for (final id in lineIds)
          if (!personal.containsKey(id)) id,
      ]),
      ...await (await _b.operations()).userReferences(personal),
    };
  }

  @override
  Future<({String title, String filePath, bool isPdf})> book(int bookId) async {
    final (_, catalog) = await _b.library();
    final b = catalog.of(bookId);
    return (
      title: b?.book.title ?? '',
      filePath: b?.key ?? 'id:$bookId',
      isPdf: b?.book is PdfBook,
    );
  }

  @override
  Future<int?> bookIdOf(String filePath) async {
    if (filePath.startsWith('id:')) return int.tryParse(filePath.substring(3));
    final (_, catalog) = await _b.library();
    for (final e in catalog.byId.entries) {
      if (e.value.key == filePath) return e.key;
    }
    return null;
  }
}

class _Session {
  _Session(this.session, this.generation, this.list, this.votes);
  final AsyncHybridSession session;
  final int generation;
  final ResolvedResultList list;
  final List<SemanticVote> votes;
}

/// [SemanticEngineBackend] on the engine's [AsyncSemanticEngine] and
/// [AsyncHybridSession], ranked by the two sides' places (`plainFusion`).
class KeyedSemanticBackend implements SemanticEngineBackend {
  KeyedSemanticBackend([KeyedSemanticHost? host])
    : host = host ?? AppKeyedSemanticHost();

  final KeyedSemanticHost host;

  AsyncSemanticEngine? _engine;
  SemanticOpenRequest? _opened;
  String? get _openDir => _opened?.vectorsDir;

  /// The text keys of the open set.
  String? _keyFile;
  Future<void>? _reopening;
  final Map<String, _Session> _sessions = {};

  static const _snippetChars = 400;

  @override
  bool get supportsLongLineWindows => true;

  static SemanticFailure _failure(Object e) => switch (e) {
    SemanticFailure f => f,
    SearchCancelledException() => const SemanticFailure(
      SemanticFailureKind.cancelled,
    ),
    SemanticSearchException(:final kind, :final message) => SemanticFailure(
      switch (kind) {
        'cancelled' => SemanticFailureKind.cancelled,
        'invalid' => SemanticFailureKind.invalidInput,
        'not_found' => SemanticFailureKind.artifactMissing,
        'busy' => SemanticFailureKind.vectorsBusy,
        'insufficient_space' => SemanticFailureKind.insufficientDiskSpace,
        'model_missing' => SemanticFailureKind.modelMissing,
        'onnx_runtime_unavailable' => SemanticFailureKind.onnxRuntimeUnusable,
        // the engine gives a damaged set no kind of its own, only this text
        'engine' when message.contains('Store is corrupted: ') =>
          SemanticFailureKind.artifactCorrupt,
        _ => SemanticFailureKind.internal,
      },
      message,
    ),
    _ => SemanticFailure(SemanticFailureKind.internal, '$e'),
  };

  static Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } catch (e) {
      throw _failure(e);
    }
  }

  /// A semantic cancel token tied to [cancel] (freed when [body] ends).
  static Future<T> _withSemanticToken<T>(
    SemanticCancelHandle cancel,
    Future<T> Function(SemanticCancelToken token) body,
  ) async {
    final token = SemanticCancelToken();
    final remove = cancel.onCancel(token.cancel);
    try {
      final r = await body(token);
      if (cancel.isCancelled) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      return r;
    } catch (e) {
      if (cancel.isCancelled) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      throw _failure(e);
    } finally {
      remove();
      token.dispose();
    }
  }

  Future<AsyncSemanticEngine> _open() async {
    final e = _engine;
    if (e == null) throw const SemanticFailure(SemanticFailureKind.notReady);
    return e;
  }

  @override
  Future<SemanticBackendStatus> status() async {
    final e = _engine;
    if (e == null) {
      return const SemanticBackendStatus(
        state: SemanticBackendState.notConfigured,
        rawState: 'notConfigured',
      );
    }
    try {
      final info = await e.info;
      return SemanticBackendStatus(
        state: SemanticBackendState.ready,
        rawState: 'ready',
        vectorsLibraryVersion: info.libraryVersion,
        vectorSegments: info.segments,
        needsCompaction: info.needsCompaction,
      );
    } catch (error) {
      return SemanticBackendStatus(
        state: SemanticBackendState.notConfigured,
        rawState: 'error',
        errorKind: SemanticFailureKind.internal,
        lastError: '$error',
      );
    }
  }

  @override
  Future<SemanticVectorsSummary> vectorsInfo(String vectorsDir) =>
      _guard(() async {
        final info = await AsyncSemanticEngine.vectorsInfo(
          await host.worker(),
          vectorsDir,
        );
        if (info == null) return SemanticVectorsSummary.absent;
        final identity = await _identityOf(vectorsDir, info.generation);
        return SemanticVectorsSummary(
          present: true,
          identityDigest: identity.digest,
          chunkingIdentity: identity.recipe,
          modelFamilyId: info.modelFamily,
          libraryVersion: info.libraryVersion,
          libraryReleaseTag: info.libraryReleaseTag,
          generation: info.generation,
          bytesOnDisk: info.bytesOnDisk,
          needsCompaction: info.needsCompaction,
        );
      });

  /// A keyed set is installed and updated by the engine's own update
  /// ([SemanticUpdate]), never from a downloaded OXV segment.
  @override
  Future<SemanticInstallSummary> installVectors(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  }) => Future.error(
    const SemanticFailure(
      SemanticFailureKind.artifactIncompatible,
      'a keyed vector set is updated by the engine, not from an OXV segment',
    ),
  );

  @override
  Future<void> verifyVectors(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    if (_openDir != vectorsDir) {
      throw const SemanticFailure(SemanticFailureKind.notReady);
    }
    await (await _open()).verify(cancel: t);
  });

  @override
  Future<SemanticCoverageSummary> coverage(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    final c = await AsyncSemanticEngine.coverage(
      await host.worker(),
      vectorsDir,
      cancel: t,
    );
    return SemanticCoverageSummary(
      liveKeyedLines: c.liveKeyedLines,
      coveredLines: c.coveredLines,
      booksLive: c.booksLive,
      booksCovered: c.booksCovered,
      vectorsLibraryVersion: c.vectorsLibraryVersion,
      ratio: c.ratio,
    );
  });

  @override
  Future<String?> coveredBooksStamp(String vectorsDir) async {
    try {
      return await Isolate.run(
        () => SemanticEngine.coveredBooksStamp(vectorsDir),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<SemanticCoveredBooksSummary> coveredBooks(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    final c = await AsyncSemanticEngine.coveredBooks(
      await host.worker(),
      vectorsDir,
      cancel: t,
    );
    return SemanticCoveredBooksSummary(
      filePaths: [for (final id in c.bookIds) (await host.book(id)).filePath],
      setKey: c.setKey,
      recoveredFromPrevious: c.recoveredFromPrevious,
    );
  });

  @override
  Future<SemanticBackendStatus> open(SemanticOpenRequest request) =>
      _guard(() async {
        await disable();
        final engine = await AsyncSemanticEngine.open(
          await host.worker(),
          request.vectorsDir,
          onnxRuntime: request.onnxRuntimePath,
        );
        try {
          final info = await engine.info;
          final recipe = (await _identityOf(
            request.vectorsDir,
            info.generation,
          )).recipe;
          if (recipe != kEmbeddedTextRecipe) {
            throw SemanticFailure(
              SemanticFailureKind.artifactIncompatible,
              'the text recipe $recipe is not the one this version checks',
              'chunking_identity',
            );
          }
          _keyFile = VectorKeyFile.pathIn(
            request.vectorsDir,
            info.libraryVersion,
          );
        } catch (_) {
          await engine.close();
          rethrow;
        }
        _engine = engine;
        _opened = request;
        return status();
      });

  /// עדכון של כמה גרסאות, גם מחלון אחר, מוחק את קובץ המפתחות של זו שפתוחה.
  /// `true` כש-[keyFile] נמחק, אחרי פתיחת הגרסה החדשה.
  Future<bool> _reopenedWithout(String? keyFile) async {
    if (keyFile == null || await File(keyFile).exists()) return false;
    if (_opened case final request? when _keyFile == keyFile) {
      _reopening ??= open(request).whenComplete(() => _reopening = null);
    }
    await _reopening;
    return true;
  }

  /// The identity a generation's file states: its digest, and the recipe its
  /// texts were cut and cleaned by.
  static Future<({String digest, int? recipe})> _identityOf(
    String vectorsDir,
    int generation,
  ) async {
    final folder = 'gen-${'$generation'.padLeft(6, '0')}';
    final json = await File(
      p.join(vectorsDir, folder, 'set.json'),
    ).readAsString();
    final set = jsonDecode(json) as Map<String, dynamic>;
    final model = (set['identity'] as Map)['model'] as Map;
    return (
      digest: set['identity_digest'] as String,
      recipe: readSemanticChunkingIdentity(model['chunking_identity'], json),
    );
  }

  @override
  Future<void> compactVectors(
    String vectorsDir, {
    int? liveLibraryVersion,
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    if (_openDir != vectorsDir) return;
    await Isolate.run(
      _compaction(vectorsDir, _opened!.onnxRuntimePath, t.address),
    );
    if (_openDir == vectorsDir) await _engine?.reload();
  });

  /// איחוד נמשך דקות, וה-worker עונה לבקשה אחת בכל פעם: מנוע ו-isolate משלו,
  /// כדי שהחיפושים לא יחכו לו.
  static void Function() _compaction(
    String vectorsDir,
    String? onnxRuntime,
    int cancel,
  ) => () {
    final engine = SemanticEngine.open(vectorsDir, onnxRuntime: onnxRuntime);
    try {
      engine.compact(cancel: SemanticCancelToken.borrowed(cancel));
    } finally {
      engine.close();
    }
  };

  @override
  Future<bool> retirePreviousGeneration(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    if (_openDir != vectorsDir) return false;
    final r = await (await _open()).retirePrevious(cancel: t);
    return r['retired'] == true;
  });

  @override
  Future<void> disable() async {
    await _closeSessions();
    final e = _engine;
    _engine = null;
    _opened = null;
    _keyFile = null;
    if (e != null) {
      try {
        await e.close();
      } catch (_) {}
    }
  }

  Future<void> _closeSessions() async {
    final all = [..._sessions.values];
    _sessions.clear();
    for (final s in all) {
      try {
        await s.session.close();
      } catch (_) {}
    }
  }

  @override
  Future<void> endResultSession(String id) async {
    final s = _sessions.remove(id);
    if (s != null) {
      try {
        await s.session.close();
      } catch (_) {}
    }
  }

  // -- search --

  static HybridMode _mode(SemanticRetrievalMode m) => switch (m) {
    SemanticRetrievalMode.hybrid => HybridMode.hybrid,
    SemanticRetrievalMode.semanticOnly => HybridMode.semantic,
    SemanticRetrievalMode.lexicalOnly => HybridMode.lexical,
  };

  static SemanticExecutedMode _executed(HybridMode m) => switch (m) {
    HybridMode.hybrid => SemanticExecutedMode.hybrid,
    HybridMode.semantic => SemanticExecutedMode.semanticOnly,
    HybridMode.lexical => SemanticExecutedMode.lexicalOnly,
  };

  Future<List<HybridVote>> _votes(List<SemanticVote> votes) async {
    if (votes.isEmpty) return const [];
    final ids = [for (final v in votes) v.id.toInt()];
    final texts = [
      for (final (i, v) in votes.indexed)
        await host.lineText(ids[i], filePath: v.filePath),
    ];
    final passages = await host.passages([
      for (final id in ids) (id: id, window: 0),
    ]);
    return [
      for (final (i, v) in votes.indexed)
        if (texts[i] case final text?)
          HybridVote(passages[i] ?? _plain(text), relevant: v.relevant),
    ];
  }

  static int _pageSize(SemanticSearchRequest r) => r.limit <= 0 ? 20 : r.limit;

  Future<HybridSearchRequest> _request(SemanticSearchRequest r) async =>
      HybridSearchRequest(
        fullText: await host.fullText(r),
        query: r.query,
        k: _pageSize(r),
        offset: r.offset,
        books: await host.booksFor(r.facets, insideBook: r.insideBook),
        mode: _mode(r.retrievalMode),
        grouping: switch (r.grouping) {
          SemanticGroupingMode.sameSection => HybridGrouping.sameSection,
          SemanticGroupingMode.identicalText => HybridGrouping.identicalText,
          null => HybridGrouping.none,
        },
        votes: await _votes(r.votes),
        order: r.order == ResultsOrder.relevance
            ? HybridOrder.relevance
            : HybridOrder.books,
        bookOrder: await host.bookOrder(r.order),
        plainFusion: true,
      ).withHostTexts();

  Future<List<String?>> _hostTexts(List<int> ids) async {
    final t = await host.texts(ids);
    return [for (final id in ids) t[id]];
  }

  @override
  Future<SemanticSearchOutcome> search(
    SemanticSearchRequest request, {
    required SemanticCancelHandle cancel,
    SemanticRankingConfig? ranking,
  }) => _guard(() async {
    final started = Stopwatch()..start();
    final id = request.paginationSessionId;
    final keyFile = _keyFile;
    final kept = id == null ? null : _sessions[id];
    // רשימה שנסגרה ברקע (עדכון, החלפת מודל) אינה ממשיכה את מה שהוצג
    var restarted = id != null && kept == null && request.offset > 0;
    if (kept != null &&
        (kept.generation != host.generation ||
            // סימון משנה אילו ספרים ברשימה: אין המשך לסדר ספרים שכבר הוצג
            request.order != ResultsOrder.relevance &&
                !_sameVotes(kept.votes, request))) {
      await endResultSession(id!);
      restarted = request.offset > 0;
    }
    ShownPage page;
    try {
      page = await _page(request, cancel);
    } on SemanticFailure {
      rethrow;
    } on SeforimEngineException catch (e) {
      // האינדקס או הסט התחלפו מאז העמוד הראשון: הרשימה מתחילה מחדש
      if (id == null || !e.message.contains('stale session')) rethrow;
      await endResultSession(id);
      restarted = request.offset > 0;
      page = await _page(request, cancel);
    } on FileSystemException {
      if (!await _reopenedWithout(keyFile)) rethrow;
      restarted = request.offset > 0;
      page = await _page(request, cancel);
    }
    final engine = page.engine;
    final semanticOnly =
        request.retrievalMode == SemanticRetrievalMode.semanticOnly;
    // ביטוי במירכאות נחפש לפי המילים בלבד: הצד הסמנטי לא נשאל, ולא נכשל
    final fellBack = !engine.semanticAvailable && !engine.semanticSkipped;
    final response = SemanticSearchResponse(
      results: await _results(request, page.hits),
      totalCount: page.total,
      lexicalTotalCount: engine.fullTextTotal,
      groupCount: page.groupCount,
      countsAreExact: engine.fullTextTotalExact,
      requestedMode: request.retrievalMode,
      executedMode: _executed(engine.mode),
      semanticAvailable: engine.semanticAvailable,
      fallbackReason: engine.fallbackReason,
      fallbackKind: fellBack ? SemanticFailureKind.notReady : null,
      latencyMs: BigInt.from(started.elapsedMilliseconds),
      candidateWindowTruncated:
          engine.fullTextCandidates < engine.fullTextTotal,
      truncated: engine.truncated,
      hasMore: page.hasMore,
      sessionRestarted: restarted,
      lexicalCountSkipped: semanticOnly,
    );
    if (cancel.isCancelled) {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    return SemanticSearchOutcome(
      response: response,
      fallbackKind: response.fallbackKind,
    );
  });

  /// One page of the open list of [request], opened first when it is not.
  Future<ShownPage> _page(
    SemanticSearchRequest request,
    SemanticCancelHandle cancel,
  ) async {
    final id = request.paginationSessionId;
    final kept = id == null ? null : _sessions[id];
    final token = SearchCancelToken();
    final remove = cancel.onCancel(token.cancel);
    _Session? session;
    try {
      if (kept != null && _sameVotes(kept.votes, request)) {
        session = kept;
      } else {
        // סימון חדש מדרג מחדש רק את מה שעוד לא הוצג
        session = await _newSession(
          request,
          await _request(request),
          shown: kept?.list.shownBefore(request.offset) ?? const [],
          cancel: token,
        );
        if (id != null) {
          await endResultSession(id);
          _sessions[id] = session;
        }
      }
      final pages = session.session;
      return await session.list.page(request.offset, _pageSize(request), (
        offset,
        k,
      ) async {
        final page = await pages.page(offset, k, cancel: token);
        if (cancel.isCancelled) {
          throw const SemanticFailure(SemanticFailureKind.cancelled);
        }
        return page;
      });
    } catch (_) {
      if (cancel.isCancelled) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      rethrow;
    } finally {
      remove();
      if (id == null) {
        try {
          await session?.session.close();
        } catch (_) {}
      }
    }
  }

  Future<_Session> _newSession(
    SemanticSearchRequest request,
    HybridSearchRequest hybrid, {
    List<ShownHit> shown = const [],
    required SearchCancelToken cancel,
  }) async {
    final list = await _newList(request, hybrid, shown, cancel);
    return _Session(
      await AsyncHybridSession.open(
        await host.worker(),
        hybrid,
        vectors: _vectorsOf(request),
        texts: _hostTexts,
      ),
      host.generation,
      list,
      request.votes,
    );
  }

  AsyncSemanticEngine? _vectorsOf(SemanticSearchRequest request) =>
      request.retrievalMode == SemanticRetrievalMode.lexicalOnly
      ? null
      : _engine;

  Future<ResolvedResultList> _newList(
    SemanticSearchRequest request,
    HybridSearchRequest hybrid,
    List<ShownHit> shown,
    SearchCancelToken cancel,
  ) async {
    final keyFile = _vectorsOf(request) == null ? null : _keyFile;
    return ResolvedResultList(
      resolve: (places) => host.resolve(keyFile, places),
      // בלי וקטורים המנוע מקבץ לפי אותיות השורה במסד, ואין מה לאמת
      grouping:
          keyFile == null && hybrid.grouping == HybridGrouping.identicalText
          ? HybridGrouping.sameSection
          : hybrid.grouping,
      ranks: await host.bookRanks(request.order),
      foundational: hybrid.order == HybridOrder.relevance
          ? await host.foundationalBooks()
          : const {},
      personal: await host.personal(request, cancel: cancel),
      shown: shown,
    );
  }

  /// חיפוש במילים בלבד אינו משתמש בסימונים.
  static bool _sameVotes(List<SemanticVote> a, SemanticSearchRequest request) {
    if (request.retrievalMode == SemanticRetrievalMode.lexicalOnly) return true;
    final b = request.votes;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static final _tag = RegExp(r'<[^>]*>');

  /// A line's text as the cards show it: no markup, one line.
  static String _plain(String html) => html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
      .replaceAll(_tag, '')
      .replaceAll('\n', ' ')
      .replaceAll(RegExp('[$noteBreak$linePartBreak]'), ' ');

  static String _escape(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  /// The first [_snippetChars] of [text], whole words.
  static String _clip(String text) => _excerpt(text, 0, 0);

  /// [text] around the marked [start]..[end], whole words, with an ellipsis
  /// where it was cut.
  static String _excerpt(String text, int start, int end) {
    if (text.length <= _snippetChars) return _mark(text, start, end);
    final before = math.max(0, _snippetChars - (end - start)) ~/ 3;
    var from = math.max(0, start - before);
    var to = math.min(text.length, math.max(end, from + _snippetChars));
    from = math.max(0, math.min(from, to - _snippetChars));
    if (from > 0) {
      final space = text.indexOf(' ', from);
      from = space < 0 || space >= start ? start : space + 1;
    }
    if (to < text.length) {
      final space = text.lastIndexOf(' ', to);
      if (space >= end && space > from) to = space;
    }
    return '${from > 0 ? '…' : ''}'
        '${_mark(text.substring(from, to), start - from, end - from)}'
        '${to < text.length ? '…' : ''}';
  }

  static String _mark(String text, int start, int end) => start >= end
      ? _escape(text)
      : '${_escape(text.substring(0, start))}<mark>'
            '${_escape(text.substring(start, end))}</mark>'
            '${_escape(text.substring(end))}';

  Future<List<SemanticSearchResult>> _results(
    SemanticSearchRequest request,
    List<ShownHit> hits,
  ) async {
    final refs = await host.references([
      for (final h in hits) ...[h.at.id, for (final m in h.merged) m.id],
    ]);
    final texts = await host.texts([for (final h in hits) h.at.id]);
    final byWords = [
      for (final h in hits)
        if (h.source != HybridSource.semantic) h.at,
    ];
    final marked = await host.marked(
      request,
      {for (final at in byWords) at.id: ?texts[at.id]},
      {for (final at in byWords) at.book},
    );
    final passages = await host.passages([
      for (final h in hits)
        if (h.source == HybridSource.semantic) (id: h.at.id, window: h.window),
    ]);
    var passage = 0;
    final out = <SemanticSearchResult>[];
    for (final h in hits) {
      final book = await host.book(h.at.book);
      final text = texts[h.at.id];
      final shown = h.source == HybridSource.semantic
          ? passages[passage++]
          : null;
      final snippet = marked[h.at.id];
      out.add(
        SemanticSearchResult(
          title: book.title,
          reference: refs[h.at.id] ?? '',
          snippetHtml:
              snippet ?? (text == null ? '' : _clip(shown ?? _plain(text))),
          isHighlighted: snippet != null,
          id: BigInt.from(h.at.id),
          segment: BigInt.from(h.at.line),
          isPdf: book.isPdf,
          filePath: book.filePath,
          mergedCount: h.count,
          merged: [
            for (final m in h.merged)
              MergedSibling(
                title: (await host.book(m.book)).title,
                reference: refs[m.id] ?? '',
                id: BigInt.from(m.id),
                segment: BigInt.from(m.line),
                isPdf: false,
                filePath: (await host.book(m.book)).filePath,
              ),
          ],
          lexicalScore: h.lexicalScore,
          semanticScore: h.semanticScore,
          fusedScore: h.score,
          source: switch (h.source) {
            HybridSource.both => SemanticResultSource.both,
            HybridSource.lexical => SemanticResultSource.lexical,
            HybridSource.semantic => SemanticResultSource.semantic,
          },
          needsHydration: false,
          textStatus: text == null ? TextStatus.stale : TextStatus.ok,
          matchedWindow: h.window,
        ),
      );
    }
    return out;
  }

  @override
  Future<List<SemanticPassageHighlight>> passageHighlights(
    String query,
    List<SemanticHighlightTarget> targets, {
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    final engine = await _open();
    final texts = await host.texts([for (final x in targets) x.id.toInt()]);
    final passages = await host.passages([
      for (final x in targets) (id: x.id.toInt(), window: x.window),
    ]);
    final shown = [
      for (final (i, x) in targets.indexed)
        passages[i] ?? _plain(texts[x.id.toInt()] ?? ''),
    ];
    final marks = await engine.highlights(query, shown, cancel: t);
    return [
      for (var i = 0; i < targets.length; i++)
        _marked(targets[i], shown[i], i < marks.length ? marks[i] : null),
    ];
  });

  static SemanticPassageHighlight _marked(
    SemanticHighlightTarget target,
    String text,
    SemanticHighlight? h,
  ) {
    final ok =
        h != null && h.start >= 0 && h.end <= text.length && h.start < h.end;
    final html = ok ? _excerpt(text, h.start, h.end) : _clip(text);
    return SemanticPassageHighlight(
      filePath: target.filePath,
      id: target.id,
      snippetHtml: html,
      isHighlighted: ok,
      spanScore: ok ? h.score : null,
    );
  }

  @override
  Future<SemanticNearestResponse> nearest(
    SemanticNearestInput input, {
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    final keyFile = _keyFile;
    try {
      return await _nearest(input, t);
    } on FileSystemException {
      if (!await _reopenedWithout(keyFile)) rethrow;
      return _nearest(input, t);
    }
  });

  Future<SemanticNearestResponse> _nearest(
    SemanticNearestInput input,
    SemanticCancelToken t,
  ) async {
    final engine = await _open();
    final keyFile = _keyFile;
    List<int>? books = await host.booksFor(input.facets);
    if (input.bookPaths != null) {
      final only = <int>{
        for (final p in input.bookPaths!) ?await host.bookIdOf(p),
      };
      books = books == null
          ? only.toList()
          : [
              for (final b in books)
                if (only.contains(b)) b,
            ];
    }
    final exclude = <Map<String, Object?>>[];
    for (final s in input.exclude) {
      final b = await host.bookIdOf(s.filePath);
      if (b == null) continue;
      exclude.add({
        'book_id': b,
        'from_line': s.fromSegment.toInt(),
        'to_line': s.toSegment.toInt(),
      });
    }
    final r = await engine.nearest({
      'points': [
        for (final p in input.points)
          {
            'text': ?p.text,
            'as_passage': p.asPassage,
            if (p.vector != null) 'vector': p.vector!.toList(),
          },
      ],
      'top_k': input.topK,
      'books': books,
      'exclude': exclude,
      'min_score': input.minScore,
      'pool': input.pool == SemanticPool.best ? 'Best' : 'PerPoint',
      'max_candidates': input.maxCandidates,
      'rescore': input.rescore,
    }, cancel: t);
    // המנוע החריג לפי מספרי השורות של הסט, ובמסד הן יכולות להיות אחרות
    bool isExcluded(int book, int line) => exclude.any(
      (e) =>
          e['book_id'] == book &&
          line >= (e['from_line']! as int) &&
          line <= (e['to_line']! as int),
    );
    var dropped = 0;
    Future<List<SemanticNearestHit>> hitsOf(Object? list) async {
      final raw = [for (final h in (list as List? ?? const [])) h as Map];
      if (raw.isEmpty) return const [];
      int n(Map h, String key) => (h[key] as num).toInt();
      final places = await host.resolve(keyFile, [
        for (final h in raw)
          (
            book: n(h, 'book_id'),
            line: n(h, 'line_index'),
            window: n(h, 'window'),
          ),
      ]);
      final refs = await host.references([
        for (final place in places) ?place.match?.id,
      ]);
      final hits = <SemanticNearestHit>[];
      for (final (i, h) in raw.indexed) {
        final line = places[i].match;
        if (line == null) {
          dropped++;
          continue;
        }
        if (isExcluded(n(h, 'book_id'), line.line)) continue;
        final book = await host.book(n(h, 'book_id'));
        hits.add(
          SemanticNearestHit(
            filePath: book.filePath,
            id: BigInt.from(line.id),
            title: book.title,
            reference: refs[line.id] ?? '',
            segment: BigInt.from(line.line),
            isPdf: false,
            matchedWindow: line.window,
            score: (h['score'] as num).toDouble(),
            point: n(h, 'point'),
            pointScores: Float32List.fromList([
              for (final s in (h['point_scores'] as List? ?? const []))
                (s as num?)?.toDouble() ?? double.nan,
            ]),
          ),
        );
      }
      return hits;
    }

    int n(String k) => (r[k] as num? ?? 0).toInt();
    final hits = await hitsOf(r['hits']);
    final perPoint = [
      for (final l in (r['per_point'] as List? ?? const []))
        SemanticNearestList(hits: await hitsOf(l)),
    ];
    return SemanticNearestResponse(
      hits: hits,
      perPoint: perPoint,
      generation: BigInt.from(n('generation')),
      vectorsLibraryVersion: n('vectors_library_version'),
      unresolved: n('unresolved'),
      staleDropped: dropped,
      truncated: r['truncated'] == true,
      embedMs: BigInt.from(n('embed_ms')),
      scanMs: BigInt.from(n('scan_ms')),
      resolveMs: BigInt.from(n('resolve_ms')),
      rescoreMs: BigInt.from(n('rescore_ms')),
    );
  }

  @override
  Future<SemanticQueryTokens> queryTokens(List<String> texts) =>
      _guard(() async {
        final r = await (await _open()).queryTokens(texts);
        return SemanticQueryTokens(
          counts: Uint32List.fromList([
            for (final c in r['counts'] as List) (c as num).toInt(),
          ]),
          queryMaxTokens: (r['query_max_tokens'] as num).toInt(),
          overheadTokens: (r['overhead_tokens'] as num).toInt(),
        );
      });

  @override
  Future<SemanticEmbeddingBatch> embed(
    List<String> texts, {
    required bool asPassage,
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    final engine = await _open();
    final vectors = await engine.embed(texts, asPassage: asPassage, cancel: t);
    final info = await engine.info;
    // the query cap, when the model reports token counts
    int maxTokens = 0;
    try {
      final tokens = await engine.queryTokens(const ['']);
      maxTokens = (tokens['query_max_tokens'] as num).toInt();
    } catch (_) {}
    return SemanticEmbeddingBatch(
      vectors: [for (final v in vectors) Float32List.fromList(v)],
      asPassage: asPassage,
      modelFamilyId: info.modelFamily,
      embeddingDim: info.embeddingDim,
      maxTokens: maxTokens,
      generation: BigInt.from(info.generation),
      vectorsLibraryVersion: info.libraryVersion,
    );
  });
}
