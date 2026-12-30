import 'dart:async';
import 'dart:io';

import 'package:otzaria/core/messages/common_messages.dart';
import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/diagnostics/native_incident_context.dart';
import 'package:otzaria/core/internet_connectivity.dart';
import 'package:otzaria/core/foreground_work.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/update_source_reachability.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart'
    show LibraryDbNotReleased;
import 'package:otzaria/data/sqlite/sqlite3_api.dart' show SqliteException;
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/library_mirror_source.dart';
import 'package:otzaria/library_update/repository/library_update_source.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/library_update/services/github_rate_limit.dart';
import 'package:otzaria/library_update/services/library_db_locks.dart'
    show isSqliteBusy;
import 'package:otzaria/utils/text/byte_size_text.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../repository/library_update_repository.dart';
import 'companion_run_coordinator.dart';

part 'library_update_event.dart';
part 'library_update_state.dart';

/// מנהל את תהליך עדכון ספריית הספרים.
///
/// בודק זמינות עדכון, מחיל מסלול דלתא אוטומטית, ומבקש אישור להורדה מלאה.
/// אינו מפעיל אינדוקס/ריענון ספרייה ישירות — ה-UI מאזין ל-state ומפעיל
/// `RefreshLibrary` + `StartIndexing` כש-[LibraryUpdateState.hasUpdate].
class LibraryUpdateBloc extends Bloc<LibraryUpdateEvent, LibraryUpdateState> {
  final LibraryUpdateService repository;

  /// אימות ועדכון הקבצים הנלווים (תלמוד, קטלוגים, מילון) בסוף כל עדכון.
  /// null (בבדיקות) — מדלגים.
  final CompanionAssetsService? companionAssets;

  /// בונה את מקור העדכון של מראה בכונן — ניתן להזרקה לבדיקות.
  final LibraryUpdateSource Function(LibraryMirror mirror) mirrorSource;

  /// מקור הריצה הפעילה או האחרונה; [repository] ו-[companionAssets] הם הרשת.
  late LibraryUpdateSource _source = _networkSource;

  // המראה של ריצת הכונן האחרונה, לבניית מקור נקי בניסיון חוזר.
  LibraryMirror? _mirror;

  LibraryUpdateSource get _networkSource => LibraryUpdateSource(
    library: repository,
    companions: companionAssets,
    fromNetwork: true,
  );

  /// קוראים את ההגדרות הרלוונטיות — ניתנים להזרקה לבדיקות.
  final bool Function() isOfflineMode;
  final bool Function() areUpdatesEnabled;
  final bool Function() allowPrerelease;

  /// בדיקת חיבור אמיתי לאינטרנט — ניתנת להזרקה לבדיקות.
  final Future<bool> Function() hasInternet;

  /// בדיקת נגישות שרת העדכונים — ניתנת להזרקה לבדיקות.
  final Future<bool> Function() isSourceReachable;

  /// נקרא אחרי כל בדיקת עדכון שהצליחה (גם "אין עדכון") — משמש לרישום
  /// חותמת הזמן שממנה נגזרת תדירות הבדיקה האוטומטית בעלייה.
  final void Function()? onCheckSucceeded;

  /// שעון — ניתן להזרקה לבדיקות ויסות ההתקדמות.
  final DateTime Function() _now;

  /// שירות חזית שמגן על ההורדה מפני מגבלות עבודה ברקע באנדרואיד.
  final ForegroundWork _foregroundWork;
  bool _holdsForeground = false;

  // התוכנית של הריצה הפעילה — לבדיקת קובץ חלקי כשהמערכת עוצרת את השירות.
  LibraryUpdatePlan? _activePlan;

  // הריצה הפעילה נפתחה בלחיצת משתמש — רק אז מבקשים הרשאת התראות.
  bool _userInitiated = false;

  // מזהה הריצה הפעילה. כל התחלה/ביטול/איפוס מגדילים אותו, כך שריצה ישנה
  // (Future שעדיין לא הסתיים) מזוהה כמבוטלת ולא פולטת state או מחליפה DB.
  int _operationId = 0;

  bool _isStale(int opId) => opId != _operationId;

  // ה-state הסופי של עדכון שכבר נכתב ל-DB, בזמן שהקבצים הנלווים עוד רצים.
  // ביטול בשלב הזה פולט אותו — אחרת hasUpdate אובד והריענון/אינדוקס לא רצים.
  LibraryUpdateState? _pendingCompleted;

  // מרגע שצעד הדלתא הראשון נכנס ל-applying, ייתכן שכבר נכתב DB גם אם צעד
  // מאוחר חזר ל-downloading. הביטול נשאר חסום עד סיום כל מסלול הדלתא.
  bool _deltaWriteStarted = false;

  // נקודת האל-חזור של הורדה מלאה מדווחת סינכרונית מיד אחרי החלפת הקובץ,
  // לפני await של פתיחת ה-DB מחדש. כך Cancel/Reset לא יכולים לנצח את ה-state.
  bool _fullDownloadDbReplaced = false;

  // הריצה הנוכחית היא דלתא כבדה שאין לה חלופה מלאה — הודעות שלב ההחלה
  // נושאות אזהרה שההחלה ארוכה.
  bool _heavyDeltaNotice = false;

  // שינוי נלווים שריצה מבוטלת לא יכלה לדווח כי ריצה חדשה כבר busy —
  // הריצה החדשה תדווח אותו, אחרת הריענון/אינדוקס אובדים.
  bool _unreportedAssetsChange = false;

  // הקבצים הנלווים של הריצה האחרונה לא נבדקו כי המקור לא נקרא.
  bool _companionsUnreadable = false;

  // הנלווים דולגו כי ריצת הרשת הקודמת עוד כותבת לאותם קבצים.
  bool _companionsSkipped = false;

  // הודעות על פריטים נלווים שלא עודכנו מסיבה שהמשתמש צריך לשמוע, ועל כאלה
  // שעודכנו בלי שינוי בספרייה.
  final _companionFailures = <String>[];
  final _companionUpdates = <String>[];

  final CompanionRunCoordinator _companionRuns;

  LibraryUpdateBloc({
    required this.repository,
    required this.isOfflineMode,
    required this.areUpdatesEnabled,
    required this.allowPrerelease,
    this.companionAssets,
    this.mirrorSource = libraryMirrorUpdateSource,
    this.hasInternet = hasInternetConnection,
    this.isSourceReachable = isUpdateSourceReachable,
    this.onCheckSucceeded,
    DateTime Function()? now,
    ForegroundWork? foregroundWork,
    @visibleForTesting Duration companionStopLimit = const Duration(seconds: 2),
  }) : _now = now ?? DateTime.now,
       _companionRuns = CompanionRunCoordinator(stopLimit: companionStopLimit),
       _foregroundWork = foregroundWork ?? ForegroundWork.instance,
       super(const LibraryUpdateState()) {
    on<StartLibraryUpdate>(_onStart);
    on<StartLibraryMirrorUpdate>(_onStartMirror);
    on<RetryLibraryUpdate>(_onRetry);
    on<ConfirmFullDownload>(_onConfirmFull);
    on<ConfirmHeavyDelta>(_onConfirmHeavyDelta);
    on<DeclineFullDownload>(_onDeclineFull);
    on<CancelLibraryUpdate>(_onCancel);
    on<ResetLibraryUpdate>(_onReset);
    on<_LibraryUpdateProgressed>(_onProgressed);
    on<_ForegroundWorkTimedOut>(_onForegroundTimeout);
  }

  /// הקצב המרבי של עדכוני התקדמות שוטפים (בייטים/אחוז) אל ה-state.
  static const progressInterval = Duration(milliseconds: 200);

  DateTime? _lastProgressAt;
  LibraryUpdatePhase? _lastPhase;
  int _lastStepIndex = -1;
  String? _lastStage;
  bool _lastWaitingForWifi = false;
  bool _lastSourceReleased = false;

  // onProgress נורה על כל chunk רשת; פליטת state לכל chunk מציפה את ה-UI
  // בבניות-מחדש ומאיטה את כל התוכנה. שינוי שלב/סיום עוברים תמיד.
  void _reportProgress(LibraryUpdateProgress p, int opId) {
    final structural =
        p.phase != _lastPhase ||
        p.stepIndex != _lastStepIndex ||
        p.stage != _lastStage ||
        p.waitingForWifi != _lastWaitingForWifi ||
        p.sourceReleased != _lastSourceReleased ||
        (p.bytesTotal != null && p.bytesDownloaded == p.bytesTotal);
    if (!_throttleAllows(structural: structural)) return;
    _lastPhase = p.phase;
    _lastStepIndex = p.stepIndex;
    _lastStage = p.stage;
    _lastWaitingForWifi = p.waitingForWifi;
    _lastSourceReleased = p.sourceReleased;
    add(_LibraryUpdateProgressed(p, opId));
  }

  bool _throttleAllows({required bool structural}) {
    final now = _now();
    final last = _lastProgressAt;
    if (!structural &&
        last != null &&
        now.difference(last) < progressInterval) {
      return false;
    }
    _lastProgressAt = now;
    return true;
  }

  void _resetProgressThrottle() {
    _lastProgressAt = null;
    _lastPhase = null;
    _lastStepIndex = -1;
    _lastStage = null;
    _lastSourceReleased = false;
  }

  @override
  void onChange(Change<LibraryUpdateState> change) {
    super.onChange(change);
    // hasUpdate נפלט ⇒ ה-UI מריץ ריענון/אינדוקס שמכסים גם שינוי נלווים שמור.
    if (change.nextState.hasUpdate) _unreportedAssetsChange = false;
    _syncForeground(change.nextState);
  }

  @override
  Future<void> close() {
    if (_holdsForeground) _foregroundWork.release(this);
    _holdsForeground = false;
    return super.close();
  }

  // בדיקה בלבד אינה מפעילה את השירות (גם לא בעלייה); מרגע שעלה הוא מוחזק עד
  // סוף הריצה, כי הפעלה מחדש מהרקע אסורה באנדרואיד 12+.
  void _syncForeground(LibraryUpdateState next) {
    final hold =
        next.isBusy &&
        (_holdsForeground || next.status != LibraryUpdateStatus.checking);
    if (hold == _holdsForeground) return;
    _holdsForeground = hold;
    if (!hold) {
      _foregroundWork.release(this);
      return;
    }
    _foregroundWork.acquire(
      this,
      notice: (
        channelName: LibraryMessages.libraryDownloadNotificationChannel,
        title: LibraryMessages.libraryDownloadNotificationTitle,
        text: LibraryMessages.libraryDownloadNotificationText,
      ),
      onTimeout: () {
        if (!isClosed) add(const _ForegroundWorkTimedOut());
      },
      userInitiated: _userInitiated,
    );
  }

  /// המערכת עצרה את שירות החזית: עוצרים את ההורדה כמו בביטול, כך שהקובץ
  /// החלקי נשמר וההודעה מציעה להמשיך ממנו.
  Future<void> _onForegroundTimeout(
    _ForegroundWorkTimedOut event,
    Emitter<LibraryUpdateState> emit,
  ) async {
    if (!state.isBusy || !_canCancel(state)) return;
    final opId = ++_operationId;
    final pending = _pendingCompleted;
    _pendingCompleted = null;
    if (!await _sourceReadsEnded(opId)) return;
    if (pending != null) {
      emit(pending);
      return;
    }
    final plan = _activePlan;
    final canResume =
        plan != null && await _source.library.hasResumableDownload(plan);
    if (isClosed || _isStale(opId)) return;
    emit(
      LibraryUpdateState(
        status: LibraryUpdateStatus.error,
        message: canResume
            ? LibraryMessages.downloadPausedResumable
            : LibraryMessages.backgroundTimeLimitStopped,
        hasUpdate: state.hasUpdate || _unreportedAssetsChange,
        changedBookIds: state.changedBookIds,
        requiresFullIndexRefresh: state.requiresFullIndexRefresh,
        appliedReleaseTags: state.appliedReleaseTags,
        errorMessage: LibraryMessages.backgroundTimeLimitReached,
        canResumeDownload: canResume,
      ),
    );
  }

  Future<void> _onStart(
    StartLibraryUpdate event,
    Emitter<LibraryUpdateState> emit,
  ) async {
    // מונע עדכון כפול: התעלם מבקשה חדשה כשעדכון כבר רץ (auto + לחיצה ידנית).
    if (state.isBusy) return;
    // בדיקה אוטומטית לא מוחקת תוכנית שממתינה לבחירת המשתמש.
    if (event.automatic && _awaitsUserChoice(state)) return;
    if (isOfflineMode()) {
      emit(const LibraryUpdateState(message: 'מצב לא מקוון — עדכון מושבת'));
      return;
    }
    if (!areUpdatesEnabled()) {
      emit(const LibraryUpdateState(message: 'עדכוני ספרים מושבתים'));
      return;
    }
    _source = _networkSource;
    await _check(emit, automatic: event.automatic);
  }

  Future<void> _onStartMirror(
    StartLibraryMirrorUpdate event,
    Emitter<LibraryUpdateState> emit,
  ) async {
    // בדיקה אוטומטית בעלייה לא תבלע בקשה מפורשת; ריצה שהמשתמש התחיל, או
    // ריצה שכבר כתבה ל-DB, ממשיכות.
    final busy =
        state.isBusy &&
        (_userInitiated || _pendingCompleted != null || !_canCancel(state));
    event.started.complete(!busy);
    if (busy) return;
    _mirror = event.mirror;
    _source = mirrorSource(event.mirror);
    event.observeSourceReads?.call(_source.pendingSourceReads);
    await _check(emit, automatic: false);
  }

  /// "נסה שוב" או "המשך" חוזרים למקור הריצה האחרונה — מראה נשארת מראה.
  Future<void> _onRetry(
    RetryLibraryUpdate event,
    Emitter<LibraryUpdateState> emit,
  ) async {
    if (_source.fromNetwork) {
      return _onStart(const StartLibraryUpdate(), emit);
    }
    if (state.isBusy) return;
    // כשל שנשאר במקור הקודם (קריאה שנתקעה) לא יכשיל כונן שחזר.
    _source = mirrorSource(_mirror!);
    await _check(emit, automatic: false);
  }

  /// הריצה הפעילה או האחרונה קוראת מהמראה שבכונן ולא מהרשת.
  bool get isMirrorRun => !_source.fromNetwork;

  /// במראה עם קבצים נלווים הכונן נקרא גם אחרי שרשרת ה-patches, ולכן הריצה
  /// משחררת אותו רק כשהנלווים הסתיימו.
  bool get _releasesSourceAfterCompanions =>
      !_source.fromNetwork && _source.companions != null;

  static bool _awaitsUserChoice(LibraryUpdateState state) =>
      state.status == LibraryUpdateStatus.needsFullConfirmation ||
      state.status == LibraryUpdateStatus.needsRouteChoice;

  Future<void> _check(
    Emitter<LibraryUpdateState> emit, {
    required bool automatic,
  }) async {
    final opId = ++_operationId;
    _heavyDeltaNotice = false;
    _userInitiated = !automatic;
    _resetProgressThrottle();
    emit(
      const LibraryUpdateState(
        status: LibraryUpdateStatus.checking,
        message: 'בודק עדכוני ספרייה',
      ),
    );

    try {
      final plan = await _source.library.checkForUpdate(
        allowPrerelease: allowPrerelease(),
      );
      // אם המשתמש ביטל/התחיל ריצה חדשה במהלך הבדיקה — לא להמשיך.
      if (_isStale(opId)) return;
      // החותמת מתזמנת את הבדיקה מהרשת בעלייה; בדיקה מהכונן אינה דוחה אותה.
      if (_source.fromNetwork) onCheckSucceeded?.call();
      switch (plan.kind) {
        case LibraryUpdatePlanKind.none:
          final assetsChanged =
              await _runCompanionAssets(emit, opId) || _unreportedAssetsChange;
          // ריצה שנעצרה מדווחת רק שינוי שמי שעצר אותה לא דיווח; state.isBusy
          // מגן מדריסת ריצה חדשה — השינוי נשמר לדיווח שלה.
          if (_isStale(opId) && (!_unreportedAssetsChange || state.isBusy)) {
            return;
          }
          // הקטלוג שהותקן משנה את תוכן הספרייה — hasUpdate מפעיל ריענון.
          emit(
            LibraryUpdateState(
              status: LibraryUpdateStatus.completed,
              message: _withCompanionsWarning(
                assetsChanged
                    ? LibraryMessages.libraryUpdated
                    : LibraryMessages.libraryUpToDate,
              ),
              hasUpdate: assetsChanged,
              sourceReleased: state.sourceReleased,
            ),
          );
        case LibraryUpdatePlanKind.delta:
          // דלתא כבדה (issue #1211): ההחלה עשויה להימשך שעה. כשיש הורדה מלאה
          // חלופית הבחירה היא של המשתמש; בלעדיה רק מזהירים וממשיכים.
          final full = _fullFallbackOf(plan);
          if (plan.isHeavyDelta && full != null) {
            emit(
              LibraryUpdateState(
                status: LibraryUpdateStatus.needsRouteChoice,
                message: LibraryMessages.heavyDeltaRouteChoice(
                  reason: plan.heavyDeltaReason!,
                  deltaDownloadSize: _formatSize(plan.totalDownloadSize),
                  deltaApplySize: _formatSize(plan.deltaUncompressedBytes),
                  fullDownloadSize: _formatSize(full.totalDownloadSize),
                ),
                plan: plan,
              ),
            );
            return;
          }
          _heavyDeltaNotice = plan.isHeavyDelta;
          await _runDelta(plan, emit, opId);
        case LibraryUpdatePlanKind.fullDownload:
          emit(
            LibraryUpdateState(
              status: LibraryUpdateStatus.needsFullConfirmation,
              message:
                  'נדרשת הורדה מלאה (${_formatSize(plan.totalDownloadSize)})',
              plan: plan,
            ),
          );
        case LibraryUpdatePlanKind.blocked:
          emit(
            LibraryUpdateState(
              status: LibraryUpdateStatus.blocked,
              message: plan.reason ?? 'העדכון חסום',
              errorMessage: plan.reason,
              plan: plan,
            ),
          );
      }
    } catch (e, st) {
      // אם בוטל/הוחלף במהלך הבדיקה — לא לדרוס state של ריצה חדשה בשגיאה.
      if (_isStale(opId)) return;
      _logUpdateError('checkForUpdate', e, st);
      final failure = await _checkFailureState(
        LibraryMessages.updateCheckError,
        e,
      );
      if (isClosed || _isStale(opId)) return;
      emit(failure);
    }
  }

  /// בכשל בבדיקת הזמינות בלבד, רשת שאינה מגיעה לשרת העדכונים אינה שגיאה
  /// למשתמש: ברשת מסוננת הבדיקה תיכשל בכל עלייה ואין לו מה לתקן.
  Future<LibraryUpdateState> _checkFailureState(
    String message,
    Object error,
  ) async {
    // כשל בקריאת הכונן אינו רעש רשת: ההודעה נשארת עד שהמשתמש סוגר אותה.
    if (!_source.fromNetwork) {
      return LibraryUpdateState(
        status: LibraryUpdateStatus.error,
        message: LibraryMessages.mirrorUpdateCheckError,
        errorMessage: _errorDetail(error),
      );
    }
    if (await isSourceReachable()) {
      return LibraryUpdateState(
        status: LibraryUpdateStatus.error,
        message: message,
        errorMessage: _errorDetail(error),
        isCheckFailure: true,
      );
    }
    return LibraryUpdateState(
      status: LibraryUpdateStatus.disconnected,
      message: await hasInternet()
          ? LibraryMessages.updateSourceUnreachable
          : LibraryMessages.noInternetConnection,
    );
  }

  Future<void> _runDelta(
    LibraryUpdatePlan plan,
    Emitter<LibraryUpdateState> emit,
    int opId,
  ) async {
    _deltaWriteStarted = false;
    _activePlan = plan;
    // השלמה אחרי הורדה מלאה ממשיכה את מה שכבר הוחל; בריצה רגילה הוא ריק.
    final carried = state;
    try {
      final deltaResult = await _source.library.applyDeltaPlan(
        plan,
        isCancelled: () => _isStale(opId),
        onProgress: (progress) {
          if (progress.phase == LibraryUpdatePhase.applying) {
            _deltaWriteStarted = true;
          }
          _reportProgress(progress, opId);
        },
      );
      // הגענו לכאן ⇒ ה-apply וה-ריענון הצליחו וה-DB עודכן. אם בוטל/הוחלף
      // בינתיים — לא נדרוס את ה-state של הריצה החדשה (ה-DB כבר רוענן ממילא).
      if (_isStale(opId)) return;
      // נקודת אל-חזור: ביטול במהלך הקבצים הנלווים יפלוט את זה מ-_onCancel.
      _pendingCompleted = state.copyWith(
        status: LibraryUpdateStatus.completed,
        message: 'הספרייה עודכנה לגרסה ${plan.targetVersion}',
        hasUpdate: true,
        changedBookIds: {
          ...carried.changedBookIds,
          ...deltaResult.changedBookIds,
        },
        requiresFullIndexRefresh:
            carried.requiresFullIndexRefresh ||
            deltaResult.requiresFullIndexRefresh,
        appliedReleaseTags: [
          ...carried.appliedReleaseTags,
          ...releaseTagsOf(plan.deltaSteps),
        ],
      );
      await _runCompanionAssets(emit, opId, libraryTag: libraryTagOf(plan));
      final completed = _pendingCompleted;
      _pendingCompleted = null;
      if (_isStale(opId) || completed == null) return;
      emit(completed);
    } on PatchDownloadCancelled {
      // ביטול לפני apply — לא שגיאה; _onCancel כבר העביר ל-idle.
    } catch (e, st) {
      if (_isStale(opId)) return;
      final drift = e is LibraryDeltaContentDriftException ? e : null;
      // סטייה אחרי commit כבר נרשמה ל-errors.txt על ידי הריפוזיטורי.
      if (drift == null) _logUpdateError('applyDeltaPlan', e, st);
      final partial = switch (e) {
        PartiallyAppliedLibraryDeltaException(:final appliedResult) =>
          appliedResult,
        LibraryDeltaContentDriftException(:final appliedResult) =>
          appliedResult,
        _ => null,
      };
      final applyError = e is PartiallyAppliedLibraryDeltaException
          ? e.cause
          : e;
      final hasUpdate =
          carried.hasUpdate || (partial?.hasDatabaseChanges ?? false);
      final changedBookIds = {
        ...carried.changedBookIds,
        ...?partial?.changedBookIds,
      };
      final requiresFullIndexRefresh =
          carried.requiresFullIndexRefresh ||
          drift != null ||
          (partial?.requiresFullIndexRefresh ?? false);
      final appliedTags = [
        ...carried.appliedReleaseTags,
        ...releaseTagsOf(plan.deltaSteps.take(partial?.appliedSteps ?? 0)),
      ];
      // כל כשל apply (וגם סטייה שהתגלתה אחרי commit) מנותב להורדה מלאה — אחרת
      // כשל שאינו אי-התאמת תוכן משאיר את המשתמש בלולאת שגיאה עד עדכון אפליקציה.
      final diskFull = _isDiskFull(applyError);
      // נעילה זמנית אינה סטיית תוכן: הורדה מלאה לא תעזור ועלולה להיכשל מאותה סיבה.
      final dbBusy = _isDatabaseBusy(applyError);
      final mismatchReason = drift != null
          ? LibraryMessages.libraryContentDriftAfterUpdate
          : !diskFull && !dbBusy && applyError is PatchApplyException
          ? _applyMismatchReason(applyError)
          : null;
      if (mismatchReason != null) {
        final fallback = _fullFallbackOf(plan, reason: mismatchReason);
        if (fallback != null) {
          final size = _formatSize(fallback.totalDownloadSize);
          emit(
            LibraryUpdateState(
              status: LibraryUpdateStatus.needsFullConfirmation,
              message:
                  e is PartiallyAppliedLibraryDeltaException &&
                      e.appliedStepsUnverified
                  ? LibraryMessages.fullLibraryDownloadRequiredUnverified(
                      mismatchReason,
                      size,
                    )
                  : LibraryMessages.fullLibraryDownloadRequired(
                      mismatchReason,
                      size,
                    ),
              plan: fallback,
              hasUpdate: hasUpdate,
              changedBookIds: changedBookIds,
              requiresFullIndexRefresh: requiresFullIndexRefresh,
              appliedReleaseTags: appliedTags,
              appliedUnverified:
                  e is PartiallyAppliedLibraryDeltaException &&
                  e.appliedStepsUnverified,
            ),
          );
          return;
        }
      }
      final refreshFailed =
          e is PartiallyAppliedLibraryDeltaException &&
          identical(e.cause, e.refreshError);
      final canResume =
          !refreshFailed && await _canResumeAfter(applyError, plan);
      if (isClosed || _isStale(opId)) return;
      emit(
        LibraryUpdateState(
          status: LibraryUpdateStatus.error,
          // חוסר מקום אינו מציע הורדה מלאה — היא דורשת עוד יותר מקום.
          message: refreshFailed
              ? LibraryMessages.updateSavedRefreshFailed
              : canResume
              ? LibraryMessages.downloadPausedResumable
              : applyError is LibraryUpdateFat32SpaceException
              ? LibraryMessages.deltaApplyFailed
              : diskFull
              ? LibraryMessages.updateDiskSpaceError
              : dbBusy
              ? LibraryMessages.updateDatabaseBusy
              : 'שגיאה בהחלת העדכון',
          hasUpdate: hasUpdate,
          changedBookIds: changedBookIds,
          requiresFullIndexRefresh: requiresFullIndexRefresh,
          appliedReleaseTags: appliedTags,
          // רענון שנכשל בנעילה אחרי החלה מוצלחת: אין patch שנשמר, והעדכון הוחל.
          errorMessage: refreshFailed && dbBusy
              ? LibraryMessages.refreshDatabaseBusyDetail
              : _errorDetail(applyError),
          canResumeDownload: canResume,
        ),
      );
    } finally {
      // ריצה שנדחקה מסתיימת אחרי שהחדשה כבר אולי כותבת — הדגל שייך לחדשה.
      if (!_isStale(opId)) _deltaWriteStarted = false;
    }
  }

  /// הורדה מלאה במקום [plan]: החלופה שהמתכנן צירף לה (במראה — גם מסד ישן עם
  /// השלמה), ובלעדיה ה-DB המלא שבתוכנית עצמה.
  static LibraryUpdatePlan? _fullFallbackOf(
    LibraryUpdatePlan plan, {
    String? reason,
  }) {
    final attached = plan.fullDownloadFallback;
    final asset = attached?.fullDbAsset;
    final tag = attached?.fullDbReleaseTag;
    if (attached == null || asset == null || tag == null) {
      return plan.toFullDownloadFallback(reason: reason);
    }
    return LibraryUpdatePlan.fullDownload(
      localVersion: attached.localVersion,
      targetVersion: attached.targetVersion,
      asset: asset,
      releaseTag: tag,
      reason: reason ?? attached.reason,
      followUpDelta: attached.followUpDelta,
    );
  }

  /// הבטחת המשך רק כשהכשל הוא קטיעת רשת והמוריד אכן ימשיך מקובץ חלקי.
  Future<bool> _canResumeAfter(Object error, LibraryUpdatePlan plan) async =>
      PatchDownloader.isTransientNetworkError(error) &&
      await _source.library.hasResumableDownload(plan);

  String _applyMismatchReason(PatchApplyException error) {
    if (!error.isContentMismatch) return LibraryMessages.deltaApplyFailed;
    return error.hashMismatchStage == PatchHashMismatchStage.toContentHash
        ? LibraryMessages.deltaResultMismatch
        : LibraryMessages.localLibraryContentMismatch;
  }

  Future<void> _onConfirmFull(
    ConfirmFullDownload event,
    Emitter<LibraryUpdateState> emit,
  ) async {
    if (state.isBusy) return; // הורדה כבר רצה — מתעלמים מאישור כפול.
    // בבחירת מסלול, ה-plan שב-state הוא תוכנית הדלתא — ההורדה המלאה היא
    // ה-fallback שלה. חייב להיכנס ל-state, אחרת אין reconcile של האינדקס.
    final plan = state.status == LibraryUpdateStatus.needsRouteChoice
        ? switch (state.plan) {
            final delta? => _fullFallbackOf(
              delta,
              reason: delta.heavyDeltaReason,
            ),
            null => null,
          }
        : state.plan;
    if (plan == null || plan.kind != LibraryUpdatePlanKind.fullDownload) {
      emit(const LibraryUpdateState());
      return;
    }
    final opId = ++_operationId;
    _heavyDeltaNotice = false;
    _fullDownloadDbReplaced = false;
    _activePlan = plan;
    _userInitiated = true;
    _resetProgressThrottle();
    emit(
      state.copyWith(
        status: LibraryUpdateStatus.downloading,
        message: 'מוריד ספרייה מלאה',
        plan: plan,
      ),
    );
    try {
      await _source.library.applyFullDownload(
        plan,
        isCancelled: () => _isStale(opId),
        onDbReplaced: () => _fullDownloadDbReplaced = true,
        onProgress: (progress) => _reportProgress(progress, opId),
      );
      if (_isStale(opId)) return;
      final followUp = plan.followUpDelta;
      if (followUp != null) {
        // מסד מלא ישן מהמראה: המסד כבר הוחלף בשלמותו, וה-patches שאחריו
        // מתווספים לאותה ריצה. מכאן ביטול שוב אפשרי עד הכתיבה הבאה.
        _fullDownloadDbReplaced = false;
        emit(
          state.copyWith(
            status: LibraryUpdateStatus.downloading,
            message: LibraryMessages.libraryUpdateDownloading,
            hasUpdate: true,
            requiresFullIndexRefresh: true,
            appliedReleaseTags: _withFullDbTag(plan),
            appliedUnverified: false,
          ),
        );
        await _runDelta(followUp, emit, opId);
        return;
      }
      _pendingCompleted = state.copyWith(
        status: LibraryUpdateStatus.completed,
        message: 'הספרייה הותקנה מחדש לגרסה ${plan.targetVersion}',
        hasUpdate: true,
        appliedReleaseTags: _withFullDbTag(plan),
        appliedUnverified: false,
      );
      await _runCompanionAssets(emit, opId, libraryTag: libraryTagOf(plan));
      final completed = _pendingCompleted;
      _pendingCompleted = null;
      if (_isStale(opId) || completed == null) return;
      emit(completed);
    } on PatchDownloadCancelled {
      // ביטול — _onCancel כבר העביר ל-idle.
    } catch (e, st) {
      if (_isStale(opId)) return;
      _logUpdateError('applyFullDownload', e, st);
      final dbReplaced = _fullDownloadDbReplaced;
      final canResume = !dbReplaced && await _canResumeAfter(e, plan);
      if (isClosed || _isStale(opId)) return;
      emit(
        LibraryUpdateState(
          status: LibraryUpdateStatus.error,
          message: dbReplaced && e is LibraryDbNotReleased
              ? LibraryMessages.updateSavedRefreshFailed
              : canResume
              ? LibraryMessages.downloadPausedResumable
              : _isDiskFull(e)
              ? LibraryMessages.updateDiskSpaceError
              : 'שגיאה בהורדה המלאה',
          // fallback אחרי דלתא חלקית: ההורדה המלאה נכשלה, אבל הצעדים שכבר
          // נכתבו ל-DB עדיין דורשים ריענון ספרייה ואינדקס.
          hasUpdate: dbReplaced || state.hasUpdate,
          changedBookIds: state.changedBookIds,
          // אחרי החלפת DB מלאה אין רשימת מזהים אמינה; נדרש reconcile מלא.
          requiresFullIndexRefresh:
              dbReplaced || state.requiresFullIndexRefresh,
          plan: dbReplaced ? plan : null,
          appliedReleaseTags: dbReplaced
              ? _withFullDbTag(plan)
              : state.appliedReleaseTags,
          errorMessage: _errorDetail(e),
          canResumeDownload: canResume,
        ),
      );
    } finally {
      if (!_isStale(opId)) _fullDownloadDbReplaced = false;
    }
  }

  Future<void> _onConfirmHeavyDelta(
    ConfirmHeavyDelta event,
    Emitter<LibraryUpdateState> emit,
  ) async {
    if (state.isBusy) return;
    final plan = state.plan;
    if (plan == null || plan.kind != LibraryUpdatePlanKind.delta) {
      emit(const LibraryUpdateState());
      return;
    }
    final opId = ++_operationId;
    _heavyDeltaNotice = plan.isHeavyDelta;
    _userInitiated = true;
    _resetProgressThrottle();
    emit(
      state.copyWith(
        status: LibraryUpdateStatus.downloading,
        message: 'מוריד עדכון ספרייה',
      ),
    );
    await _runDelta(plan, emit, opId);
  }

  /// תג ה-release של גרסת היעד: מכתובת המניפסט של צעד הדלתא האחרון, או תג
  /// ה-DB המלא; `null` כשאינו ידוע.
  @visibleForTesting
  static String? libraryTagOf(LibraryUpdatePlan plan) {
    if (plan.deltaSteps.isNotEmpty) {
      final tag = _releaseTagOfStep(plan.deltaSteps.last);
      if (tag != null) return tag;
    }
    return plan.fullDbReleaseTag;
  }

  static final _releaseDownloadPath = RegExp(r'/releases/download/([^/]+)/');

  static String? _releaseTagOfStep(PatchEdge step) {
    final match = _releaseDownloadPath.firstMatch(step.manifestUrl);
    return match == null ? null : Uri.decodeComponent(match.group(1)!);
  }

  /// תגי ה-releases של צעדי הדלתא [steps], לפי סדרם.
  @visibleForTesting
  static List<String> releaseTagsOf(Iterable<PatchEdge> steps) => [
    for (final step in steps) ?_releaseTagOfStep(step),
  ];

  List<String> _withFullDbTag(LibraryUpdatePlan plan) => [
    ...state.appliedReleaseTags,
    ?plan.fullDbReleaseTag,
  ];

  /// מוודא שהקבצים הנלווים (קטלוג, מילון, ביוגרפיות) מעודכנים; best-effort.
  /// בריצה מהכונן הוא גם משחרר אותו בסיומם ([_releasesSourceAfterCompanions]).
  Future<bool> _runCompanionAssets(
    Emitter<LibraryUpdateState> emit,
    int opId, {
    String? libraryTag,
  }) => NativeIncidentContext.track(IncidentActivity.libraryUpdate, () async {
    _companionsUnreadable = false;
    _companionsSkipped = false;
    _companionFailures.clear();
    _companionUpdates.clear();
    final service = _source.companions;
    if (service == null) return false;
    final run = _companionRuns.begin();
    var changed = false;
    try {
      // ריצה שהוחלפה כותבת לאותם קבצים עד שהיא מזהה את הביטול.
      final previousStopped = await run.previousStopped();
      if (_isStale(opId)) return false;
      if (!previousStopped) {
        _companionsSkipped = true;
        return false;
      }
      return changed = await _verifyCompanions(service, emit, opId, libraryTag);
    } catch (e, st) {
      _logUpdateError('companionAssets', e, st);
      return false;
    } finally {
      // שינוי שהותקן בריצה שנעצרה עובר למי שעצר אותה או לריצה הבאה.
      if (changed && _isStale(opId)) _unreportedAssetsChange = true;
      await _releaseSourceAfterCompanions(emit, opId);
      _warnPendingAboutCompanions();
      run.finish();
    }
  });

  Future<bool> _verifyCompanions(
    CompanionAssetsService service,
    Emitter<LibraryUpdateState> emit,
    int opId,
    String? libraryTag,
  ) => service.verifyAndUpdate(
    libraryReleaseTag: libraryTag,
    isCancelled: () => _isStale(opId),
    onSourceUnreadable: () {
      if (!_isStale(opId)) _companionsUnreadable = true;
    },
    onItemFailed: (message) {
      if (!_isStale(opId)) _companionFailures.add(message);
    },
    onItemUpdated: (message) {
      if (!_isStale(opId)) _companionUpdates.add(message);
    },
    onStatus: (message, phase) {
      if (_isStale(opId)) return;
      emit(state.copyWith(status: _statusOfPhase(phase), message: message));
    },
    onDownloadProgress: (received, total) {
      if (_isStale(opId)) return;
      // ההתקדמות מגיעה על כל chunk — מוויסתת באותו מנגנון.
      if (!_throttleAllows(structural: total != null && received == total)) {
        return;
      }
      emit(
        state.copyWith(
          status: LibraryUpdateStatus.downloading,
          bytesDownloaded: received,
          // total לא ידוע ⇒ 0, כדי לא לרשת bytesTotal ישן מהורדת ה-DB.
          bytesTotal: total ?? 0,
        ),
      );
    },
  );

  static LibraryUpdateStatus _statusOfPhase(CompanionAssetPhase phase) =>
      switch (phase) {
        CompanionAssetPhase.checking => LibraryUpdateStatus.checking,
        CompanionAssetPhase.downloading ||
        CompanionAssetPhase.extracting => LibraryUpdateStatus.downloading,
        CompanionAssetPhase.applying => LibraryUpdateStatus.applying,
      };

  /// ה-completed ששמור עד סוף הנלווים נושא גם את האזהרה על הנלווים.
  void _warnPendingAboutCompanions() {
    final pending = _pendingCompleted;
    if (pending == null ||
        !(_companionsUnreadable ||
            _companionsSkipped ||
            _companionFailures.isNotEmpty ||
            _companionUpdates.isNotEmpty)) {
      return;
    }
    _pendingCompleted = pending.copyWith(
      message: _withCompanionsWarning(pending.message),
    );
  }

  String _withCompanionsWarning(String message) =>
      [
        ..._companionUpdates,
        ..._companionFailures,
      ].fold(
        _companionsUnreadable
            ? LibraryMessages.mirrorCompanionsUnreadable(message)
            : _companionsSkipped
            ? LibraryMessages.companionsSkippedNetworkBusy(message)
            : message,
        LibraryMessages.withCompanionFailure,
      );

  /// ההערות עוד נקראות מהכונן, לכן יורדות לפני השחרור, אלא אם הכונן נקטע.
  Future<void> _releaseSourceAfterCompanions(
    Emitter<LibraryUpdateState> emit,
    int opId,
  ) async {
    if (!_releasesSourceAfterCompanions || isClosed || _isStale(opId)) return;
    await _fetchChangesNotes(emit, opId);
    if (isClosed ||
        _isStale(opId) ||
        state.sourceReleased ||
        _source.pendingSourceReads?.call() != null) {
      return;
    }
    _pendingCompleted = _pendingCompleted?.copyWith(sourceReleased: true);
    emit(state.copyWith(sourceReleased: true));
  }

  Future<void> _fetchChangesNotes(
    Emitter<LibraryUpdateState> emit,
    int opId,
  ) async {
    final tags = (_pendingCompleted ?? state).appliedReleaseTags;
    final fetchNotes = _source.fetchChangesNotes;
    if (fetchNotes == null || tags.isEmpty || _companionsUnreadable) return;
    emit(state.copyWith(message: LibraryMessages.mirrorReadingChangesNotes));
    try {
      await fetchNotes(tags, isCancelled: () => _isStale(opId));
    } on CompanionSourceUnreadable {
      if (!_isStale(opId)) _companionsUnreadable = true;
    } catch (e, st) {
      _logUpdateError('changesNotes', e, st);
    }
  }

  void _onDeclineFull(
    DeclineFullDownload event,
    Emitter<LibraryUpdateState> emit,
  ) {
    // המשתמש בחר להישאר עם הגרסה הנוכחית — לא מורידים כלום. אם fallback
    // הוצע אחרי כשל בצעד מאוחר, שומרים את שינויי הצעדים שכבר הושלמו כדי
    // שהספרייה והאינדקס יתרעננו לגרסת הביניים התקינה.
    emit(
      LibraryUpdateState(
        status: LibraryUpdateStatus.completed,
        message: 'ממשיך עם הגרסה הנוכחית',
        hasUpdate: state.hasUpdate,
        changedBookIds: state.changedBookIds,
        requiresFullIndexRefresh: state.requiresFullIndexRefresh,
        appliedReleaseTags: state.appliedReleaseTags,
        appliedUnverified: state.appliedUnverified,
      ),
    );
  }

  Future<void> _onCancel(
    CancelLibraryUpdate event,
    Emitter<LibraryUpdateState> emit,
  ) async {
    // משלב כתיבת ה-DB ואילך ביטול אסור: ה-DB מתעדכן אטומית והריענון כבר בדרך,
    // וביטול כאן היה משאיר קטלוג ואינדקס ישנים עד restart.
    if (!_canCancel(state)) return;
    final cancelId = ++_operationId; // הריצה הפעילה תזהה זאת.
    // ה-DB כבר עודכן והביטול עצר רק את הקבצים הנלווים — פולטים את ה-completed
    // השמור כדי שהריענון והאינדוקס יופעלו בכל זאת.
    final pending = _pendingCompleted;
    _pendingCompleted = null;
    if (!await _sourceReadsEnded(cancelId)) return;
    if (pending != null) {
      emit(pending);
      return;
    }
    // ביטול הורדה מלאה שהוצעה אחרי כשל בצעד דלתא מאוחר אינו מבטל את
    // הצעדים שכבר נכתבו. פולטים completed כדי שה-listener ירענן אותם.
    if (state.hasUpdate) {
      emit(
        LibraryUpdateState(
          status: LibraryUpdateStatus.completed,
          message: 'ממשיך עם הגרסה הנוכחית',
          hasUpdate: true,
          changedBookIds: state.changedBookIds,
          requiresFullIndexRefresh: state.requiresFullIndexRefresh,
          appliedReleaseTags: state.appliedReleaseTags,
          appliedUnverified: state.appliedUnverified,
        ),
      );
      return;
    }
    // ריצה שנעצרה מסרה לכאן שינוי שכבר הותקן (ראה [_runCompanionAssets]).
    if (_unreportedAssetsChange) {
      emit(
        const LibraryUpdateState(
          status: LibraryUpdateStatus.completed,
          message: LibraryMessages.libraryUpdated,
          hasUpdate: true,
        ),
      );
      return;
    }
    emit(const LibraryUpdateState(message: 'העדכון בוטל'));
  }

  /// תוצאת ריצה שבוטלה נפלטת רק אחרי שהפסיקה לקרוא מהכונן; `false` כשריצה
  /// אחרת התחילה בינתיים.
  Future<bool> _sourceReadsEnded(int cancelId) async {
    if (!_source.fromNetwork) await _companionRuns.lastRunEnded;
    return !isClosed && !_isStale(cancelId);
  }

  /// ביטול אפשרי עד שמתחילים לכתוב ל-DB. בדלתא נקודת האל-חזור היא שלב ה-applying
  /// (החלת ה-patch); בהורדה מלאה שלב ה-applying הוא רק חילוץ, והחסימה מתחילה
  /// בהתראת onDbReplaced הסינכרונית או כשה-state כבר הגיע ל-refreshing.
  bool _canCancel(LibraryUpdateState state) {
    if (_deltaWriteStarted && _pendingCompleted == null) return false;
    if (_fullDownloadDbReplaced && _pendingCompleted == null) return false;
    switch (state.status) {
      case LibraryUpdateStatus.refreshing:
        return false;
      case LibraryUpdateStatus.applying:
        // בדלתא, applying לפני הכתיבה הוא אימות ה-patch הפרוס — עדיין ניתן לבטל.
        return state.plan?.kind == LibraryUpdatePlanKind.fullDownload ||
            !_deltaWriteStarted;
      default:
        return true;
    }
  }

  void _onReset(ResetLibraryUpdate event, Emitter<LibraryUpdateState> emit) {
    if (_deltaWriteStarted && _pendingCompleted == null) return;
    if (_fullDownloadDbReplaced && _pendingCompleted == null) return;
    _operationId++;
    _pendingCompleted = null;
    _heavyDeltaNotice = false;
    emit(const LibraryUpdateState());
  }

  void _onProgressed(
    _LibraryUpdateProgressed event,
    Emitter<LibraryUpdateState> emit,
  ) {
    // התקדמות מריצה שבוטלה/הוחלפה — מתעלמים כדי לא לדרוס state חדש.
    if (_isStale(event.opId)) return;
    final p = event.progress;
    // phase=done הוא רגע לפני שה-completed נפלט מ-_runDelta; ה-event מגיע בתור
    // אחרי ה-completed, אז emit כאן ידרוס אותו וה-UI ייתקע ב'מסיים'.
    if (p.phase == LibraryUpdatePhase.done) return;
    final message = switch (p.phase) {
      LibraryUpdatePhase.checking => 'בודק עדכוני ספרייה',
      LibraryUpdatePhase.downloading =>
        p.waitingForWifi
            ? CommonMessages.waitingForWifi
            : 'מוריד עדכון ספרייה'
                  '${p.totalSteps > 1 ? ' (${p.stepIndex + 1}/${p.totalSteps})' : ''}',
      LibraryUpdatePhase.verifying => 'מאמת קובץ עדכון',
      LibraryUpdatePhase.applying =>
        _heavyDeltaNotice
            ? LibraryMessages.applyStageWithHeavyDeltaNotice(
                _applyStageMessage(p.stage),
              )
            : _applyStageMessage(p.stage),
      LibraryUpdatePhase.refreshing => 'מרענן ספרייה',
      LibraryUpdatePhase.done => 'מסיים',
    };
    final status = switch (p.phase) {
      LibraryUpdatePhase.checking => LibraryUpdateStatus.checking,
      LibraryUpdatePhase.downloading => LibraryUpdateStatus.downloading,
      LibraryUpdatePhase.verifying => LibraryUpdateStatus.applying,
      LibraryUpdatePhase.applying => LibraryUpdateStatus.applying,
      LibraryUpdatePhase.refreshing => LibraryUpdateStatus.refreshing,
      LibraryUpdatePhase.done => LibraryUpdateStatus.checking,
    };
    emit(
      state.copyWith(
        status: status,
        message: message,
        stepIndex: p.stepIndex,
        totalSteps: p.totalSteps,
        bytesDownloaded: p.bytesDownloaded,
        bytesTotal: p.bytesTotal,
        applyProgress: p.applyProgress,
        // דיווח מאוחר אינו מבטל שחרור שכבר נפלט.
        sourceReleased:
            state.sourceReleased ||
            (p.sourceReleased && !_releasesSourceAfterCompanions),
      ),
    );
  }

  // ממפה את תת-שלבי ה-apply (מ-PatchApplier.onStage) להודעות קריאות למשתמש.
  String _applyStageMessage(String? stage) => switch (stage) {
    'preflight' => 'בודק תאימות גרסה',
    'verifyFromHash' => 'מאמת את הספרייה הנוכחית',
    'attach' => 'מכין את העדכון',
    'migrations' => 'מעדכן מבנה נתונים',
    'upserts' => 'מוסיף ומעדכן רשומות',
    'deletes' => 'מסיר רשומות שהוסרו',
    'verifyToHash' => 'מאמת את הספרייה המעודכנת',
    'verifyDeferred' => 'בודק את שאר הספרייה (ניתן להמשיך לקרוא)',
    'commit' => 'שומר שינויים',
    'compact' => 'מקטין את הספרייה בדיסק (ניתן להמשיך לקרוא)',
    _ => 'מחיל עדכון',
  };

  String _formatSize(int bytes) {
    if (bytes >= 1 << 30) {
      return ltrIsolate('${(bytes / (1 << 30)).toStringAsFixed(1)}GB');
    }
    if (bytes >= 1 << 20) {
      return ltrIsolate('${(bytes / (1 << 20)).toStringAsFixed(0)}MB');
    }
    return ltrIsolate('${(bytes / (1 << 10)).toStringAsFixed(0)}KB');
  }

  /// פרט הכשל לחיווי. חריגות ה-updater נושאות הודעה עברית; קטיעת רשת גולמית
  /// ממופה לטקסט קצר. הפרטים המלאים נרשמים ל-errors.txt ב-[_logUpdateError].
  String _errorDetail(Object error) {
    if (error is LibraryDbNotReleased) return error.message;
    if (error is PatchDownloadException) return error.message;
    if (error is GithubRateLimitException) {
      return LibraryMessages.updateRateLimited(error.minutesUntilReset());
    }
    if (PatchDownloader.isTransientNetworkError(error)) {
      return LibraryMessages.updateNetworkInterrupted;
    }
    if (error is LibraryUpdateDiskSpaceException) return error.message;
    if (_isDiskFull(error)) return LibraryMessages.updateDiskSpaceError;
    if (_isDatabaseBusy(error)) return LibraryMessages.updateDatabaseBusyDetail;
    return error.toString();
  }

  /// מסד הספרייה נעול על ידי חיבור אחר (חריגה ייעודית או SQLITE_BUSY גולמי).
  static bool _isDatabaseBusy(Object error) =>
      error is LibraryUpdateDatabaseBusyException || isSqliteBusy(error);

  /// חוסר מקום מהבדיקה המקדימה, או דיסק שהתמלא באמצע הכתיבה.
  static bool _isDiskFull(Object error) => switch (error) {
    LibraryUpdateDiskSpaceException() => true,
    SqliteException(resultCode: 13) => true, // SQLITE_FULL
    PatchApplyException(:final cause?) => _isDiskFull(cause),
    // קודי Win32 ו-errno חופפים, אבל משמעותם שונה.
    FileSystemException(osError: OSError(:final errorCode)) =>
      Platform.isWindows
          ? errorCode == 112 || errorCode == 39
          : errorCode == 28,
    _ => false,
  };

  void _logUpdateError(String stage, Object e, StackTrace st) {
    debugPrint('[LibraryUpdate] ERROR in $stage: $e\n$st');
    try {
      ErrorLogFile.appendInBackground(
        title: 'Library Update Error ($stage)',
        error: e,
        stackTrace: st,
      );
    } catch (_) {}
  }
}
