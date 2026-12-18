import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/mirror_read_monitor.dart';
import 'package:otzaria/library_update/repository/library_update_source.dart';
import 'package:otzaria/library_update/repository/library_update_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../support/fake_library_update_service.dart';

class _FakeCompanions extends CompanionAssetsService {
  int calls = 0;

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
    calls++;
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

  var checkSucceededCalls = 0;
  var reachableCalls = 0;
  var mirrorSourceCalls = 0;

  setUp(() {
    checkSucceededCalls = 0;
    reachableCalls = 0;
    mirrorSourceCalls = 0;
  });

  LibraryUpdateBloc build({
    required LibraryUpdateService network,
    LibraryUpdateSource? mirror,
    bool offline = true,
    bool updatesEnabled = false,
    CompanionAssetsService? networkCompanions,
  }) => LibraryUpdateBloc(
    repository: network,
    isOfflineMode: () => offline,
    areUpdatesEnabled: () => updatesEnabled,
    allowPrerelease: () => false,
    companionAssets: networkCompanions,
    hasInternet: () async => true,
    isSourceReachable: () async {
      reachableCalls++;
      return true;
    },
    onCheckSucceeded: () => checkSucceededCalls++,
    mirrorSource: (_) {
      mirrorSourceCalls++;
      return mirror!;
    },
  );

  LibraryUpdateSource source(
    LibraryUpdateService service, {
    CompanionAssetsService? companions,
  }) => LibraryUpdateSource(
    library: service,
    companions: companions,
    fromNetwork: false,
  );

  Future<bool> startMirror(LibraryUpdateBloc bloc) {
    final started = Completer<bool>();
    bloc.add(StartLibraryMirrorUpdate(_mirror, started: started));
    return started.future;
  }

  Future<LibraryUpdateState> until(
    LibraryUpdateBloc bloc,
    LibraryUpdateStatus status,
  ) => bloc.stream
      .firstWhere((s) => s.status == status)
      .timeout(const Duration(seconds: 5));

  Future<void> pump() => Future<void>.delayed(const Duration(milliseconds: 30));

  group('ריצת מראה', () {
    test('רצה במצב לא מקוון ובעדכונים כבויים, בלי onCheckSucceeded', () async {
      final network = FakeLibraryUpdateService(nonePlan);
      final bloc = build(
        network: network,
        mirror: source(FakeLibraryUpdateService(nonePlan)),
      );
      addTearDown(bloc.close);

      final done = until(bloc, LibraryUpdateStatus.completed);
      expect(await startMirror(bloc), isTrue);
      final state = await done;

      expect(state.hasUpdate, isFalse);
      expect(network.checkCalls, 0);
      expect(checkSucceededCalls, 0);
    });

    test('בדיקה מהרשת הרגילה עדיין מכבדת מצב לא מקוון', () async {
      final network = FakeLibraryUpdateService(nonePlan);
      final bloc = build(network: network, mirror: source(network));
      addTearDown(bloc.close);

      bloc.add(const StartLibraryUpdate());
      await pump();
      expect(network.checkCalls, 0);
      expect(bloc.state.status, LibraryUpdateStatus.idle);
    });

    test(
      'כשל בבדיקה: הודעת מראה שאינה נסגרת לבד, בלי isSourceReachable',
      () async {
        final bloc = build(
          network: FakeLibraryUpdateService(nonePlan),
          mirror: source(
            FakeLibraryUpdateService(nonePlan, checkError: Exception('boom')),
          ),
        );
        addTearDown(bloc.close);

        final done = until(bloc, LibraryUpdateStatus.error);
        await startMirror(bloc);
        final state = await done;

        expect(state.message, LibraryMessages.mirrorUpdateCheckError);
        expect(state.isCheckFailure, isFalse);
        expect(reachableCalls, 0);
      },
    );

    test('משתמש בנלווים של המראה ולא של הרשת', () async {
      final mirrorCompanions = _FakeCompanions();
      final networkCompanions = _FakeCompanions();
      final bloc = build(
        network: FakeLibraryUpdateService(nonePlan),
        networkCompanions: networkCompanions,
        mirror: source(
          FakeLibraryUpdateService(nonePlan),
          companions: mirrorCompanions,
        ),
      );
      addTearDown(bloc.close);

      final done = until(bloc, LibraryUpdateStatus.completed);
      await startMirror(bloc);
      await done;

      expect(mirrorCompanions.calls, 1);
      expect(networkCompanions.calls, 0);
    });

    test('מקור בלי נלווים: מדלגים ואינם פונים לנלווי הרשת', () async {
      final networkCompanions = _FakeCompanions();
      final bloc = build(
        network: FakeLibraryUpdateService(nonePlan),
        networkCompanions: networkCompanions,
        mirror: source(FakeLibraryUpdateService(nonePlan)),
      );
      addTearDown(bloc.close);

      final done = until(bloc, LibraryUpdateStatus.completed);
      await startMirror(bloc);
      final state = await done;

      expect(networkCompanions.calls, 0);
      expect(state.hasUpdate, isFalse);
    });
  });

  group('started', () {
    test('true כשאין ריצה', () async {
      final bloc = build(
        network: FakeLibraryUpdateService(nonePlan),
        mirror: source(FakeLibraryUpdateService(nonePlan)),
      );
      addTearDown(bloc.close);
      expect(await startMirror(bloc), isTrue);
    });

    test('false כשריצה שהמשתמש התחיל עדיין פועלת', () async {
      final gate = Completer<void>();
      final network = FakeLibraryUpdateService(nonePlan, checkGate: gate);
      final bloc = build(
        network: network,
        offline: false,
        updatesEnabled: true,
        mirror: source(FakeLibraryUpdateService(nonePlan)),
      );
      addTearDown(bloc.close);

      bloc.add(const StartLibraryUpdate());
      await until(bloc, LibraryUpdateStatus.checking);

      expect(await startMirror(bloc), isFalse);
      expect(mirrorSourceCalls, 0);
      gate.complete();
      await until(bloc, LibraryUpdateStatus.completed);
    });

    test(
      'ריצה אוטומטית שעדיין בודקת נדחקת: started true והתוכנית הישנה מתעלמת',
      () async {
        final gate = Completer<void>();
        final network = FakeLibraryUpdateService(fullPlan, checkGate: gate);
        final bloc = build(
          network: network,
          offline: false,
          updatesEnabled: true,
          mirror: source(FakeLibraryUpdateService(nonePlan)),
        );
        addTearDown(bloc.close);
        final statuses = <LibraryUpdateStatus>[];
        final sub = bloc.stream.listen((s) => statuses.add(s.status));
        addTearDown(sub.cancel);

        bloc.add(const StartLibraryUpdate(automatic: true));
        await until(bloc, LibraryUpdateStatus.checking);

        final done = until(bloc, LibraryUpdateStatus.completed);
        expect(await startMirror(bloc), isTrue);
        await done;

        gate.complete();
        await pump();

        expect(
          statuses,
          isNot(contains(LibraryUpdateStatus.needsFullConfirmation)),
        );
        expect(bloc.state.status, LibraryUpdateStatus.completed);
        expect(mirrorSourceCalls, 1);
      },
    );
  });

  test(
    'ConfirmFullDownload אחרי מראה מפעיל את שירות המראה, לא את הרשת',
    () async {
      final network = FakeLibraryUpdateService(nonePlan);
      final mirrorService = FakeLibraryUpdateService(fullPlan);
      final bloc = build(network: network, mirror: source(mirrorService));
      addTearDown(bloc.close);

      final waiting = until(bloc, LibraryUpdateStatus.needsFullConfirmation);
      await startMirror(bloc);
      await waiting;

      final done = until(bloc, LibraryUpdateStatus.completed);
      bloc.add(const ConfirmFullDownload());
      await done;

      expect(mirrorService.fullCalled, isTrue);
      expect(network.fullCalled, isFalse);
    },
  );

  group('מסד מלא ישן עם השלמה (followUpDelta)', () {
    final followUp = LibraryUpdatePlan.delta(
      localVersion: 2,
      targetVersion: 3,
      steps: const [],
    );
    final fullWithFollowUp = LibraryUpdatePlan.fullDownload(
      localVersion: 1,
      targetVersion: 2,
      asset: const ReleaseAsset(
        name: 'seforim-schema5.db.zst',
        downloadUrl: 'https://x/v2',
        size: 1000,
      ),
      releaseTag: 'v2',
      followUpDelta: followUp,
    );

    Future<LibraryUpdateState> confirmAndSettle(
      _FollowUpService service,
    ) async {
      final bloc = build(
        network: FakeLibraryUpdateService(nonePlan),
        mirror: source(service),
      );
      addTearDown(bloc.close);
      final waiting = until(bloc, LibraryUpdateStatus.needsFullConfirmation);
      await startMirror(bloc);
      await waiting;
      final settled = bloc.stream.firstWhere(
        (s) =>
            s.status == LibraryUpdateStatus.completed ||
            s.status == LibraryUpdateStatus.error,
      );
      bloc.add(const ConfirmFullDownload());
      return settled;
    }

    test('ההשלמה רצה אחרי ההורדה המלאה ונצברת לאותה תוצאה', () async {
      final service = _FollowUpService(fullWithFollowUp);
      final result = await confirmAndSettle(service);

      expect(service.fullCalled, isTrue);
      expect(service.deltaPlans, [same(followUp)]);
      expect(result.status, LibraryUpdateStatus.completed);
      expect(result.hasUpdate, isTrue);
      expect(result.requiresFullIndexRefresh, isTrue);
      expect(result.appliedReleaseTags, contains('v2'));
      expect(result.changedBookIds, contains(1));
    });

    test('כשל בהשלמה אינו מוחק את המסד המלא שכבר הוחל', () async {
      final service = _FollowUpService(
        fullWithFollowUp,
        deltaError: Exception('patch failed'),
      );
      final result = await confirmAndSettle(service);

      expect(result.status, LibraryUpdateStatus.error);
      expect(result.hasUpdate, isTrue);
      expect(result.requiresFullIndexRefresh, isTrue);
      expect(result.appliedReleaseTags, contains('v2'));
    });

    test('דלתא כבדה מציעה את החלופה שהמתכנן צירף, כולל ההשלמה', () async {
      final heavy = LibraryUpdatePlan.delta(
        localVersion: 1,
        targetVersion: 3,
        steps: const [],
        heavyDeltaReason: 'ארוך',
        fullDownloadFallback: fullWithFollowUp,
      );
      final service = _FollowUpService(heavy);
      final bloc = build(
        network: FakeLibraryUpdateService(nonePlan),
        mirror: source(service),
      );
      addTearDown(bloc.close);

      final choice = until(bloc, LibraryUpdateStatus.needsRouteChoice);
      await startMirror(bloc);
      await choice;
      final done = until(bloc, LibraryUpdateStatus.completed);
      bloc.add(const ConfirmFullDownload());
      final result = await done;

      expect(service.fullCalled, isTrue);
      expect(service.deltaPlans, [same(followUp)]);
      expect(result.appliedReleaseTags, contains('v2'));
    });
  });

  group('ריצה שהתחילה מהמראה נשארת במראה', () {
    test('"נסה שוב" אחרי כשל בודק שוב את המראה ולא את הרשת', () async {
      final network = FakeLibraryUpdateService(nonePlan);
      final mirrorService = FakeLibraryUpdateService(
        nonePlan,
        checkError: const LibraryMirrorException('חסר'),
      );
      final bloc = build(network: network, mirror: source(mirrorService));
      addTearDown(bloc.close);

      final failed = until(bloc, LibraryUpdateStatus.error);
      await startMirror(bloc);
      await failed;
      expect(bloc.isMirrorRun, isTrue);

      final again = until(bloc, LibraryUpdateStatus.error);
      bloc.add(const RetryLibraryUpdate());
      await again;

      expect(mirrorService.checkCalls, 2);
      expect(network.checkCalls, 0);
    });

    test('"נסה שוב" אחרי כונן שנתקע בבדיקה: קורא מהכונן שחזר', () async {
      var stuck = true;
      var okSends = 0;
      final drive = MockClient((request) {
        if (stuck) return Completer<http.Response>().future;
        okSends++;
        return Future.value(http.Response('[]', 200));
      });
      final bloc = LibraryUpdateBloc(
        repository: FakeLibraryUpdateService(nonePlan),
        isOfflineMode: () => true,
        areUpdatesEnabled: () => false,
        allowPrerelease: () => false,
        hasInternet: () async => true,
        isSourceReachable: () async => true,
        // כמו libraryMirrorUpdateSource: מוניטור לכל מקור.
        mirrorSource: (_) => source(
          _DriveCheckService(
            nonePlan,
            MirrorReadClient(
              drive,
              MirrorReadMonitor(),
              readTimeout: const Duration(milliseconds: 100),
            ),
          ),
        ),
      );
      addTearDown(bloc.close);

      final failed = until(bloc, LibraryUpdateStatus.error);
      await startMirror(bloc);
      await failed;

      stuck = false;
      final done = until(bloc, LibraryUpdateStatus.completed);
      bloc.add(const RetryLibraryUpdate());
      await done;

      expect(okSends, 1);
    });

    test('בדיקה אוטומטית אינה מוחקת אישור הורדה מלאה שממתין', () async {
      final network = FakeLibraryUpdateService(nonePlan);
      final bloc = build(
        network: network,
        mirror: source(FakeLibraryUpdateService(fullPlan)),
        offline: false,
        updatesEnabled: true,
      );
      addTearDown(bloc.close);

      final waiting = until(bloc, LibraryUpdateStatus.needsFullConfirmation);
      await startMirror(bloc);
      await waiting;
      bloc.add(const StartLibraryUpdate(automatic: true));
      await pump();

      expect(bloc.state.status, LibraryUpdateStatus.needsFullConfirmation);
      expect(network.checkCalls, 0);
    });

    test('ריצת רשת מחזירה את isMirrorRun ל-false', () async {
      final bloc = build(
        network: FakeLibraryUpdateService(nonePlan),
        mirror: source(FakeLibraryUpdateService(nonePlan)),
        offline: false,
        updatesEnabled: true,
      );
      addTearDown(bloc.close);

      final first = until(bloc, LibraryUpdateStatus.completed);
      await startMirror(bloc);
      await first;
      final second = until(bloc, LibraryUpdateStatus.completed);
      bloc.add(const StartLibraryUpdate());
      await second;

      expect(bloc.isMirrorRun, isFalse);
    });
  });

  group('sourceReleased', () {
    final deltaPlan = LibraryUpdatePlan.delta(
      localVersion: 1,
      targetVersion: 3,
      steps: const [],
    );

    test('עולה באמצע ההחלה ונשאר עד ה-completed', () async {
      final release = Completer<void>();
      final finish = Completer<void>();
      final bloc = build(
        network: FakeLibraryUpdateService(nonePlan),
        mirror: source(_ReleasingService(deltaPlan, release, finish)),
      );
      addTearDown(bloc.close);

      final applying = until(bloc, LibraryUpdateStatus.applying);
      await startMirror(bloc);
      expect((await applying).sourceReleased, isFalse);

      final released = bloc.stream
          .firstWhere((s) => s.sourceReleased)
          .timeout(const Duration(seconds: 5));
      release.complete();
      expect((await released).status, LibraryUpdateStatus.applying);

      final done = until(bloc, LibraryUpdateStatus.completed);
      finish.complete();
      final completed = await done;
      expect(completed.sourceReleased, isTrue);
      expect(completed.hasUpdate, isTrue);
    });

    test('ריצה חדשה מתחילה בלי הסימון', () async {
      final finish = Completer<void>()..complete();
      final release = Completer<void>()..complete();
      final bloc = build(
        network: FakeLibraryUpdateService(nonePlan),
        mirror: source(_ReleasingService(deltaPlan, release, finish)),
        offline: false,
        updatesEnabled: true,
      );
      addTearDown(bloc.close);

      final first = until(bloc, LibraryUpdateStatus.completed);
      await startMirror(bloc);
      expect((await first).sourceReleased, isTrue);

      final checking = until(bloc, LibraryUpdateStatus.checking);
      final second = until(bloc, LibraryUpdateStatus.completed);
      bloc.add(const StartLibraryUpdate());
      expect((await checking).sourceReleased, isFalse);
      expect((await second).sourceReleased, isFalse);
    });

    test('עדכון מהרשת אינו מסמן אותו', () async {
      final bloc = build(
        network: FakeLibraryUpdateService(deltaPlan),
        mirror: source(FakeLibraryUpdateService(nonePlan)),
        offline: false,
        updatesEnabled: true,
      );
      addTearDown(bloc.close);

      final done = until(bloc, LibraryUpdateStatus.completed);
      bloc.add(const StartLibraryUpdate());
      final state = await done;

      expect(state.hasUpdate, isTrue);
      expect(state.sourceReleased, isFalse);
    });
  });
}

/// מסד מלא ואחריו השלמה: רושם אילו תוכניות דלתא הוחלו.
/// הבדיקה קוראת מהכונן דרך [client].
class _DriveCheckService extends FakeLibraryUpdateService {
  _DriveCheckService(super.plan, this.client);

  final http.Client client;

  @override
  Future<LibraryUpdatePlan> checkForUpdate({
    required bool allowPrerelease,
  }) async {
    checkCalls++;
    await client.get(Uri.parse('https://api.github.com/repos/o/r/releases'));
    return plan;
  }
}

class _FollowUpService extends FakeLibraryUpdateService {
  _FollowUpService(super.plan, {this.deltaError});

  final Object? deltaError;
  final deltaPlans = <LibraryUpdatePlan>[];

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    deltaPlans.add(plan);
    if (deltaError != null) throw deltaError!;
    return super.applyDeltaPlan(plan);
  }
}

/// מדווח שחרור מקור באמצע ההחלה, בין [release] ל-[finish].
class _ReleasingService extends FakeLibraryUpdateService {
  _ReleasingService(super.plan, this.release, this.finish);

  final Completer<void> release;
  final Completer<void> finish;

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    onProgress?.call(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        totalSteps: 1,
      ),
    );
    await release.future;
    onProgress?.call(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        totalSteps: 1,
        stage: 'upserts',
        sourceReleased: true,
      ),
    );
    await finish.future;
    return const LibraryDeltaApplyResult(changedBookIds: {1});
  }
}
