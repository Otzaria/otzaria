import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/calendar/v3.dart' as cal;
import 'package:hive_ce/hive.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/plugins/adapters/plugin_calendar_adapter.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tools/calendar/repository/google_calendar_repository.dart';
import 'package:otzaria/tools/calendar/services/google_calendar_service.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart'
    as zmanim_helpers;
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_owner.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_client.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_store.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

import 'package:timezone/timezone.dart' as tz;

import '../support/calendar_alerts_fakes.dart';

part 'calendar_cubit_events_cases.dart';
part 'calendar_cubit_state_cases.dart';
part 'calendar_cubit_sync_cases.dart';

class _CountingEvent extends CustomEvent {
  final _checkedDates = <DateTime>[];
  int get occurrenceChecks => _checkedDates.length;

  _CountingEvent({required DateTime start, DateTime? end})
    : super(
        id: 'plugin:counting',
        title: 'אירוע היסטורי',
        description: '',
        createdAt: start,
        baseGregorianDate: start,
        endGregorianDate: end,
        baseJewishYear: 5770,
        baseJewishMonth: 1,
        baseJewishDay: 1,
        recurrenceType: RecurrenceType.none,
      );

  @override
  bool occursOn(DateTime date) {
    _checkedDates.add(date);
    return super.occursOn(date);
  }
}

// --- Mocks ---

/// Mock שמחזיר תשובות מוגדרות מראש לפי סדר הקריאה.
/// כל תשובה היא Future — אפשר להשתמש ב-Future.delayed כדי להאט קריאה.
/// רשומות שכל קריאה שלהן תופסת 1ms, כדי שהבדיקה לא תלויה במהירות המחשב.
class _SlowRecords extends ListBase<Map<String, dynamic>> {
  _SlowRecords(this.length);

  @override
  int length;

  @override
  Map<String, dynamic> operator [](int index) {
    final busy = Stopwatch()..start();
    while (busy.elapsedMicroseconds < 1000) {}
    return {
      'plugin_id': 'org.example.plugin',
      'key': '$index',
      'scope': 'global',
      'payload_json': '{"title":"$index","startsAt":"2026-12-20T10:00:00"}',
    };
  }

  @override
  void operator []=(int index, Map<String, dynamic> value) =>
      throw UnsupportedError('read-only');
}

class _SequencedPluginAdapter implements CalendarPluginSource {
  final List<Future<List<CustomEvent>>> _responses;
  int _call = 0;

  _SequencedPluginAdapter(this._responses);

  @override
  Future<List<CustomEvent>> loadAndMergePluginEvents(
    List<CustomEvent> existingEvents, {
    String? currentWorkspaceId,
    String? currentBookId,
    String? currentBookUid,
  }) async {
    final idx = _call < _responses.length ? _call : _responses.length - 1;
    _call++;
    final pluginEvents = await _responses[idx];
    return [...existingEvents, ...pluginEvents];
  }

  @override
  Future<void> removePluginEvent(String eventId, String scope) async {}
}

/// מתעד את הארגומנטים שהגיעו למתאם — זו החוליה שנבדקת כאן.
class _RecordingPluginAdapter implements CalendarPluginSource {
  String? lastWorkspaceId;
  String? lastBookId;
  String? lastBookUid;

  @override
  Future<List<CustomEvent>> loadAndMergePluginEvents(
    List<CustomEvent> existingEvents, {
    String? currentWorkspaceId,
    String? currentBookId,
    String? currentBookUid,
  }) async {
    lastWorkspaceId = currentWorkspaceId;
    lastBookId = currentBookId;
    lastBookUid = currentBookUid;
    return existingEvents;
  }

  @override
  Future<void> removePluginEvent(String eventId, String scope) async {}
}

/// GoogleCalendarService שלא נוגע ברשת — ניתוק בטסט רק מסמן שהתבצע.
class _FakeGoogleCalendarService extends GoogleCalendarService {
  bool signedOut = false;

  @override
  Future<bool> isSignedIn() async => false;

  @override
  Future<void> signOut() async {
    signedOut = true;
  }

  @override
  Future<GoogleCalendarApiClient?> getApiClient({
    bool interactive = false,
  }) async => null;
}

class _FakeNotificationService implements NotificationService {
  @override
  bool get isInitialized => true;

  @override
  Future<void> cancelNotifications(Iterable<int> ids) async {}

  @override
  Future<bool> checkPermissions() async => false;

  @override
  noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _ManualRefreshTimer implements Timer {
  _ManualRefreshTimer(this.callback);

  final void Function() callback;
  @override
  bool isActive = true;
  @override
  int tick = 0;

  void fire() {
    if (!isActive) return;
    isActive = false;
    tick++;
    callback();
  }

  @override
  void cancel() => isActive = false;
}

class _RemoteAlertsClient implements CalendarAlertsClient {
  final controller = StreamController<CalendarAlertsUpdate>.broadcast(
    sync: true,
  );

  @override
  Stream<CalendarAlertsUpdate> get updates => controller.stream;
  @override
  Stream<CalendarScheduleStatus> get scheduleStatuses => const Stream.empty();
  @override
  Future<CalendarAlertsAck> send(
    String op, [
    Map<String, Object?> args = const {},
  ]) async => CalendarAlertsAck.fromReply({'ok': true});
}

class _StaleTodayCalendarCubit extends CalendarCubit {
  _StaleTodayCalendarCubit({required super.alertsClient})
    : super(
        settingsRepository: _InMemorySettingsRepository(),
        googleCalendarService: _FakeGoogleCalendarService(),
        pluginCalendarAdapter: _SequencedPluginAdapter([Future.value([])]),
      );

  void simulateSuspensionAcrossDay() =>
      emit(state.copyWith(todayGregorianDate: DateTime(2000)));
}

class _InMemorySettingsRepository implements SettingsRepository {
  String calendarZmanAlertsJson = '{}';
  String calendarEnabledZmanim = '';
  String savedEventsJson = '[]';
  String storedEventsJson = '[]';
  String selectedCity = 'ירושלים';
  String calendarDayTransition = 'sunset';
  bool calendarTwelveHourClock = false;

  @override
  Future<void> updateCalendarEvents(String json) async {
    savedEventsJson = json;
  }

  @override
  Future<Map<String, dynamic>> loadSettings() async {
    return {
      'calendarType': 'combined',
      'selectedCity': selectedCity,
      'calendarEvents': storedEventsJson,
      'calendarNotificationsEnabled': false,
      'calendarNotificationTime': 60,
      'calendarNotificationSound': false,
      'calendarZmanAlerts': calendarZmanAlertsJson,
      'calendarEnabledZmanim': calendarEnabledZmanim,
      'calendarDayTransition': calendarDayTransition,
      'calendarTwelveHourClock': calendarTwelveHourClock,
      'googleCalendarEnabled': false,
      'googleCalendarSelectedIds': 'primary',
      'googleCalendarSyncPastDays': 60,
      'googleCalendarSyncFutureDays': 365,
      'googleCalendarLastSync': 0,
    };
  }

  @override
  Future<void> updateCalendarZmanAlertsJson(String json) async {
    calendarZmanAlertsJson = json;
  }

  @override
  Future<void> updateCalendarEnabledZmanim(String json) async {
    calendarEnabledZmanim = json;
  }

  @override
  Future<void> updateCalendarTwelveHourClock(bool value) async {
    calendarTwelveHourClock = value;
  }

  @override
  String getCalendarEventNotificationIdsJson() => '[]';

  @override
  Future<void> updateCalendarEventNotificationIdsJson(String json) async {}

  @override
  noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _DelayedSettingsRepository extends _InMemorySettingsRepository {
  final Completer<void> _loadCompleter = Completer<void>();

  @override
  Future<Map<String, dynamic>> loadSettings() async {
    await _loadCompleter.future;
    return super.loadSettings();
  }

  void completeLoading() => _loadCompleter.complete();
}

/// SettingsRepository עם אירוע שמור + עיכוב מלאכותי ב-loadSettings.
///
/// העיכוב מבטיח שה-_initializeCalendar יסיים את האתחול שלו
/// רק אחרי ש-refreshPluginEvents כבר תפס את state.events הראשוני
/// (הריק). כך ה-race condition שתוקן נבדק באופן אמין.
class _SlowSettingsWithStoredEvents implements SettingsRepository {
  final String eventsJson;

  _SlowSettingsWithStoredEvents({required this.eventsJson});

  @override
  Future<Map<String, dynamic>> loadSettings() async {
    await Future.delayed(const Duration(milliseconds: 50));
    return {
      'calendarType': 'combined',
      'selectedCity': 'ירושלים',
      'calendarEvents': eventsJson,
      'calendarNotificationsEnabled': false,
      'calendarNotificationTime': 60,
      'calendarNotificationSound': false,
      'calendarZmanAlerts': '{}',
      'calendarEnabledZmanim': '',
      'calendarDayTransition': 'sunset',
      'googleCalendarEnabled': false,
      'googleCalendarSelectedIds': 'primary',
      'googleCalendarSyncPastDays': 60,
      'googleCalendarSyncFutureDays': 365,
      'googleCalendarLastSync': 0,
    };
  }

  @override
  String getCalendarEventNotificationIdsJson() => '[]';

  @override
  Future<void> updateCalendarEventNotificationIdsJson(String json) async {}

  @override
  noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

CustomEvent _buildUserEvent({String id = 'user-event-1'}) {
  final date = DateTime(2026, 5, 15);
  final jewish = JewishDate.fromDateTime(date);
  return CustomEvent(
    id: id,
    title: 'אירוע בדיקה',
    description: '',
    createdAt: DateTime(2026, 5, 1),
    baseGregorianDate: date,
    baseJewishYear: jewish.getJewishYear(),
    baseJewishMonth: jewish.getJewishMonth(),
    baseJewishDay: jewish.getJewishDayOfMonth(),
    recurrenceType: RecurrenceType.none,
  );
}

void main() {
  setUpAll(() {
    tz_data.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  _cubitStateTests();

  _eventTests();

  _syncAndAlertTests();
}

String _encodeEvent(CustomEvent e) => jsonEncode(e.toJson());

CalendarState _buildCalendarState(DateTime selectedDate, {DateTime? today}) {
  final selectedJewishDate = JewishDate.fromDateTime(selectedDate);
  final todayDate = today ?? selectedDate;
  final todayJewishDate = JewishDate.fromDateTime(todayDate);

  return CalendarState(
    selectedJewishDate: selectedJewishDate,
    selectedGregorianDate: selectedDate,
    selectedCity: 'ירושלים',
    dailyTimes: const {},
    currentJewishDate: todayJewishDate,
    currentGregorianDate: todayDate,
    todayGregorianDate: todayDate,
    calendarType: CalendarType.combined,
    calendarView: CalendarView.month,
    dayTransition: CalendarDayTransition.sunset,
    inIsrael: true,
  );
}
