import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/library_mirror_update_coordinator.dart';
import 'package:otzaria/library_update/mirror/library_mirror_update_results_log.dart';
import 'package:otzaria/library_update/repository/library_update_source.dart';
import 'package:otzaria/library_update/repository/library_update_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../../support/fake_library_update_service.dart';

/// נלווים שהכונן לא נקרא בהם: אין שינוי, ויש אזהרה.
class _UnreadableCompanions extends CompanionAssetsService {
  @override
  Future<bool> verifyAndUpdate({
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onDownloadProgress,
    bool Function()? isCancelled,
    String? libraryReleaseTag,
    void Function()? onSourceUnreadable,
    void Function(String message)? onItemFailed,
    void Function(String message)? onItemUpdated,
  }) async {
    onSourceUnreadable?.call();
    return false;
  }
}

final _mirror = LibraryMirror.parse('mirror-root', {
  'formatVersion': 1,
  'repositories': <String, Object?>{},
  'files': <String, Object?>{},
});

void main() {
  final nonePlan = LibraryUpdatePlan.none(localVersion: 3, targetVersion: 3);
  final deltaPlan = LibraryUpdatePlan.delta(
    localVersion: 1,
    targetVersion: 3,
    steps: const [],
  );
  final fullPlan = LibraryUpdatePlan.fullDownload(
    localVersion: 1,
    targetVersion: 3,
    asset: const ReleaseAsset(
      name: 'seforim.db.zst',
      downloadUrl: 'https://x',
      size: 1200000000,
    ),
    releaseTag: 'v3',
  );

  late Directory dataRoot;
  late LibraryUpdateBloc bloc;
  late LibraryMirrorUpdateResultsLog log;
  late List<String> errors;

  setUp(() {
    dataRoot = Directory.systemTemp.createTempSync('mirror_coordinator');
    log = LibraryMirrorUpdateResultsLog(
      resolveDataRoot: () async => dataRoot.path,
    );
    errors = [];
  });
  tearDown(() async {
    await bloc.close();
    await log.idle;
    dataRoot.deleteSync(recursive: true);
  });

  LibraryMirrorUpdateCoordinator build({
    required LibraryUpdateService mirrorService,
    CompanionAssetsService? companions,
    Future<void>? Function()? pendingSourceReads,
    LibraryUpdateService? network,
    Future<LibraryMirror> Function(String)? openMirror,
    Future<bool> Function(String)? confirm,
    Future<bool> Function()? whenLibraryReady,
  }) {
    bloc = LibraryUpdateBloc(
      repository: network ?? FakeLibraryUpdateService(nonePlan),
      isOfflineMode: () => false,
      areUpdatesEnabled: () => true,
      allowPrerelease: () => false,
      hasInternet: () async => true,
      isSourceReachable: () async => true,
      mirrorSource: (_) => LibraryUpdateSource(
        library: mirrorService,
        companions: companions,
        pendingSourceReads: pendingSourceReads,
        fromNetwork: false,
      ),
    );
    return LibraryMirrorUpdateCoordinator(
      bloc: bloc,
      confirm: confirm ?? (_) async => true,
      whenLibraryReady: whenLibraryReady ?? () async => true,
      showError: errors.add,
      openMirror: openMirror ?? (_) async => _mirror,
      resultsLog: log,
    );
  }

  Future<List<Map<String, dynamic>>> lines(int count) async {
    final file = File(
      p.join(dataRoot.path, LibraryMirrorUpdateResultsLog.resultsFileName),
    );
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline)) {
      if (file.existsSync()) {
        final read = file
            .readAsLinesSync()
            .where((l) => l.trim().isNotEmpty)
            .map((l) => jsonDecode(l) as Map<String, dynamic>)
            .toList();
        if (read.length >= count) return read;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('הגיעו פחות מ-$count שורות ביומן');
  }

  List<String> outcomes(List<Map<String, dynamic>> l) => [
    for (final e in l) e['outcome'] as String,
  ];

  const action = UpdateLibraryFromMirrorAction(r'E:\u', requestId: 'req1');

  test('completion in the app does not release a pending drive read', () async {
    final read = Completer<void>();
    final c = build(
      mirrorService: FakeLibraryUpdateService(nonePlan),
      companions: _UnreadableCompanions(),
      pendingSourceReads: () => read.isCompleted ? null : read.future,
    );
    final completed = bloc.stream.firstWhere(
      (state) => state.status == LibraryUpdateStatus.completed,
    );
    expect(await c.handle(action), isTrue);
    expect((await completed).sourceReleased, isFalse);
    expect(outcomes(await lines(1)), ['started']);

    read.complete();
    expect(outcomes(await lines(2)), ['started', 'up_to_date']);
  });

  test('פתיחת מראה נכשלה: failed והודעה למשתמש', () async {
    final c = build(
      mirrorService: FakeLibraryUpdateService(nonePlan),
      openMirror: (_) async => throw const LibraryMirrorException('אין אינדקס'),
    );
    expect(await c.handle(action), isFalse);

    final l = await lines(1);
    expect(outcomes(l), ['failed']);
    expect(l.single['request'], 'req1');
    expect(l.single['final'], isTrue);
    expect(l.single['message'], LibraryMessages.mirrorUpdateCheckError);
    expect(errors, ['אין אינדקס']);
  });

  test('המשתמש סירב: declined בלי לפתוח את המראה', () async {
    var opened = false;
    final c = build(
      mirrorService: FakeLibraryUpdateService(nonePlan),
      confirm: (path) async {
        expect(path, action.mirrorPath);
        return false;
      },
      openMirror: (_) async {
        opened = true;
        return _mirror;
      },
    );
    expect(await c.handle(action), isFalse);
    expect(opened, isFalse);

    final l = await lines(1);
    expect(outcomes(l), ['declined']);
    expect(l.single['final'], isTrue);
    expect(errors, isEmpty);
  });

  test('אין ספרייה מותקנת: failed עם הודעת "נדרשת ספרייה"', () async {
    final c = build(
      mirrorService: FakeLibraryUpdateService(nonePlan),
      whenLibraryReady: () async => false,
    );
    expect(await c.handle(action), isFalse);

    final l = await lines(1);
    expect(outcomes(l), ['failed']);
    expect(l.single['message'], LibraryMessages.mirrorUpdateNeedsLibrary);
    expect(errors, [LibraryMessages.mirrorUpdateNeedsLibrary]);
  });

  test('עדכון אחר שהמשתמש התחיל פועל: busy', () async {
    final gate = Completer<void>();
    final c = build(
      mirrorService: FakeLibraryUpdateService(nonePlan),
      network: FakeLibraryUpdateService(nonePlan, checkGate: gate),
    );
    bloc.add(const StartLibraryUpdate());
    await bloc.stream.firstWhere(
      (s) => s.status == LibraryUpdateStatus.checking,
    );

    expect(await c.handle(action), isFalse);

    final l = await lines(1);
    expect(outcomes(l), ['busy']);
    expect(l.single['final'], isTrue);
    expect(errors, [LibraryMessages.mirrorUpdateBusy]);
    gate.complete();
  });

  test('אין עדכון: started ואז up_to_date', () async {
    final c = build(mirrorService: FakeLibraryUpdateService(nonePlan));
    expect(await c.handle(action), isTrue);

    final l = await lines(2);
    expect(outcomes(l), ['started', 'up_to_date']);
    expect([for (final e in l) e['final']], [false, true]);
    expect(l.every((e) => e['request'] == 'req1'), isTrue);
  });

  test('אין עדכון ונלווים שלא נקראו: up_to_date עם האזהרה בהודעה', () async {
    final c = build(
      mirrorService: FakeLibraryUpdateService(nonePlan),
      companions: _UnreadableCompanions(),
    );
    expect(await c.handle(action), isTrue);

    final l = (await lines(3)).where((e) => e['final'] == true).single;
    expect(l['outcome'], 'up_to_date');
    expect(
      l['message'],
      LibraryMessages.mirrorCompanionsUnreadable(
        LibraryMessages.libraryUpToDate,
      ),
    );
  });

  test('עדכון הוחל: started ואז completed', () async {
    final c = build(mirrorService: FakeLibraryUpdateService(deltaPlan));
    expect(await c.handle(action), isTrue);

    final l = await lines(2);
    expect(outcomes(l), ['started', 'completed']);
    expect([for (final e in l) e['final']], [false, true]);
  });

  test('source_released נכתב פעם אחת לפני completed', () async {
    final gate = Completer<void>();
    final c = build(mirrorService: _ReleasingService(deltaPlan, gate.future));
    expect(await c.handle(action), isTrue);

    var l = await lines(2);
    expect(outcomes(l), ['started', 'source_released']);
    expect([for (final e in l) e['final']], [false, false]);

    gate.complete();
    l = await lines(3);
    expect(outcomes(l), ['started', 'source_released', 'completed']);
    expect([for (final e in l) e['final']], [false, false, true]);
    expect(l.every((e) => e['request'] == 'req1'), isTrue);
  });

  test('אין source_released כשהריצה לא דיווחה על שחרור', () async {
    final c = build(mirrorService: FakeLibraryUpdateService(deltaPlan));
    expect(await c.handle(action), isTrue);

    final l = await lines(2);
    expect(outcomes(l), isNot(contains('source_released')));
  });

  test('כשל אחרי שחרור והצעת הורדה מלאה: הכונן נדרש שוב', () async {
    final withFallback = LibraryUpdatePlan.delta(
      localVersion: 1,
      targetVersion: 3,
      steps: const [],
      fullDownloadFallback: fullPlan,
    );
    final c = build(mirrorService: _ReleaseThenDriftService(withFallback));
    expect(await c.handle(action), isTrue);

    final l = await lines(3);
    expect(outcomes(l), ['started', 'source_released', 'waiting_for_user']);
    expect([for (final e in l) e['final']], [false, false, false]);
    expect(bloc.state.status, LibraryUpdateStatus.needsFullConfirmation);
    expect(bloc.state.sourceReleased, isFalse);
  });

  test('הורדה מלאה וסירוב: waiting_for_user ואז declined', () async {
    final c = build(mirrorService: FakeLibraryUpdateService(fullPlan));
    expect(await c.handle(action), isTrue);

    var l = await lines(2);
    expect(outcomes(l), ['started', 'waiting_for_user']);
    expect(l.last['final'], isFalse);

    bloc.add(const DeclineFullDownload());
    l = await lines(3);
    expect(outcomes(l), ['started', 'waiting_for_user', 'declined']);
    expect(l.last['final'], isTrue);
  });

  test('ריצת רשת חדשה בזמן המתנה למשתמש: superseded', () async {
    final c = build(
      mirrorService: FakeLibraryUpdateService(fullPlan),
      network: FakeLibraryUpdateService(nonePlan),
    );
    expect(await c.handle(action), isTrue);
    await lines(2);

    bloc.add(const StartLibraryUpdate());
    final l = await lines(3);
    expect(outcomes(l), ['started', 'waiting_for_user', 'superseded']);
    expect(l.last['final'], isTrue);
  });

  test('כשל בבדיקה: started ואז failed', () async {
    final c = build(
      mirrorService: _ThrowingService(nonePlan),
    );
    expect(await c.handle(action), isTrue);

    final l = await lines(2);
    expect(outcomes(l), ['started', 'failed']);
    expect(l.last['final'], isTrue);
    expect(l.last['message'], LibraryMessages.mirrorUpdateCheckError);
  });

  test('שרשרת שלא אומתה וסירוב להורדה מלאה: completed_unverified', () async {
    final withFallback = LibraryUpdatePlan.delta(
      localVersion: 1,
      targetVersion: 3,
      steps: const [],
      fullDownloadFallback: fullPlan,
    );
    final c = build(
      mirrorService: _UnverifiedChainFailureService(withFallback),
    );
    expect(await c.handle(action), isTrue);

    var l = await lines(2);
    expect(outcomes(l), ['started', 'waiting_for_user']);

    bloc.add(const DeclineFullDownload());
    l = await lines(3);
    expect(outcomes(l), [
      'started',
      'waiting_for_user',
      'completed_unverified',
    ]);
    expect(l.last['final'], isTrue);
    expect(l.last['message'], LibraryMessages.mirrorUpdateCompletedUnverified);
  });

  for (final install in [false, true]) {
    test('תוצאת fallback אחרי החלה לא מאומתת: install=$install', () async {
      final withFallback = LibraryUpdatePlan.delta(
        localVersion: 1,
        targetVersion: 3,
        steps: const [],
        fullDownloadFallback: fullPlan,
      );
      final c = build(
        mirrorService: _UnverifiedChainFailureService(withFallback),
      );
      expect(await c.handle(action), isTrue);
      expect(outcomes(await lines(2)), ['started', 'waiting_for_user']);

      bloc.add(
        install ? const ConfirmFullDownload() : const CancelLibraryUpdate(),
      );
      final result = (await lines(3)).last;
      expect(result['final'], isTrue);
      expect(result['outcome'], install ? 'completed' : 'completed_unverified');
    });
  }
}

/// הצעדים הראשונים הוחלו בלי אימות, והאימות של הצעד האחרון נכשל.
class _UnverifiedChainFailureService extends FakeLibraryUpdateService {
  _UnverifiedChainFailureService(super.plan);

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    throw const PartiallyAppliedLibraryDeltaException(
      cause: PatchApplyException(
        'mismatch',
        isContentMismatch: true,
        hashMismatchStage: PatchHashMismatchStage.toContentHash,
      ),
      appliedResult: LibraryDeltaApplyResult(appliedSteps: 1),
      appliedStepsUnverified: true,
    );
  }
}

class _ThrowingService extends FakeLibraryUpdateService {
  _ThrowingService(super.plan);

  @override
  Future<LibraryUpdatePlan> checkForUpdate({required bool allowPrerelease}) =>
      Future.error(Exception('boom'));
}

/// מדווח שחרור מקור פעמיים באמצע ההחלה, ומסיים רק כש-[finish] מושלם.
class _ReleasingService extends FakeLibraryUpdateService {
  _ReleasingService(super.plan, this.finish);

  final Future<void> finish;

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    onProgress?.call(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        sourceReleased: true,
      ),
    );
    onProgress?.call(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        stage: 'upserts',
        sourceReleased: true,
      ),
    );
    await finish;
    return const LibraryDeltaApplyResult(changedBookIds: {1});
  }
}

/// מדווח שחרור ואז נכשל בסטיית תוכן, כך שה-BLoC מציע הורדה מלאה.
class _ReleaseThenDriftService extends FakeLibraryUpdateService {
  _ReleaseThenDriftService(super.plan);

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    onProgress?.call(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        sourceReleased: true,
      ),
    );
    throw const LibraryDeltaContentDriftException(
      driftedTables: ['books'],
      appliedResult: LibraryDeltaApplyResult(appliedSteps: 1),
    );
  }
}
