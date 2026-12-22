// seforim-engine branch: the semantic backend over the KleiKodesh engine
// (ported from the old adapter's tests). The engine and SQLite sit behind a
// fake port: the mappings, the failures, the snippet painting and the calls
// that stay on the port. The search session itself is the engine's Otzaria
// layer (tested in the engine; live in semantic_engine_live.yml).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/engine/engine_semantic_host.dart';
import 'package:otzaria/semantic_search/engine/seforim_semantic_backend.dart';
import 'package:otzaria/semantic_search/engine/semantic_engine_backend.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/repository/semantic_platform_support.dart';
import 'package:seforim_search/seforim_search.dart' as se;

class FakePainter implements SemanticSnippetPainter {
  @override
  (String, bool) paint(String lineHtml, {required bool lexical}) => (lexical ? '<b>$lineHtml</b>' : lineHtml, lexical);
}

class _NoMark implements SemanticSnippetPainter {
  @override
  (String, bool) paint(String lineHtml, {required bool lexical}) => (lineHtml, false);
}

class FakePort implements SeforimSemanticPort {
  Map<int, String> texts_ = {};
  List<int>? Function(List<String> facets) books = (_) => null;
  Object? failure;

  @override
  int generation = 1;

  @override
  Future<EngineSemanticHost> spawnHost() => throw UnsupportedError('no engine host in unit tests');

  @override
  Future<se.VectorsDirInfo> dirInfo(String dir) async {
    if (failure case final f?) throw f;
    return const se.VectorsDirInfo({
      'present': true,
      'identity_digest': 'd',
      'model_family_id': 'anchor',
      'library_version': 30,
      'library_release_tag': 'v30',
      'generation': 2,
      'segments': [
        {
          'id': 's1',
          'kind': 'base',
          'from_library_version': 0,
          'to_library_version': 30,
          'slots': 10,
          'slots_dead': 0,
          'foreign_unresolved': 0,
          'size': 1234,
        },
      ],
      'slots_live': 10,
      'slots_dead': 0,
      'bytes_on_disk': 1234,
      'needs_compaction': true,
      'recovered_from_previous': false,
      'chunking_identity': 0,
    });
  }

  final compacted = <(String, int?)>[];

  @override
  Future<void> compact(String dir, se.SearchCancelToken cancel, {int? liveLibraryVersion}) async =>
      compacted.add((dir, liveLibraryVersion));

  @override
  Future<se.VectorCoverage> coverage(String dir, se.SearchCancelToken cancel) async {
    if (failure case final f?) throw f;
    return const se.VectorCoverage(10, 4, 3, 2, 7, 0.4);
  }

  /// The window text of a line id (null: the line itself is shown).
  Map<int, String> windows = {};

  @override
  Future<List<String?>> windowTexts(List<se.PassageTarget?> targets, int chunkingIdentity) async => [
    for (final t in targets) t == null ? null : windows[int.parse(t.text.split(' ').last)],
  ];

  @override
  Future<List<int>?> booksFor(List<String> facets) async => books(facets);

  @override
  Future<Map<int, SemanticLinePlace>> places(List<(int, int)> lines) async => {
    for (final (id, book) in lines)
      id: SemanticLinePlace(title: 'book $book', reference: 'ref $id', filePath: 'id:$book', segment: id),
  };

  @override
  Future<Map<int, SemanticLineText>> texts(List<int> lineIds) async => {
    for (final id in lineIds) id: SemanticLineText(texts_[id] ?? 'line $id'),
  };

  @override
  SemanticSnippetPainter painter(String query, {required bool exact}) => FakePainter();

  @override
  Future<List<se.PassageTarget?>> passageTargets(List<SemanticHighlightTarget> targets) async => [
    for (final t in targets) t.id == BigInt.zero ? null : se.PassageTarget('line ${t.id}', window: t.window),
  ];
}

void main() {
  late FakePort port;
  late SeforimSemanticBackend backend;

  setUp(() {
    port = FakePort();
    backend = SeforimSemanticBackend(port: port);
  });

  test('the factory gives the seforim engine where semantic search is supported', () {
    expect(
      createSemanticEngineBackend(),
      isSemanticSearchPlatformSupported() ? isA<SeforimSemanticBackend>() : isA<UnavailableSemanticEngineBackend>(),
    );
  });

  test('the vector set info maps every field', () async {
    final s = await backend.vectorsInfo('v');
    expect(s.present, isTrue);
    expect(s.modelFamilyId, 'anchor');
    expect(s.libraryVersion, 30);
    expect(s.segments.single.sizeBytes, 1234);
    expect(s.segments.single.kind, 'base');
    expect(s.needsCompaction, isTrue);
    expect(SeforimSemanticBackend.mapVectorsInfo(const se.VectorsDirInfo({'present': false})), SemanticVectorsSummary.absent);
  });

  test('engine errors become the app failure kinds', () async {
    port.failure = se.SeforimEngineException('vector install [busy]: held');
    await expectLater(
      backend.vectorsInfo('v'),
      throwsA(isA<SemanticFailure>().having((f) => f.kind, 'kind', SemanticFailureKind.vectorsBusy)),
    );
    port.failure = se.SeforimEngineException('vector install [corrupt]: x');
    await expectLater(
      backend.coverage('v', cancel: SemanticCancelHandle()),
      throwsA(isA<SemanticFailure>().having((f) => f.kind, 'kind', SemanticFailureKind.artifactCorrupt)),
    );
  });

  test('a cancelled install does nothing', () async {
    await expectLater(
      backend.installVectors(
        const SemanticInstallRequest(
          vectorsDir: 'v',
          segmentPath: 's',
          manifestJson: '{}',
          publishedManifestSha256: null,
          modelIdentityJson: '{}',
        ),
        cancel: SemanticCancelHandle()..cancel(),
      ),
      throwsA(isA<SemanticFailure>().having((f) => f.kind, 'kind', SemanticFailureKind.cancelled)),
    );
  });

  group('open', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('seforim-semantic-'));
    tearDown(() async => dir.delete(recursive: true));

    test('a missing model or ONNX Runtime is named', () async {
      await expectLater(
        backend.open(SemanticOpenRequest(vectorsDir: 'v', modelPath: '${dir.path}/none.onnx', modelIdentityJson: '{}')),
        throwsA(isA<SemanticFailure>().having((f) => f.kind, 'kind', SemanticFailureKind.modelMissing)),
      );
      final model = File('${dir.path}/m.onnx')..writeAsStringSync('x');
      await expectLater(
        backend.open(
          SemanticOpenRequest(
            vectorsDir: 'v',
            modelPath: model.path,
            modelIdentityJson: '{}',
            onnxRuntimePath: '${dir.path}/none.dll',
          ),
        ),
        throwsA(isA<SemanticFailure>().having((f) => f.kind, 'kind', SemanticFailureKind.onnxRuntimeMissing)),
      );
    });
  });

  test('status: no set open = not configured; disable closes the set and the model', () async {
    final s = await backend.status();
    expect(s.state, SemanticBackendState.notConfigured);
    expect(s.errorKind, SemanticFailureKind.notConfigured);
    await backend.disable();
    expect(SeforimSemanticBackend.mapStatus(se.SemanticStatus.of(null, modelLoaded: false)).rawState, 'notConfigured');
  });

  test('ranking maps onto the engine profile; none = the engine defaults', () async {
    const config = SemanticRankingConfig(fusion: SemanticFusion.rrf, rrfK: 42, semanticThreshold: 0.3);
    final m = SeforimSemanticBackend.mapRanking(config);
    expect(m['fusion_strategy'], {'strategy': 'rrf', 'k': 42});
    expect(m['semantic_threshold'], 0.3);
    expect((m['alpha_by_query_type'] as Map)['quoted_phrase'], config.alphaQuotedPhrase);
    // the engine layer's config carries the same fields to the same profile
    expect(SeforimSemanticBackend.engineRankingOf(config).toEngineProfile(), m);
  });

  test('coverage maps the engine count of the live library', () async {
    final c = await backend.coverage('v', cancel: SemanticCancelHandle());
    expect(
      (c.liveKeyedLines, c.coveredLines, c.booksLive, c.booksCovered, c.vectorsLibraryVersion, c.ratio),
      (10, 4, 3, 2, 7, 0.4),
    );
  });

  test('compaction passes the live library version on', () async {
    await backend.compactVectors('v', liveLibraryVersion: 5, cancel: SemanticCancelHandle());
    await backend.compactVectors('v', cancel: SemanticCancelHandle());
    expect(port.compacted, [('v', 5), ('v', null)]);
  });

  test('the embedded window is shown first; the line when the window has no highlight', () async {
    // a highlighted window wins
    expect(SeforimSemanticBackend.paintShown(FakePainter(), 'line', 'window', lexical: true), ('<b>window</b>', true));
    final none = SeforimSemanticBackend.paintShown(_NoMark(), 'line', 'window', lexical: true);
    expect(none, ('line', false));
    expect(SeforimSemanticBackend.paintShown(_NoMark(), 'line', 'window', lexical: false), ('window', false));
    expect(SeforimSemanticBackend.paintShown(FakePainter(), 'line', null, lexical: true), ('<b>line</b>', true));
  });

  test('the painter escapes, marks the matched words and bounds the snippet', () {
    expect(IndexMatcherPainter.plainText('<b>a</b>&amp; b'), 'a & b');
    expect(IndexMatcherPainter.bounded('a<b'), 'a&lt;b');
    final long = List.filled(400, 'ab').join(' ');
    final b = IndexMatcherPainter.bounded(long);
    expect(b.endsWith('…'), isTrue);
    expect(b.length, kSemanticSnippetBudget + 1);
    final (html, marked) = IndexMatcherPainter(null).paint('x', lexical: true);
    expect((html, marked), ('x', false));
  });

  test('footnote lines go down the library path, user lines the user index', () {
    expect(SeforimLibraryPort.isUserLineId((1 << 51) + 4), isTrue);
    expect(SeforimLibraryPort.isUserLineId((1 << 52) + (5 << 16)), isFalse);
    expect(SeforimLibraryPort.isUserLineId(7), isFalse);
  });

}
