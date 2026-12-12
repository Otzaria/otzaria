import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/repository/library_update_repository.dart';
import 'package:otzaria/library_update/repository/library_update_source.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

final _mirror = LibraryMirror.parse('mirror-root', {
  'formatVersion': 1,
  'repositories': <String, Object?>{},
  'files': <String, Object?>{},
});

/// מדווח שחרור מקור בסוף שרשרת ה-DB, כמו הריפוזיטורי האמיתי.
class _ReleasingService implements LibraryUpdateService {
  _ReleasingService(this.plan, {this.lateProgress, this.applyError});

  final LibraryUpdatePlan plan;

  /// נזרק אחרי דיווח שחרור המקור, כמו כשל החלה באמצע השרשרת.
  final Object? applyError;

  /// מופעל ידנית: דיווח התקדמות מאוחר אחרי שהשרשרת חזרה, בלי שחרור מקור.
  final Completer<void>? lateProgress;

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
        totalSteps: 1,
        sourceReleased: true,
      ),
    );
    if (applyError != null) throw applyError!;
    lateProgress?.future.then(
      (_) => onProgress?.call(
        const LibraryUpdateProgress(
          phase: LibraryUpdatePhase.applying,
          totalSteps: 1,
        ),
      ),
    );
    return const LibraryDeltaApplyResult(changedBookIds: {1});
  }

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {
    onProgress?.call(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        sourceReleased: true,
      ),
    );
  }

  @override
  Future<bool> hasResumableDownload(LibraryUpdatePlan plan) async => false;
}

/// נלווים שנעצרים עד ש-[proceed] מושלם, ורושמים אם המקור כבר שוחרר.
class _GatedCompanions extends CompanionAssetsService {
  _GatedCompanions(
    this.stateOf,
    this.proceed, {
    this.error,
    this.sourceUnreadable = false,
  });

  final LibraryUpdateState Function() stateOf;
  final Completer<void> proceed;
  final Object? error;
  bool sourceUnreadable;
  final started = Completer<void>();
  bool? releasedWhileReading;

  @override
  Future<bool> verifyAndUpdate({
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onDownloadProgress,
    bool Function()? isCancelled,
    String? libraryReleaseTag,
    void Function()? onSourceUnreadable,
  }) async {
    started.complete();
    onStatus?.call('בודק מילון חיפוש', CompanionAssetPhase.checking);
    // דיווחי ההתקדמות של השרשרת מגיעים ל-BLoC כאירועים נפרדים.
    await Future<void>.delayed(const Duration(milliseconds: 30));
    releasedWhileReading = stateOf().sourceReleased;
    await proceed.future;
    if (error != null) throw error!;
    if (sourceUnreadable) onSourceUnreadable?.call();
    return false;
  }
}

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

  LibraryUpdateBloc build(LibraryUpdateSource mirror) => LibraryUpdateBloc(
    repository: _ReleasingService(nonePlan),
    isOfflineMode: () => true,
    areUpdatesEnabled: () => false,
    allowPrerelease: () => false,
    hasInternet: () async => true,
    isSourceReachable: () async => true,
    mirrorSource: (_) => mirror,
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

  test('עם נלווים: השחרור אחרי שהנלווים נקראו, לפני completed', () async {
    final proceed = Completer<void>();
    late LibraryUpdateBloc bloc;
    final companions = _GatedCompanions(() => bloc.state, proceed);
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(deltaPlan),
        companions: companions,
        fromNetwork: false,
      ),
    );
    addTearDown(bloc.close);
    final states = <LibraryUpdateState>[];
    final subscription = bloc.stream.listen(states.add);
    addTearDown(subscription.cancel);

    final done = until(bloc, LibraryUpdateStatus.completed);
    await startMirror(bloc);
    await companions.started.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(companions.releasedWhileReading, isFalse);
    expect(states.any((s) => s.sourceReleased), isFalse);

    proceed.complete();
    final completed = await done;

    expect(completed.sourceReleased, isTrue);
    expect(completed.hasUpdate, isTrue);
    final released = states.indexWhere((s) => s.sourceReleased);
    final finished = states.indexWhere(
      (s) => s.status == LibraryUpdateStatus.completed,
    );
    expect(released, isNonNegative);
    expect(released, lessThan(finished));
    expect(
      states
          .where((s) => s.sourceReleased)
          .every((s) => s.status != LibraryUpdateStatus.idle),
      isTrue,
    );
  });

  test('בלי שינוי בספרייה: משוחרר אחרי הנלווים, לפני up-to-date', () async {
    final proceed = Completer<void>();
    late LibraryUpdateBloc bloc;
    final companions = _GatedCompanions(() => bloc.state, proceed);
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(nonePlan),
        companions: companions,
        fromNetwork: false,
      ),
    );
    addTearDown(bloc.close);

    final done = until(bloc, LibraryUpdateStatus.completed);
    await startMirror(bloc);
    await companions.started.future.timeout(const Duration(seconds: 5));
    proceed.complete();
    final completed = await done;

    expect(companions.releasedWhileReading, isFalse);
    expect(completed.sourceReleased, isTrue);
    expect(completed.hasUpdate, isFalse);
  });

  test('הורדה מלאה עם נלווים: ההערות יורדות לפני השחרור', () async {
    final proceed = Completer<void>()..complete();
    final fetched = <List<String>>[];
    late LibraryUpdateBloc bloc;
    bool? releasedWhenFetching;
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(fullPlan),
        companions: _GatedCompanions(() => bloc.state, proceed),
        fetchChangesNotes: (tags) async {
          releasedWhenFetching = bloc.state.sourceReleased;
          fetched.add(tags);
        },
        fromNetwork: false,
      ),
    );
    addTearDown(bloc.close);

    final waiting = until(bloc, LibraryUpdateStatus.needsFullConfirmation);
    await startMirror(bloc);
    await waiting;
    final done = until(bloc, LibraryUpdateStatus.completed);
    bloc.add(const ConfirmFullDownload());
    final completed = await done;

    expect(fetched, [
      ['v3'],
    ]);
    expect(releasedWhenFetching, isFalse);
    expect(completed.sourceReleased, isTrue);
  });

  test('כשל בהורדת ההערות אינו מונע את השחרור', () async {
    final proceed = Completer<void>()..complete();
    late LibraryUpdateBloc bloc;
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(fullPlan),
        companions: _GatedCompanions(() => bloc.state, proceed),
        fetchChangesNotes: (tags) async => throw StateError('drive gone'),
        fromNetwork: false,
      ),
    );
    addTearDown(bloc.close);

    final waiting = until(bloc, LibraryUpdateStatus.needsFullConfirmation);
    await startMirror(bloc);
    await waiting;
    final done = until(bloc, LibraryUpdateStatus.completed);
    bloc.add(const ConfirmFullDownload());

    expect((await done).sourceReleased, isTrue);
  });

  test('הורדת ההערות מציגה הודעת התקדמות לפני השחרור', () async {
    final proceed = Completer<void>()..complete();
    String? messageWhenFetching;
    late LibraryUpdateBloc bloc;
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(fullPlan),
        companions: _GatedCompanions(() => bloc.state, proceed),
        fetchChangesNotes: (tags) async {
          messageWhenFetching = bloc.state.message;
        },
        fromNetwork: false,
      ),
    );
    addTearDown(bloc.close);

    final waiting = until(bloc, LibraryUpdateStatus.needsFullConfirmation);
    await startMirror(bloc);
    await waiting;
    final done = until(bloc, LibraryUpdateStatus.completed);
    bloc.add(const ConfirmFullDownload());
    await done;

    expect(messageWhenFetching, LibraryMessages.mirrorReadingChangesNotes);
  });

  test('ביטול בזמן הנלווים: completed בלי שחרור וההערות אינן נקראות', () async {
    final proceed = Completer<void>();
    final fetched = <List<String>>[];
    late LibraryUpdateBloc bloc;
    final companions = _GatedCompanions(() => bloc.state, proceed);
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(fullPlan),
        companions: companions,
        fetchChangesNotes: (tags) async => fetched.add(tags),
        fromNetwork: false,
      ),
    );
    addTearDown(bloc.close);
    final states = <LibraryUpdateState>[];
    final subscription = bloc.stream.listen(states.add);
    addTearDown(subscription.cancel);

    final waiting = until(bloc, LibraryUpdateStatus.needsFullConfirmation);
    await startMirror(bloc);
    await waiting;
    bloc.add(const ConfirmFullDownload());
    await companions.started.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    final done = until(bloc, LibraryUpdateStatus.completed);
    bloc.add(const CancelLibraryUpdate());
    final completed = await done;
    proceed.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(completed.hasUpdate, isTrue);
    expect(states.any((s) => s.sourceReleased), isFalse);
    expect(fetched, isEmpty);
  });

  test('כשל בנלווים עצמם אינו מונע את השחרור', () async {
    final proceed = Completer<void>()..complete();
    late LibraryUpdateBloc bloc;
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(nonePlan),
        companions: _GatedCompanions(
          () => bloc.state,
          proceed,
          error: StateError('drive gone'),
        ),
        fromNetwork: false,
      ),
    );
    addTearDown(bloc.close);

    final done = until(bloc, LibraryUpdateStatus.completed);
    await startMirror(bloc);

    expect((await done).sourceReleased, isTrue);
  });

  test('דיווח התקדמות מאוחר אינו מבטל שחרור שכבר נפלט', () async {
    final proceed = Completer<void>()..complete();
    final lateProgress = Completer<void>();
    late LibraryUpdateBloc bloc;
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(
          deltaPlan,
          lateProgress: lateProgress,
        ),
        companions: _GatedCompanions(() => bloc.state, proceed),
        fromNetwork: false,
      ),
    );
    addTearDown(bloc.close);
    final states = <LibraryUpdateState>[];
    final subscription = bloc.stream.listen(states.add);
    addTearDown(subscription.cancel);

    final done = until(bloc, LibraryUpdateStatus.completed);
    await startMirror(bloc);
    await done;
    lateProgress.complete();
    await pumpEventQueue();

    final afterCompleted = states.skip(
      states.indexWhere((s) => s.status == LibraryUpdateStatus.completed) + 1,
    );
    expect(afterCompleted, isNotEmpty);
    expect(afterCompleted.every((s) => s.sourceReleased), isTrue);
  });

  test('מקור שלא נקרא: ההודעה אינה טוענת שהנלווים נבדקו', () async {
    final proceed = Completer<void>()..complete();
    late LibraryUpdateBloc bloc;
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(nonePlan),
        companions: _GatedCompanions(
          () => bloc.state,
          proceed,
          sourceUnreadable: true,
        ),
        fromNetwork: false,
      ),
    );
    addTearDown(bloc.close);

    final done = until(bloc, LibraryUpdateStatus.completed);
    await startMirror(bloc);
    final completed = await done;

    expect(
      completed.message,
      LibraryMessages.mirrorCompanionsUnreadable('הספרייה מעודכנת'),
    );
    expect(completed.sourceReleased, isTrue);
  });

  test('כשל בהחלה בריצת מראה: אין שחרור, והתוצאה היא הכשל', () async {
    final proceed = Completer<void>()..complete();
    late LibraryUpdateBloc bloc;
    final companions = _GatedCompanions(() => bloc.state, proceed);
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(
          deltaPlan,
          applyError: StateError('apply failed'),
        ),
        companions: companions,
        fromNetwork: false,
      ),
    );
    addTearDown(bloc.close);
    final states = <LibraryUpdateState>[];
    final subscription = bloc.stream.listen(states.add);
    addTearDown(subscription.cancel);

    final failed = until(bloc, LibraryUpdateStatus.error);
    await startMirror(bloc);
    final error = await failed;
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(error.message, 'שגיאה בהחלת העדכון');
    expect(states.any((s) => s.sourceReleased), isFalse);
    expect(
      states.any((s) => s.status == LibraryUpdateStatus.completed),
      isFalse,
    );
    expect(companions.started.isCompleted, isFalse);
    expect(bloc.state.status, LibraryUpdateStatus.error);
  });

  test('דלתא ומקור שלא נקרא: ה-completed נושא את אזהרת הכונן', () async {
    final proceed = Completer<void>()..complete();
    late LibraryUpdateBloc bloc;
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(deltaPlan),
        companions: _GatedCompanions(
          () => bloc.state,
          proceed,
          sourceUnreadable: true,
        ),
        fromNetwork: false,
      ),
    );
    addTearDown(bloc.close);

    final done = until(bloc, LibraryUpdateStatus.completed);
    await startMirror(bloc);
    final completed = await done;

    expect(
      completed.message,
      LibraryMessages.mirrorCompanionsUnreadable('הספרייה עודכנה לגרסה 3'),
    );
    expect(completed.hasUpdate, isTrue);
    expect(completed.sourceReleased, isTrue);
  });

  test(
    'ביטול בזמן הורדת ההערות: completed בלי שחרור ובלי state מיותר',
    () async {
      final proceed = Completer<void>()..complete();
      final fetchStarted = Completer<void>();
      final fetchGate = Completer<void>();
      late LibraryUpdateBloc bloc;
      bloc = build(
        LibraryUpdateSource(
          library: _ReleasingService(fullPlan),
          companions: _GatedCompanions(() => bloc.state, proceed),
          fetchChangesNotes: (tags) async {
            fetchStarted.complete();
            await fetchGate.future;
          },
          fromNetwork: false,
        ),
      );
      addTearDown(bloc.close);
      final states = <LibraryUpdateState>[];
      final subscription = bloc.stream.listen(states.add);
      addTearDown(subscription.cancel);

      final waiting = until(bloc, LibraryUpdateStatus.needsFullConfirmation);
      await startMirror(bloc);
      await waiting;
      bloc.add(const ConfirmFullDownload());
      await fetchStarted.future.timeout(const Duration(seconds: 5));
      expect(bloc.state.message, LibraryMessages.mirrorReadingChangesNotes);
      final done = until(bloc, LibraryUpdateStatus.completed);
      bloc.add(const CancelLibraryUpdate());
      final completed = await done;
      final countAtCancel = states.length;
      fetchGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(completed.hasUpdate, isTrue);
      expect(completed.sourceReleased, isFalse);
      expect(states.any((s) => s.sourceReleased), isFalse);
      expect(states.length, countAtCancel);
      expect(bloc.state.status, LibraryUpdateStatus.completed);
    },
  );

  test('שתי ריצות ברצף: הריצה השנייה לא יורשת אזהרה ושחרור', () async {
    late LibraryUpdateBloc bloc;
    final first = _GatedCompanions(
      () => bloc.state,
      Completer<void>()..complete(),
      sourceUnreadable: true,
    );
    final secondProceed = Completer<void>();
    final second = _GatedCompanions(() => bloc.state, secondProceed);
    final sources = [
      LibraryUpdateSource(
        library: _ReleasingService(deltaPlan),
        companions: first,
        fromNetwork: false,
      ),
      LibraryUpdateSource(
        library: _ReleasingService(deltaPlan),
        companions: second,
        fromNetwork: false,
      ),
    ];
    var runs = 0;
    bloc = LibraryUpdateBloc(
      repository: _ReleasingService(nonePlan),
      isOfflineMode: () => true,
      areUpdatesEnabled: () => false,
      allowPrerelease: () => false,
      hasInternet: () async => true,
      isSourceReachable: () async => true,
      mirrorSource: (_) => sources[runs++],
    );
    addTearDown(bloc.close);
    final states = <LibraryUpdateState>[];
    final subscription = bloc.stream.listen(states.add);
    addTearDown(subscription.cancel);

    final firstDone = until(bloc, LibraryUpdateStatus.completed);
    await startMirror(bloc);
    final firstResult = await firstDone;
    expect(firstResult.message, contains('הספרייה עודכנה לגרסה 3'));
    expect(firstResult.message, isNot('הספרייה עודכנה לגרסה 3'));
    expect(firstResult.sourceReleased, isTrue);

    final secondStart = states.length;
    final secondDone = until(bloc, LibraryUpdateStatus.completed);
    await startMirror(bloc);
    await second.started.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(second.releasedWhileReading, isFalse);
    expect(states.skip(secondStart).any((s) => s.sourceReleased), isFalse);
    secondProceed.complete();
    final secondResult = await secondDone;

    expect(secondResult.message, 'הספרייה עודכנה לגרסה 3');
    expect(secondResult.sourceReleased, isTrue);
    expect(secondResult.hasUpdate, isTrue);
  });
}
