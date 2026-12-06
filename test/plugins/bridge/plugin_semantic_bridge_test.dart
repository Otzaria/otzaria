import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/bridge/plugin_semantic_bridge.dart';
import 'package:otzaria/plugins/bridge/plugin_semantic_api.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search_feedback/search_feedback_api.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';
import 'package:otzaria/semantic_search/models/semantic_model_release.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart' as engine;

import '../../semantic_search/semantic_test_support.dart';

final _berakhot = TextBook(id: 7, title: 'ברכות');
final _byPath = {BookIdentity.indexedFilePath(_berakhot): _berakhot};

engine.SemanticNearestHit _hit(int segment) => engine.SemanticNearestHit(
  filePath: BookIdentity.indexedFilePath(_berakhot),
  id: BigInt.from(segment),
  title: 'ברכות',
  reference: 'ברכות ב.',
  segment: BigInt.from(segment),
  isPdf: false,
  matchedWindow: 0,
  score: 0.5,
  point: 0,
  pointScores: Float32List(0),
);

String _streamId(int id) => 'semantic_0123456789abcdef0123456789abcdef_$id';

Matcher _rpcError(String code) => throwsA(
  predicate((Object? error) => '$error'.contains(code), 'error with $code'),
);

class _ObservedBackend extends FakeBackend {
  final nearestStarted = Completer<void>();

  @override
  Future<engine.SemanticNearestResponse> nearest(
    engine.SemanticNearestInput input, {
    required SemanticCancelHandle cancel,
  }) {
    // The fake records the input before waiting for searchGate.
    final response = super.nearest(input, cancel: cancel);
    if (!nearestStarted.isCompleted) nearestStarted.complete();
    return response;
  }
}

class _StatusPausingBackend extends _ObservedBackend {
  int? pauseAt;
  int statusCalls = 0;
  final statusStarted = Completer<void>();
  final resumeStatus = Completer<void>();

  @override
  Future<SemanticBackendStatus> status() async {
    final snapshot = await super.status();
    if (++statusCalls == pauseAt) {
      statusStarted.complete();
      await resumeStatus.future;
    }
    return snapshot;
  }
}

void main() {
  late Directory root;
  late _ObservedBackend backend;
  late FakeConsentStore consent;
  late SemanticSearchRepository repository;
  late int indexGeneration;
  late bool catalogIsCurrent;
  late Set<void Function()> revocationListeners;
  late List<Map<String, dynamic>> events;

  PluginSemanticBridge bridge({Future<void>? bookGate}) => PluginSemanticBridge(
    books: (checkActive) async {
      await bookGate;
      checkActive();
      return (
        find: (Map<String, dynamic> _) => _berakhot,
        byIndexedPath: _byPath,
        officialPaths: _byPath.keys.toList(),
        isCurrent: () => catalogIsCurrent,
      );
    },
    onPermissionRevoked: (cancel) {
      revocationListeners.add(cancel);
      return () => revocationListeners.remove(cancel);
    },
    repository: () => repository,
  );

  Future<void> sink(String topic, Map<String, dynamic> payload) async {
    expect(topic, PluginSemanticBridge.streamEvent);
    events.add(payload);
  }

  Future<dynamic> nearest(
    PluginSemanticBridge bridge,
    String streamId, [
    Future<void> Function(String, Map<String, dynamic>)? deliver,
  ]) => bridge.handle('nearest', {
    '__streamId': streamId,
    'from': [
      {'text': 'אמר רבא'},
    ],
  }, eventSink: deliver ?? sink);

  Future<dynamic> embed(
    PluginSemanticBridge plugin, {
    bool asPassage = false,
  }) => plugin.handle('embed', {
    'texts': ['אמר רבא', 'אמר אביי'],
    'as': asPassage ? 'passage' : 'query',
  }, eventSink: null);

  List<String?> chunkTypes(String streamId) => [
    for (final event in events)
      if (event['streamId'] == streamId)
        (event['chunk'] as Map)['type'] as String?,
  ];

  setUp(() async {
    root = Directory.systemTemp.createTempSync('plugin_semantic_');
    installModelFiles(root);
    backend = _ObservedBackend()..vectors = installedV30;
    consent = FakeConsentStore();
    indexGeneration = 0;
    catalogIsCurrent = true;
    revocationListeners = {};
    repository = buildRepository(
      root: root,
      backend: backend,
      consent: consent,
      indexStamp: () async => '$indexGeneration',
    );
    events = [];
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('embed מחזיר אצווה מסודרת בתפקיד query כברירת מחדל', () async {
    final result = await bridge().handle('embed', {
      'texts': ['  אמר רבא  ', 'אמר אביי'],
    }, eventSink: null) as Map;
    expect(result['as'], 'query');
    expect(result['modelFamilyId'], kTestModelFamilyId);
    expect(result['dim'], 256);
    expect(result['vectors'], hasLength(2));
    expect(result['generation'], 0);
    expect(result['vectorsLibraryVersion'], 30);
    expect(backend.embedRequests.single.texts, ['  אמר רבא  ', 'אמר אביי']);
    expect(backend.embedRequests.single.asPassage, isFalse);
    final vectors = (result['vectors'] as List).cast<String>();
    expect(PluginSemanticApi.decodeVector(vectors[0], 'first')[0], 1);
    expect(PluginSemanticApi.decodeVector(vectors[1], 'second')[1], 1);
  });

  test('embed מסרב לתפקיד שאינו query או passage', () async {
    await expectLater(
      bridge().handle('embed', {
        'texts': ['אמר רבא'],
        'as': 'other',
      }, eventSink: null),
      _rpcError('error.invalid_params'),
    );
  });

  test('embed אינו מפעיל קידוד בלי הסכמה', () async {
    consent.set(SearchFeedbackConsent.declined);
    await pumpEventQueue();
    await expectLater(
      bridge().handle('embed', {
        'texts': ['אמר רבא'],
      }, eventSink: null),
      _rpcError('error.unavailable'),
    );
    expect(backend.embedRequests, isEmpty);
  });

  test('embed אינו מפעיל encoder כשאין תמיכה במנוע הסמנטי', () async {
    backend.statusValue = SemanticBackendStatus.notInBuild;
    await expectLater(embed(bridge()), _rpcError('error.unavailable'));
    expect(backend.embedRequests, isEmpty);
  });

  test('embed passage שומר תפקיד וסדר ללא קריאת תוכן הספרייה', () async {
    final neverResolveBooks = Completer<void>();
    final result = await embed(
      bridge(bookGate: neverResolveBooks.future),
      asPassage: true,
    ) as Map;
    expect(result['as'], 'passage');
    expect(result['maxTokens'], 512);
    expect(backend.embedRequests.single.asPassage, isTrue);
    expect(backend.embedRequests.single.texts, ['אמר רבא', 'אמר אביי']);
    expect(events, isEmpty);
  });

  test('embed passage חסר נדחה בלי הורדה ובלי הפעלת encoder', () async {
    final downloads = FakeDownloads();
    repository = buildRepository(
      root: root,
      backend: backend,
      consent: consent,
      download: downloads.call,
      modelReleases: kSemanticModelReleases,
    );
    await expectLater(
      embed(bridge(), asPassage: true),
      _rpcError('error.unavailable'),
    );
    expect(downloads.urls, isEmpty);
    expect(backend.embedRequests, isEmpty);
  });

  for (final nextAction in ['embed', 'nearest']) {
    test('embed פעיל דוחה $nextAction נוסף של אותו דף', () async {
      final plugin = bridge();
      backend.embedGate = Completer<void>();
      final pending = embed(plugin);
      await waitFor(() => backend.embedRequests.isNotEmpty);
      expect(backend.embedRequests, hasLength(1));
      await expectLater(
        nextAction == 'embed' ? embed(plugin) : nearest(plugin, _streamId(1)),
        _rpcError('error.preempted'),
      );
      expect(backend.embedRequests, hasLength(1));
      expect(backend.nearestInputs, isEmpty);
      backend.embedGate!.complete();
      expect(await pending, containsPair('as', 'query'));
      await embed(plugin);
      expect(backend.embedRequests, hasLength(2));
    });
  }

  test('nearest פעיל דוחה embed באותו דף', () async {
    final plugin = bridge();
    backend.searchGate = Completer<void>();
    final scan = nearest(plugin, _streamId(1));
    await waitFor(() => backend.nearestInputs.isNotEmpty);
    expect(backend.nearestInputs, hasLength(1));
    await expectLater(embed(plugin), _rpcError('error.preempted'));
    expect(backend.embedRequests, isEmpty);
    backend.searchGate!.complete();
    expect(await scan, containsPair('completed', true));
  });

  test('דף חדש יכול לקודד כשהאצווה שבוטלה עדיין מתנקזת', () async {
    final plugin = bridge();
    final oldGate = Completer<void>();
    final newGate = Completer<void>();
    addTearDown(() {
      if (!oldGate.isCompleted) oldGate.complete();
      if (!newGate.isCompleted) newGate.complete();
    });
    backend.embedGate = oldGate;
    final oldResult = expectLater(
      embed(plugin),
      _rpcError('error.unavailable'),
    );
    await waitFor(() => backend.embedRequests.length == 1);

    plugin.release();
    plugin.release();
    await oldResult;
    backend.embedGate = newGate;
    final newResult = expectLater(
      embed(plugin),
      completion(containsPair('as', 'query')),
    );
    await Future.any<void>([
      waitFor(() => backend.embedRequests.length == 2),
      newResult,
    ]);

    oldGate.complete();
    await pumpEventQueue();
    await expectLater(
      nearest(plugin, _streamId(1)),
      _rpcError('error.preempted'),
    );
    newGate.complete();
    await newResult;
    expect(backend.embedHandles.last.isCancelled, isFalse);
    expect((await nearest(plugin, _streamId(2)) as Map)['completed'], isTrue);
  });

  for (final reason in ['page', 'permission', 'consent', 'library']) {
    test('embed אינו מחזיר אצווה אחרי ביטול $reason', () async {
      final plugin = bridge();
      backend.embedGate = Completer<void>();
      final pending = expectLater(
        embed(plugin),
        _rpcError(
          reason == 'permission'
              ? 'error.permission_denied'
              : 'error.unavailable',
        ),
      );
      await waitFor(() => backend.embedRequests.isNotEmpty);
      expect(backend.embedRequests, hasLength(1));
      switch (reason) {
        case 'page':
          plugin.release();
        case 'permission':
          for (final cancel in revocationListeners.toList()) {
            cancel();
          }
        case 'consent':
          consent.set(SearchFeedbackConsent.declined);
        case 'library':
          await repository.releaseForLibraryMove();
      }
      await pending;
      expect(backend.embedHandles.single.isCancelled, isTrue);
      backend.embedGate!.complete();
      await pumpEventQueue();
      expect(revocationListeners, isEmpty);
      expect(events, isEmpty);
    });
  }

  test('החלפת מודל מבטלת את האצווה לפני שהמקודד חוזר', () async {
    repository = buildRepository(
      root: root,
      backend: backend,
      consent: consent,
      modelReleases: {
        ...testModelReleases,
        SemanticQuantization.fp32: testModelReleases[SemanticQuantization.int8],
      },
    );
    backend.embedGate = Completer<void>();
    addTearDown(() {
      if (!backend.embedGate!.isCompleted) backend.embedGate!.complete();
    });
    final pending = expectLater(
      embed(bridge()),
      _rpcError('error.unavailable'),
    );
    await waitFor(() => backend.embedRequests.isNotEmpty);
    expect(backend.embedRequests, hasLength(1));
    await repository.setQuantization(SemanticQuantization.fp32);
    expect(repository.quantization, SemanticQuantization.fp32);
    expect(backend.calls, contains('disable'));
    expect(backend.embedHandles.single.isCancelled, isTrue);
    await pending;
    backend.embedGate!.complete();
    await pumpEventQueue();
  });

  test('embed דוחה session שהוחלף בזמן בדיקת פתיחה חוזרת', () async {
    final paused = _StatusPausingBackend()..vectors = installedV30;
    backend = paused;
    repository = buildRepository(
      root: root,
      backend: backend,
      consent: consent,
      modelReleases: {
        ...testModelReleases,
        SemanticQuantization.fp32: testModelReleases[SemanticQuantization.int8],
      },
    );
    await repository.ensureOpen();
    // refresh של הגשר, refresh של הפתיחה, ואז בדיקת ה-session הקיים.
    paused.pauseAt = paused.statusCalls + 3;
    addTearDown(() {
      if (!paused.resumeStatus.isCompleted) paused.resumeStatus.complete();
    });
    final pending = expectLater(
      embed(bridge()),
      _rpcError('error.unavailable'),
    );
    await Future.any<void>([
      paused.statusStarted.future,
      pending.then<void>((_) {
        if (!paused.statusStarted.isCompleted) {
          fail('The batch ended before reaching the open-session status check');
        }
      }),
    ]);
    var switched = false;
    final switching = repository
        .setQuantization(SemanticQuantization.fp32)
        .then((_) => switched = true);
    // ה-settings המדומה מסתיים במיקרו-משימה; הסגירה ממתינה לפתיחה החסומה.
    await pumpEventQueue(times: 1);
    expect(repository.quantization, SemanticQuantization.fp32);
    expect(switched, isFalse);
    expect(backend.embedRequests, isEmpty);
    paused.resumeStatus.complete();
    await switching;
    await pending;
    expect(backend.embedRequests, isEmpty);
    expect(revocationListeners, isEmpty);
  });

  test('embed חדש אינו מצטרף לפתיחה שבוטלה בהחלפת מודל', () async {
    installModelFiles(root, SemanticQuantization.fp32);
    final paused = _StatusPausingBackend()..vectors = installedV30;
    backend = paused;
    repository = buildRepository(
      root: root,
      backend: backend,
      consent: consent,
      modelReleases: {
        ...testModelReleases,
        SemanticQuantization.fp32: testModelReleases[SemanticQuantization.int8],
      },
    );
    await repository.ensureOpen();
    paused.pauseAt = paused.statusCalls + 2;
    addTearDown(() {
      if (!paused.resumeStatus.isCompleted) paused.resumeStatus.complete();
    });
    Object? openingFailure;
    final opening = repository.ensureOpen().catchError((Object error) {
      openingFailure = error;
    });
    await paused.statusStarted.future;
    var switched = false;
    final switching = repository
        .setQuantization(SemanticQuantization.fp32)
        .then((_) => switched = true);
    await pumpEventQueue(times: 1);
    expect(repository.quantization, SemanticQuantization.fp32);
    expect(switched, isFalse);
    expect((await repository.refresh()).isUsable, isTrue);

    final call = SemanticBackgroundCall();
    final unregister = repository.registerBackgroundCall(call);
    addTearDown(unregister);
    final cancelled = isA<SemanticFailure>().having(
      (failure) => failure.kind,
      'kind',
      SemanticFailureKind.cancelled,
    );
    final pending = expectLater(
      repository.embed(['אמר רבא'], asPassage: false, call: call),
      throwsA(cancelled),
    );
    expect(backend.embedRequests, isEmpty);
    paused.resumeStatus.complete();
    await Future.wait([opening, switching, pending]);
    expect(openingFailure, cancelled);
    expect(backend.embedRequests, isEmpty);
  });

  test('embed מאפשר פתיחה ראשונה ופתיחה יזומה לאחר החלפת מודל', () async {
    installModelFiles(root, SemanticQuantization.fp32);
    repository = buildRepository(
      root: root,
      backend: backend,
      consent: consent,
      modelReleases: {
        ...testModelReleases,
        SemanticQuantization.fp32: testModelReleases[SemanticQuantization.int8],
      },
    );
    final plugin = bridge();
    expect((await embed(plugin) as Map)['vectors'], hasLength(2));
    expect(backend.openRequests, hasLength(1));
    await repository.setQuantization(SemanticQuantization.fp32);
    expect(repository.quantization, SemanticQuantization.fp32);
    expect((await embed(plugin) as Map)['vectors'], hasLength(2));
    expect(backend.openRequests, hasLength(2));
    expect(backend.embedRequests, hasLength(2));
    expect(backend.embedHandles.every((handle) => !handle.isCancelled), isTrue);
  });

  test('embed מתפנה לחיפוש משתמש ומבטל את ה-token החי', () async {
    backend.embedGate = Completer<void>();
    final pending = expectLater(embed(bridge()), _rpcError('error.preempted'));
    await waitFor(() => backend.embedRequests.isNotEmpty);
    expect(backend.embedRequests, hasLength(1));
    final result = await repository.search(
      const SemanticSearchRequest(query: 'חסד', facets: ['/']),
    );
    await pending;
    expect(result, isNotNull);
    expect(backend.embedHandles.single.isCancelled, isTrue);
    backend.embedGate!.complete();
    await pumpEventQueue();
  });

  test('embed אינו מתחיל בזמן חיפוש משתמש שכבר פעיל', () async {
    await repository.ensureOpen();
    backend.searchGate = Completer<void>();
    final search = repository.search(
      const SemanticSearchRequest(query: 'חסד', facets: ['/']),
    );
    await expectLater(embed(bridge()), _rpcError('error.preempted'));
    expect(backend.embedRequests, isEmpty);
    backend.searchGate!.complete();
    await search;
  });

  test('embed timeout מבטל בלי למסור תוצאה מאוחרת', () async {
    await repository.ensureOpen();
    final previous = PluginSemanticBridge.maxDuration;
    PluginSemanticBridge.maxDuration = const Duration(seconds: 1);
    addTearDown(() => PluginSemanticBridge.maxDuration = previous);
    backend.embedGate = Completer<void>();
    final plugin = bridge();
    final pending = expectLater(
      embed(plugin),
      throwsA(isA<TimeoutException>()),
    );
    await waitFor(() => backend.embedRequests.isNotEmpty);
    expect(backend.embedRequests, hasLength(1));
    await pending;
    expect(backend.embedHandles.single.isCancelled, isTrue);
    await expectLater(embed(plugin), _rpcError('error.preempted'));
    expect(backend.embedRequests, hasLength(1));
    backend.embedGate!.complete();
    await pumpEventQueue();
    expect(revocationListeners, isEmpty);
    expect((await embed(plugin) as Map)['vectors'], hasLength(2));
  });

  test('embed כשל בטקסט מאוחר אינו מחזיר prefix ומאפשר בקשה חדשה', () async {
    final plugin = bridge();
    backend.embedFailure = const SemanticFailure(
      SemanticFailureKind.queryFailed,
    );
    await expectLater(embed(plugin), _rpcError('error.internal'));
    expect(backend.embedRequests.single.texts, hasLength(2));
    backend.embedFailure = null;
    expect((await embed(plugin) as Map)['vectors'], hasLength(2));
    expect(revocationListeners, isEmpty);
  });

  test('getStatus: ready, עם הדור והגבולות', () async {
    final status =
        await bridge().handle('getStatus', const {}, eventSink: null) as Map;
    expect(status['phase'], 'ready');
    expect(status['vectorsLibraryVersion'], 30);
    expect(status['generation'], 0);
    expect((status['limits'] as Map)['maxPoints'], 64);
  });

  test('בלי הסכמה רק getStatus עונה', () async {
    consent.set(SearchFeedbackConsent.declined);
    await pumpEventQueue();
    final plugin = bridge();

    final status =
        await plugin.handle('getStatus', const {}, eventSink: null) as Map;
    expect(status['phase'], 'consentRequired');
    await expectLater(
      nearest(plugin, _streamId(1)),
      _rpcError('error.unavailable'),
    );
    await expectLater(
      plugin.handle('countTokens', {
        'texts': ['א'],
      }, eventSink: null),
      _rpcError('error.unavailable'),
    );
    expect(backend.nearestInputs, isEmpty);
  });

  test('nearest מזרים progress, השורות ו-done', () async {
    backend.nearestResponse = emptyNearestResponse(hits: [_hit(3)]);

    final result = await nearest(bridge(), _streamId(1)) as Map;

    expect(result['completed'], isTrue);
    expect(chunkTypes(_streamId(1)), ['progress', 'hits', 'done']);
    final hits = (events[1]['chunk'] as Map)['hits'] as List;
    expect((hits.single as Map)['index'], 3);
    expect((hits.single as Map)['id'], 7);
    expect(backend.nearestInputs.single.facets, ['/']);
    expect(backend.nearestInputs.single.bookPaths, ['id:7']);
  });

  test('nearest חדש של אותו מופע מחליף את הקודם', () async {
    backend.searchGate = Completer<void>();
    final plugin = bridge();
    final first = nearest(plugin, _streamId(1));
    await pumpEventQueue();
    final second = nearest(plugin, _streamId(2));
    await pumpEventQueue();
    backend.searchGate!.complete();

    expect(await first, containsPair('cancelled', true));
    expect(await second, containsPair('completed', true));
    expect(chunkTypes(_streamId(1)), isNot(contains('done')));
  });

  test('מופע אחר, גם של אותו תוסף, אינו מחליף את הסריקה', () async {
    backend.searchGate = Completer<void>();
    final first = nearest(bridge(), _streamId(1));
    await pumpEventQueue();
    final second = nearest(bridge(), _streamId(2));
    await pumpEventQueue();
    backend.searchGate!.complete();

    expect(await first, containsPair('completed', true));
    expect(await second, containsPair('completed', true));
  });

  test('חיפוש של המשתמש מסיים את הסריקה ב-error.preempted', () async {
    backend.searchGate = Completer<void>();
    final scan = expectLater(
      nearest(bridge(), _streamId(1)),
      _rpcError('error.preempted'),
    );
    await pumpEventQueue();
    final search = repository.search(
      const SemanticSearchRequest(query: 'חסד', facets: ['/']),
    );
    await pumpEventQueue();
    backend.searchGate!.complete();

    await scan;
    expect(await search, isNotNull);
  });

  test('ביטול הזרם ו-release מבטלים את הסריקה במנוע', () async {
    backend.searchGate = Completer<void>();
    final plugin = bridge();
    final cancelled = nearest(plugin, _streamId(1));
    await pumpEventQueue();
    expect(
      plugin.handle('nearest', {
        '__cancelStreamId': _streamId(1),
      }, eventSink: sink),
      completion({'cancelled': true}),
    );
    await pumpEventQueue();
    final released = nearest(plugin, _streamId(2));
    await pumpEventQueue();
    plugin.release();
    backend.searchGate!.complete();

    expect(await cancelled, containsPair('cancelled', true));
    expect(await released, containsPair('cancelled', true));
    expect(backend.nearestHandles.every((h) => h.isCancelled), isTrue);
  });

  test('ביטול שמגיע לפני הזרם עוצר אותו כשהוא מתחיל', () async {
    final plugin = bridge();
    expect(
      await plugin.handle('nearest', {
        '__cancelStreamId': _streamId(1),
      }, eventSink: sink),
      {'cancelled': false},
    );
    expect(
      await nearest(plugin, _streamId(1)),
      containsPair('cancelled', true),
    );
    expect(backend.nearestInputs, isEmpty);
  });

  test('קלט שהמנוע דוחה חוזר כ-invalid_params', () async {
    backend.nearestFailure = const SemanticFailure(
      SemanticFailureKind.invalidInput,
      'vector width 3, set width 256',
    );
    await expectLater(
      nearest(bridge(), _streamId(1)),
      _rpcError('error.invalid_params'),
    );
  });

  test('קידוד קטע דורש רכיב מותקן ומותיר את ההורדה בידי האפליקציה', () async {
    final downloads = FakeDownloads();
    repository = buildRepository(
      root: root,
      backend: backend,
      consent: consent,
      download: downloads.call,
      modelReleases: kSemanticModelReleases,
    );
    final status =
        await bridge().handle('getStatus', const {}, eventSink: null) as Map;
    expect(status['phase'], 'ready');
    await expectLater(
      bridge().handle('nearest', {
        '__streamId': _streamId(1),
        'from': [
          {'text': 'א', 'as': 'passage'},
        ],
      }, eventSink: sink),
      _rpcError('error.unavailable'),
    );
    expect(downloads.urls, isEmpty);
    expect(backend.nearestInputs, isEmpty);
  });

  test('countTokens', () async {
    final counts = await bridge().handle('countTokens', {
      'texts': ['אב', 'אבגד'],
    }, eventSink: null) as Map;
    expect(counts['counts'], [4, 6]);
    expect(counts['queryMaxTokens'], 256);
    expect(counts['overheadTokens'], 2);
  });

  test('getCoveredBooks נשמר במטמון עד שהאינדקס משתנה', () async {
    backend.coveredBooksValue = SemanticCoveredBooksSummary(
      filePaths: [BookIdentity.indexedFilePath(_berakhot)],
      setKey: 'set',
    );
    final plugin = bridge();

    final first = await plugin.handle(
      'getCoveredBooks',
      const {},
      eventSink: null,
    ) as Map;
    await plugin.handle('getCoveredBooks', const {}, eventSink: null);
    expect(backend.calls.where((call) => call == 'coveredBooks'), hasLength(1));
    expect((first['books'] as List).single['bookId'], 'ברכות');

    indexGeneration++;
    backend.coveredBooksValue = const SemanticCoveredBooksSummary(
      filePaths: [],
      setKey: 'set',
    );
    final second = await plugin.handle(
      'getCoveredBooks',
      const {},
      eventSink: null,
    ) as Map;
    expect(second['books'], isEmpty);
    expect(backend.calls.where((call) => call == 'coveredBooks'), hasLength(2));
  });

  test('סגירת דף עוצרת לפני שהספרייה נטענת', () async {
    final library = Completer<void>();
    final plugin = bridge(bookGate: library.future);
    final scan = nearest(plugin, _streamId(1));
    await pumpEventQueue();
    plugin.release();
    expect(await scan, containsPair('cancelled', true));
    library.complete();
    await pumpEventQueue();
    expect(backend.nearestInputs, isEmpty);
    expect(events, isEmpty);
  });

  test('חיפוש שכבר פעיל דוחה בקשה לפני טעינת הספרייה', () async {
    await repository.ensureOpen();
    await pumpEventQueue();
    backend.searchGate = Completer<void>();
    final search = repository.search(
      const SemanticSearchRequest(query: 'חסד', facets: ['/']),
    );
    await expectLater(
      nearest(bridge(), _streamId(1)),
      _rpcError('error.preempted'),
    );
    expect(backend.nearestInputs, isEmpty);
    backend.searchGate!.complete();
    await search;
  });

  for (final permission in [true, false]) {
    test(
      'ביטול ${permission ? 'הרשאה' : 'הסכמה'} בזמן שידור עוצר את הזרם',
      () async {
        backend.nearestResponse = emptyNearestResponse(hits: [_hit(3)]);
        final sent = Completer<void>();
        final releaseSink = Completer<void>();
        final scan = expectLater(
          nearest(bridge(), _streamId(1), (topic, payload) async {
            await sink(topic, payload);
            if ((payload['chunk'] as Map)['type'] == 'hits') {
              sent.complete();
              await releaseSink.future;
            }
          }),
          _rpcError(
            permission ? 'error.permission_denied' : 'error.unavailable',
          ),
        );
        await sent.future;
        if (permission) {
          for (final cancel in revocationListeners.toList()) {
            cancel();
          }
        } else {
          consent.set(SearchFeedbackConsent.declined);
        }
        await scan;
        releaseSink.complete();
        await pumpEventQueue();
        expect(chunkTypes(_streamId(1)), ['progress', 'hits']);
        expect(revocationListeners, isEmpty);
      },
    );
  }

  test('קטלוג שהוחלף בזמן הסריקה מבטל משלוח תוצאות', () async {
    await repository.ensureOpen();
    await pumpEventQueue();
    final library = Completer<void>();
    final search = Completer<void>();
    backend.searchGate = search;
    final plugin = bridge(bookGate: library.future);
    final scan = nearest(plugin, _streamId(1));
    final cancelled = expectLater(scan, _rpcError('error.unavailable'));
    try {
      await pumpEventQueue();
      expect(backend.nearestInputs, isEmpty);
      library.complete();
      await Future.any<void>([
        backend.nearestStarted.future,
        scan.then<void>((_) {
          fail('The scan ended before reaching the backend');
        }),
      ]);
      expect(backend.nearestInputs, hasLength(1));
      catalogIsCurrent = false;
      search.complete();
      await cancelled;
      expect(chunkTypes(_streamId(1)), ['progress']);
    } finally {
      plugin.release();
      if (!library.isCompleted) library.complete();
      if (!search.isCompleted) search.complete();
      await cancelled;
    }
  });

  test('חסם הזמן חל גם כשספרייה עדיין נטענת', () async {
    final previous = PluginSemanticBridge.maxDuration;
    PluginSemanticBridge.maxDuration = const Duration(milliseconds: 15);
    addTearDown(() => PluginSemanticBridge.maxDuration = previous);
    final library = Completer<void>();
    await expectLater(
      nearest(bridge(bookGate: library.future), _streamId(1)),
      throwsA(isA<TimeoutException>()),
    );
    library.complete();
    await pumpEventQueue();
    expect(backend.nearestInputs, isEmpty);
  });

  test('פעולה לא מוכרת', () async {
    await expectLater(
      bridge().handle('unknown', const {}, eventSink: null),
      _rpcError('error.unknown_method'),
    );
  });
}
