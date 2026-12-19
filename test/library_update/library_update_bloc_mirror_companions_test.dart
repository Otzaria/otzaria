import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/foreground_work.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/repository/library_update_source.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../support/fake_library_update_service.dart';

final _mirror = LibraryMirror.parse('mirror-root', {
  'formatVersion': 1,
  'repositories': <String, Object?>{},
  'files': <String, Object?>{},
});

class _ReleasingService extends FakeLibraryUpdateService {
  _ReleasingService(super.plan, {super.lateProgress, super.applyError})
    : super(releasesSource: true);
}

/// נלווים שנעצרים עד ש-[proceed] מושלם, ורושמים אם המקור כבר שוחרר.
class _GatedCompanions extends CompanionAssetsService {
  _GatedCompanions(
    this.stateOf,
    this.proceed, {
    this.error,
    this.sourceUnreadable = false,
    this.itemFailures = const [],
    this.itemUpdates = const [],
    this.changed = false,
    this.phase = CompanionAssetPhase.checking,
  });

  final CompanionAssetPhase phase;

  final LibraryUpdateState Function() stateOf;
  final Completer<void> proceed;
  final Object? error;

  /// התוצאה: `true` כשהקטלוג הותקן.
  final bool changed;
  bool sourceUnreadable;

  /// ההודעות ש-[verifyAndUpdate] מדווח כפריטים שנכשלו.
  List<String> itemFailures;

  /// ההודעות ש-[verifyAndUpdate] מדווח כפריטים שעודכנו בלי שינוי בספרייה.
  List<String> itemUpdates;
  final started = Completer<void>();
  bool? releasedWhileReading;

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
    started.complete();
    onStatus?.call('בודק מילון חיפוש', phase);
    // דיווחי ההתקדמות של השרשרת מגיעים ל-BLoC כאירועים נפרדים.
    await pumpEventQueue();
    releasedWhileReading = stateOf().sourceReleased;
    await proceed.future;
    if (error != null) throw error!;
    if (sourceUnreadable) onSourceUnreadable?.call();
    itemFailures.forEach(onItemFailed ?? (_) {});
    itemUpdates.forEach(onItemUpdated ?? (_) {});
    return changed;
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
    await pumpEventQueue();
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
        fetchChangesNotes: (tags, {isCancelled}) async {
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

  test('כונן שנקטע בנלווים: ההערות אינן נקראות ממנו והמקור משוחרר', () async {
    final proceed = Completer<void>()..complete();
    final fetched = <List<String>>[];
    late LibraryUpdateBloc bloc;
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(fullPlan),
        companions: _GatedCompanions(
          () => bloc.state,
          proceed,
          sourceUnreadable: true,
        ),
        fetchChangesNotes: (tags, {isCancelled}) async => fetched.add(tags),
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

    expect(fetched, isEmpty);
    expect(completed.sourceReleased, isTrue);
  });

  test('כשל בהורדת ההערות אינו מונע את השחרור', () async {
    final proceed = Completer<void>()..complete();
    late LibraryUpdateBloc bloc;
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(fullPlan),
        companions: _GatedCompanions(() => bloc.state, proceed),
        fetchChangesNotes: (tags, {isCancelled}) async =>
            throw StateError('drive gone'),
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
        fetchChangesNotes: (tags, {isCancelled}) async {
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

  test('ביטול בזמן הנלווים: completed רק אחרי שהכונן הפסיק להיקרא, בלי '
      'שחרור והערות', () async {
    final proceed = Completer<void>();
    final fetched = <List<String>>[];
    late LibraryUpdateBloc bloc;
    final companions = _GatedCompanions(() => bloc.state, proceed);
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(fullPlan),
        companions: companions,
        fetchChangesNotes: (tags, {isCancelled}) async => fetched.add(tags),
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
    await pumpEventQueue();
    final done = until(bloc, LibraryUpdateStatus.completed);
    bloc.add(const CancelLibraryUpdate());
    await pumpEventQueue();
    expect(
      states.where((s) => s.status == LibraryUpdateStatus.completed),
      isEmpty,
    );
    proceed.complete();
    final completed = await done;
    await pumpEventQueue();

    expect(completed.hasUpdate, isTrue);
    expect(states.any((s) => s.sourceReleased), isFalse);
    expect(fetched, isEmpty);
  });

  test('ביטול בזמן הנלווים אחרי שהקטלוג הותקן, בלי עדכון ספרייה: '
      'completed עם hasUpdate', () async {
    final proceed = Completer<void>();
    late LibraryUpdateBloc bloc;
    final companions = _GatedCompanions(
      () => bloc.state,
      proceed,
      changed: true,
    );
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(nonePlan),
        companions: companions,
        fromNetwork: false,
      ),
    );
    addTearDown(bloc.close);
    final states = <LibraryUpdateState>[];
    final subscription = bloc.stream.listen(states.add);
    addTearDown(subscription.cancel);

    await startMirror(bloc);
    await companions.started.future.timeout(const Duration(seconds: 5));
    bloc.add(const CancelLibraryUpdate());
    await pumpEventQueue();
    proceed.complete();
    await pumpEventQueue();

    expect(
      states.where(
        (s) => s.status == LibraryUpdateStatus.completed && s.hasUpdate,
      ),
      hasLength(1),
    );
    expect(bloc.state.hasUpdate, isTrue);
    expect(bloc.state.isBusy, isFalse);
  });

  test('שירות החזית נעצר בזמן הנלווים אחרי שהקטלוג הותקן: השינוי אינו '
      'אובד', () async {
    final proceed = Completer<void>();
    final platform = _ForegroundPlatform();
    late LibraryUpdateBloc bloc;
    final companions = _GatedCompanions(
      () => bloc.state,
      proceed,
      changed: true,
      phase: CompanionAssetPhase.downloading,
    );
    bloc = LibraryUpdateBloc(
      repository: _ReleasingService(nonePlan),
      isOfflineMode: () => true,
      areUpdatesEnabled: () => false,
      allowPrerelease: () => false,
      hasInternet: () async => true,
      isSourceReachable: () async => true,
      foregroundWork: ForegroundWork(
        platform: platform,
        isAndroid: true,
        logFailure: (_, _, _) {},
      ),
      mirrorSource: (_) => LibraryUpdateSource(
        library: _ReleasingService(nonePlan),
        companions: companions,
        fromNetwork: false,
      ),
    );
    addTearDown(bloc.close);
    final states = <LibraryUpdateState>[];
    final subscription = bloc.stream.listen(states.add);
    addTearDown(subscription.cancel);

    await startMirror(bloc);
    await platform.started.future.timeout(const Duration(seconds: 5));
    platform.timeout();
    await pumpEventQueue();
    proceed.complete();
    await pumpEventQueue();

    expect(states.where((s) => !s.isBusy && s.hasUpdate), hasLength(1));
    expect(bloc.state.hasUpdate, isTrue);
    expect(bloc.state.isBusy, isFalse);
  });

  test('כונן שנקטע בהערות: מדווח פעם אחת ב-completed, והמקור משוחרר', () async {
    final proceed = Completer<void>()..complete();
    var reads = 0;
    late LibraryUpdateBloc bloc;
    bloc = build(
      LibraryUpdateSource(
        library: _ReleasingService(fullPlan),
        companions: _GatedCompanions(() => bloc.state, proceed),
        fetchChangesNotes: (tags, {isCancelled}) async {
          reads++;
          throw CompanionSourceUnreadable(TimeoutException('stalled'));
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

    expect(reads, 1);
    expect(completed.sourceReleased, isTrue);
    expect(
      completed.message,
      LibraryMessages.mirrorCompanionsUnreadable(
        'הספרייה הותקנה מחדש לגרסה 3',
      ),
    );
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

  group('פריט נלווה שנכשל', () {
    Future<(LibraryUpdateBloc, _GatedCompanions)> started({
      List<String> failures = const [],
      List<String> updates = const [],
      bool unreadable = false,
      LibraryUpdatePlan? plan,
    }) async {
      late LibraryUpdateBloc bloc;
      final companions = _GatedCompanions(
        () => bloc.state,
        Completer<void>()..complete(),
        sourceUnreadable: unreadable,
        itemFailures: failures,
        itemUpdates: updates,
      );
      bloc = build(
        LibraryUpdateSource(
          library: _ReleasingService(plan ?? nonePlan),
          companions: companions,
          fromNetwork: false,
        ),
      );
      addTearDown(bloc.close);
      return (bloc, companions);
    }

    Future<LibraryUpdateState> run(LibraryUpdateBloc bloc) async {
      final done = until(bloc, LibraryUpdateStatus.completed);
      await startMirror(bloc);
      return done;
    }

    test('ההודעה של הפריט מצורפת לסיכום, והכונן משתחרר', () async {
      final (bloc, _) = await started(failures: ['אין מקום']);

      final completed = await run(bloc);

      expect(
        completed.message,
        LibraryMessages.withCompanionFailure('הספרייה מעודכנת', 'אין מקום'),
      );
      expect(completed.sourceReleased, isTrue);
    });

    test('כמה כשלים ביחד עם כונן שלא נקרא: כולם בסיכום, לפי הסדר', () async {
      final (bloc, _) = await started(
        failures: ['ראשון', 'שני'],
        unreadable: true,
      );

      final completed = await run(bloc);

      expect(
        completed.message,
        LibraryMessages.withCompanionFailure(
          LibraryMessages.withCompanionFailure(
            LibraryMessages.mirrorCompanionsUnreadable('הספרייה מעודכנת'),
            'ראשון',
          ),
          'שני',
        ),
      );
    });

    test('דלתא: כשל פריט מצורף ל-completed שנשמר עד סוף הנלווים', () async {
      final (bloc, _) = await started(failures: ['אין מקום'], plan: deltaPlan);

      final completed = await run(bloc);

      expect(
        completed.message,
        LibraryMessages.withCompanionFailure(
          'הספרייה עודכנה לגרסה 3',
          'אין מקום',
        ),
      );
    });

    test(
      'דלתא: עדכון וקטורים מצורף ל-completed שנשמר עד סוף הנלווים',
      () async {
        final (bloc, _) = await started(updates: ['עודכן'], plan: deltaPlan);

        final completed = await run(bloc);

        expect(
          completed.message,
          LibraryMessages.withCompanionFailure(
            'הספרייה עודכנה לגרסה 3',
            'עודכן',
          ),
        );
      },
    );

    test('ללא שינוי בספרייה: עדכון נלווה מוצג לפני כשלים', () async {
      final (bloc, _) = await started(updates: ['עודכן'], failures: ['נכשל']);

      final completed = await run(bloc);

      expect(
        completed.message,
        LibraryMessages.withCompanionFailure(
          LibraryMessages.withCompanionFailure('הספרייה מעודכנת', 'עודכן'),
          'נכשל',
        ),
      );
    });

    test('כשל מריצה קודמת אינו נשאר בריצה הבאה', () async {
      final (bloc, companions) = await started(failures: ['ישן']);
      await run(bloc);
      companions
        ..itemFailures = []
        ..itemUpdates = []
        ..sourceUnreadable = false;
      bloc.add(const ResetLibraryUpdate());

      final completed = await run(bloc);

      expect(completed.message, 'הספרייה מעודכנת');
    });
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
    await pumpEventQueue();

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
    'ביטול בזמן הורדת ההערות: completed אחרי שהקריאה מהכונן נגמרה, בלי '
    'שחרור ובלי state מיותר',
    () async {
      final proceed = Completer<void>()..complete();
      final fetchStarted = Completer<void>();
      final fetchGate = Completer<void>();
      late LibraryUpdateBloc bloc;
      bloc = build(
        LibraryUpdateSource(
          library: _ReleasingService(fullPlan),
          companions: _GatedCompanions(() => bloc.state, proceed),
          fetchChangesNotes: (tags, {isCancelled}) async {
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
      await pumpEventQueue();
      final countAtCancel = states.length;
      fetchGate.complete();
      final completed = await done;
      await pumpEventQueue();

      expect(completed.hasUpdate, isTrue);
      expect(completed.sourceReleased, isFalse);
      expect(states.any((s) => s.sourceReleased), isFalse);
      expect(states.length, countAtCancel + 1);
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
    await pumpEventQueue();
    expect(second.releasedWhileReading, isFalse);
    expect(states.skip(secondStart).any((s) => s.sourceReleased), isFalse);
    secondProceed.complete();
    final secondResult = await secondDone;

    expect(secondResult.message, 'הספרייה עודכנה לגרסה 3');
    expect(secondResult.sourceReleased, isTrue);
    expect(secondResult.hasUpdate, isTrue);
  });

  test(
    'ריצת כונן שמחליפה בדיקה מהרשת: הנלווים של שתיהן אינם רצים יחד',
    () async {
      final activity = [0, 0];
      final networkStops = Completer<void>();
      final network = _ExclusiveCompanions(activity, networkStops.future);
      final mirror = _ExclusiveCompanions(activity, Future.value());
      final bloc = LibraryUpdateBloc(
        repository: _ReleasingService(nonePlan),
        isOfflineMode: () => false,
        areUpdatesEnabled: () => true,
        allowPrerelease: () => false,
        companionAssets: network,
        hasInternet: () async => true,
        isSourceReachable: () async => true,
        mirrorSource: (_) => LibraryUpdateSource(
          library: _ReleasingService(nonePlan),
          companions: mirror,
          fromNetwork: false,
        ),
      );
      addTearDown(bloc.close);

      bloc.add(const StartLibraryUpdate(automatic: true));
      await network.started.future.timeout(const Duration(seconds: 5));
      final done = until(bloc, LibraryUpdateStatus.completed);
      expect(await startMirror(bloc), isTrue);
      await pumpEventQueue();
      expect(mirror.started.isCompleted, isFalse);

      networkStops.complete();
      final completed = await done;

      expect(mirror.started.isCompleted, isTrue);
      expect(activity[1], 1);
      expect(completed.sourceReleased, isTrue);
    },
  );

  test(
    'ריצת רשת שאינה נעצרת: ריצת הכונן אינה ממתינה לה בלי גבול ואינה כותבת '
    'יחד איתה',
    () async {
      final activity = [0, 0];
      final networkStops = Completer<void>();
      final network = _ExclusiveCompanions(activity, networkStops.future);
      final mirrors = [
        _ExclusiveCompanions(activity, Future.value()),
        _ExclusiveCompanions(activity, Future.value()),
      ];
      var runs = 0;
      final bloc = LibraryUpdateBloc(
        repository: _ReleasingService(nonePlan),
        isOfflineMode: () => false,
        areUpdatesEnabled: () => true,
        allowPrerelease: () => false,
        companionStopLimit: const Duration(milliseconds: 50),
        companionAssets: network,
        hasInternet: () async => true,
        isSourceReachable: () async => true,
        mirrorSource: (_) => LibraryUpdateSource(
          library: _ReleasingService(nonePlan),
          companions: mirrors[runs++],
          fromNetwork: false,
        ),
      );
      addTearDown(bloc.close);

      bloc.add(const StartLibraryUpdate(automatic: true));
      await network.started.future.timeout(const Duration(seconds: 5));
      for (final mirror in mirrors) {
        final done = until(bloc, LibraryUpdateStatus.completed);
        expect(await startMirror(bloc), isTrue);
        final completed = await done;
        expect(completed.sourceReleased, isTrue);
        expect(mirror.started.isCompleted, isFalse);
        // לא מצהירים שהכול מעודכן כשהנלווים לא נבדקו.
        expect(
          completed.message,
          LibraryMessages.companionsSkippedNetworkBusy('הספרייה מעודכנת'),
        );
      }
      expect(activity[1], 1);
      networkStops.complete();
    },
  );
}

/// נלווים שרושמים כמה ריצות פעילות יחד; מסתיימים כש-[proceed] מושלם.
class _ExclusiveCompanions extends CompanionAssetsService {
  _ExclusiveCompanions(this.activity, this.proceed);

  /// [0] — פעילות כעת, [1] — המרב שנמדד.
  final List<int> activity;
  final Future<void> proceed;
  final started = Completer<void>();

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
    activity[0]++;
    if (activity[0] > activity[1]) activity[1] = activity[0];
    started.complete();
    try {
      await proceed;
      return false;
    } finally {
      activity[0]--;
    }
  }
}

class _ForegroundPlatform implements ForegroundWorkPlatform {
  void Function()? _onTimeout;
  final started = Completer<void>();

  void timeout() => _onTimeout!();

  @override
  void setHandlers({
    required void Function() onTimeout,
    required void Function(String reason) onStartFailed,
  }) => _onTimeout = onTimeout;

  @override
  Future<void> start(
    ForegroundWorkNotice notice, {
    required bool requestPermission,
  }) async {
    if (!started.isCompleted) started.complete();
  }

  @override
  Future<void> stop() async {}
}
