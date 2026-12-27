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

part 'library_update_bloc_apply.dart';
part 'library_update_bloc_check.dart';
part 'library_update_bloc_companions.dart';
part 'library_update_bloc_messages.dart';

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

  static LibraryUpdateStatus _statusOfPhase(CompanionAssetPhase phase) =>
      switch (phase) {
        CompanionAssetPhase.checking => LibraryUpdateStatus.checking,
        CompanionAssetPhase.downloading ||
        CompanionAssetPhase.extracting => LibraryUpdateStatus.downloading,
        CompanionAssetPhase.applying => LibraryUpdateStatus.applying,
      };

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
}
