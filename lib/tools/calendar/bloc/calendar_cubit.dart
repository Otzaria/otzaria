import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_client.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_owner.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_store.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';
import 'package:otzaria/tools/calendar/repository/google_calendar_repository.dart';
import 'package:otzaria/tools/calendar/services/google_calendar_diagnostics.dart';
import 'package:otzaria/tools/calendar/services/calendar_google_outbox.dart';
import 'package:otzaria/tools/calendar/services/google_calendar_service.dart';
import 'package:otzaria/tools/calendar/services/ics_calendar_service.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart'
    as zmanim_helpers;
import 'package:otzaria/tools/calendar/models/calendar_event.dart';
import 'package:otzaria/tools/calendar/models/zman_alert_preference.dart';
import 'package:otzaria/tools/calendar/models/calendar_location.dart'
    as calendar_location;
import 'package:otzaria/core/messages/tools_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/plugins/adapters/plugin_calendar_adapter.dart';
import 'package:otzaria/theme/calendar_event_colors.dart';
import 'package:timezone/timezone.dart' as tz;

export 'package:otzaria/tools/calendar/models/calendar_event.dart';
export 'package:otzaria/tools/calendar/models/zman_alert_preference.dart';

part 'calendar_state.dart';

/// Interface לטעינת אירועי plugin — מאפשר החלפה ב-mock בטסטים.
abstract class CalendarPluginSource {
  Future<List<CustomEvent>> loadAndMergePluginEvents(
    List<CustomEvent> existingEvents, {
    String? currentWorkspaceId,
    String? currentBookId,
    String? currentBookUid,
  });

  /// מוחק את אירוע התוסף [eventId] ממקורו.
  Future<void> removePluginEvent(String eventId, String scope);
}

/// מימוש ברירת מחדל שמעביר ל-PluginCalendarAdapter האמיתי.
class _DefaultPluginSource implements CalendarPluginSource {
  const _DefaultPluginSource();

  @override
  Future<List<CustomEvent>> loadAndMergePluginEvents(
    List<CustomEvent> existingEvents, {
    String? currentWorkspaceId,
    String? currentBookId,
    String? currentBookUid,
  }) => PluginCalendarAdapter().loadAndMergePluginEvents(
    existingEvents,
    currentWorkspaceId: currentWorkspaceId,
    currentBookId: currentBookId,
    currentBookUid: currentBookUid,
  );

  @override
  Future<void> removePluginEvent(String eventId, String scope) =>
      const PluginCalendarAdapter().removePluginEvent(eventId, scope);
}

// Calendar Cubit
class CalendarCubit extends Cubit<CalendarState> {
  final SettingsRepository _settingsRepository;

  // שומר על סדר השמירה לכל מקור גם מול פענוח בחלון אחר.
  static final _pendingIcsUpdates = Expando<Map<String?, Future<void>>>();

  /// כל שינוי במצב ההתראות עובר דרך הבעלים; ה-cubit מציג את מה שאישר.
  final CalendarAlertsClient _alerts;
  StreamSubscription<CalendarAlertsUpdate>? _alertsUpdates;
  StreamSubscription<CalendarScheduleStatus>? _scheduleStatuses;
  StreamSubscription<bool>? _offlineModeChanges;
  bool _backgroundSyncInProgress = false;

  /// הערכים האחרונים שהבעלים אישר; אליהם חוזרים כשפקודה נדחית.
  Map<String, Object?>? _confirmedValues;

  /// revision של הפקודה האחרונה מהחלון הזה, שתוצאת התזמון שלה טרם דווחה.
  int? _awaitedScheduleRevision;

  List<CustomEvent> _pluginEvents = const [];
  ({String? workspaceId, String? bookId, String? bookUid}) _pluginScope = (
    workspaceId: null,
    bookId: null,
    bookUid: null,
  );
  final GoogleCalendarRepository _googleCalendar;

  /// כתיבות פעילות בחלון הזה; הסדרה בין חלונות מתבצעת אצל הבעלים.
  final Map<String, int> _googlePushesInFlight = {};
  final Map<String, Future<void>> _googlePushQueues = {};

  /// אירועים שהעלאתם נכשלה בסשן הזה; הם עוברים לסוף התור כדי לא לחסום.
  final Set<String> _googleExportFailed = {};
  final Completer<void> _initialSyncCompleter = Completer<void>();

  /// בעל התהליך משלים את התור ברקע; כתיבות יזומות מסתדרות אצל הבעלים.
  final bool Function() _uploadsUnsyncedGoogleEvents;

  /// תקרה להעלאה בסנכרון אחד; השאר יעלו בסנכרונים הבאים.
  static const int _maxEventsExportedPerSync = 50;
  final IcsCalendarService _icsCalendarService;
  final CalendarPluginSource _pluginCalendarAdapter;
  final Completer<void> _initializationCompleter = Completer<void>();
  Timer? _todayRefreshTimer;
  int _pluginRefreshGeneration = 0;
  Timer? _pluginRefreshTimer;
  bool _pluginRefreshRunning = false;
  bool _pluginRefreshPending = false;
  int _calendarWidgetCount = 0;

  // רשת חודש מכילה עד 42 ימים; אין להרחיב את כל ההיסטוריה לטווחי ימים.
  List<CustomEvent>? _eventCacheSource;
  final _eventsByDate = <DateTime, List<CustomEvent>>{};

  /// מסתיים לאחר שטעינת ההגדרות קבעה את היום הלוחי.
  Future<void> get initialized => _initializationCompleter.future;

  /// מסתיים אחרי הסנכרון הראשון עם Google, כולל ההעלאה שבסופו.
  @visibleForTesting
  Future<void> get initialSyncDone => _initialSyncCompleter.future;

  /// רישום מופע לוח פתוח; התאריך נשאר נבחר כל עוד יש מופע כזה.
  void registerCalendarWidget() {
    if (isClosed) return;
    _calendarWidgetCount++;
  }

  /// הסרת מופע לוח. רק סגירת המופע האחרון מחזירה את התאריך להיום.
  void unregisterCalendarWidget() {
    if (_calendarWidgetCount == 0) return;
    _calendarWidgetCount--;
    if (_calendarWidgetCount == 0) resetSelectionToTodayIfNeeded();
  }

  /// [settingsRepository] או [notificationService] בלי [alertsClient] יוצרים
  /// בעלים פרטי מעליהם (בדיקות); אחרת הבעלים של החלון.
  CalendarCubit({
    SettingsRepository? settingsRepository,
    NotificationService? notificationService,
    CalendarAlertsClient? alertsClient,
    GoogleCalendarService? googleCalendarService,
    IcsCalendarService? icsCalendarService,
    CalendarPluginSource? pluginCalendarAdapter,
    DateTime Function()? now,
    bool Function()? uploadsUnsyncedGoogleEvents,
  }) : _settingsRepository = settingsRepository ?? SettingsRepository(),
       _uploadsUnsyncedGoogleEvents = uploadsUnsyncedGoogleEvents ?? _always,
       _alerts =
           alertsClient ??
           (settingsRepository == null && notificationService == null
               ? CalendarAlertsClient.forCurrentWindow()
               : LocalCalendarAlertsClient(
                   CalendarAlertsOwner(
                     store: settingsRepository == null
                         ? const SettingsCalendarAlertsStore()
                         : RepositoryCalendarAlertsStore(settingsRepository),
                     notifications: notificationService,
                     pluginEvents: () =>
                         (pluginCalendarAdapter ?? const _DefaultPluginSource())
                             .loadAndMergePluginEvents(const []),
                     now: now,
                   ),
                 )),
       _googleCalendar = GoogleCalendarRepository(
         googleCalendarService ?? GoogleCalendarService(),
       ),
       _icsCalendarService = icsCalendarService ?? IcsCalendarService(),
       _pluginCalendarAdapter =
           pluginCalendarAdapter ?? const _DefaultPluginSource(),
       super(CalendarState.initial()) {
    GoogleCalendarDiagnostics.instance.attach(_googleDiagnostics);
    _alertsUpdates = _alerts.updates.listen(_onAlertsUpdate);
    _scheduleStatuses = _alerts.scheduleStatuses.listen(_onScheduleStatus);
    _initializeCalendar();
  }

  static bool _always() => true;

  /// מצב מנותק מקפיא את הסנכרון ברקע: משיכה מ-Google ורענון מנויי ICS.
  static bool get _isOfflineMode =>
      Settings.isInitialized &&
      (Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false);

  Future<void> _resumeSyncIfOnline() async {
    if (isClosed || _isOfflineMode || _backgroundSyncInProgress) return;

    _backgroundSyncInProgress = true;
    try {
      await syncGoogleCalendar(interactive: false);
      await refreshIcsSubscriptions();
    } finally {
      _backgroundSyncInProgress = false;
    }
  }

  Future<void> _initializeCalendar() async {
    final settings = await _settingsRepository.loadSettings();
    if (isClosed) return;
    final calendarTypeString = settings['calendarType'] as String;
    final calendarType = _stringToCalendarType(calendarTypeString);
    final dayTransitionString = settings['calendarDayTransition'] as String;
    final dayTransition = calendarDayTransitionFromString(dayTransitionString);
    final twelveHourClock =
        settings['calendarTwelveHourClock'] as bool? ?? false;
    final selectedCity = settings['selectedCity'] as String;
    final today = resolveCalendarDayForTransition(
      now: DateTime.now(),
      city: selectedCity,
      transition: dayTransition,
    );
    final todayJewishDate = JewishDate.fromDateTime(today);
    final eventsJson = settings['calendarEvents'] as String;
    final bool inIsrael = _isCityInIsrael(selectedCity);
    final bool calendarNotificationsEnabled =
        settings['calendarNotificationsEnabled'] as bool;
    final int calendarNotificationTime =
        settings['calendarNotificationTime'] as int;
    final bool calendarNotificationSound =
        settings['calendarNotificationSound'] as bool;
    final String zmanAlertsJson = settings['calendarZmanAlerts'] as String;
    final String enabledZmanimJson =
        settings['calendarEnabledZmanim'] as String;
    final Set<String> enabledZmanim = _parseEnabledZmanim(enabledZmanimJson);
    final bool googleCalendarEnabled =
        settings['googleCalendarEnabled'] as bool;
    final String googleCalendarSelectedIdsStr =
        settings['googleCalendarSelectedIds'] as String;
    final List<String> googleCalendarSelectedIds = googleCalendarSelectedIdsStr
        .split(',')
        .where((s) => s.isNotEmpty)
        .toList();
    final int googleCalendarSyncPastDays =
        settings['googleCalendarSyncPastDays'] as int;
    final int googleCalendarSyncFutureDays =
        settings['googleCalendarSyncFutureDays'] as int;
    final int googleCalendarLastSyncRaw =
        settings['googleCalendarLastSync'] as int;
    final List<IcsSubscription> icsSubscriptions = IcsSubscription.listFromJson(
      settings['calendarIcsSubscriptions'] as String? ?? '[]',
    );

    final Map<String, ZmanAlertPreference> zmanAlerts =
        _parseZmanAlertPreferences(zmanAlertsJson);

    final userEvents = _decodeUserEvents(eventsJson);
    final loadedValues = <String, Object?>{
      CalendarAlertsKeys.events: eventsJson,
      CalendarAlertsKeys.googleOutbox:
          settings['calendarGoogleOutbox'] as String? ?? '{}',
      CalendarAlertsKeys.enabled: calendarNotificationsEnabled,
      CalendarAlertsKeys.time: calendarNotificationTime,
      CalendarAlertsKeys.sound: calendarNotificationSound,
      CalendarAlertsKeys.zmanAlerts: zmanAlertsJson,
      CalendarAlertsKeys.city: selectedCity,
      CalendarAlertsKeys.icsSubscriptions:
          settings['calendarIcsSubscriptions'] as String? ?? '[]',
      CalendarAlertsKeys.twelveHourClock: twelveHourClock,
    };

    if (isClosed) return;

    if (_pluginRefreshGeneration == 0) {
      final pluginEvents = await _pluginCalendarAdapter
          .loadAndMergePluginEvents(
            const [],
          );
      if (_pluginRefreshGeneration == 0) _pluginEvents = pluginEvents;
    }

    if (isClosed) return;

    emit(
      state.copyWith(
        calendarType: calendarType,
        dayTransition: dayTransition,
        twelveHourClock: twelveHourClock,
        selectedCity: selectedCity,
        selectedJewishDate: todayJewishDate,
        selectedGregorianDate: today,
        currentJewishDate: todayJewishDate,
        currentGregorianDate: today,
        todayGregorianDate: today,
        events: [...userEvents, ..._pluginEvents],
        inIsrael: inIsrael,
        calendarNotificationsEnabled: calendarNotificationsEnabled,
        calendarNotificationTime: calendarNotificationTime,
        calendarNotificationSound: calendarNotificationSound,
        zmanAlerts: zmanAlerts,
        enabledZmanim: enabledZmanim,
        googleCalendarEnabled: googleCalendarEnabled,
        googleCalendarSelectedIds: googleCalendarSelectedIds,
        googleCalendarSyncPastDays: googleCalendarSyncPastDays,
        googleCalendarSyncFutureDays: googleCalendarSyncFutureDays,
        googleCalendarLastSync: googleCalendarLastSyncRaw > 0
            ? DateTime.fromMillisecondsSinceEpoch(googleCalendarLastSyncRaw)
            : null,
        icsSubscriptions: icsSubscriptions,
      ),
    );
    // עדכון מהבעלים שהגיע בזמן הטעינה חדש מההגדרות שנקראו לפניו.
    final confirmed = _confirmedValues;
    if (confirmed == null) {
      _confirmedValues = loadedValues;
    } else {
      emit(_withValues(state, confirmed));
    }
    if (!_initializationCompleter.isCompleted) {
      _initializationCompleter.complete();
    }
    if (isClosed) return;
    _updateTimesForDate(state.selectedGregorianDate, state.selectedCity);
    await _refreshGoogleConnectionStatus();
    if (isClosed) return;
    var wasOffline = _isOfflineMode;
    _offlineModeChanges = Settings.changes
        .where((key) => key == SettingsRepository.keyOfflineMode)
        .map((_) => _isOfflineMode)
        .listen((isOffline) {
          final cameBackOnline = wasOffline && !isOffline;
          wasOffline = isOffline;
          if (cameBackOnline) unawaited(_resumeSyncIfOnline());
        });
    _scheduleTodayRefresh();
    try {
      await _resumeSyncIfOnline();
    } finally {
      if (!_initialSyncCompleter.isCompleted) _initialSyncCompleter.complete();
    }
  }

  /// מרענן אירועי plugin בזמן אמת.
  ///
  /// מסיר מה-state את כל האירועים שנוצרו על-ידי plugin
  /// (id בפורמט `pluginId:key`) ומוסיף מחדש את כל ה-records
  /// מה-DB לאחר upsert / remove.
  ///
  /// [currentWorkspaceId] / [currentBookId] — לסינון workspace/book scope.
  /// [currentBookUid] — המזהה היציב, שמאפשר scope מסוג `book:<uid>`.
  Future<void> refreshPluginEvents({
    String? currentWorkspaceId,
    String? currentBookId,
    String? currentBookUid,
  }) async {
    // בולע קריאות ישנות: רק הקריאה האחרונה שמסיימת מורשית ל-emit.
    final generation = ++_pluginRefreshGeneration;
    _pluginScope = (
      workspaceId: currentWorkspaceId,
      bookId: currentBookId,
      bookUid: currentBookUid,
    );

    final pluginEvents = await _pluginCalendarAdapter.loadAndMergePluginEvents(
      [],
      currentWorkspaceId: currentWorkspaceId,
      currentBookId: currentBookId,
      currentBookUid: currentBookUid,
    );

    if (isClosed || generation != _pluginRefreshGeneration) return;

    // קריאת אירועי המשתמש מה-state הנוכחי (אחרי ה-await, כדי לא לדרוס אירועים
    // שנטענו ב-_initializeCalendar בזמן שהמתנו לתשובת ה-DB)
    _pluginEvents = pluginEvents;
    emit(state.copyWith(events: [..._userEvents, ...pluginEvents]));
  }

  /// כמו [refreshPluginEvents], אבל מאחד בקשות רצופות: תוסף שמפרסם מאות
  /// אירועים ברצף לא יפעיל טעינה מלאה של כולם על כל אירוע (#8514).
  void schedulePluginEventsRefresh({
    String? currentWorkspaceId,
    String? currentBookId,
    String? currentBookUid,
  }) {
    final scope = (
      workspaceId: currentWorkspaceId,
      bookId: currentBookId,
      bookUid: currentBookUid,
    );
    if (_pluginScope != scope) {
      // פוסל תוצאה מההיקף הקודם גם לפני שהטעינה הבאה מתחילה.
      _pluginRefreshGeneration++;
      _pluginScope = scope;
    }
    _requestPluginRefresh();
  }

  void _requestPluginRefresh() {
    if (isClosed) return;
    _pluginRefreshPending = true;
    if (_pluginRefreshRunning) return;
    _pluginRefreshTimer ??= Timer(
      const Duration(milliseconds: 50),
      () => unawaited(_runRequestedPluginRefresh()),
    );
  }

  Future<void> _runRequestedPluginRefresh() async {
    _pluginRefreshTimer = null;
    _pluginRefreshPending = false;
    _pluginRefreshRunning = true;
    try {
      await _refreshCurrentPluginEvents();
    } catch (e) {
      debugPrint('[Calendar] plugin events refresh failed: $e');
    } finally {
      _pluginRefreshRunning = false;
    }
    if (_pluginRefreshPending) _requestPluginRefresh();
  }

  List<CustomEvent> get _userEvents =>
      state.events.where((e) => !e.id.contains(':')).toList();

  /// אירועי המשתמש מה-JSON השמור. אירוע פגום אחד לא מאבד את כל השאר,
  /// ואירועי תוספים שנשמרו בטעות נטענים רק מהמסד.
  static List<CustomEvent> _decodeUserEvents(Object? eventsJson) {
    final events = <CustomEvent>[];
    try {
      final decoded = jsonDecode(eventsJson as String? ?? '[]');
      for (final eventMap in decoded as List) {
        try {
          final event = CustomEvent.fromJson(eventMap);
          if (!event.id.contains(':')) events.add(event);
        } catch (e) {
          debugPrint('[Calendar] skipping corrupt saved event: $e');
        }
      }
    } catch (e) {
      debugPrint('[Calendar] failed to load saved events: $e');
    }
    return events;
  }

  void _onAlertsUpdate(CalendarAlertsUpdate update) {
    if (isClosed) return;
    _confirmedValues = update.values;
    emit(_withValues(state, update.values));
    if (update.pluginEventsChanged) _requestPluginRefresh();
  }

  Future<void> _refreshCurrentPluginEvents() => refreshPluginEvents(
    currentWorkspaceId: _pluginScope.workspaceId,
    currentBookId: _pluginScope.bookId,
    currentBookUid: _pluginScope.bookUid,
  );

  void _onScheduleStatus(CalendarScheduleStatus status) {
    final awaited = _awaitedScheduleRevision;
    if (isClosed || awaited == null || status.revision < awaited) return;
    _awaitedScheduleRevision = null;
    if (!status.ok) {
      UiSnack.showWarning(ToolsMessages.calendarAlertsScheduleFailed);
    }
  }

  /// [current] עם הערכים שבבעלות הבעלים.
  CalendarState _withValues(
    CalendarState current,
    Map<String, Object?> values,
  ) {
    var next = current.copyWith(
      events: [
        ..._decodeUserEvents(values[CalendarAlertsKeys.events]),
        ..._pluginEvents,
      ],
      calendarNotificationsEnabled:
          values[CalendarAlertsKeys.enabled] as bool? ??
          current.calendarNotificationsEnabled,
      calendarNotificationTime:
          values[CalendarAlertsKeys.time] as int? ??
          current.calendarNotificationTime,
      calendarNotificationSound:
          values[CalendarAlertsKeys.sound] as bool? ??
          current.calendarNotificationSound,
      zmanAlerts: _parseZmanAlertPreferences(
        values[CalendarAlertsKeys.zmanAlerts] as String? ?? '{}',
      ),
      icsSubscriptions: IcsSubscription.listFromJson(
        values[CalendarAlertsKeys.icsSubscriptions] as String? ?? '[]',
      ),
      twelveHourClock:
          values[CalendarAlertsKeys.twelveHourClock] as bool? ??
          current.twelveHourClock,
    );
    final city = values[CalendarAlertsKeys.city];
    if (city is String && city != next.selectedCity) {
      next = _stateForCity(next, city);
    }
    return next;
  }

  /// שולח פקודה לבעלים. בדחייה חוזרים לערכים המאושרים ומוצגת הודעה.
  Future<CalendarAlertsAck> _send(
    String op, [
    Map<String, Object?> args = const {},
  ]) async {
    final ack = await _alerts.send(op, args);
    if (isClosed) return ack;
    switch (ack.failure) {
      case null:
        final revision = ack.update?.revision;
        if (revision != null) _awaitedScheduleRevision = revision;
      case CalendarAlertsFailure.rejected:
        final confirmed = _confirmedValues;
        if (confirmed != null) emit(_withValues(state, confirmed));
        UiSnack.showError(ToolsMessages.calendarChangeNotSaved);
    }
    return ack;
  }

  Future<bool> _ensurePermission() async {
    final ack = await _alerts.send('ensurePermission');
    return ack.ok && ack.value == true;
  }

  void _warnIfCityUnknown(String city) {
    if (state.zmanAlerts.isNotEmpty && _getCityData(city) == null) {
      UiSnack.showError(ToolsMessages.cityDataNotFound);
    }
  }

  static Map<String, Object?> _eventJson(CustomEvent event) =>
      Map<String, Object?>.from(jsonDecode(jsonEncode(event.toJson())) as Map);

  /// מפענח את רשימת מזהי הזמנים המופעלים. מחרוזת ריקה/לא תקינה →
  /// ברירת המחדל מתוך רישום הזמנים.
  static Set<String> _parseEnabledZmanim(String jsonStr) {
    if (jsonStr.isEmpty) return zmanim_helpers.kDefaultEnabledZmanim;
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is! List) return zmanim_helpers.kDefaultEnabledZmanim;
      return decoded.whereType<String>().toSet();
    } catch (_) {
      return zmanim_helpers.kDefaultEnabledZmanim;
    }
  }

  /// מפעיל/מכבה הצגת זמן בלוח ושומר את הבחירה. כשמכבים זמן עם התראה
  /// פעילה — ההתראה נשמרת (כדי שתחזור אם הזמן יופעל שוב), אך הזמן לא
  /// יוצג עוד ככרטיס.
  Future<void> setZmanEnabled(String zmanId, bool enabled) async {
    final updated = Set<String>.from(state.enabledZmanim);
    if (enabled) {
      updated.add(zmanId);
    } else {
      updated.remove(zmanId);
    }
    emit(state.copyWith(enabledZmanim: updated));
    await _settingsRepository.updateCalendarEnabledZmanim(
      jsonEncode(updated.toList()),
    );
  }

  static Map<String, ZmanAlertPreference> _parseZmanAlertPreferences(
    String jsonStr,
  ) {
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is! Map) return {};
      final result = <String, ZmanAlertPreference>{};
      decoded.forEach((key, value) {
        if (key is! String) return;
        final pref = ZmanAlertPreference.fromJson(value, fallbackName: key);
        if (pref != null) {
          result[key] = pref;
        }
      });
      return result;
    } catch (_) {
      return {};
    }
  }

  /// שולח התראת בדיקה למערכת ההפעלה. מחזיר האם השליחה הצליחה.
  Future<bool> sendTestNotification() async {
    final ack = await _alerts.send('sendTest');
    return ack.ok && ack.value == true;
  }

  Future<void> setZmanAlertPreference({
    required String timeId,
    required String displayName,
    required int minutesBefore,
  }) async {
    if (!await _ensurePermission()) {
      String message;

      if (Platform.isMacOS) {
        message = ToolsMessages.notificationsPermissionRequiredMacos;
      } else if (Platform.isIOS) {
        message = ToolsMessages.notificationsPermissionRequiredIos;
      } else {
        message = ToolsMessages.notificationsPermissionRequired;
      }

      UiSnack.showWarning(message, duration: const Duration(seconds: 10));
      return;
    }

    final pref = ZmanAlertPreference(
      minutesBefore: minutesBefore,
      displayName: displayName,
    );
    final updated = Map<String, ZmanAlertPreference>.from(state.zmanAlerts);
    updated[timeId] = pref;
    emit(state.copyWith(zmanAlerts: updated));
    final ack = await _send('setZmanAlert', {
      'timeId': timeId,
      'pref': pref.toJson(),
    });
    if (!ack.ok) return;
    _warnIfCityUnknown(state.selectedCity);
    UiSnack.show(ToolsMessages.zmanAlertEnabled(displayName));
  }

  Future<void> cancelZmanAlertPreference({
    required String timeId,
  }) async {
    final existing = state.zmanAlerts[timeId];
    if (existing == null) return;

    final updated = Map<String, ZmanAlertPreference>.from(state.zmanAlerts);
    updated.remove(timeId);
    emit(state.copyWith(zmanAlerts: updated));
    final ack = await _send('setZmanAlert', {'timeId': timeId, 'pref': null});
    if (!ack.ok) return;
    UiSnack.show(ToolsMessages.zmanAlertCancelled(existing.displayName));
  }

  void _updateTimesForDate(DateTime date, String city) {
    final newTimes = _calculateDailyTimes(date, city);
    emit(state.copyWith(dailyTimes: newTimes));
  }

  void _scheduleTodayRefresh([DateTime? nextRefresh]) {
    _todayRefreshTimer?.cancel();
    if (isClosed) return;

    nextRefresh ??= nextCalendarTodayRefreshTime(
      now: DateTime.now(),
      city: state.selectedCity,
      transition: state.dayTransition,
    );
    final duration = nextRefresh.difference(DateTime.now());
    _todayRefreshTimer = Timer(
      duration.isNegative ? const Duration(seconds: 1) : duration,
      _refreshCalendarToday,
    );
  }

  Future<void> _refreshCalendarToday() async {
    if (isClosed) return;

    final city = state.selectedCity;
    final transition = state.dayTransition;
    final previousToday = state.todayGregorianDate;
    final refresh = await computeCalendarTodayRefresh(
      city: city,
      transition: transition,
      previousToday: previousToday,
    );
    if (isClosed) return;
    if (state.selectedCity != city ||
        state.dayTransition != transition ||
        state.todayGregorianDate != previousToday) {
      // לא כל שינוי מצב מתזמן טיימר חלופי; נסה שוב ברקע רק אם הוא חסר.
      if (_todayRefreshTimer?.isActive != true) {
        return _refreshCalendarToday();
      }
      return;
    }

    final today = refresh.today;
    final wasViewingToday = _isSameDateOnly(
      state.selectedGregorianDate,
      previousToday,
    );

    if (!_isSameDateOnly(today, previousToday)) {
      final jewishToday = JewishDate.fromDateTime(today);
      final newTimes = wasViewingToday ? refresh.dailyTimes! : state.dailyTimes;
      emit(
        state.copyWith(
          todayGregorianDate: today,
          selectedGregorianDate: wasViewingToday
              ? today
              : state.selectedGregorianDate,
          selectedJewishDate: wasViewingToday
              ? jewishToday
              : state.selectedJewishDate,
          currentGregorianDate: wasViewingToday
              ? today
              : state.currentGregorianDate,
          currentJewishDate: wasViewingToday
              ? jewishToday
              : state.currentJewishDate,
          dailyTimes: newTimes,
          calendarClockTick: state.calendarClockTick + 1,
        ),
      );
    } else {
      emit(
        state.copyWith(
          todayGregorianDate: today,
          calendarClockTick: state.calendarClockTick + 1,
        ),
      );
    }

    _scheduleTodayRefresh(refresh.nextRefresh);
  }

  void selectDate(JewishDate jewishDate, DateTime gregorianDate) {
    final newTimes = _calculateDailyTimes(gregorianDate, state.selectedCity);
    // When in month view, selecting a cell should also update the month header anchors
    final bool updateMonthAnchors = state.calendarView == CalendarView.month;
    emit(
      state.copyWith(
        selectedJewishDate: jewishDate,
        selectedGregorianDate: gregorianDate,
        dailyTimes: newTimes,
        currentJewishDate: updateMonthAnchors
            ? jewishDate
            : state.currentJewishDate,
        currentGregorianDate: updateMonthAnchors
            ? gregorianDate
            : state.currentGregorianDate,
      ),
    );
  }

  Future<void> changeCity(String newCity) async {
    emit(_stateForCity(state, newCity));
    await _send('setCity', {'city': newCity});
    if (isClosed) return;
    // זמני היום תלויים בעיר; הבעלים מתזמן אותם מחדש.
    _warnIfCityUnknown(newCity);
    _scheduleTodayRefresh();
  }

  CalendarState _stateForCity(CalendarState current, String newCity) {
    final wasViewingToday = _isSameDateOnly(
      current.selectedGregorianDate,
      current.todayGregorianDate,
    );
    final today = resolveCalendarDayForTransition(
      now: DateTime.now(),
      city: newCity,
      transition: current.dayTransition,
    );
    final jewishToday = JewishDate.fromDateTime(today);
    final selectedDate = wasViewingToday
        ? today
        : current.selectedGregorianDate;
    return current.copyWith(
      selectedCity: newCity,
      dailyTimes: _calculateDailyTimes(selectedDate, newCity),
      inIsrael: _isCityInIsrael(newCity),
      todayGregorianDate: today,
      selectedGregorianDate: selectedDate,
      selectedJewishDate: wasViewingToday
          ? jewishToday
          : current.selectedJewishDate,
      currentGregorianDate: wasViewingToday
          ? today
          : current.currentGregorianDate,
      currentJewishDate: wasViewingToday
          ? jewishToday
          : current.currentJewishDate,
    );
  }

  Future<void> changeCalendarType(CalendarType type) async {
    emit(state.copyWith(calendarType: type));
    // שמור את הבחירה בהגדרות
    await _settingsRepository.updateCalendarType(_calendarTypeToString(type));
  }

  Future<void> changeTwelveHourClock(bool enabled) async {
    emit(state.copyWith(twelveHourClock: enabled));
    // נשמר אצל בעלי ההתראות, שמנסחים בו גם את שעת ההתראה.
    await _send('setTwelveHourClock', {'enabled': enabled});
  }

  Future<void> changeCalendarDayTransition(
    CalendarDayTransition transition,
  ) async {
    final wasViewingToday = _isSameDateOnly(
      state.selectedGregorianDate,
      state.todayGregorianDate,
    );
    final today = resolveCalendarDayForTransition(
      now: DateTime.now(),
      city: state.selectedCity,
      transition: transition,
    );
    final jewishToday = JewishDate.fromDateTime(today);
    final newTimes = wasViewingToday
        ? _calculateDailyTimes(today, state.selectedCity)
        : state.dailyTimes;
    emit(
      state.copyWith(
        dayTransition: transition,
        todayGregorianDate: today,
        selectedGregorianDate: wasViewingToday
            ? today
            : state.selectedGregorianDate,
        selectedJewishDate: wasViewingToday
            ? jewishToday
            : state.selectedJewishDate,
        currentGregorianDate: wasViewingToday
            ? today
            : state.currentGregorianDate,
        currentJewishDate: wasViewingToday
            ? jewishToday
            : state.currentJewishDate,
        dailyTimes: newTimes,
      ),
    );
    await _settingsRepository.updateCalendarDayTransition(
      calendarDayTransitionToString(transition),
    );
    _scheduleTodayRefresh();
  }

  @override
  Future<void> close() {
    GoogleCalendarDiagnostics.instance.detach(_googleDiagnostics);
    _todayRefreshTimer?.cancel();
    _pluginRefreshTimer?.cancel();
    unawaited(_alertsUpdates?.cancel());
    unawaited(_scheduleStatuses?.cancel());
    unawaited(_offlineModeChanges?.cancel());
    if (!_initializationCompleter.isCompleted) {
      _initializationCompleter.complete();
    }
    if (!_initialSyncCompleter.isCompleted) _initialSyncCompleter.complete();
    return super.close();
  }

  void _previousMonth() {
    if (state.calendarType == CalendarType.gregorian) {
      final current = state.currentGregorianDate;
      final newDate = current.month == 1
          ? DateTime(current.year - 1, 12, 1)
          : DateTime(current.year, current.month - 1, 1);
      final newTimes = _calculateDailyTimes(newDate, state.selectedCity);
      emit(
        state.copyWith(
          currentGregorianDate: newDate,
          selectedGregorianDate: newDate,
          selectedJewishDate: JewishDate.fromDateTime(newDate),
          currentJewishDate: JewishDate.fromDateTime(newDate),
          dailyTimes: newTimes,
        ),
      );
    } else {
      // Hebrew or combined calendar navigation based on Jewish month numbering (Nissan=1 ... Adar=12 / Adar II=13)
      final current = state.currentJewishDate;
      final newJewishDate = _computePreviousJewishMonth(current);
      final newGregorian = newJewishDate.getGregorianCalendar();
      final newTimes = _calculateDailyTimes(newGregorian, state.selectedCity);
      emit(
        state.copyWith(
          currentJewishDate: newJewishDate,
          currentGregorianDate:
              newGregorian, // keep gregorian in sync for headers
          selectedGregorianDate: newGregorian,
          selectedJewishDate: newJewishDate,
          dailyTimes: newTimes,
        ),
      );
    }
  }

  void _nextMonth() {
    if (state.calendarType == CalendarType.gregorian) {
      final current = state.currentGregorianDate;
      final newDate = current.month == 12
          ? DateTime(current.year + 1, 1, 1)
          : DateTime(current.year, current.month + 1, 1);
      final newTimes = _calculateDailyTimes(newDate, state.selectedCity);
      emit(
        state.copyWith(
          currentGregorianDate: newDate,
          selectedGregorianDate: newDate,
          selectedJewishDate: JewishDate.fromDateTime(newDate),
          currentJewishDate: JewishDate.fromDateTime(newDate),
          dailyTimes: newTimes,
        ),
      );
    } else {
      // Hebrew or combined
      final current = state.currentJewishDate;
      final newJewishDate = _computeNextJewishMonth(current);
      final newGregorian = newJewishDate.getGregorianCalendar();
      final newTimes = _calculateDailyTimes(newGregorian, state.selectedCity);
      emit(
        state.copyWith(
          currentJewishDate: newJewishDate,
          currentGregorianDate: newGregorian,
          selectedGregorianDate: newGregorian,
          selectedJewishDate: newJewishDate,
          dailyTimes: newTimes,
        ),
      );
    }
  }

  void _previousWeek() {
    final newDate = addCalendarDays(state.selectedGregorianDate, -7);
    final newJewishDate = JewishDate.fromDateTime(newDate);
    final newTimes = _calculateDailyTimes(newDate, state.selectedCity);
    emit(
      state.copyWith(
        selectedGregorianDate: newDate,
        selectedJewishDate: newJewishDate,
        dailyTimes: newTimes,
      ),
    );
  }

  void _nextWeek() {
    final newDate = addCalendarDays(state.selectedGregorianDate, 7);
    final newJewishDate = JewishDate.fromDateTime(newDate);
    final newTimes = _calculateDailyTimes(newDate, state.selectedCity);
    emit(
      state.copyWith(
        selectedGregorianDate: newDate,
        selectedJewishDate: newJewishDate,
        dailyTimes: newTimes,
      ),
    );
  }

  void _previousDay() {
    final newDate = addCalendarDays(state.selectedGregorianDate, -1);
    final newJewishDate = JewishDate.fromDateTime(newDate);
    final newTimes = _calculateDailyTimes(newDate, state.selectedCity);
    emit(
      state.copyWith(
        selectedGregorianDate: newDate,
        selectedJewishDate: newJewishDate,
        dailyTimes: newTimes,
      ),
    );
  }

  void _nextDay() {
    final newDate = addCalendarDays(state.selectedGregorianDate, 1);
    final newJewishDate = JewishDate.fromDateTime(newDate);
    final newTimes = _calculateDailyTimes(newDate, state.selectedCity);
    emit(
      state.copyWith(
        selectedGregorianDate: newDate,
        selectedJewishDate: newJewishDate,
        dailyTimes: newTimes,
      ),
    );
  }

  void changeCalendarView(CalendarView view) {
    emit(state.copyWith(calendarView: view));
  }

  void previous() {
    switch (state.calendarView) {
      case CalendarView.month:
        _previousMonth();
        break;
      case CalendarView.week:
        _previousWeek();
        break;
      case CalendarView.day:
        _previousDay();
        break;
    }
  }

  void next() {
    switch (state.calendarView) {
      case CalendarView.month:
        _nextMonth();
        break;
      case CalendarView.week:
        _nextWeek();
        break;
      case CalendarView.day:
        _nextDay();
        break;
    }
  }

  /// חוזר להיום רק אם נבחר יום אחר — בלי emit מיותר כשהלוח נסגר על היום.
  void resetSelectionToTodayIfNeeded() {
    if (isClosed) return;
    final selected = state.selectedGregorianDate;
    final today = state.todayGregorianDate;
    if (selected.year == today.year &&
        selected.month == today.month &&
        selected.day == today.day) {
      return;
    }
    jumpToToday();
  }

  void jumpToToday() {
    final today = resolveCalendarDayForTransition(
      now: DateTime.now(),
      city: state.selectedCity,
      transition: state.dayTransition,
    );
    final jewishToday = JewishDate.fromDateTime(today);
    final newTimes = _calculateDailyTimes(today, state.selectedCity);

    emit(
      state.copyWith(
        selectedJewishDate: jewishToday,
        selectedGregorianDate: today,
        currentJewishDate: jewishToday,
        currentGregorianDate: today,
        todayGregorianDate: today,
        dailyTimes: newTimes,
      ),
    );
  }

  void jumpToDate(DateTime date) {
    final jewishDate = JewishDate.fromDateTime(date);
    final newTimes = _calculateDailyTimes(date, state.selectedCity);

    emit(
      state.copyWith(
        selectedJewishDate: jewishDate,
        selectedGregorianDate: date,
        currentJewishDate: jewishDate,
        currentGregorianDate: date,
        dailyTimes: newTimes,
      ),
    );
  }

  /// פונקציה פנימית לניווט לפי מספר ימים
  void _navigateByDays(int days) {
    final newDate = addCalendarDays(state.selectedGregorianDate, days);
    final newJewishDate = JewishDate.fromDateTime(newDate);
    final newTimes = _calculateDailyTimes(newDate, state.selectedCity);

    emit(
      state.copyWith(
        selectedGregorianDate: newDate,
        selectedJewishDate: newJewishDate,
        dailyTimes: newTimes,
        currentGregorianDate: newDate,
        currentJewishDate: newJewishDate,
      ),
    );
  }

  /// ניווט ליום הבא (לשימוש עם מקשי חיצים)
  void navigateToNextDay() => _navigateByDays(1);

  /// ניווט ליום הקודם (לשימוש עם מקשי חיצים)
  void navigateToPreviousDay() => _navigateByDays(-1);

  /// ניווט לשבוע הבא (לשימוש עם מקשי חיצים)
  void navigateToNextWeek() => _navigateByDays(7);

  /// ניווט לשבוע הקודם (לשימוש עם מקשי חיצים)
  void navigateToPreviousWeek() => _navigateByDays(-7);

  void setEventSearchQuery(String query) {
    emit(state.copyWith(eventSearchQuery: query));
  }

  void toggleSearchInDescriptions(bool value) {
    emit(state.copyWith(searchInDescriptions: value));
  }

  void setEventsView(CalendarEventsView view) {
    emit(state.copyWith(eventsView: view));
  }

  Map<String, String> shortTimesFor(DateTime date) =>
      zmanim_helpers.calculateDailyTimes(
        date,
        state.selectedCity,
        only: const {'sunrise', 'sunset'},
      );

  // --- Google Calendar Integration ---

  int? _googleSyncConnection;

  Future<bool> _prepareGoogleAuthorization() async {
    if (!_googleCalendar.replacesStoredAuthorization) return true;
    CalendarGoogleOutbox.invalidateConnection();
    return (await _send('discardGoogleWrites')).ok;
  }

  Future<void> setGoogleCalendarEnabled(bool enabled) async {
    if (!enabled) {
      CalendarGoogleOutbox.invalidateConnection();
      final ack = await _send('discardGoogleWrites');
      if (!ack.ok || isClosed) return;
    }
    emit(state.copyWith(googleCalendarEnabled: enabled));
    await _settingsRepository.updateGoogleCalendarEnabled(enabled);

    if (!enabled) {
      await _googleCalendar.signOut();
      emit(
        state.copyWith(
          googleCalendarConnected: false,
          googleCalendarSyncInProgress: false,
          clearGoogleCalendarSyncError: true,
        ),
      );
      return;
    }

    await _refreshGoogleConnectionStatus();
    if (state.googleCalendarConnected) {
      await syncGoogleCalendar(interactive: false);
    }
  }

  Future<void> updateGoogleCalendarSelectedIds(List<String> calendarIds) async {
    emit(state.copyWith(googleCalendarSelectedIds: calendarIds));
    await _settingsRepository.updateGoogleCalendarSelectedIds(calendarIds);
  }

  Future<List<GoogleCalendarInfo>> getAvailableCalendars() async {
    if (!await _prepareGoogleAuthorization() || isClosed) return [];
    return _googleCalendar.listCalendars();
  }

  Future<bool> connectGoogleCalendar() async {
    if (!await _prepareGoogleAuthorization() || isClosed) return false;
    emit(state.copyWith(googleCalendarSyncInProgress: true));

    try {
      if (!await _googleCalendar.canConnect(interactive: true)) {
        emit(
          state.copyWith(
            googleCalendarSyncInProgress: false,
            googleCalendarConnected: false,
            googleCalendarSyncError: 'לא הצלחנו להתחבר לחשבון Google.',
          ),
        );
        return false;
      }

      emit(
        state.copyWith(
          googleCalendarConnected: true,
          googleCalendarSyncInProgress: false,
          clearGoogleCalendarSyncError: true,
        ),
      );
      await syncGoogleCalendar(interactive: false);
      return true;
    } catch (e) {
      final errorMessage = _formatGoogleCalendarError(e);

      emit(
        state.copyWith(
          googleCalendarSyncInProgress: false,
          googleCalendarConnected: false,
          googleCalendarSyncError: errorMessage,
        ),
      );
      return false;
    }
  }

  String _formatGoogleCalendarError(dynamic error) {
    String errorMessage = error.toString();

    // Remove "Exception: " prefix if present
    if (errorMessage.startsWith('Exception: ')) {
      errorMessage = errorMessage.substring('Exception: '.length);
    }

    return errorMessage;
  }

  Future<void> disconnectGoogleCalendar() async {
    CalendarGoogleOutbox.invalidateConnection();
    final ack = await _send('removeSourceEvents', {'kind': 'google'});
    if (!ack.ok || isClosed) return;
    await _googleCalendar.signOut();
    if (isClosed) return;
    emit(
      state.copyWith(
        googleCalendarConnected: false,
        googleCalendarSyncInProgress: false,
        clearGoogleCalendarSyncError: true,
      ),
    );
  }

  Future<void> syncGoogleCalendar({required bool interactive}) async {
    if (isClosed || !state.googleCalendarEnabled || _isOfflineMode) return;
    if (interactive && (!await _prepareGoogleAuthorization() || isClosed)) {
      return;
    }
    final connection = CalendarGoogleOutbox.connection;
    _googleSyncConnection = connection;
    bool sameConnection() =>
        !isClosed && connection == CalendarGoogleOutbox.connection;

    emit(
      state.copyWith(
        googleCalendarSyncInProgress: true,
        clearGoogleCalendarSyncError: true,
      ),
    );

    try {
      // Calculate date range for sync
      final now = DateTime.now();
      List<CustomEvent> existing = const [];
      final events = await _googleCalendar.fetchEvents(
        existingEvents: () => existing = [
          ..._userEvents,
          // סדרה שנמחקה מקומית נחוצה לזיהוי מופעים עד למחיקה ב-Google.
          for (final change in CalendarGoogleOutbox.read(
            _confirmedValues ?? const {},
          ).values)
            if (change['deleted'] == true)
              CustomEvent.fromJson(
                Map<String, dynamic>.from(change['event'] as Map),
              ),
        ],
        calendarIds: () => state.googleCalendarSelectedIds,
        timeMin: now.subtract(Duration(days: state.googleCalendarSyncPastDays)),
        timeMax: now.add(Duration(days: state.googleCalendarSyncFutureDays)),
        interactive: interactive,
        canContinue: () => sameConnection() && !_isOfflineMode,
      );
      if (!sameConnection()) return;
      if (_isOfflineMode) {
        emit(state.copyWith(googleCalendarSyncInProgress: false));
        return;
      }
      if (events == null) {
        emit(
          state.copyWith(
            googleCalendarSyncInProgress: false,
            googleCalendarConnected: false,
            googleCalendarSyncError: 'לא הצלחנו להתחבר לחשבון Google.',
          ),
        );
        return;
      }

      try {
        final syncTime = DateTime.now();
        final ack = await _send('importGoogleEvents', {
          'connection': connection,
          'before': [for (final e in existing) _eventJson(e)],
          'events': [for (final e in events) _eventJson(e)],
        });
        if (!sameConnection()) return;
        if (!ack.ok) {
          _emitGoogleSyncError(
            ack.error ?? ToolsMessages.calendarChangeNotSaved,
          );
          return;
        }
        emit(
          state.copyWith(
            googleCalendarConnected: true,
            googleCalendarSyncInProgress: false,
            googleCalendarLastSync: syncTime,
          ),
        );
        await _settingsRepository.updateGoogleCalendarLastSync(
          syncTime.millisecondsSinceEpoch,
        );
      } catch (e) {
        if (sameConnection()) _emitGoogleSyncError(e);
        return;
      }
      if (sameConnection()) await _exportUnsyncedEvents(connection);
    } on GoogleCalendarSyncException catch (e) {
      if (sameConnection()) _emitGoogleSyncError(e.cause);
    } catch (e) {
      if (!sameConnection()) return;
      if (_isOfflineMode) {
        emit(state.copyWith(googleCalendarSyncInProgress: false));
        return;
      }
      final errorMessage = _formatGoogleCalendarError(e);

      emit(
        state.copyWith(
          googleCalendarSyncInProgress: false,
          googleCalendarConnected: false,
          googleCalendarSyncError: errorMessage,
        ),
      );
    } finally {
      if (!isClosed &&
          !sameConnection() &&
          _googleSyncConnection == connection) {
        emit(state.copyWith(googleCalendarSyncInProgress: false));
      }
    }
  }

  void _emitGoogleSyncError(Object error) {
    if (isClosed) return;
    if (_isOfflineMode) {
      emit(state.copyWith(googleCalendarSyncInProgress: false));
      return;
    }
    emit(
      state.copyWith(
        googleCalendarSyncInProgress: false,
        googleCalendarSyncError: 'שגיאה בסנכרון עם Google Calendar: $error',
      ),
    );
  }

  // --- ייבוא יומנים בפורמט ICS ---

  /// ייבוא חד-פעמי של תוכן קובץ ICS. מחזיר את מספר האירועים שיובאו.
  ///
  /// המזהים נגזרים מה-UID שבקובץ, כך שייבוא חוזר של אותו קובץ מעדכן
  /// אירועים קיימים במקום לשכפל אותם.
  Future<int> importIcsContent(String content) =>
      _runIcsUpdateInOrder(null, () async {
        if (isClosed) return 0;
        final parsed = await IcsCalendarService.parseIcsAsync(content);
        if (isClosed || parsed.isEmpty) return 0;
        emit(
          state.copyWith(
            events: [..._upsertedUserEvents(parsed), ..._pluginEvents],
          ),
        );
        final ack = await _send('replaceSourceEvents', {
          'kind': 'file',
          'events': [for (final e in parsed) _eventJson(e)],
        });
        return ack.ok ? parsed.length : 0;
      });

  Future<T> _runIcsUpdateInOrder<T>(
    String? sourceId,
    Future<T> Function() update,
  ) async {
    final pending = _pendingIcsUpdates[_alerts] ??= {};
    final previous = pending[sourceId];
    final completed = Completer<void>();
    pending[sourceId] = completed.future;
    try {
      if (previous != null) await previous;
      return await update();
    } finally {
      if (identical(pending[sourceId], completed.future)) {
        pending.remove(sourceId);
      }
      completed.complete();
    }
  }

  /// מוסיף מנוי ליומן מקישור ICS ומייבא את האירועים ממנו.
  /// מחזיר את מספר האירועים שיובאו, או null אם ההורדה נכשלה.
  Future<int?> addIcsSubscription({
    required String name,
    required String url,
  }) async {
    emit(state.copyWith(icsRefreshInProgress: true, clearIcsSyncError: true));
    try {
      final body = await _icsCalendarService.fetchIcs(url);
      if (isClosed) return null;
      final subscription = IcsSubscription(
        id: 'icssub_${generateCalendarEventId()}',
        name: name,
        url: url,
        lastRefresh: DateTime.now(),
      );
      final parsed = await IcsCalendarService.parseIcsAsync(
        body,
        sourceId: subscription.id,
      );
      if (isClosed) return null;
      final events = [...state.events, ...parsed];
      final subscriptions = [...state.icsSubscriptions, subscription];
      emit(
        state.copyWith(
          events: events,
          icsSubscriptions: subscriptions,
          icsRefreshInProgress: false,
        ),
      );
      final ack = await _send('addIcsSubscription', {
        'subscription': subscription.toJson(),
        'events': [for (final e in parsed) _eventJson(e)],
      });
      return ack.ok ? parsed.length : null;
    } catch (e) {
      if (!isClosed) {
        emit(
          state.copyWith(
            icsRefreshInProgress: false,
            icsSyncError: _formatGoogleCalendarError(e),
          ),
        );
      }
      return null;
    }
  }

  /// מסיר מנוי יחד עם כל האירועים שיובאו ממנו.
  Future<void> removeIcsSubscription(String subscriptionId) async {
    final subscriptions = state.icsSubscriptions
        .where((s) => s.id != subscriptionId)
        .toList();
    final events = state.events
        .where((e) => e.icsSourceId != subscriptionId)
        .toList();
    emit(
      state.copyWith(
        icsSubscriptions: subscriptions,
        events: events,
        clearIcsSyncError: true,
      ),
    );
    await _send('removeIcsSubscription', {'id': subscriptionId});
  }

  /// מרענן את אירועי המנויים מהקישורים. מנוי שנכשל שומר את אירועיו הקיימים.
  ///
  /// [onlyId] — רענון מנוי בודד; null = כל המנויים.
  Future<void> refreshIcsSubscriptions({String? onlyId}) async {
    if (isClosed || _isOfflineMode) return;
    final toRefresh = state.icsSubscriptions
        .where((s) => onlyId == null || s.id == onlyId)
        .toList();
    if (toRefresh.isEmpty) return;

    emit(state.copyWith(icsRefreshInProgress: true, clearIcsSyncError: true));
    String? error;

    for (final subscription in toRefresh) {
      if (_isOfflineMode) break;
      try {
        final body = await _icsCalendarService.fetchIcs(subscription.url);
        if (isClosed) return;
        await _runIcsUpdateInOrder(
          subscription.id,
          () => _applyIcsRefresh(subscription.id, body),
        );
      } catch (e) {
        error =
            'רענון "${subscription.name}" נכשל: '
            '${_formatGoogleCalendarError(e)}';
      }
      if (isClosed) return;
    }

    emit(state.copyWith(icsRefreshInProgress: false, icsSyncError: error));
  }

  Future<void> _applyIcsRefresh(String sourceId, String body) async {
    if (isClosed || _isOfflineMode) return;
    final parsed = await IcsCalendarService.parseIcsAsync(
      body,
      sourceId: sourceId,
    );
    if (isClosed ||
        _isOfflineMode ||
        !state.icsSubscriptions.any((s) => s.id == sourceId)) {
      return;
    }

    final events = [
      ...state.events.where((e) => e.icsSourceId != sourceId),
      ...parsed,
    ];
    final refreshedAt = DateTime.now();
    final subscriptions = state.icsSubscriptions
        .map((s) => s.id == sourceId ? s.copyWith(lastRefresh: refreshedAt) : s)
        .toList();
    emit(state.copyWith(events: events, icsSubscriptions: subscriptions));
    await _send('replaceSourceEvents', {
      'kind': 'ics',
      'sourceId': sourceId,
      'events': [for (final e in parsed) _eventJson(e)],
      'lastRefresh': refreshedAt.millisecondsSinceEpoch,
    });
  }

  /// אירועי המשתמש אחרי החלפת [updates] לפי מזהה.
  List<CustomEvent> _upsertedUserEvents(List<CustomEvent> updates) {
    final byId = {for (final e in updates) e.id: e};
    return [
      for (final e in _userEvents)
        if (!byId.containsKey(e.id)) e,
      ...updates,
    ];
  }

  Future<void> _refreshGoogleConnectionStatus() async {
    if (!state.googleCalendarEnabled) {
      emit(state.copyWith(googleCalendarConnected: false));
      return;
    }

    final signedIn = await _googleCalendar.isSignedIn();
    if (isClosed) return;
    emit(state.copyWith(googleCalendarConnected: signedIn));
  }

  void _holdGooglePush(String id) =>
      _googlePushesInFlight.update(id, (n) => n + 1, ifAbsent: () => 1);

  void _releaseGooglePush(String id) {
    final n = _googlePushesInFlight[id] ?? 1;
    n <= 1
        ? _googlePushesInFlight.remove(id)
        : _googlePushesInFlight[id] = n - 1;
  }

  Future<void> _pushEventToGoogle(CustomEvent event) => _pushGoogleId(event.id);

  Future<void> _pushGoogleId(String id, {String operation = 'upsert'}) async {
    if (isClosed || !state.googleCalendarEnabled || _isOfflineMode) return;
    final connection = CalendarGoogleOutbox.connection;
    final ack = await _send('queueGoogleEvent', {
      'id': id,
      'connection': connection,
    });
    if (!ack.ok || _googlePushQueues.containsKey(id)) return;
    final queued = _writeEventToGoogle(id, operation, connection);
    _googlePushQueues[id] = queued;
    _holdGooglePush(id);
    try {
      await queued;
    } finally {
      _releaseGooglePush(id);
      if (identical(_googlePushQueues[id], queued)) {
        _googlePushQueues.remove(id);
      }
    }
  }

  /// הבעלים מאשר כותב יחיד לכל מזהה, גם כשחלונות שונים מנסים לכתוב.
  Future<void> _writeEventToGoogle(
    String id,
    String operation,
    int connection,
  ) async {
    while (!isClosed &&
        state.googleCalendarEnabled &&
        !_isOfflineMode &&
        connection == CalendarGoogleOutbox.connection) {
      final claim = await _send('claimGoogleWrite', {'id': id});
      final entry = claim.value;
      if (!claim.ok || entry is! Map) return;
      final event = CustomEvent.fromJson(
        Map<String, dynamic>.from(entry['event'] as Map),
      );
      var success = false;
      String? googleId;
      try {
        if (connection != CalendarGoogleOutbox.connection) return;
        if (entry['deleted'] == true) {
          success = await _googleCalendar.deleteEvent(event);
          if (!success) {
            _reportGoogleWriteFailure(
              'delete',
              'Google deletion failed',
              events: 1,
            );
          }
        } else {
          googleId = await _googleCalendar.upsertEvent(
            event,
            _resolveTimeZone(),
          );
          success = true;
        }
      } on GoogleCalendarWriteException catch (error) {
        if (!error.notConnected) {
          final isNew = event.googleEventId?.isEmpty ?? true;
          final quiet =
              !isNew && event.id == event.googleEventId && error.isNotFound;
          _reportGoogleWriteFailure(
            operation,
            error.cause,
            events: 1,
            quiet: quiet,
          );
          if (operation != 'export' && !quiet && !isClosed && !_isOfflineMode) {
            UiSnack.showError(
              isNew
                  ? ToolsMessages.calendarGoogleUploadFailed
                  : ToolsMessages.calendarGoogleUpdateFailed,
            );
          }
        }
      } finally {
        final finished = await _send('finishGoogleWrite', {
          'id': id,
          'token': entry['token'],
          'success': success,
          'googleId': ?googleId,
        });
        success = success && finished.ok;
      }
      if (!success) {
        _googleExportFailed.add(id);
        return;
      }
      _googleExportFailed.remove(id);
    }
  }

  /// אירועי משתמש שעדיין לא הגיעו ל-Google: נוצרו לפני החיבור, או שהכתיבה
  /// שלהם נכשלה. אירוע שהסתיים לפני חלון הסנכרון נשאר מקומי.
  List<CustomEvent> _unsyncedUserEvents() {
    final now = DateTime.now();
    final cutoff = DateTime(
      now.year,
      now.month,
      now.day - state.googleCalendarSyncPastDays,
    );
    final pending = [
      for (final e in _userEvents)
        if (_isUnsyncedOtzariaEvent(e) &&
            !_googlePushesInFlight.containsKey(e.id) &&
            !(e.recurrenceType == RecurrenceType.none
                    ? (e.endGregorianDate ?? e.baseGregorianDate)
                    : (e.recurrenceEndDate ?? cutoff))
                .isBefore(cutoff))
          e,
    ];
    return [
      ...pending.where((e) => !_googleExportFailed.contains(e.id)),
      ...pending.where((e) => _googleExportFailed.contains(e.id)),
    ];
  }

  /// ייבוא ICS חד-פעמי נושא מזהה `ics_` בלי icsSourceId, וגם הוא לא מועלה.
  static bool _isUnsyncedOtzariaEvent(CustomEvent e) =>
      (e.googleEventId?.isEmpty ?? true) &&
      e.icsSourceId == null &&
      !e.id.startsWith('ics_');

  bool get _canWriteToGoogle =>
      !isClosed &&
      !_isOfflineMode &&
      state.googleCalendarEnabled &&
      state.googleCalendarConnected;

  Future<void> _exportUnsyncedEvents(int connection) async {
    if (!_canWriteToGoogle || !_uploadsUnsyncedGoogleEvents()) return;
    final pending = {
      ...CalendarGoogleOutbox.read(_confirmedValues ?? const {}).keys,
      ..._unsyncedUserEvents().map((e) => e.id),
    };
    final ids = [
      ...pending.where((id) => !_googleExportFailed.contains(id)),
      ...pending.where(_googleExportFailed.contains),
    ].take(_maxEventsExportedPerSync).toList();
    if (ids.isEmpty) return;
    emit(state.copyWith(googleCalendarSyncInProgress: true));
    try {
      for (final id in ids) {
        if (!_canWriteToGoogle ||
            connection != CalendarGoogleOutbox.connection) {
          break;
        }
        await _pushGoogleId(id, operation: 'export');
      }
    } finally {
      if (!isClosed && connection == CalendarGoogleOutbox.connection) {
        emit(state.copyWith(googleCalendarSyncInProgress: false));
      }
    }
  }

  /// [quiet] נרשם באבחון בלבד. במצב מנותק אין הודעה: הכשל צפוי.
  void _reportGoogleWriteFailure(
    String operation,
    Object error, {
    required int events,
    bool quiet = false,
  }) {
    GoogleCalendarDiagnostics.instance.writeFailed(
      operation,
      error,
      events: events,
    );
    if (quiet || isClosed || _isOfflineMode) return;
    final message = _formatGoogleCalendarError(error);
    emit(
      state.copyWith(
        googleCalendarSyncError: events == 1
            ? 'אירוע לא הועלה ל-Google Calendar: $message'
            : '$events אירועים לא הועלו ל-Google Calendar: $message',
      ),
    );
  }

  Map<String, Object?> _googleDiagnostics() => {
    'enabled': state.googleCalendarEnabled,
    'connected': state.googleCalendarConnected,
    'syncInProgress': state.googleCalendarSyncInProgress,
    'lastSync': ?state.googleCalendarLastSync?.toUtc().toIso8601String(),
    'syncError': ?state.googleCalendarSyncError,
    'selectedCalendars': state.googleCalendarSelectedIds.length,
    'userEvents': _userEvents.length,
    'userEventsWithoutGoogleId': _userEvents
        .where(_isUnsyncedOtzariaEvent)
        .length,
    'uploadsUnsynced': _uploadsUnsyncedGoogleEvents(),
    'writesInFlight': _googlePushesInFlight.length,
  };

  Future<void> _deleteGoogleEvent(CustomEvent event) async {
    await _pushEventToGoogle(event);
  }

  String _resolveTimeZone() {
    final cityData = _getCityData(state.selectedCity);
    if (cityData == null) return 'Asia/Jerusalem';
    return cityData['timezone'] as String? ?? 'Asia/Jerusalem';
  }

  // --- ניהול אירועים ---

  Future<void> addEvent({
    required String title,
    String? description,
    required DateTime baseGregorianDate,
    required RecurrenceType recurrenceType,
    List<int>? weeklyDays,
    int? recurringYears,
    TimeOfDay? eventTime,
    DateTime? endGregorianDate,
    DateTime? recurrenceEndDate,
    TimeOfDay? endTime,
    int? colorIndex,
    int? notificationMinutes,
    int? leapAdarMonth,
  }) async {
    final baseJewish = JewishDate.fromDateTime(baseGregorianDate);
    final newEvent = CustomEvent(
      id: generateCalendarEventId(), // יצירת ID ייחודי
      title: title,
      description: description ?? '',
      createdAt: DateTime.now(),
      baseGregorianDate: DateTime(
        baseGregorianDate.year,
        baseGregorianDate.month,
        baseGregorianDate.day,
      ),
      baseJewishYear: baseJewish.getJewishYear(),
      baseJewishMonth: baseJewish.getJewishMonth(),
      baseJewishDay: baseJewish.getJewishDayOfMonth(),
      recurrenceType: recurrenceType,
      weeklyDays: weeklyDays,
      recurringYears: recurringYears,
      eventTime: eventTime,
      endGregorianDate: endGregorianDate != null
          ? DateTime(
              endGregorianDate.year,
              endGregorianDate.month,
              endGregorianDate.day,
            )
          : null,
      recurrenceEndDate: recurrenceEndDate != null
          ? DateTime(
              recurrenceEndDate.year,
              recurrenceEndDate.month,
              recurrenceEndDate.day,
            )
          : null,
      endTime: endTime,
      colorIndex: colorIndex,
      googleColorId: CalendarEventColors.googleColorIdForIndex(colorIndex),
      notificationMinutes: notificationMinutes,
      leapAdarMonth: leapAdarMonth,
    );
    final updated = List<CustomEvent>.from(state.events)..add(newEvent);
    emit(state.copyWith(events: updated));
    _holdGooglePush(newEvent.id);
    try {
      final ack = await _send('upsertEvent', {
        'event': _eventJson(newEvent),
        'syncGoogle': state.googleCalendarEnabled,
      });
      if (!ack.ok) return;
      await _pushEventToGoogle(newEvent);
    } finally {
      _releaseGooglePush(newEvent.id);
    }
  }

  Future<void> updateEvent(CustomEvent updatedEvent) async {
    final events = List<CustomEvent>.from(state.events);
    final index = events.indexWhere((e) => e.id == updatedEvent.id);
    if (index != -1) {
      events[index] = updatedEvent;
      emit(state.copyWith(events: events));
      _holdGooglePush(updatedEvent.id);
      try {
        final ack = await _send('upsertEvent', {
          'event': _eventJson(updatedEvent),
          'syncGoogle': state.googleCalendarEnabled,
        });
        if (!ack.ok) return;
        await _pushEventToGoogle(updatedEvent);
      } finally {
        _releaseGooglePush(updatedEvent.id);
      }
    }
  }

  Future<void> deleteEvent(String eventId, {String? pluginScope}) async {
    if (eventId.contains(':')) {
      if (pluginScope == null) return;
      try {
        await _pluginCalendarAdapter.removePluginEvent(eventId, pluginScope);
      } catch (error, stackTrace) {
        NotificationService.logFailure(
          'מחיקת אירוע תוסף נכשלה',
          error,
          stackTrace,
        );
        if (!isClosed) UiSnack.showError(ToolsMessages.calendarChangeNotSaved);
        return;
      }
      if (!isClosed) {
        _pluginEvents = _pluginEvents
            .where((e) => e.id != eventId || e.pluginScope != pluginScope)
            .toList();
        emit(state.copyWith(events: [..._userEvents, ..._pluginEvents]));
      }
      await Future.wait([
        if (!isClosed) _refreshCurrentPluginEvents(),
        _send('pluginEventsChanged'),
      ]);
      return;
    }
    CustomEvent? existing;
    for (final e in state.events) {
      if (e.id == eventId) {
        existing = e;
        break;
      }
    }
    final events = List<CustomEvent>.from(state.events)
      ..removeWhere((e) => e.id == eventId);
    emit(state.copyWith(events: events));
    final ack = await _send('deleteEvent', {
      'id': eventId,
      'syncGoogle': state.googleCalendarEnabled,
    });
    if (!ack.ok) return;

    if (state.googleCalendarEnabled && existing != null) {
      await _deleteGoogleEvent(existing);
    }
  }

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  List<CustomEvent> eventsForDate(DateTime date) {
    if (!identical(_eventCacheSource, state.events)) {
      _eventsByDate.clear();
      _eventCacheSource = state.events;
    }
    final day = _dateOnly(date);
    var matches = _eventsByDate[day];
    if (matches == null) {
      if (_eventsByDate.length == 42) {
        _eventsByDate.remove(_eventsByDate.keys.first);
      }
      matches = state.events.where((e) => e.occursOn(date)).toList()
        ..sort(compareCalendarEventsByTime);
      _eventsByDate[day] = matches;
    }
    return List<CustomEvent>.of(matches);
  }

  /// אירועים שמופעם הקרוב היום או אחריו, כל אחד פעם אחת במועד המופע.
  List<({CustomEvent event, DateTime date})> upcomingEvents() {
    final today = state.todayGregorianDate;
    return [
      for (final event in state.events)
        if (event.nextOccurrenceFrom(today) case final date
            when !date.isBefore(today) && event.occursOn(date))
          (event: event, date: date),
    ]..sort((a, b) {
      final dateDiff = a.date.compareTo(b.date);
      return dateDiff != 0
          ? dateDiff
          : compareCalendarEventsByTime(a.event, b.event);
    });
  }

  List<CustomEvent> getFilteredEvents(String query) {
    if (query.isEmpty) {
      return [];
    }
    return state.events
        .where(
          (e) =>
              e.title.contains(query) ||
              (state.searchInDescriptions && e.description.contains(query)),
        )
        .toList()
      ..sort(compareCalendarEventsChronologically);
  }

  // --- Notification Settings ---
  Future<void> changeCalendarNotificationsEnabled(bool enabled) async {
    // אם אין הרשאה, אל תפעיל את ההתראות והצג הודעה למשתמש
    if (enabled && !await _ensurePermission()) {
      emit(state.copyWith(calendarNotificationsEnabled: false));
      await _send('setNotificationPrefs', {'enabled': false});
      UiSnack.showWarning(
        ToolsMessages.notificationsPermissionRequired,
        duration: const Duration(seconds: 8),
      );
      return;
    }

    emit(state.copyWith(calendarNotificationsEnabled: enabled));
    await _send('setNotificationPrefs', {'enabled': enabled});
  }

  Future<void> changeCalendarNotificationTime(int time) async {
    emit(state.copyWith(calendarNotificationTime: time));
    await _send('setNotificationPrefs', {'time': time});
  }

  Future<void> changeCalendarNotificationSound(bool enabled) async {
    emit(state.copyWith(calendarNotificationSound: enabled));
    await _send('setNotificationPrefs', {'sound': enabled});
  }

  Future<void> changeCalendarNotificationMode(
    CalendarNotificationMode mode,
  ) async {
    switch (mode) {
      case CalendarNotificationMode.sound:
        await changeCalendarNotificationsEnabled(true);
        if (state.calendarNotificationsEnabled) {
          await changeCalendarNotificationSound(true);
        }
      case CalendarNotificationMode.silent:
        await changeCalendarNotificationsEnabled(true);
        if (state.calendarNotificationsEnabled) {
          await changeCalendarNotificationSound(false);
        }
      case CalendarNotificationMode.off:
        await changeCalendarNotificationsEnabled(false);
    }
  }
}

// --- Helper logic for robust Jewish month navigation ---

/// Computes the next Jewish month preserving correct leap year Adar I/II logic
/// Year changes ONLY when moving from Elul (6) -> Tishrei (7)
JewishDate _computeNextJewishMonth(JewishDate current) {
  final y = current.getJewishYear();
  final m = current.getJewishMonth();
  final leap = current.isJewishLeapYear();
  final JewishDate next = JewishDate();

  if (m == 6) {
    // Elul -> Tishrei, year increments
    next.setJewishDate(y + 1, 7, 1);
  } else if (leap && m == 12) {
    // Adar I -> Adar II (same year)
    next.setJewishDate(y, 13, 1);
  } else if ((!leap && m == 12) || m == 13) {
    // Adar (non-leap) or Adar II (leap) -> Nissan (same year)
    next.setJewishDate(y, 1, 1);
  } else {
    next.setJewishDate(y, m + 1, 1);
  }
  return next;
}

/// Computes the previous Jewish month with proper year boundary handling
/// Year changes ONLY when moving from Tishrei (7) -> Elul (6)
JewishDate _computePreviousJewishMonth(JewishDate current) {
  final y = current.getJewishYear();
  final m = current.getJewishMonth();
  final leap = current.isJewishLeapYear();
  final JewishDate prev = JewishDate();

  if (m == 7) {
    // Tishrei -> Elul, year decrements
    prev.setJewishDate(y - 1, 6, 1);
  } else if (leap && m == 13) {
    // Adar II -> Adar I (same year)
    prev.setJewishDate(y, 12, 1);
  } else if (m == 1) {
    // Nissan -> Adar (same year, depending on leap)
    final lastMonthThisYear = leap ? 13 : 12;
    prev.setJewishDate(y, lastMonthThisYear, 1);
  } else {
    prev.setJewishDate(y, m - 1, 1);
  }
  return prev;
}

bool _isCityInIsrael(String cityName) {
  return calendar_location.isCityInIsrael(cityName);
}

Map<String, dynamic>? _getCityData(String cityName) {
  return calendar_location.getCityData(cityName);
}

// Calculate daily times function
Map<String, String> _calculateDailyTimes(DateTime date, String city) {
  return zmanim_helpers.calculateDailyTimes(date, city);
}

// Helper functions for CalendarType conversion
CalendarType _stringToCalendarType(String value) {
  switch (value) {
    case 'hebrew':
      return CalendarType.hebrew;
    case 'gregorian':
      return CalendarType.gregorian;
    case 'combined':
    default:
      return CalendarType.combined;
  }
}

String _calendarTypeToString(CalendarType type) {
  switch (type) {
    case CalendarType.hebrew:
      return 'hebrew';
    case CalendarType.gregorian:
      return 'gregorian';
    case CalendarType.combined:
      return 'combined';
  }
}

/// חישוב זמני היום ומועד הרענון ברקע, כדי שקריאות אזור הזמן של Windows
/// לא יחסמו את ה-UI לאחר יציאה משינה.
Future<
  ({DateTime today, Map<String, String>? dailyTimes, DateTime nextRefresh})
>
computeCalendarTodayRefresh({
  required String city,
  required CalendarDayTransition transition,
  required DateTime previousToday,
}) => Isolate.run(() {
  NotificationService.initializeTimeZones();
  final today = resolveCalendarDayForTransition(
    now: DateTime.now(),
    city: city,
    transition: transition,
  );
  return (
    today: today,
    dailyTimes: _isSameDateOnly(today, previousToday)
        ? null
        : _calculateDailyTimes(today, city),
    nextRefresh: nextCalendarTodayRefreshTime(
      now: DateTime.now(),
      city: city,
      transition: transition,
    ),
  );
});

/// מחזירה את היום הלוחי לפי זמן מעבר היום שנבחר והעיר הנוכחית.
DateTime resolveCalendarDayForTransition({
  required DateTime now,
  required String city,
  required CalendarDayTransition transition,
}) {
  final cityData = _getCityData(city);
  final timeZoneId = cityData?['timezone'] as String? ?? 'Asia/Jerusalem';
  final tzLocation = tz.getLocation(timeZoneId);
  final nowInCity = tz.TZDateTime.from(now, tzLocation);
  final civilToday = DateTime(
    nowInCity.year,
    nowInCity.month,
    nowInCity.day,
  );

  if (transition == CalendarDayTransition.midnight) {
    return civilToday;
  }

  final transitionTime = _calculateDayTransitionTime(
    civilToday,
    city,
    transition,
  );
  if (transitionTime == null) {
    return civilToday;
  }

  final transitionInCity = tz.TZDateTime.from(transitionTime, tzLocation);
  if (nowInCity.isBefore(transitionInCity)) {
    return civilToday;
  }

  return addCalendarDays(civilToday, 1);
}

/// ממירה מחרוזת שמורה להגדרת מעבר היום, עם ברירת מחדל לשקיעה.
CalendarDayTransition calendarDayTransitionFromString(String value) {
  switch (value) {
    case 'tzais':
      return CalendarDayTransition.tzais;
    case 'rabbeinuTam':
      return CalendarDayTransition.rabbeinuTam;
    case 'midnight':
      return CalendarDayTransition.midnight;
    case 'sunset':
    default:
      return CalendarDayTransition.sunset;
  }
}

/// ממירה את הגדרת מעבר היום למחרוזת לשמירה בהגדרות.
String calendarDayTransitionToString(CalendarDayTransition transition) {
  switch (transition) {
    case CalendarDayTransition.sunset:
      return 'sunset';
    case CalendarDayTransition.tzais:
      return 'tzais';
    case CalendarDayTransition.rabbeinuTam:
      return 'rabbeinuTam';
    case CalendarDayTransition.midnight:
      return 'midnight';
  }
}

/// בודקת אם יש להציג את התאריך העברי העליון בנוסח "אור ל...".
bool shouldShowOhrPrefixForCalendarHeader({
  required CalendarState state,
  DateTime? now,
}) {
  if (!_isSameDateOnly(state.selectedGregorianDate, state.todayGregorianDate)) {
    return false;
  }

  final cityData = _getCityData(state.selectedCity);
  if (cityData == null) return false;

  final timeZoneId = cityData['timezone'] as String? ?? 'Asia/Jerusalem';
  final tzLocation = tz.getLocation(timeZoneId);
  final nowInCity = now == null
      ? tz.TZDateTime.now(tzLocation)
      : tz.TZDateTime.from(now, tzLocation);
  final alos90 = _calculateAlos90(
    state.todayGregorianDate,
    state.selectedCity,
  );
  if (alos90 == null) return false;

  return nowInCity.isBefore(tz.TZDateTime.from(alos90, tzLocation));
}

/// מחזירה את זמן הרענון הבא לסימון "היום" ולתצוגת "אור ל...".
DateTime nextCalendarTodayRefreshTime({
  required DateTime now,
  required String city,
  required CalendarDayTransition transition,
}) {
  final cityData = _getCityData(city);
  final timeZoneId = cityData?['timezone'] as String? ?? 'Asia/Jerusalem';
  final tzLocation = tz.getLocation(timeZoneId);
  final nowInCity = tz.TZDateTime.from(now, tzLocation);
  final civilToday = DateTime(
    nowInCity.year,
    nowInCity.month,
    nowInCity.day,
  );
  final candidates = <DateTime>[];

  for (int dayOffset = 0; dayOffset <= 1; dayOffset++) {
    final date = addCalendarDays(civilToday, dayOffset);
    final alos90 = _calculateAlos90(date, city);
    if (alos90 != null) {
      candidates.add(tz.TZDateTime.from(alos90, tzLocation));
    }

    if (transition == CalendarDayTransition.midnight) {
      final nextDate = addCalendarDays(date, 1);
      candidates.add(
        tz.TZDateTime(
          tzLocation,
          nextDate.year,
          nextDate.month,
          nextDate.day,
        ),
      );
    } else {
      final transitionTime = _calculateDayTransitionTime(
        date,
        city,
        transition,
      );
      if (transitionTime != null) {
        candidates.add(tz.TZDateTime.from(transitionTime, tzLocation));
      }
    }
  }

  candidates.sort();
  for (final candidate in candidates) {
    if (candidate.isAfter(nowInCity)) {
      return candidate.add(const Duration(seconds: 2));
    }
  }

  return now.add(const Duration(hours: 1));
}

DateTime? _calculateDayTransitionTime(
  DateTime date,
  String city,
  CalendarDayTransition transition,
) {
  final context = zmanim_helpers.buildZmanimCalendarContext(date, city);
  if (context == null) return null;
  final zmanimCalendar = context.zmanimCalendar;
  switch (transition) {
    case CalendarDayTransition.sunset:
      return zmanimCalendar.getSunset();
    case CalendarDayTransition.tzais:
      return zmanimCalendar.getTzais();
    case CalendarDayTransition.rabbeinuTam:
      final sunset = zmanimCalendar.getSunset();
      return sunset?.add(const Duration(minutes: 72));
    case CalendarDayTransition.midnight:
      return null;
  }
}

DateTime? _calculateAlos90(DateTime date, String city) {
  final context = zmanim_helpers.buildZmanimCalendarContext(date, city);
  final sunrise = context?.zmanimCalendar.getSunrise();
  return sunrise?.subtract(const Duration(minutes: 90));
}

bool _isSameDateOnly(DateTime first, DateTime second) {
  return first.year == second.year &&
      first.month == second.month &&
      first.day == second.day;
}
