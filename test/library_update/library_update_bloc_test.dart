import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/foreground_work.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart'
    show DbReadWorkerNotReleased, LibraryDbNotReleased;
import 'package:otzaria/data/sqlite/sqlite3_api.dart' show SqliteException;
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/library_update/library_update_work_status.dart';
import 'package:otzaria/library_update/repository/library_update_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/library_update/services/github_rate_limit.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

class _FakeService implements LibraryUpdateService {
  final LibraryUpdatePlan plan;
  final bool throwOnCheck;
  final bool throwOnApply;

  /// שגיאה ספציפית לזריקה מ-checkForUpdate (קודמת ל-[throwOnCheck]).
  final Object? checkError;

  /// שגיאה ספציפית לזריקה מ-applyDeltaPlan (קודמת ל-[throwOnApply]).
  final Object? applyError;
  bool applyCalled = false;
  bool fullCalled = false;

  _FakeService(
    this.plan, {
    this.throwOnCheck = false,
    this.throwOnApply = false,
    this.applyError,
    this.checkError,
  });

  @override
  Future<LibraryUpdatePlan> checkForUpdate({
    required bool allowPrerelease,
  }) async {
    if (checkError != null) throw checkError!;
    if (throwOnCheck) throw Exception('check failed');
    return plan;
  }

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    applyCalled = true;
    if (applyError != null) throw applyError!;
    if (throwOnApply) throw Exception('apply failed');
    return const LibraryDeltaApplyResult(changedBookIds: {7, 12});
  }

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {
    fullCalled = true;
    if (throwOnApply) throw Exception('full failed');
  }

  /// מה שהמוריד ימצא לאחר כשל: קובץ חלקי להמשך או לא.
  bool resumable = false;

  @override
  Future<bool> hasResumableDownload(LibraryUpdatePlan plan) async => resumable;
}

/// הורדה מלאה שנעצרת על חוסר מקום — לבדיקת מיפוי השגיאה ב-BLoC.
class _DiskFullOnFullDownloadService extends _FakeService {
  _DiskFullOnFullDownloadService(super.plan);

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {
    fullCalled = true;
    throw const LibraryUpdateDiskSpaceException(
      'אין מספיק מקום פנוי בכונן: נדרש ~7.5GB, פנוי 2.0GB',
    );
  }
}

/// הורדה מלאה שנופלת על קטיעת רשת — [error] הוא החריגה שתיזרק.
class _NetworkFailingFullDownloadService extends _FakeService {
  _NetworkFailingFullDownloadService(super.plan, this.error);

  final Object error;

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {
    fullCalled = true;
    throw error;
  }
}

class _FullVerifyingService extends _FakeService {
  _FullVerifyingService(super.plan);

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {
    fullCalled = true;
    onProgress?.call(
      const LibraryUpdateProgress(phase: LibraryUpdatePhase.verifying),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class _CancellableFullService extends _FakeService {
  _CancellableFullService(super.plan, this.gate);

  final Completer<void> gate;

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {
    fullCalled = true;
    await gate.future;
    if (isCancelled?.call() ?? false) {
      throw const PatchDownloadCancelled();
    }
  }
}

class _DelayedResumeProbeService extends _CancellableFullService {
  _DelayedResumeProbeService(super.plan, super.gate);

  final probeStarted = Completer<void>();
  final probe = Completer<bool>();

  @override
  Future<bool> hasResumableDownload(LibraryUpdatePlan plan) {
    probeStarted.complete();
    return probe.future;
  }
}

class _FullRefreshFailingService extends _FakeService {
  _FullRefreshFailingService(super.plan);

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {
    fullCalled = true;
    onDbReplaced?.call();
    onProgress?.call(
      const LibraryUpdateProgress(phase: LibraryUpdatePhase.refreshing),
    );
    await Future<void>.delayed(Duration.zero);
    throw Exception('runtime refresh failed after DB replacement');
  }
}

class _GatedAfterFullReplacementService extends _FakeService {
  _GatedAfterFullReplacementService(super.plan, this.gate);

  final Completer<void> gate;

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {
    fullCalled = true;
    // repository אמיתי מדווח commit מיד אחרי rename, ורק אחרי reopen מדווח
    // refreshing. ה-gate מדמה את חלון ה-reopen שביניהם.
    onDbReplaced?.call();
    await gate.future;
    onProgress?.call(
      const LibraryUpdateProgress(phase: LibraryUpdatePhase.refreshing),
    );
  }
}

/// שירות שמדמה הורדה המדווחת התקדמות על כל chunk — לבדיקת ויסות ההצפה.
class _ChunkFloodService extends _FakeService {
  final void Function(int chunk)? beforeChunk;

  _ChunkFloodService(super.plan, {this.beforeChunk});

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    for (var i = 1; i <= 100; i++) {
      beforeChunk?.call(i);
      onProgress?.call(
        LibraryUpdateProgress(
          phase: LibraryUpdatePhase.downloading,
          totalSteps: 1,
          bytesDownloaded: i * 1000,
          bytesTotal: 100000,
        ),
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
    return const LibraryDeltaApplyResult(appliedSteps: 1);
  }
}

/// שירות שמדווח על שלב applying ואז נחסם — לבדיקת חסימת ביטול אחרי כתיבת DB.
class _GatedAtApplyService implements LibraryUpdateService {
  final LibraryUpdatePlan plan;
  final Completer<void> gate;
  final bool reportNextStepDownload;
  _GatedAtApplyService(
    this.plan,
    this.gate, {
    this.reportNextStepDownload = false,
  });

  @override
  Future<LibraryUpdatePlan> checkForUpdate({
    required bool allowPrerelease,
  }) async => plan;

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    onProgress?.call(
      const LibraryUpdateProgress(phase: LibraryUpdatePhase.applying),
    );
    if (reportNextStepDownload) {
      onProgress?.call(
        const LibraryUpdateProgress(
          phase: LibraryUpdatePhase.downloading,
          stepIndex: 1,
          totalSteps: 2,
        ),
      );
    }
    await gate
        .future; // מדמה apply ארוך; אחריו ה-DB עודכן — מתעלמים מ-isCancelled
    return const LibraryDeltaApplyResult(appliedSteps: 1);
  }

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {}

  @override
  Future<bool> hasResumableDownload(LibraryUpdatePlan plan) async => false;
}

/// שירות שמדמה רצף apply אמיתי: מדידת אימות ואז תת-שלב בלי מדידה — לבדיקת
/// ניקוי applyProgress שאריתי.
class _VerifyThenCommitService implements LibraryUpdateService {
  final LibraryUpdatePlan plan;
  _VerifyThenCommitService(this.plan);

  @override
  Future<LibraryUpdatePlan> checkForUpdate({
    required bool allowPrerelease,
  }) async => plan;

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    onProgress?.call(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        stage: 'verifyToHash',
        applyProgress: 0.5,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    onProgress?.call(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        stage: 'commit',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    return const LibraryDeltaApplyResult(appliedSteps: 1);
  }

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {}

  @override
  Future<bool> hasResumableDownload(LibraryUpdatePlan plan) async => false;
}

/// מדווח התקדמות שורות בתוך שלב ה-upserts — מד ההחלה של issue #1211.
class _UpsertProgressService extends _FakeService {
  _UpsertProgressService(super.plan);

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    applyCalled = true;
    onProgress?.call(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        stage: 'upserts',
      ),
    );
    for (final fraction in [0.25, 1.0]) {
      onProgress?.call(
        LibraryUpdateProgress(
          phase: LibraryUpdatePhase.applying,
          stage: 'upserts',
          applyProgress: fraction,
        ),
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
    return const LibraryDeltaApplyResult(appliedSteps: 1);
  }
}

/// שירות שבו applyDeltaPlan נחסם עד שמשחררים את ה-gate — לבדיקת race של ביטול.
class _GatedService implements LibraryUpdateService {
  final LibraryUpdatePlan plan;
  final Completer<void> gate;
  _GatedService(this.plan, this.gate);

  @override
  Future<LibraryUpdatePlan> checkForUpdate({
    required bool allowPrerelease,
  }) async => plan;

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    await gate.future; // נחסם עד שהבדיקה משחררת
    return const LibraryDeltaApplyResult(appliedSteps: 1);
  }

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {}

  @override
  Future<bool> hasResumableDownload(LibraryUpdatePlan plan) async => false;
}

/// שירות נלווים מזויף — רושם קריאות, ואופציונלית זורק או מדווח על שינוי.
class _FakeCompanionService extends CompanionAssetsService {
  _FakeCompanionService({this.throwOnRun = false, this.changed = false});
  final bool throwOnRun;
  final bool changed;
  int calls = 0;

  @override
  Future<bool> verifyAndUpdate({
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onDownloadProgress,
    bool Function()? isCancelled,
    String? libraryReleaseTag,
  }) async {
    calls++;
    if (throwOnRun) throw Exception('companion failed');
    onStatus?.call('בודק את התלמוד הבבלי', CompanionAssetPhase.checking);
    return changed;
  }
}

/// שירות נלווים שנחסם עד שחרור ה-gate — לבדיקת ביטול במהלך הריצה שלו.
class _GatedCompanionService extends CompanionAssetsService {
  _GatedCompanionService(this.gate, {this.changed = false});
  final Completer<void> gate;

  /// מדמה תלמוד/קטלוג שכבר שונו לפני שהביטול נקלט — הדגל המצטבר מוחזר.
  final bool changed;

  @override
  Future<bool> verifyAndUpdate({
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onDownloadProgress,
    bool Function()? isCancelled,
    String? libraryReleaseTag,
  }) async {
    onStatus?.call(
      'מוריד את התלמוד הבבלי',
      CompanionAssetPhase.downloading,
    );
    await gate.future;
    return changed;
  }
}

/// נלווים לתרחיש race: הקריאה הראשונה נחסמת ומחזירה שינוי (הנכס הוחלף לפני
/// הביטול); השנייה נחסמת ומחזירה false (הנכס כבר מעודכן).
class _RaceCompanionService extends CompanionAssetsService {
  _RaceCompanionService(this.firstGate, this.secondGate);
  final Completer<void> firstGate;
  final Completer<void> secondGate;
  int calls = 0;

  @override
  Future<bool> verifyAndUpdate({
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onDownloadProgress,
    bool Function()? isCancelled,
    String? libraryReleaseTag,
  }) async {
    calls++;
    if (calls == 1) {
      onStatus?.call(
        'מוריד את התלמוד הבבלי',
        CompanionAssetPhase.downloading,
      );
      await firstGate.future;
      return true;
    }
    await secondGate.future;
    return false;
  }
}

/// הטקסט שהמשתמש רואה בחיווי עדכון הספרייה.
String? _visibleText(LibraryUpdateState state) => libraryUpdateWorkStatusItem(
  state,
  onRetry: () {},
  onChooseDelta: () {},
  onChooseFullDownload: () {},
)?.message;

/// הדיסק התמלא בזמן כתיבת קובץ — ERROR_DISK_FULL ב-Windows, ENOSPC במקומות אחרים.
FileSystemException _diskFullWrite() => FileSystemException(
  'Write failed',
  'seforim.db.zst',
  OSError(
    'There is not enough space on the disk.',
    Platform.isWindows ? 112 : 28,
  ),
);

LibraryUpdateBloc _bloc(
  LibraryUpdateService service, {
  bool offline = false,
  bool updatesEnabled = true,
  bool prerelease = false,
  CompanionAssetsService? companionAssets,
  // ברירת המחדל "מחובר" מונעת גישת רשת אמיתית בבדיקות מסלולי הכשל.
  bool hasInternet = true,
  bool? sourceReachable,
  DateTime Function()? now,
  void Function()? onCheckSucceeded,
  ForegroundWork? foregroundWork,
}) => LibraryUpdateBloc(
  repository: service,
  isOfflineMode: () => offline,
  areUpdatesEnabled: () => updatesEnabled,
  allowPrerelease: () => prerelease,
  companionAssets: companionAssets,
  hasInternet: () async => hasInternet,
  isSourceReachable: () async => sourceReachable ?? hasInternet,
  onCheckSucceeded: onCheckSucceeded,
  now: now,
  foregroundWork: foregroundWork,
);

int _checkSucceededCalls = 0;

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
  final deltaWithFallbackPlan = LibraryUpdatePlan.delta(
    localVersion: 1,
    targetVersion: 3,
    steps: const [],
    fullDbAsset: const ReleaseAsset(
      name: 'seforim.db.zst',
      downloadUrl: 'https://x',
      size: 1200000000,
    ),
    fullDbReleaseTag: 'v3',
  );
  PatchEdge edge(int from, int to) => PatchEdge(
    manifest: DeltaManifest(
      fromVersion: from,
      toVersion: to,
      fromSchemaVersion: 5,
      toSchemaVersion: 5,
      fromContentHash: 'a',
      toContentHash: 'b',
      patchFiles: const [],
    ),
    patchFileUrls: const {},
    manifestUrl:
        'https://github.com/Otzaria/SeforimLibrary/releases/download/'
        'v$to-t/patch-v$from-v$to.db.zst.manifest.json',
  );
  final twoStepPlan = LibraryUpdatePlan.delta(
    localVersion: 1,
    targetVersion: 3,
    steps: [edge(1, 2), edge(2, 3)],
  );
  final heavyDeltaWithFullPlan = LibraryUpdatePlan.delta(
    localVersion: 23,
    targetVersion: 27,
    steps: const [],
    fullDbAsset: const ReleaseAsset(
      name: 'seforim.db.zst',
      downloadUrl: 'https://x',
      size: 1500000000,
    ),
    fullDbReleaseTag: 'v27',
    heavyDeltaReason: 'מסלול הדלתא פורס 3.0GB לעומת DB מקומי בגודל 5.5GB',
  );
  final heavyDeltaWithoutFullPlan = LibraryUpdatePlan.delta(
    localVersion: 23,
    targetVersion: 27,
    steps: const [],
    heavyDeltaReason: 'מסלול הדלתא פורס 3.0GB לעומת DB מקומי בגודל 5.5GB',
  );
  final blockedPlan = LibraryUpdatePlan.blocked(
    localVersion: 1,
    targetVersion: 3,
    reason: 'schema לא תואם',
  );

  group('LibraryUpdateBloc', () {
    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'בדיקה שהצליחה (גם "אין עדכון") מדווחת ל-onCheckSucceeded',
      build: () => _bloc(
        _FakeService(nonePlan),
        onCheckSucceeded: () => _checkSucceededCalls++,
      ),
      setUp: () => _checkSucceededCalls = 0,
      act: (b) => b.add(const StartLibraryUpdate()),
      verify: (_) => expect(_checkSucceededCalls, 1),
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'בדיקה שנכשלה אינה מדווחת ל-onCheckSucceeded - הניסיון הבא בעלייה הבאה',
      build: () => _bloc(
        _FakeService(nonePlan, throwOnCheck: true),
        onCheckSucceeded: () => _checkSucceededCalls++,
      ),
      setUp: () => _checkSucceededCalls = 0,
      act: (b) => b.add(const StartLibraryUpdate()),
      wait: const Duration(milliseconds: 20),
      verify: (_) => expect(_checkSucceededCalls, 0),
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'מצב לא מקוון → idle עם הודעה, לא בודק',
      build: () => _bloc(_FakeService(nonePlan), offline: true),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.idle,
        ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'עדכונים מושבתים → idle',
      build: () => _bloc(_FakeService(nonePlan), updatesEnabled: false),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.idle,
        ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'plan none → completed בלי hasUpdate',
      build: () => _bloc(_FakeService(nonePlan)),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.hasUpdate, 'hasUpdate', false),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'plan delta → מבצע apply ומסיים עם hasUpdate',
      build: () => _bloc(_FakeService(deltaPlan)),
      act: (b) => b.add(const StartLibraryUpdate()),
      verify: (b) => expect((b.repository as _FakeService).applyCalled, isTrue),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.hasUpdate, 'hasUpdate', true),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'דלתא שהושלמה מדווחת את תגי ה-releases שהוחלו ("מה חדש בספרים")',
      build: () => _bloc(_FakeService(twoStepPlan)),
      act: (b) => b.add(const StartLibraryUpdate()),
      skip: 1,
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.appliedReleaseTags, 'tags', ['v2-t', 'v3-t']),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'דלתא חלקית שנכשלה מדווחת רק את תגי הצעדים שהוחלו',
      build: () => _bloc(
        _FakeService(
          twoStepPlan,
          applyError: PartiallyAppliedLibraryDeltaException(
            cause: Exception('step 2 failed'),
            appliedResult: const LibraryDeltaApplyResult(appliedSteps: 1),
          ),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      skip: 1,
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having((s) => s.hasUpdate, 'hasUpdate', true)
            .having((s) => s.appliedReleaseTags, 'tags', ['v2-t']),
      ],
    );

    final refreshError = LibraryDbNotReleased(
      LibraryMessages.libraryRefreshDbBusy,
    );
    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'תור מלא ברענון מציג שהדלתא נשמרה ומדווח את הספרים שהשתנו',
      build: () => _bloc(
        _FakeService(
          twoStepPlan,
          applyError: PartiallyAppliedLibraryDeltaException(
            cause: refreshError,
            refreshError: refreshError,
            appliedResult: const LibraryDeltaApplyResult(
              appliedSteps: 2,
              changedBookIds: {5},
            ),
          ),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      skip: 1,
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having(
              (s) => s.message,
              'message',
              LibraryMessages.updateSavedRefreshFailed,
            )
            .having(
              (s) => s.errorMessage,
              'detail',
              LibraryMessages.libraryRefreshDbBusy,
            )
            .having((s) => s.hasUpdate, 'hasUpdate', true)
            .having((s) => s.changedBookIds, 'changed ids', {5})
            .having((s) => s.appliedReleaseTags, 'tags', ['v2-t', 'v3-t']),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'סירוב להורדה מלאה אחרי דלתא חלקית שומר את התגים שהוחלו',
      build: () => _bloc(_FakeService(fullPlan)),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
        hasUpdate: true,
        appliedReleaseTags: const ['v2-t'],
      ),
      act: (b) => b.add(const DeclineFullDownload()),
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.appliedReleaseTags, 'tags', ['v2-t']),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'הורדה מלאה שהושלמה מוסיפה את תג ה-DB המלא לתגים שכבר הוחלו',
      build: () => _bloc(_FakeService(fullPlan)),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
        hasUpdate: true,
        appliedReleaseTags: const ['v2-t'],
      ),
      act: (b) => b.add(const ConfirmFullDownload()),
      skip: 1,
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.appliedReleaseTags, 'tags', ['v2-t', 'v3']),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'אין עדכון — אין תגים',
      build: () => _bloc(_FakeService(nonePlan)),
      act: (b) => b.add(const StartLibraryUpdate()),
      skip: 1,
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.appliedReleaseTags,
          'tags',
          isEmpty,
        ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'דלתא כבדה עם DB מלא זמין → needsRouteChoice, בלי להריץ apply',
      build: () => _bloc(_FakeService(heavyDeltaWithFullPlan)),
      act: (b) => b.add(const StartLibraryUpdate()),
      verify: (b) =>
          expect((b.repository as _FakeService).applyCalled, isFalse),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having(
              (s) => s.status,
              'status',
              LibraryUpdateStatus.needsRouteChoice,
            )
            .having((s) => s.plan, 'plan', heavyDeltaWithFullPlan)
            .having((s) => s.message, 'message', contains('עדכון דלתא'))
            .having((s) => s.message, 'message', contains('הורדה מלאה')),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'ConfirmHeavyDelta → מריץ את מסלול הדלתא שנבחר',
      build: () => _bloc(_FakeService(heavyDeltaWithFullPlan)),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsRouteChoice,
        plan: heavyDeltaWithFullPlan,
      ),
      act: (b) => b.add(const ConfirmHeavyDelta()),
      verify: (b) {
        final service = b.repository as _FakeService;
        expect(service.applyCalled, isTrue);
        expect(service.fullCalled, isFalse);
      },
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.downloading,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.hasUpdate, 'hasUpdate', true),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'ConfirmFullDownload מבחירת מסלול → עובר לתוכנית ההורדה המלאה',
      build: () => _bloc(_FakeService(heavyDeltaWithFullPlan)),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsRouteChoice,
        plan: heavyDeltaWithFullPlan,
      ),
      act: (b) => b.add(const ConfirmFullDownload()),
      verify: (b) {
        final service = b.repository as _FakeService;
        expect(service.fullCalled, isTrue);
        expect(service.applyCalled, isFalse);
      },
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.downloading)
            .having(
              (s) => s.plan?.kind,
              'plan.kind',
              LibraryUpdatePlanKind.fullDownload,
            ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.isFullDownloadPlan, 'isFullDownloadPlan', true),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'דלתא כבדה בלי DB מלא → רצה אוטומטית, אין ממה לבחור',
      build: () => _bloc(_FakeService(heavyDeltaWithoutFullPlan)),
      act: (b) => b.add(const StartLibraryUpdate()),
      verify: (b) => expect((b.repository as _FakeService).applyCalled, isTrue),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.hasUpdate, 'hasUpdate', true),
      ],
    );

    test('דלתא כבדה בלי חלופה — הודעת ההחלה נושאת את האזהרה', () async {
      final bloc = _bloc(_UpsertProgressService(heavyDeltaWithoutFullPlan));
      final seen = <LibraryUpdateState>[];
      final sub = bloc.stream.listen(seen.add);

      bloc.add(const StartLibraryUpdate());
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(
        seen.where(
          (s) =>
              s.status == LibraryUpdateStatus.applying &&
              s.message ==
                  LibraryMessages.applyStageWithHeavyDeltaNotice(
                    'מוסיף ומעדכן רשומות',
                  ),
        ),
        isNotEmpty,
      );
      await sub.cancel();
      await bloc.close();
    });

    test('התקדמות שורות ב-upserts מגיעה ל-applyProgress', () async {
      // שעון קופץ — ויסות ההתקדמות (200ms) חוסם אירועים באותו שלב.
      var tick = DateTime(2026);
      final bloc = _bloc(
        _UpsertProgressService(deltaPlan),
        now: () => tick = tick.add(const Duration(milliseconds: 250)),
      );
      final seen = <LibraryUpdateState>[];
      final sub = bloc.stream.listen(seen.add);

      bloc.add(const StartLibraryUpdate());
      await Future<void>.delayed(const Duration(milliseconds: 60));

      final applying = seen
          .where((s) => s.status == LibraryUpdateStatus.applying)
          .toList();
      expect(applying.map((s) => s.applyProgress), [null, 0.25, 1.0]);
      expect(applying.last.message, 'מוסיף ומעדכן רשומות');
      await sub.cancel();
      await bloc.close();
    });

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'plan fullDownload → needsFullConfirmation עם plan',
      build: () => _bloc(_FakeService(fullPlan)),
      act: (b) => b.add(const StartLibraryUpdate()),
      verify: (b) =>
          expect((b.repository as _FakeService).applyCalled, isFalse),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having(
              (s) => s.status,
              'status',
              LibraryUpdateStatus.needsFullConfirmation,
            )
            .having((s) => s.plan, 'plan', isNotNull),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'plan blocked → blocked',
      build: () => _bloc(_FakeService(blockedPlan)),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.blocked)
            .having(
              (s) => s.plan?.blockReason,
              'blockReason',
              LibraryUpdateBlockReason.other,
            )
            .having((s) => s.isUnsupportedByAppVersion, 'unsupported', false),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'plan blocked בגלל גרסת תוכנה → מסומן כלא נתמך',
      build: () => _bloc(
        _FakeService(
          LibraryUpdatePlan.blocked(
            localVersion: 1,
            targetVersion: 3,
            reason: 'נדרש עדכון תוכנה',
            blockReason: LibraryUpdateBlockReason.appUpdateRequired,
          ),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      skip: 1,
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.blocked)
            .having((s) => s.isUnsupportedByAppVersion, 'unsupported', true),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'שגיאה בבדיקה → error',
      build: () => _bloc(_FakeService(nonePlan, throwOnCheck: true)),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.error,
        ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'חסימת מכסה של GitHub → הודעה עם זמן ההמתנה במקום 403 גולמי',
      build: () => _bloc(
        _FakeService(
          nonePlan,
          checkError: GithubRateLimitException(
            resetAt: DateTime.now().add(
              const Duration(minutes: 9, seconds: 30),
            ),
          ),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      skip: 1,
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              LibraryMessages.updateRateLimited(10),
            ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'שגיאה ב-apply → error',
      build: () => _bloc(_FakeService(deltaPlan, throwOnApply: true)),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.error,
        ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'כשל בבדיקה בלי אינטרנט → מנותק ולא שגיאה',
      build: () =>
          _bloc(_FakeService(nonePlan, throwOnCheck: true), hasInternet: false),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.disconnected)
            .having(
              (s) => s.message,
              'message',
              LibraryMessages.noInternetConnection,
            )
            .having((s) => s.errorMessage, 'errorMessage', isNull),
      ],
    );

    // רשת מסוננת: יש אינטרנט אך GitHub חסום — שגיאה בכל עלייה היא רעש
    // שאין למשתמש מה לעשות איתו (issue #1027).
    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'כשל בבדיקה כששרת העדכונים חסום → מנותק ולא שגיאה',
      build: () => _bloc(
        _FakeService(nonePlan, throwOnCheck: true),
        sourceReachable: false,
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.disconnected)
            .having(
              (s) => s.message,
              'message',
              LibraryMessages.updateSourceUnreachable,
            )
            .having((s) => s.errorMessage, 'errorMessage', isNull),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'כשל ב-apply בלי אינטרנט נשאר שגיאה מקומית',
      build: () => _bloc(
        _FakeService(deltaPlan, throwOnApply: true),
        hasInternet: false,
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.error,
        ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'כשל בהורדה מלאה בלי אינטרנט נשאר שגיאה מקומית',
      build: () =>
          _bloc(_FakeService(fullPlan, throwOnApply: true), hasInternet: false),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
      ),
      act: (b) => b.add(const ConfirmFullDownload()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.downloading,
        ),
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.error,
        ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'אימות DB מלא נשאר מצב עבודה גלוי',
      build: () => _bloc(_FullVerifyingService(fullPlan)),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
      ),
      act: (b) => b.add(const ConfirmFullDownload()),
      wait: const Duration(milliseconds: 30),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.downloading,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.applying)
            .having((s) => s.message, 'message', 'מאמת קובץ עדכון'),
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.completed,
        ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'מצב מנותק אינו חוסם ניסיון חוזר — לחיצה מתחילה בדיקה חדשה',
      build: () => _bloc(_FakeService(nonePlan)),
      seed: () =>
          const LibraryUpdateState(status: LibraryUpdateStatus.disconnected),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.completed,
        ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'חזרת החיבור אחרי ניתוק → העדכון מתבצע ומצב המנותק נעלם',
      build: () => _bloc(_FakeService(deltaPlan)),
      seed: () =>
          const LibraryUpdateState(status: LibraryUpdateStatus.disconnected),
      act: (b) => b.add(const StartLibraryUpdate()),
      verify: (b) {
        expect((b.repository as _FakeService).applyCalled, isTrue);
        expect(b.state.status, LibraryUpdateStatus.completed);
        expect(b.state.hasUpdate, isTrue);
      },
    );

    test('מצב מנותק אינו busy — לא מוצג כעבודה פעילה', () {
      const state = LibraryUpdateState(
        status: LibraryUpdateStatus.disconnected,
      );
      expect(state.isBusy, isFalse);
    });

    test('בדיקת החיבור נקראת רק אחרי כשל, לא במסלול התקין', () async {
      var probes = 0;
      final bloc = LibraryUpdateBloc(
        repository: _FakeService(nonePlan),
        isOfflineMode: () => false,
        areUpdatesEnabled: () => true,
        allowPrerelease: () => false,
        hasInternet: () async {
          probes++;
          return true;
        },
        isSourceReachable: () async {
          probes++;
          return true;
        },
      );
      bloc.add(const StartLibraryUpdate());
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(bloc.state.status, LibraryUpdateStatus.completed);
      expect(probes, 0, reason: 'בדיקת רשת עולה זמן — אסור במסלול המוצלח');
      await bloc.close();
    });

    test('כשל אחרי סגירת ה-bloc אינו פולט state', () async {
      final probeGate = Completer<bool>();
      final bloc = LibraryUpdateBloc(
        repository: _FakeService(nonePlan, throwOnCheck: true),
        isOfflineMode: () => false,
        areUpdatesEnabled: () => true,
        allowPrerelease: () => false,
        hasInternet: () => probeGate.future,
        isSourceReachable: () => probeGate.future,
      );
      bloc.add(const StartLibraryUpdate());
      await Future<void>.delayed(const Duration(milliseconds: 20));

      await bloc.close();
      probeGate.complete(false); // הבדיקה חוזרת אחרי הסגירה
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.status, LibraryUpdateStatus.checking);
    });

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'חוסר מקום בהורדה מלאה → אותה שגיאת מקום כמו בדלתא',
      build: () => _bloc(_DiskFullOnFullDownloadService(fullPlan)),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
      ),
      act: (b) => b.add(const ConfirmFullDownload()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.downloading,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having(
              (s) => s.message,
              'message',
              LibraryMessages.updateDiskSpaceError,
            )
            .having((s) => s.errorMessage, 'errorMessage', contains('7.5GB')),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'דיסק מלא באמצע הורדה מלאה → הודעת מקום בעברית, בלי טקסט גולמי (issue #4395)',
      build: () =>
          _bloc(_NetworkFailingFullDownloadService(fullPlan, _diskFullWrite())),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
      ),
      act: (b) => b.add(const ConfirmFullDownload()),
      skip: 1,
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having(
              _visibleText,
              'visible text',
              LibraryMessages.updateDiskSpaceError,
            ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'קטיעת רשת בהורדה מלאה → פרט הכשל הוא ההודעה העברית של ה-updater',
      build: () => _bloc(
        _NetworkFailingFullDownloadService(
          fullPlan,
          const PatchNetworkException(
            SocketException('Connection closed before full header'),
          ),
        ),
      ),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
      ),
      act: (b) => b.add(const ConfirmFullDownload()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.downloading,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having((s) => s.message, 'message', 'שגיאה בהורדה המלאה')
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              'החיבור לרשת נקטע במהלך ההורדה',
            ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'SocketException גולמית בהורדה מלאה → טקסט עברי קצר, לא toString',
      build: () => _bloc(
        _NetworkFailingFullDownloadService(
          fullPlan,
          const SocketException('Connection reset by peer'),
        ),
      ),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
      ),
      act: (b) => b.add(const ConfirmFullDownload()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.downloading,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              LibraryMessages.updateNetworkInterrupted,
            ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'ConfirmFullDownload → מבצע הורדה מלאה ומסיים עם hasUpdate',
      build: () => _bloc(_FakeService(fullPlan)),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
      ),
      act: (b) => b.add(const ConfirmFullDownload()),
      verify: (b) => expect((b.repository as _FakeService).fullCalled, isTrue),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.downloading,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.hasUpdate, 'hasUpdate', true),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'כשל בהורדה מלאה אחרי דלתא חלקית שומר את השינויים לריענון',
      build: () => _bloc(_FakeService(fullPlan, throwOnApply: true)),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
        hasUpdate: true,
        changedBookIds: const {7},
        requiresFullIndexRefresh: true,
      ),
      act: (b) => b.add(const ConfirmFullDownload()),
      expect: () => [
        isA<LibraryUpdateState>()
            .having(
              (s) => s.status,
              'status',
              LibraryUpdateStatus.downloading,
            )
            .having((s) => s.hasUpdate, 'hasUpdate', true),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having((s) => s.hasUpdate, 'hasUpdate', true)
            .having((s) => s.changedBookIds, 'changedBookIds', const {7})
            .having(
              (s) => s.requiresFullIndexRefresh,
              'requiresFullIndexRefresh',
              true,
            ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'כשל refresh אחרי החלפת DB מלאה רגילה דורש ריענון ו-reconcile מלא',
      build: () => _bloc(_FullRefreshFailingService(fullPlan)),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
      ),
      act: (b) => b.add(const ConfirmFullDownload()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.downloading,
        ),
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.refreshing,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having((s) => s.hasUpdate, 'hasUpdate', true)
            .having(
              (s) => s.requiresFullIndexRefresh,
              'requiresFullIndexRefresh',
              true,
            )
            .having(
              (s) => s.plan?.kind,
              'plan.kind',
              LibraryUpdatePlanKind.fullDownload,
            ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'כשל refresh אחרי fallback חלקי משדרג ל-reconcile מלא של ה-DB שהוחלף',
      build: () => _bloc(_FullRefreshFailingService(fullPlan)),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
        hasUpdate: true,
        changedBookIds: const {7},
      ),
      act: (b) => b.add(const ConfirmFullDownload()),
      expect: () => [
        isA<LibraryUpdateState>()
            .having(
              (s) => s.status,
              'status',
              LibraryUpdateStatus.downloading,
            )
            .having((s) => s.hasUpdate, 'hasUpdate', true),
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.refreshing,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having((s) => s.hasUpdate, 'hasUpdate', true)
            .having((s) => s.changedBookIds, 'changedBookIds', const {7})
            .having(
              (s) => s.requiresFullIndexRefresh,
              'requiresFullIndexRefresh',
              true,
            )
            .having(
              (s) => s.plan?.kind,
              'plan.kind',
              LibraryUpdatePlanKind.fullDownload,
            ),
      ],
    );

    late Completer<void> fullReplacementGate;
    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'cancel ו-reset חסומים סינכרונית אחרי החלפת DB מלאה',
      setUp: () => fullReplacementGate = Completer<void>(),
      build: () => _bloc(
        _GatedAfterFullReplacementService(fullPlan, fullReplacementGate),
      ),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
      ),
      act: (b) async {
        b.add(const ConfirmFullDownload());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        b.add(const ResetLibraryUpdate());
        b.add(const CancelLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        fullReplacementGate.complete();
      },
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.downloading,
        ),
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.refreshing,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.hasUpdate, 'hasUpdate', true),
      ],
    );

    late Completer<void> cancelFullGate;
    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'ביטול הורדה מלאה אחרי דלתא חלקית שומר את השינויים לריענון',
      setUp: () => cancelFullGate = Completer<void>(),
      build: () => _bloc(_CancellableFullService(fullPlan, cancelFullGate)),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
        hasUpdate: true,
        changedBookIds: const {7},
        requiresFullIndexRefresh: true,
      ),
      act: (b) async {
        b.add(const ConfirmFullDownload());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        b.add(const CancelLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        cancelFullGate.complete();
      },
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<LibraryUpdateState>()
            .having(
              (s) => s.status,
              'status',
              LibraryUpdateStatus.downloading,
            )
            .having((s) => s.hasUpdate, 'hasUpdate', true),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.hasUpdate, 'hasUpdate', true)
            .having((s) => s.changedBookIds, 'changedBookIds', const {7})
            .having(
              (s) => s.requiresFullIndexRefresh,
              'requiresFullIndexRefresh',
              true,
            ),
      ],
    );

    test(
      'ביטול במהלך עדכון → ריצה ישנה לא פולטת completed (operation token)',
      () async {
        final gate = Completer<void>();
        final bloc = _bloc(_GatedService(deltaPlan, gate));
        final seen = <LibraryUpdateStatus>[];
        final sub = bloc.stream.listen((s) => seen.add(s.status));

        bloc.add(const StartLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        // הריצה תקועה ב-applyDeltaPlan (gate). מבטלים ומתחילים מחדש מושגית.
        bloc.add(const CancelLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.status, LibraryUpdateStatus.idle);

        gate.complete(); // הריצה הישנה ממשיכה — אך opId כבר התיישן
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(
          seen.contains(LibraryUpdateStatus.completed),
          isFalse,
          reason: 'ריצה שבוטלה לא אמורה לפלוט completed',
        );
        expect(bloc.state.status, LibraryUpdateStatus.idle);
        await sub.cancel();
        await bloc.close();
      },
    );

    test(
      'ביטול בשלב applying (דלתא) נחסם — ה-DB עודכן ולכן פולט completed',
      () async {
        final gate = Completer<void>();
        final bloc = _bloc(_GatedAtApplyService(deltaPlan, gate));
        final seen = <LibraryUpdateStatus>[];
        final sub = bloc.stream.listen((s) => seen.add(s.status));

        bloc.add(const StartLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.status, LibraryUpdateStatus.applying);

        // ניסיון ביטול אחרי שהחלה ל-DB התחילה — חייב להיחסם.
        bloc.add(const CancelLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          bloc.state.status,
          LibraryUpdateStatus.applying,
          reason: 'ביטול בשלב applying אמור להיחסם',
        );

        gate.complete(); // ה-apply מסתיים, ה-DB עודכן
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(bloc.state.status, LibraryUpdateStatus.completed);
        expect(
          bloc.state.hasUpdate,
          isTrue,
          reason: 'עדכון שהושלם חייב להפעיל ריענון ספרייה/אינדוקס',
        );
        expect(
          seen.contains(LibraryUpdateStatus.idle),
          isFalse,
          reason: 'ביטול שנחסם לא אמור להחזיר ל-idle',
        );
        await sub.cancel();
        await bloc.close();
      },
    );

    test(
      'ביטול נשאר חסום בהורדת צעד מאוחר אחרי שצעד ראשון כבר נכתב',
      () async {
        final gate = Completer<void>();
        final bloc = _bloc(
          _GatedAtApplyService(
            deltaPlan,
            gate,
            reportNextStepDownload: true,
          ),
        );

        bloc.add(const StartLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.status, LibraryUpdateStatus.downloading);
        expect(bloc.state.stepIndex, 1);

        bloc.add(const ResetLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          bloc.state.status,
          LibraryUpdateStatus.downloading,
          reason: 'אחרי כתיבת צעד ראשון גם reset אסור עד סוף המסלול',
        );

        bloc.add(const CancelLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          bloc.state.status,
          LibraryUpdateStatus.downloading,
          reason: 'אחרי כתיבת צעד ראשון אסור לבטל גם בזמן הורדת הצעד הבא',
        );

        gate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.status, LibraryUpdateStatus.completed);
        expect(bloc.state.hasUpdate, isTrue);
        await bloc.close();
      },
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'הקבצים הנלווים נבדקים אחרי עדכון דלתא, לפני completed',
      build: () => _bloc(
        _FakeService(deltaPlan),
        companionAssets: _FakeCompanionService(),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      verify: (b) =>
          expect((b.companionAssets as _FakeCompanionService).calls, 1),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>().having(
          (s) => s.message,
          'message',
          'בודק את התלמוד הבבלי',
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.hasUpdate, 'hasUpdate', true),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'הקבצים הנלווים נבדקים גם כשאין עדכון (plan none)',
      build: () => _bloc(
        _FakeService(nonePlan),
        companionAssets: _FakeCompanionService(),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      verify: (b) =>
          expect((b.companionAssets as _FakeCompanionService).calls, 1),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>().having(
          (s) => s.message,
          'message',
          'בודק את התלמוד הבבלי',
        ),
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.completed,
        ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'plan none אך הנלווים עדכנו בפועל → completed עם hasUpdate (ריענון)',
      build: () => _bloc(
        _FakeService(nonePlan),
        companionAssets: _FakeCompanionService(changed: true),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>().having(
          (s) => s.message,
          'message',
          'בודק את התלמוד הבבלי',
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.hasUpdate, 'hasUpdate', true),
      ],
    );

    test(
      'plan none: ביטול בזמן הנלווים שכבר שינו את הספרייה → completed עם hasUpdate',
      () async {
        final gate = Completer<void>();
        final bloc = _bloc(
          _FakeService(nonePlan),
          companionAssets: _GatedCompanionService(gate, changed: true),
        );

        bloc.add(const StartLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.message, 'מוריד את התלמוד הבבלי');
        bloc.add(const CancelLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.message, 'העדכון בוטל');

        // השירות מחזיר את הדגל המצטבר — תלמוד/קטלוג כבר שונו לפני הביטול.
        gate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(bloc.state.status, LibraryUpdateStatus.completed);
        expect(
          bloc.state.hasUpdate,
          isTrue,
          reason: 'הספרייה כבר השתנתה — ביטול לא יכול לאבד את הריענון/אינדוקס',
        );
        await bloc.close();
      },
    );

    test(
      'plan none: ביטול והתחלה מיידית של ריצה חדשה → השינוי מהריצה שבוטלה מדווח',
      () async {
        final firstGate = Completer<void>();
        final secondGate = Completer<void>();
        final bloc = _bloc(
          _FakeService(nonePlan),
          companionAssets: _RaceCompanionService(firstGate, secondGate),
        );

        bloc.add(const StartLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.message, 'מוריד את התלמוד הבבלי');
        bloc.add(const CancelLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.message, 'העדכון בוטל');

        // המשתמש לוחץ שוב "עדכון" לפני שהריצה הישנה חזרה — הריצה החדשה busy.
        bloc.add(const StartLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.isBusy, isTrue);

        // הריצה הישנה חוזרת עם שינוי, אך לא פולטת כי הריצה החדשה busy.
        firstGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.isBusy, isTrue);

        // הריצה החדשה רואה את הנכס כבר מעודכן — אך חייבת לדווח את השינוי השמור.
        secondGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.status, LibraryUpdateStatus.completed);
        expect(
          bloc.state.hasUpdate,
          isTrue,
          reason: 'הספרייה השתנתה בריצה שבוטלה — הריענון/אינדוקס לא יכולים ללכת לאיבוד',
        );
        await bloc.close();
      },
    );

    test(
      'plan none: ביטול בזמן נלווים שלא שינו דבר → נשאר מבוטל, בלי completed',
      () async {
        final gate = Completer<void>();
        final bloc = _bloc(
          _FakeService(nonePlan),
          companionAssets: _GatedCompanionService(gate),
        );

        bloc.add(const StartLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        bloc.add(const CancelLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));

        gate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(bloc.state.status, LibraryUpdateStatus.idle);
        expect(
          bloc.state.message,
          'העדכון בוטל',
          reason: 'שום דבר לא השתנה — אין לפלוט completed מריצה שבוטלה',
        );
        await bloc.close();
      },
    );

    test(
      'ביטול בשלב הנלווים אחרי עדכון דלתא → עדיין completed עם hasUpdate',
      () async {
        final gate = Completer<void>();
        final bloc = _bloc(
          _FakeService(deltaPlan),
          companionAssets: _GatedCompanionService(gate),
        );
        final seen = <LibraryUpdateStatus>[];
        final sub = bloc.stream.listen((s) => seen.add(s.status));

        bloc.add(const StartLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        // ה-DB כבר עודכן; הריצה תקועה בהורדת הנלווים והמשתמש מבטל.
        expect(bloc.state.message, 'מוריד את התלמוד הבבלי');
        bloc.add(const CancelLibraryUpdate());
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(bloc.state.status, LibraryUpdateStatus.completed);
        expect(
          bloc.state.hasUpdate,
          isTrue,
          reason: 'ה-DB הוחלף — ביטול הנלווים לא יכול לאבד את הריענון/אינדוקס',
        );
        expect(seen.contains(LibraryUpdateStatus.idle), isFalse);

        gate.complete(); // הריצה הישנה מסתיימת — לא דורסת את ה-state
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(bloc.state.status, LibraryUpdateStatus.completed);
        await sub.cancel();
        await bloc.close();
      },
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'כשל בקבצים הנלווים לא מפיל את העדכון — עדיין completed',
      build: () => _bloc(
        _FakeService(deltaPlan),
        companionAssets: _FakeCompanionService(throwOnRun: true),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.hasUpdate, 'hasUpdate', true),
      ],
    );

    test('אירוע stage בלי מדידה מנקה applyProgress שאריתי מהאימות', () async {
      final bloc = _bloc(_VerifyThenCommitService(deltaPlan));
      final seen = <LibraryUpdateState>[];
      final sub = bloc.stream.listen(seen.add);

      bloc.add(const StartLibraryUpdate());
      await Future<void>.delayed(const Duration(milliseconds: 60));

      final applying = seen
          .where((s) => s.status == LibraryUpdateStatus.applying)
          .toList();
      expect(applying, hasLength(2));
      expect(applying[0].applyProgress, 0.5);
      expect(
        applying[1].applyProgress,
        isNull,
        reason:
            'commit ללא מדידה חייב לנקות את אחוז האימות הקודם, '
            'אחרת המד מציג ערך שאריתי',
      );
      await sub.cancel();
      await bloc.close();
    });

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'StartLibraryUpdate בזמן busy → מתעלם (guard נגד עדכון כפול)',
      build: () => _bloc(_FakeService(deltaPlan)),
      seed: () =>
          const LibraryUpdateState(status: LibraryUpdateStatus.checking),
      act: (b) => b.add(const StartLibraryUpdate()),
      verify: (b) =>
          expect((b.repository as _FakeService).applyCalled, isFalse),
      expect: () => const <LibraryUpdateState>[],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'DeclineFullDownload → ממשיך עם הנוכחי, בלי הורדה',
      build: () => _bloc(_FakeService(fullPlan)),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
      ),
      act: (b) => b.add(const DeclineFullDownload()),
      verify: (b) => expect((b.repository as _FakeService).fullCalled, isFalse),
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.hasUpdate, 'hasUpdate', false),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'DeclineFullDownload שומר שינויי דלתא חלקיים לצורך ריענון',
      build: () => _bloc(_FakeService(fullPlan)),
      seed: () => LibraryUpdateState(
        status: LibraryUpdateStatus.needsFullConfirmation,
        plan: fullPlan,
        hasUpdate: true,
        changedBookIds: const {7},
        requiresFullIndexRefresh: true,
      ),
      act: (b) => b.add(const DeclineFullDownload()),
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.completed)
            .having((s) => s.hasUpdate, 'hasUpdate', true)
            .having((s) => s.changedBookIds, 'changedBookIds', const {7})
            .having(
              (s) => s.requiresFullIndexRefresh,
              'requiresFullIndexRefresh',
              true,
            ),
      ],
    );
    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'סטיית תוכן ב-apply עם fallback → needsFullConfirmation עם תוכנית מלאה',
      build: () => _bloc(
        _FakeService(
          deltaWithFallbackPlan,
          applyError: const PatchApplyException(
            'hash לא תואם',
            hashMismatchStage: PatchHashMismatchStage.fromContentHash,
          ),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having(
              (s) => s.status,
              'status',
              LibraryUpdateStatus.needsFullConfirmation,
            )
            .having(
              (s) => s.plan?.kind,
              'plan.kind',
              LibraryUpdatePlanKind.fullDownload,
            )
            .having(
              (s) => s.message,
              'message',
              contains('תוכן הספרייה המקומית שונה'),
            ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'חוסר מקום בדלתא → שגיאת מקום, ולא הצעת הורדה מלאה',
      build: () => _bloc(
        _FakeService(
          deltaWithFallbackPlan,
          applyError: const LibraryUpdateDiskSpaceException(
            'אין מספיק מקום פנוי בכונן: נדרש ~3.0GB, פנוי 1.0GB',
          ),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having(
              (s) => s.message,
              'message',
              LibraryMessages.updateDiskSpaceError,
            )
            .having((s) => s.errorMessage, 'errorMessage', contains('3.0GB')),
      ],
    );

    // הבדיקה המקדימה עברה, והדיסק התמלא רק בזמן הכתיבה עצמה.
    for (final (label, error) in <(String, Object)>[
      (
        'SQLITE_FULL',
        SqliteException(
          extendedResultCode: 13,
          message: 'database or disk is full',
        ),
      ),
      (
        'SQLITE_FULL עטוף',
        PatchApplyException(
          'Patch attach failed',
          cause: SqliteException(
            extendedResultCode: 13,
            message: 'database or disk is full',
          ),
        ),
      ),
      (
        'צעד מאוחר',
        PartiallyAppliedLibraryDeltaException(
          cause: _diskFullWrite(),
          appliedResult: const LibraryDeltaApplyResult(appliedSteps: 1),
        ),
      ),
    ]) {
      blocTest<LibraryUpdateBloc, LibraryUpdateState>(
        'דיסק מלא באמצע החלת דלתא ($label) → הודעת מקום בעברית, בלי טקסט '
        'גולמי ובלי הצעת הורדה מלאה (issue #4395)',
        build: () =>
            _bloc(_FakeService(deltaWithFallbackPlan, applyError: error)),
        act: (b) => b.add(const StartLibraryUpdate()),
        skip: 1,
        expect: () => [
          isA<LibraryUpdateState>()
              .having((s) => s.status, 'status', LibraryUpdateStatus.error)
              .having(
                _visibleText,
                'visible text',
                LibraryMessages.updateDiskSpaceError,
              ),
        ],
      );
    }

    for (final (label, error) in <(String, Object)>[
      (
        'חריגה ייעודית',
        const LibraryUpdateDatabaseBusyException(
          stage: 'apply',
          primaryCode: 5,
        ),
      ),
      (
        'SQLITE_BUSY גולמי',
        SqliteException(extendedResultCode: 5, message: 'database is locked'),
      ),
      (
        'SQLITE_BUSY עטוף',
        PatchApplyException(
          'Patch apply failed',
          cause: SqliteException(
            extendedResultCode: 5,
            message: 'database is locked',
          ),
        ),
      ),
      (
        'צעד מאוחר',
        const PartiallyAppliedLibraryDeltaException(
          cause: LibraryUpdateDatabaseBusyException(
            stage: 'write-lock',
            primaryCode: 5,
          ),
          appliedResult: LibraryDeltaApplyResult(appliedSteps: 1),
        ),
      ),
    ]) {
      blocTest<LibraryUpdateBloc, LibraryUpdateState>(
        'נעילת מסד בהחלת דלתא ($label) → הודעה ייעודית, בלי טקסט גולמי '
        'ובלי הצעת הורדה מלאה (issue #5955)',
        build: () =>
            _bloc(_FakeService(deltaWithFallbackPlan, applyError: error)),
        act: (b) => b.add(const StartLibraryUpdate()),
        skip: 1,
        expect: () => [
          isA<LibraryUpdateState>()
              .having((s) => s.status, 'status', LibraryUpdateStatus.error)
              .having(
                (s) => s.message,
                'message',
                LibraryMessages.updateDatabaseBusy,
              )
              .having(
                (s) => s.errorMessage,
                'detail',
                LibraryMessages.updateDatabaseBusyDetail,
              )
              .having(
                _visibleText,
                'visible text',
                '${LibraryMessages.updateDatabaseBusy}\n'
                    '${LibraryMessages.updateDatabaseBusyDetail}',
              ),
        ],
      );
    }

    final refreshBusy = SqliteException(
      extendedResultCode: 5,
      message: 'database is locked',
    );
    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'ריענון שנכשל ב-SQLITE_BUSY אחרי הצלחת ההחלה → ההודעה אומרת שהעדכון '
      'הוחל, בלי לטעון שקובץ העדכון נשמר (issue #5955)',
      build: () => _bloc(
        _FakeService(
          deltaWithFallbackPlan,
          applyError: PartiallyAppliedLibraryDeltaException(
            cause: refreshBusy,
            refreshError: refreshBusy,
            appliedResult: const LibraryDeltaApplyResult(appliedSteps: 1),
          ),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      skip: 1,
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having(
              (s) => s.message,
              'message',
              LibraryMessages.updateSavedRefreshFailed,
            )
            .having(
              (s) => s.errorMessage,
              'detail',
              LibraryMessages.refreshDatabaseBusyDetail,
            ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'קוד חוסר מקום ממערכת הפעלה אחרת אינו מוצג כחוסר מקום',
      build: () => _bloc(
        _FakeService(
          deltaWithFallbackPlan,
          applyError: FileSystemException(
            'Write failed',
            'seforim.db',
            OSError('Other filesystem error', Platform.isWindows ? 28 : 112),
          ),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      skip: 1,
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having((s) => s.message, 'message', 'שגיאה בהחלת העדכון')
            .having(
              (s) => s.errorMessage,
              'detail',
              contains('Other filesystem error'),
            ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'מסד שלא שוחרר לכתיבה (תור worker מלא) מוצג בהודעה שלו, בלי Bad state',
      build: () => _bloc(
        _FakeService(
          deltaWithFallbackPlan,
          applyError: DbReadWorkerNotReleased('המסד בשימוש. יש לנסות שוב.'),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      skip: 1,
      expect: () => [
        isA<LibraryUpdateState>()
            .having((s) => s.status, 'status', LibraryUpdateStatus.error)
            .having(
              (s) => s.errorMessage,
              'detail',
              'המסד בשימוש. יש לנסות שוב.',
            ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'כשל hash אחרי apply אינו מוצג בטעות כסטיית DB מקומי',
      build: () => _bloc(
        _FakeService(
          deltaWithFallbackPlan,
          applyError: const PatchApplyException(
            'hash תוצאה לא תואם',
            hashMismatchStage: PatchHashMismatchStage.toContentHash,
          ),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having(
              (s) => s.status,
              'status',
              LibraryUpdateStatus.needsFullConfirmation,
            )
            .having(
              (s) => s.message,
              'message',
              contains('תוצאת עדכון הדלתא אינה תואמת'),
            )
            .having(
              (s) => s.message,
              'message',
              isNot(contains('תוכן הספרייה המקומית')),
            ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'כשל apply שאינו סטיית תוכן (למשל סכמה לא נתמכת) → fallback להורדה מלאה',
      build: () => _bloc(
        _FakeService(
          deltaWithFallbackPlan,
          applyError: const PatchApplyException(
            'גרסת סכמת ה-patch (5) חדשה מהנתמך (4) — נדרש עדכון תוכנה',
          ),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having(
              (s) => s.status,
              'status',
              LibraryUpdateStatus.needsFullConfirmation,
            )
            .having(
              (s) => s.plan?.kind,
              'plan.kind',
              LibraryUpdatePlanKind.fullDownload,
            )
            .having(
              (s) => s.message,
              'message',
              contains('החלת עדכון הדלתא נכשלה'),
            ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'כשל בצעד מאוחר שומר את שינויי הצעדים שהושלמו במסך ה-fallback',
      build: () => _bloc(
        _FakeService(
          deltaWithFallbackPlan,
          applyError: const PartiallyAppliedLibraryDeltaException(
            cause: PatchApplyException('patch שני אינו נתמך'),
            appliedResult: LibraryDeltaApplyResult(
              changedBookIds: {7, 12},
              requiresFullIndexRefresh: true,
              appliedSteps: 1,
            ),
          ),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having(
              (s) => s.status,
              'status',
              LibraryUpdateStatus.needsFullConfirmation,
            )
            .having((s) => s.hasUpdate, 'hasUpdate', true)
            .having(
              (s) => s.changedBookIds,
              'changedBookIds',
              const {7, 12},
            )
            .having(
              (s) => s.requiresFullIndexRefresh,
              'requiresFullIndexRefresh',
              true,
            ),
      ],
    );

    for (final unverified in [true, false]) {
      blocTest<LibraryUpdateBloc, LibraryUpdateState>(
        'אי-התאמת תוכן אחרי צעדים שהוחלו '
        '${unverified ? 'בלי אימות: ההודעה אומרת שהספרייה לא אומתה' : 'ומאומתים: בלי המשפט הזה'}',
        build: () => _bloc(
          _FakeService(
            deltaWithFallbackPlan,
            applyError: PartiallyAppliedLibraryDeltaException(
              cause: const PatchApplyException(
                'mismatch',
                hashMismatchStage: PatchHashMismatchStage.toContentHash,
              ),
              appliedResult: const LibraryDeltaApplyResult(appliedSteps: 1),
              appliedStepsUnverified: unverified,
            ),
          ),
        ),
        act: (b) => b.add(const StartLibraryUpdate()),
        skip: 1,
        expect: () => [
          isA<LibraryUpdateState>()
              .having(
                (s) => s.status,
                'status',
                LibraryUpdateStatus.needsFullConfirmation,
              )
              .having(
                (s) => s.message,
                'message',
                unverified
                    ? contains('הספרייה הנוכחית לא אומתה')
                    : isNot(contains('הספרייה הנוכחית לא אומתה')),
              ),
        ],
      );
    }

    for (final (label, answer, unverified) in [
      for (final unverified in [true, false]) ...[
        ('סירוב', const DeclineFullDownload(), unverified),
        ('ביטול', const CancelLibraryUpdate(), unverified),
      ],
    ]) {
      blocTest<LibraryUpdateBloc, LibraryUpdateState>(
        '$label בהצעת ההורדה המלאה אחרי צעדים '
        '${unverified ? 'לא מאומתים: ההודעה אומרת שהעדכון נעצר בגרסה לא מאומתת' : 'מאומתים: ממשיך עם הגרסה הנוכחית'}',
        build: () => _bloc(
          _FakeService(
            deltaWithFallbackPlan,
            applyError: PartiallyAppliedLibraryDeltaException(
              cause: const PatchApplyException(
                'mismatch',
                hashMismatchStage: PatchHashMismatchStage.toContentHash,
              ),
              appliedResult: const LibraryDeltaApplyResult(appliedSteps: 1),
              appliedStepsUnverified: unverified,
            ),
          ),
        ),
        act: (b) async {
          b.add(const StartLibraryUpdate());
          await b.stream.firstWhere(
            (s) => s.status == LibraryUpdateStatus.needsFullConfirmation,
          );
          b.add(answer);
        },
        skip: 2,
        expect: () => [
          isA<LibraryUpdateState>()
              .having(
                (s) => s.status,
                'status',
                LibraryUpdateStatus.completed,
              )
              .having((s) => s.hasUpdate, 'hasUpdate', true)
              .having((s) => s.appliedUnverified, 'unverified', unverified)
              .having(
                (s) => s.message,
                'message',
                unverified
                    ? LibraryMessages.libraryUpdateStoppedUnverified
                    : LibraryMessages.libraryUpdateKeepsCurrentVersion,
              ),
        ],
      );
    }

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'סטייה בטבלאות שלא נגעו בהן אחרי commit → fallback עם שינויי הצעדים',
      build: () => _bloc(
        _FakeService(
          deltaWithFallbackPlan,
          applyError: const LibraryDeltaContentDriftException(
            driftedTables: ['author', 'topic'],
            appliedResult: LibraryDeltaApplyResult(
              changedBookIds: {3, 9},
              appliedSteps: 1,
            ),
          ),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>()
            .having(
              (s) => s.status,
              'status',
              LibraryUpdateStatus.needsFullConfirmation,
            )
            .having(
              (s) => s.message,
              'message',
              contains(LibraryMessages.libraryContentDriftAfterUpdate),
            )
            .having((s) => s.hasUpdate, 'hasUpdate', true)
            .having((s) => s.changedBookIds, 'changedBookIds', const {3, 9})
            .having(
              (s) => s.requiresFullIndexRefresh,
              'requiresFullIndexRefresh',
              true,
            ),
      ],
    );

    blocTest<LibraryUpdateBloc, LibraryUpdateState>(
      'סטיית תוכן בלי DB מלא בתוכנית → error',
      build: () => _bloc(
        _FakeService(
          deltaPlan,
          applyError: const PatchApplyException(
            'hash לא תואם',
            isContentMismatch: true,
          ),
        ),
      ),
      act: (b) => b.add(const StartLibraryUpdate()),
      expect: () => [
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.checking,
        ),
        isA<LibraryUpdateState>().having(
          (s) => s.status,
          'status',
          LibraryUpdateStatus.error,
        ),
      ],
    );

    group('ויסות דיווחי התקדמות', () {
      blocTest<LibraryUpdateBloc, LibraryUpdateState>(
        '100 chunks באותו רגע → נפלטים רק הראשון והאחרון',
        build: () => _bloc(
          _ChunkFloodService(deltaPlan),
          now: () => DateTime(2026, 1, 1),
        ),
        act: (b) => b.add(const StartLibraryUpdate()),
        wait: const Duration(milliseconds: 50),
        expect: () => [
          isA<LibraryUpdateState>().having(
            (s) => s.status,
            'status',
            LibraryUpdateStatus.checking,
          ),
          isA<LibraryUpdateState>()
              .having(
                (s) => s.status,
                'status',
                LibraryUpdateStatus.downloading,
              )
              .having((s) => s.bytesDownloaded, 'bytesDownloaded', 1000),
          isA<LibraryUpdateState>()
              .having(
                (s) => s.status,
                'status',
                LibraryUpdateStatus.downloading,
              )
              .having((s) => s.bytesDownloaded, 'bytesDownloaded', 100000),
          isA<LibraryUpdateState>().having(
            (s) => s.status,
            'status',
            LibraryUpdateStatus.completed,
          ),
        ],
      );

      blocTest<LibraryUpdateBloc, LibraryUpdateState>(
        'chunk שמגיע אחרי progressInterval עובר את הוויסות',
        build: () {
          var clock = DateTime(2026, 1, 1);
          return _bloc(
            _ChunkFloodService(
              deltaPlan,
              beforeChunk: (i) {
                if (i == 50) {
                  clock = clock.add(
                    LibraryUpdateBloc.progressInterval +
                        const Duration(milliseconds: 1),
                  );
                }
              },
            ),
            now: () => clock,
          );
        },
        act: (b) => b.add(const StartLibraryUpdate()),
        wait: const Duration(milliseconds: 50),
        expect: () => [
          isA<LibraryUpdateState>().having(
            (s) => s.status,
            'status',
            LibraryUpdateStatus.checking,
          ),
          isA<LibraryUpdateState>().having(
            (s) => s.bytesDownloaded,
            'bytesDownloaded',
            1000,
          ),
          isA<LibraryUpdateState>().having(
            (s) => s.bytesDownloaded,
            'bytesDownloaded',
            50000,
          ),
          isA<LibraryUpdateState>().having(
            (s) => s.bytesDownloaded,
            'bytesDownloaded',
            100000,
          ),
          isA<LibraryUpdateState>().having(
            (s) => s.status,
            'status',
            LibraryUpdateStatus.completed,
          ),
        ],
      );
    });
  });

  group('שירות חזית בזמן הורדה', () {
    late _FakeForegroundPlatform platform;
    late ForegroundWork foregroundWork;

    setUp(() {
      platform = _FakeForegroundPlatform();
      foregroundWork = ForegroundWork(
        platform: platform,
        isAndroid: true,
        logFailure: (_, _, _) {},
      );
    });

    LibraryUpdateBloc build(LibraryUpdateService service) => _bloc(
      service,
      foregroundWork: foregroundWork,
    );

    LibraryUpdateBloc awaitingFull(LibraryUpdateService service) =>
        build(service)..emit(
          LibraryUpdateState(
            status: LibraryUpdateStatus.needsFullConfirmation,
            plan: fullPlan,
          ),
        );

    Future<void> until(LibraryUpdateBloc bloc, LibraryUpdateStatus status) =>
        bloc.stream.firstWhere((s) => s.status == status);

    test('הורדה מלאה שהצליחה: עולה בתחילתה ונעצר בסופה', () async {
      final bloc = awaitingFull(_FakeService(fullPlan));
      addTearDown(bloc.close);
      bloc.add(const ConfirmFullDownload());
      await until(bloc, LibraryUpdateStatus.completed);
      await foregroundWork.settled;
      expect(platform.calls, ['start', 'stop']);
    });

    test('הורדה מלאה שנכשלה: נעצר בכשל', () async {
      final bloc = awaitingFull(_FakeService(fullPlan, throwOnApply: true));
      addTearDown(bloc.close);
      bloc.add(const ConfirmFullDownload());
      await until(bloc, LibraryUpdateStatus.error);
      await foregroundWork.settled;
      expect(platform.calls, ['start', 'stop']);
    });

    test('ביטול הורדה: נעצר', () async {
      final gate = Completer<void>();
      final bloc = awaitingFull(_CancellableFullService(fullPlan, gate));
      addTearDown(bloc.close);
      bloc.add(const ConfirmFullDownload());
      await until(bloc, LibraryUpdateStatus.downloading);
      await foregroundWork.settled;
      expect(platform.calls, ['start']);
      bloc.add(const CancelLibraryUpdate());
      await until(bloc, LibraryUpdateStatus.idle);
      gate.complete();
      await foregroundWork.settled;
      expect(platform.calls, ['start', 'stop']);
    });

    test('סגירת ה-bloc באמצע הורדה: נעצר', () async {
      final gate = Completer<void>();
      final bloc = awaitingFull(_CancellableFullService(fullPlan, gate));
      bloc.add(const ConfirmFullDownload());
      await until(bloc, LibraryUpdateStatus.downloading);
      final closed = bloc.close();
      gate.complete();
      await closed;
      await foregroundWork.settled;
      expect(platform.calls, ['start', 'stop']);
    });

    test('עדכון דלתא: עולה ונעצר', () async {
      final bloc = build(_ChunkFloodService(deltaPlan));
      addTearDown(bloc.close);
      bloc.add(const StartLibraryUpdate());
      await until(bloc, LibraryUpdateStatus.completed);
      await foregroundWork.settled;
      expect(platform.calls, ['start', 'stop']);
    });

    test('עדכון אוטומטי בעלייה אינו מבקש הרשאת התראות', () async {
      final bloc = build(_ChunkFloodService(deltaPlan));
      addTearDown(bloc.close);
      bloc.add(const StartLibraryUpdate(automatic: true));
      await until(bloc, LibraryUpdateStatus.completed);
      await foregroundWork.settled;
      expect(platform.calls, ['start', 'stop']);
      expect(platform.permissionRequests, [false]);
    });

    test('לחיצה על עדכון ואישור הורדה מלאה מבקשים הרשאה', () async {
      final manual = build(_ChunkFloodService(deltaPlan));
      addTearDown(manual.close);
      manual.add(const StartLibraryUpdate());
      await until(manual, LibraryUpdateStatus.completed);

      final full = awaitingFull(_FakeService(fullPlan));
      addTearDown(full.close);
      full.add(const ConfirmFullDownload());
      await until(full, LibraryUpdateStatus.completed);
      await foregroundWork.settled;
      expect(platform.permissionRequests, [true, true]);
    });

    test('בחירת מסלול אחרי בדיקה אוטומטית מבקשת הרשאה', () async {
      final heavy = build(_FakeService(heavyDeltaWithFullPlan));
      addTearDown(heavy.close);
      heavy.add(const StartLibraryUpdate(automatic: true));
      await until(heavy, LibraryUpdateStatus.needsRouteChoice);
      heavy.add(const ConfirmHeavyDelta());
      await until(heavy, LibraryUpdateStatus.completed);

      final full = build(_FakeService(fullPlan));
      addTearDown(full.close);
      full.add(const StartLibraryUpdate(automatic: true));
      await until(full, LibraryUpdateStatus.needsFullConfirmation);
      full.add(const ConfirmFullDownload());
      await until(full, LibraryUpdateStatus.completed);
      await foregroundWork.settled;
      expect(platform.permissionRequests, [true, true]);
    });

    test('בדיקה שאין בה עדכון אינה מפעילה את השירות', () async {
      final bloc = build(_FakeService(nonePlan));
      addTearDown(bloc.close);
      bloc.add(const StartLibraryUpdate());
      await until(bloc, LibraryUpdateStatus.completed);
      await foregroundWork.settled;
      expect(platform.calls, isEmpty);
    });

    test('שירות שלא עלה אינו עוצר את ההורדה', () async {
      platform.failStart = true;
      final bloc = awaitingFull(_FakeService(fullPlan));
      addTearDown(bloc.close);
      bloc.add(const ConfirmFullDownload());
      await until(bloc, LibraryUpdateStatus.completed);
    });

    test(
      'מכסת הזמן של המערכת: ההורדה נעצרת עם הצעה להמשיך מהקובץ החלקי',
      () async {
        final gate = Completer<void>();
        final service = _CancellableFullService(fullPlan, gate)
          ..resumable = true;
        final bloc = awaitingFull(service);
        addTearDown(bloc.close);
        bloc.add(const ConfirmFullDownload());
        await until(bloc, LibraryUpdateStatus.downloading);
        await foregroundWork.settled;

        platform.timeout();
        final state = await bloc.stream.firstWhere(
          (s) => s.status == LibraryUpdateStatus.error,
        );
        gate.complete();
        expect(state.message, LibraryMessages.downloadPausedResumable);
        expect(state.errorMessage, LibraryMessages.backgroundTimeLimitReached);
        expect(state.canResumeDownload, isTrue);
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state.status, LibraryUpdateStatus.error);
        await foregroundWork.settled;
        expect(platform.calls, ['start'], reason: 'המערכת כבר עצרה אותו');
      },
    );

    for (final interrupt in [
      const CancelLibraryUpdate(),
      const ResetLibraryUpdate(),
    ]) {
      test('בדיקת timeout ישנה אינה דורסת הורדה אחרי $interrupt', () async {
        final gate = Completer<void>();
        final service = _DelayedResumeProbeService(fullPlan, gate);
        final bloc = awaitingFull(service);
        addTearDown(bloc.close);
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
          if (!service.probe.isCompleted) service.probe.complete(false);
        });
        bloc.add(const ConfirmFullDownload());
        await until(bloc, LibraryUpdateStatus.downloading);
        await foregroundWork.settled;

        platform.timeout();
        await service.probeStarted.future;
        bloc.add(interrupt);
        await until(bloc, LibraryUpdateStatus.idle);
        bloc.add(const StartLibraryUpdate());
        await until(bloc, LibraryUpdateStatus.needsFullConfirmation);
        bloc.add(const ConfirmFullDownload());
        await until(bloc, LibraryUpdateStatus.downloading);
        await foregroundWork.settled;
        expect(platform.calls, ['start', 'start']);

        service.probe.complete(true);
        await Future<void>.delayed(Duration.zero);
        await foregroundWork.settled;
        expect(bloc.state.status, LibraryUpdateStatus.downloading);
        expect(platform.calls, ['start', 'start']);

        gate.complete();
        await until(bloc, LibraryUpdateStatus.completed);
        await foregroundWork.settled;
        expect(platform.calls, ['start', 'start', 'stop']);
      });
    }

    test('מכסת הזמן בזמן כתיבת הדלתא אינה עוצרת את ההחלה', () async {
      final gate = Completer<void>();
      final bloc = build(_GatedAtApplyService(deltaPlan, gate));
      addTearDown(bloc.close);
      bloc.add(const StartLibraryUpdate());
      await until(bloc, LibraryUpdateStatus.applying);
      await foregroundWork.settled;

      platform.timeout();
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.status, LibraryUpdateStatus.applying);

      gate.complete();
      await until(bloc, LibraryUpdateStatus.completed);
    });
  });

  group('הודעת "לחץ להמשך" אחרי קטיעת רשת', () {
    const networkError = PatchNetworkException(
      SocketException('Failed host lookup'),
    );

    Future<LibraryUpdateState> failFull(_FakeService service) async {
      final bloc = _bloc(service)
        ..emit(
          LibraryUpdateState(
            status: LibraryUpdateStatus.needsFullConfirmation,
            plan: fullPlan,
          ),
        );
      addTearDown(bloc.close);
      bloc.add(const ConfirmFullDownload());
      return bloc.stream.firstWhere(
        (s) => s.status == LibraryUpdateStatus.error,
      );
    }

    test('הורדה מלאה עם קובץ חלקי → ההורדה נעצרה וניתן להמשיך', () async {
      final state = await failFull(
        _NetworkFailingFullDownloadService(fullPlan, networkError)
          ..resumable = true,
      );
      expect(state.message, LibraryMessages.downloadPausedResumable);
      expect(state.canResumeDownload, isTrue);
      expect(state.errorMessage, LibraryMessages.updateNetworkInterrupted);
    });

    test('הורדה מלאה בלי קובץ חלקי → שגיאה רגילה, בלי הבטחת המשך', () async {
      final state = await failFull(
        _NetworkFailingFullDownloadService(fullPlan, networkError),
      );
      expect(state.message, 'שגיאה בהורדה המלאה');
      expect(state.canResumeDownload, isFalse);
    });

    test('כשל שאינו רשת אינו מבטיח המשך גם כשיש קובץ חלקי', () async {
      final state = await failFull(
        _FakeService(fullPlan, throwOnApply: true)..resumable = true,
      );
      expect(state.message, 'שגיאה בהורדה המלאה');
      expect(state.canResumeDownload, isFalse);
    });

    test('דלתא עם קובץ חלקי → ההורדה נעצרה וניתן להמשיך', () async {
      final bloc = _bloc(
        _FakeService(deltaPlan, applyError: networkError)..resumable = true,
      );
      addTearDown(bloc.close);
      bloc.add(const StartLibraryUpdate());
      final state = await bloc.stream.firstWhere(
        (s) => s.status == LibraryUpdateStatus.error,
      );
      expect(state.message, LibraryMessages.downloadPausedResumable);
      expect(state.canResumeDownload, isTrue);
    });

    test('דלתא בלי קובץ חלקי → שגיאת החלה רגילה', () async {
      final bloc = _bloc(_FakeService(deltaPlan, applyError: networkError));
      addTearDown(bloc.close);
      bloc.add(const StartLibraryUpdate());
      final state = await bloc.stream.firstWhere(
        (s) => s.status == LibraryUpdateStatus.error,
      );
      expect(state.message, 'שגיאה בהחלת העדכון');
      expect(state.canResumeDownload, isFalse);
    });
  });
}

class _FakeForegroundPlatform implements ForegroundWorkPlatform {
  final calls = <String>[];
  bool failStart = false;
  void Function()? _onTimeout;

  void timeout() => _onTimeout!();

  @override
  void setHandlers({
    required void Function() onTimeout,
    required void Function(String reason) onStartFailed,
  }) => _onTimeout = onTimeout;

  final permissionRequests = <bool>[];

  @override
  Future<void> start(
    ForegroundWorkNotice notice, {
    required bool requestPermission,
  }) async {
    if (failStart) throw Exception('not allowed from background');
    calls.add('start');
    permissionRequests.add(requestPermission);
  }

  @override
  Future<void> stop() async => calls.add('stop');
}
