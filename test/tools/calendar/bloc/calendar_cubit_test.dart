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

  test('העדפות שבת ויו״ט נפרדות נשמרות בטעינה', () async {
    final settings = _InMemorySettingsRepository()
      ..calendarZmanAlertsJson = jsonEncode({
        'motzeiShabbos': {'minutesBefore': 30, 'displayName': 'מוצאי שבת'},
        'motzeiYomTov': {'minutesBefore': 15, 'displayName': 'מוצאי יום טוב'},
      })
      ..calendarEnabledZmanim = '["motzeiShabbos","motzeiYomTov"]';
    final cubit = CalendarCubit(
      settingsRepository: settings,
      notificationService: _FakeNotificationService(),
    );
    addTearDown(cubit.close);
    await cubit.initialized;
    expect(cubit.state.zmanAlerts, {
      'motzeiShabbos': const ZmanAlertPreference(
        minutesBefore: 30,
        displayName: 'מוצאי שבת',
      ),
      'motzeiYomTov': const ZmanAlertPreference(
        minutesBefore: 15,
        displayName: 'מוצאי יום טוב',
      ),
    });
    expect(cubit.state.enabledZmanim, {'motzeiShabbos', 'motzeiYomTov'});
  });

  group('CalendarCubit Jewish month navigation', () {
    late CalendarCubit cubit;

    setUp(() async {
      cubit = CalendarCubit(
        settingsRepository: _InMemorySettingsRepository(),
        notificationService: _FakeNotificationService(),
      );
      await cubit.initialized;
    });

    tearDown(() => cubit.close());

    void jumpToJewish(int year, int month, int day) {
      final date = JewishDate()..setJewishDate(year, month, day);
      cubit.jumpToDate(date.getGregorianCalendar());
    }

    test(
      'next month handles Adar I -> Adar II and no year rollover to Nissan',
      () {
        // 5784 is a leap year in the 19-year cycle
        jumpToJewish(5784, 12, 15); // Middle of Adar I

        cubit.next();
        final next = cubit.state.currentJewishDate;
        expect(next.getJewishYear(), 5784);
        expect(
          next.getJewishMonth(),
          13,
          reason: 'Should move to Adar II same year',
        );

        cubit.next();
        final afterAdarII = cubit.state.currentJewishDate;
        expect(
          afterAdarII.getJewishYear(),
          5784,
          reason: 'After Adar II go to Nissan in same Jewish year',
        );
        expect(afterAdarII.getJewishMonth(), 1);
      },
    );

    test('previous month handles Nissan -> last Adar in same year', () {
      jumpToJewish(5784, 1, 7);

      cubit.previous();
      final prev = cubit.state.currentJewishDate;
      expect(
        prev.getJewishYear(),
        5784,
        reason: 'Nissan -> Adar stays in same Jewish year',
      );
      expect(
        prev.getJewishMonth(),
        13,
        reason: '5784 is leap; previous month is Adar II',
      );
    });

    test('previous month handles Adar II -> Adar I within leap year', () {
      jumpToJewish(5784, 13, 3);

      cubit.previous();
      final prev = cubit.state.currentJewishDate;
      expect(prev.getJewishMonth(), 12);
      expect(prev.getJewishYear(), 5784);
    });
  });

  group('Calendar day transition', () {
    for (final concurrentChange in ['none', 'today', 'remoteCity', 'twice']) {
      test('רענון מתוזמן ממשיך אחרי שינוי מקביל: $concurrentChange', () async {
        final timers = <_ManualRefreshTimer>[];
        final firstScheduled = Completer<_ManualRefreshTimer>();
        final nextScheduled = Completer<_ManualRefreshTimer>();
        final alerts = _RemoteAlertsClient();
        addTearDown(alerts.controller.close);
        await runZoned(
          () async {
            final cubit = _StaleTodayCalendarCubit(alertsClient: alerts);
            addTearDown(cubit.close);
            final first = await firstScheduled.future;
            cubit.simulateSuspensionAcrossDay();
            first.fire();
            if (concurrentChange == 'today' || concurrentChange == 'twice') {
              cubit.jumpToToday();
            }
            if (concurrentChange == 'remoteCity' ||
                concurrentChange == 'twice') {
              alerts.controller.add(
                const CalendarAlertsUpdate(
                  epoch: 'remote',
                  revision: 1,
                  values: {CalendarAlertsKeys.city: 'ניו יורק'},
                ),
              );
            }
            final next = await Zone.root.run(
              () => nextScheduled.future
                  .then<_ManualRefreshTimer?>((timer) => timer)
                  .timeout(const Duration(seconds: 5), onTimeout: () => null),
            );
            expect(next, isNotNull, reason: 'נדרש טיימר לרענון היום הבא');
            if (next == null) return;
            expect(next.isActive, isTrue);
            expect(timers.where((timer) => timer.isActive), [next]);
            expect(cubit.state.calendarClockTick, 1);
            expect(
              cubit.state.todayGregorianDate,
              resolveCalendarDayForTransition(
                now: DateTime.now(),
                city: cubit.state.selectedCity,
                transition: cubit.state.dayTransition,
              ),
            );
            expect(
              cubit.state.selectedCity,
              concurrentChange == 'remoteCity' || concurrentChange == 'twice'
                  ? 'ניו יורק'
                  : 'ירושלים',
            );
          },
          zoneSpecification: ZoneSpecification(
            createTimer: (self, parent, zone, duration, callback) {
              if (duration == Duration.zero) {
                return parent.createTimer(zone, duration, callback);
              }
              final timer = _ManualRefreshTimer(callback);
              timers.add(timer);
              if (!firstScheduled.isCompleted) {
                firstScheduled.complete(timer);
              } else if (!nextScheduled.isCompleted) {
                nextScheduled.complete(timer);
              }
              return timer;
            },
          ),
        );
      });
    }

    test('sunset moves the calendar day before midnight', () {
      final jerusalem = tz.getLocation('Asia/Jerusalem');

      final beforeSunset = resolveCalendarDayForTransition(
        now: tz.TZDateTime(jerusalem, 2026, 4, 20, 18),
        city: 'ירושלים',
        transition: CalendarDayTransition.sunset,
      );
      expect(beforeSunset, DateTime(2026, 4, 20));

      final afterSunset = resolveCalendarDayForTransition(
        now: tz.TZDateTime(jerusalem, 2026, 4, 20, 20, 30),
        city: 'ירושלים',
        transition: CalendarDayTransition.sunset,
      );
      expect(afterSunset, DateTime(2026, 4, 21));
    });

    test(
      'sunset uses the selected city date, not the computer timezone date',
      () {
        final newYork = tz.getLocation('America/New_York');

        final beforeNewYorkSunset = resolveCalendarDayForTransition(
          now: tz.TZDateTime(newYork, 2026, 4, 20, 18),
          city: 'ניו יורק',
          transition: CalendarDayTransition.sunset,
        );

        expect(beforeNewYorkSunset, DateTime(2026, 4, 20));
      },
    );

    test('midnight preserves the civil date until midnight', () {
      final jerusalem = tz.getLocation('Asia/Jerusalem');

      final lateEvening = resolveCalendarDayForTransition(
        now: tz.TZDateTime(jerusalem, 2026, 4, 20, 23, 30),
        city: 'ירושלים',
        transition: CalendarDayTransition.midnight,
      );
      expect(lateEvening, DateTime(2026, 4, 20));
    });

    test('rabbeinu tam waits longer than regular sunset', () {
      final jerusalem = tz.getLocation('Asia/Jerusalem');

      final afterSunsetBeforeRabbeinuTam = resolveCalendarDayForTransition(
        now: tz.TZDateTime(jerusalem, 2026, 4, 20, 19, 45),
        city: 'ירושלים',
        transition: CalendarDayTransition.rabbeinuTam,
      );
      expect(afterSunsetBeforeRabbeinuTam, DateTime(2026, 4, 20));

      final afterRabbeinuTam = resolveCalendarDayForTransition(
        now: tz.TZDateTime(jerusalem, 2026, 4, 20, 21, 30),
        city: 'ירושלים',
        transition: CalendarDayTransition.rabbeinuTam,
      );
      expect(afterRabbeinuTam, DateTime(2026, 4, 21));
    });
  });

  group('CalendarCubit initialization', () {
    test('initialized ממתין להגדרות שמגדירות את היום הלוחי', () async {
      final settings = _DelayedSettingsRepository()
        ..selectedCity = 'ניו יורק'
        ..calendarDayTransition = 'midnight';
      final cubit = CalendarCubit(
        settingsRepository: settings,
        notificationService: _FakeNotificationService(),
      );
      var isInitialized = false;
      unawaited(cubit.initialized.then((_) => isInitialized = true));

      await Future<void>.delayed(Duration.zero);
      expect(isInitialized, isFalse);

      settings.completeLoading();
      await cubit.initialized;

      expect(cubit.state.selectedCity, 'ניו יורק');
      expect(cubit.state.dayTransition, CalendarDayTransition.midnight);
      await cubit.close();
    });
  });

  group('Calendar header Ohr prefix', () {
    test('shows Ohr prefix before 90 minute alos on the current day', () {
      final jerusalem = tz.getLocation('Asia/Jerusalem');
      final date = DateTime(2026, 4, 20);
      final state = _buildCalendarState(date);

      final shouldShow = shouldShowOhrPrefixForCalendarHeader(
        state: state,
        now: tz.TZDateTime(jerusalem, 2026, 4, 20, 3),
      );

      expect(shouldShow, isTrue);
    });

    test('does not show Ohr prefix after 90 minute alos', () {
      final jerusalem = tz.getLocation('Asia/Jerusalem');
      final date = DateTime(2026, 4, 20);
      final state = _buildCalendarState(date);

      final shouldShow = shouldShowOhrPrefixForCalendarHeader(
        state: state,
        now: tz.TZDateTime(jerusalem, 2026, 4, 20, 5),
      );

      expect(shouldShow, isFalse);
    });

    test('does not show Ohr prefix when selected date is not current day', () {
      final jerusalem = tz.getLocation('Asia/Jerusalem');
      final selected = DateTime(2026, 4, 19);
      final today = DateTime(2026, 4, 20);
      final state = _buildCalendarState(selected, today: today);

      final shouldShow = shouldShowOhrPrefixForCalendarHeader(
        state: state,
        now: tz.TZDateTime(jerusalem, 2026, 4, 20, 3),
      );

      expect(shouldShow, isFalse);
    });

    test('next refresh is scheduled for alos when it is the next boundary', () {
      final jerusalem = tz.getLocation('Asia/Jerusalem');

      final nextRefresh = nextCalendarTodayRefreshTime(
        now: tz.TZDateTime(jerusalem, 2026, 4, 20, 3),
        city: 'ירושלים',
        transition: CalendarDayTransition.sunset,
      );

      final refreshInJerusalem = tz.TZDateTime.from(nextRefresh, jerusalem);
      expect(refreshInJerusalem.year, 2026);
      expect(refreshInJerusalem.month, 4);
      expect(refreshInJerusalem.day, 20);
      expect(refreshInJerusalem.hour, 4);
    });

    test(
      'refresh in a separate isolate matches the synchronous calculation',
      () async {
        const city = 'ירושלים';
        const transition = CalendarDayTransition.sunset;
        final today = resolveCalendarDayForTransition(
          now: DateTime.now(),
          city: city,
          transition: transition,
        );

        final newDay = await computeCalendarTodayRefresh(
          city: city,
          transition: transition,
          previousToday: DateTime(2000),
        );
        expect(newDay.today, today);
        expect(
          newDay.dailyTimes,
          zmanim_helpers.calculateDailyTimes(today, city),
        );
        expect(newDay.nextRefresh.isAfter(DateTime.now()), isTrue);

        final sameDay = await computeCalendarTodayRefresh(
          city: city,
          transition: transition,
          previousToday: today,
        );
        expect(sameDay.dailyTimes, isNull);
      },
    );
  });

  group('refreshPluginEvents — race condition', () {
    test('טעינה ורענון שהתחילו לפני מחיקה לא מחזירים את האירוע', () async {
      final event = CustomEvent(
        id: 'org.example.plugin:event',
        pluginScope: 'global',
        title: 'אירוע למחיקה',
        description: '',
        createdAt: DateTime(2026),
        baseGregorianDate: DateTime(2026, 12, 20),
        baseJewishYear: 5787,
        baseJewishMonth: 10,
        baseJewishDay: 10,
        recurrenceType: RecurrenceType.none,
      );
      final initializing = Completer<List<CustomEvent>>();
      final refreshing = Completer<List<CustomEvent>>();
      final adapter = _SequencedPluginAdapter([
        initializing.future,
        Future.value([event]),
        refreshing.future,
        Future.value([]),
      ]);
      final alerts = _RemoteAlertsClient();
      final cubit = CalendarCubit(
        settingsRepository: _InMemorySettingsRepository(),
        alertsClient: alerts,
        googleCalendarService: _FakeGoogleCalendarService(),
        pluginCalendarAdapter: adapter,
      );
      addTearDown(() async {
        await cubit.close();
        await alerts.controller.close();
      });
      await Future<void>.delayed(Duration.zero);
      expect(adapter._call, 1);
      await cubit.refreshPluginEvents();
      expect(cubit.state.events.single, event);
      final staleRefresh = cubit.refreshPluginEvents();

      await cubit.deleteEvent(event.id, pluginScope: event.pluginScope);
      expect(cubit.state.events, isEmpty);
      initializing.complete([event]);
      refreshing.complete([event]);
      await cubit.initialized;
      await staleRefresh;

      expect(cubit.state.events, isEmpty);
    });

    // רגרסיה לבאג שנוצר ב-31af97e60: refreshPluginEvents קרא את state.events
    // לפני ה-await, כך שאם _initializeCalendar הסתיים ו-emit בזמן ה-await,
    // הוא היה דורס את האירועים בחזרה לרשימה ריקה.
    test(
      'שומר אירועי משתמש מהאחסון כאשר נקרא במקביל ל-_initializeCalendar',
      () async {
        final userEvent = _buildUserEvent();
        final storedJson = '[${_encodeEvent(userEvent)}]';

        // loadSettings עם עיכוב כדי להבטיח שה-_initializeCalendar יסיים ויעשה
        // emit רק לאחר שה-refreshPluginEvents כבר התחיל ותפס state ראשוני ריק.
        final settings = _SlowSettingsWithStoredEvents(eventsJson: storedJson);
        final cubit = CalendarCubit(
          settingsRepository: settings,
          notificationService: _FakeNotificationService(),
        );

        // קריאה מיידית — מדמה את הקריאה מ-postFrameCallback לפני שה-init הסתיים.
        unawaited(cubit.refreshPluginEvents());

        // המתן לסיום שניהם.
        await Future.delayed(const Duration(milliseconds: 200));

        expect(
          cubit.state.events.any((e) => e.id == userEvent.id),
          isTrue,
          reason:
              'אירוע המשתמש חייב להישמר גם כאשר refreshPluginEvents רץ במקביל',
        );

        cubit.close();
      },
    );

    test(
      'רק הקריאה האחרונה עושה emit — קריאה ישנה מבוטלת ע"י generation counter',
      () async {
        final userEvent = _buildUserEvent();
        final storedJson = '[${_encodeEvent(userEvent)}]';

        // קריאה ראשונה: מחזירה pluginA אך מתעכבת — מאפשרת לקריאה השנייה להתחיל ולסיים לפניה.
        final pluginA = _buildUserEvent(id: 'plugin:event-stale');
        // קריאה שנייה: מחזירה pluginB מיידית.
        final pluginB = _buildUserEvent(id: 'plugin:event-fresh');

        final adapter = _SequencedPluginAdapter([
          Future.delayed(const Duration(milliseconds: 80), () => [pluginA]),
          Future.value([pluginB]),
        ]);

        final settings = _SlowSettingsWithStoredEvents(eventsJson: storedJson);
        final cubit = CalendarCubit(
          settingsRepository: settings,
          notificationService: _FakeNotificationService(),
          pluginCalendarAdapter: adapter,
        );

        // המתן לאתחול מלא.
        await Future.delayed(const Duration(milliseconds: 200));

        // קריאה 1 (ישנה) מתחילה — מקבלת generation=N, ומתעכבת 80ms.
        // קריאה 2 (חדשה) מתחילה — מכניסה generation=N+1 ומבטלת את הראשונה.
        unawaited(cubit.refreshPluginEvents());
        unawaited(cubit.refreshPluginEvents());

        await Future.delayed(const Duration(milliseconds: 200));

        final ids = cubit.state.events.map((e) => e.id).toSet();
        // התוצאה הישנה (pluginA) לא אמורה להופיע — הגנרציה ביטלה אותה.
        expect(
          ids.contains(pluginA.id),
          isFalse,
          reason: 'תוצאת הקריאה הישנה לא אמורה להופיע ב-state הסופי',
        );
        // התוצאה החדשה (pluginB) חייבת להופיע.
        expect(
          ids.contains(pluginB.id),
          isTrue,
          reason: 'תוצאת הקריאה החדשה חייבת להופיע ב-state הסופי',
        );

        cubit.close();
      },
    );
  });

  group('schedulePluginEventsRefresh — איחוד פרסומים רצופים', () {
    Future<CalendarCubit> buildCubit(CalendarPluginSource adapter) async {
      final cubit = CalendarCubit(
        settingsRepository: _InMemorySettingsRepository(),
        notificationService: _FakeNotificationService(),
        googleCalendarService: _FakeGoogleCalendarService(),
        pluginCalendarAdapter: adapter,
      );
      addTearDown(cubit.close);
      await cubit.initialized;
      return cubit;
    }

    test('מאות פרסומים ברצף טוענים את האירועים פעם אחת', () async {
      final fresh = _buildUserEvent(id: 'plugin:fresh');
      final adapter = _SequencedPluginAdapter([
        Future.value([]),
        Future.value([fresh]),
      ]);
      final cubit = await buildCubit(adapter);
      final before = adapter._call;
      for (var i = 0; i < 300; i++) {
        cubit.schedulePluginEventsRefresh();
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(adapter._call - before, 1);
      expect(cubit.state.events.single.id, fresh.id);
    });

    test('פרסום בזמן טעינה גורר טעינה אחת נוספת, רק אחריה', () async {
      final loading = Completer<List<CustomEvent>>();
      final fresh = _buildUserEvent(id: 'plugin:fresh');
      final adapter = _SequencedPluginAdapter([
        Future.value([]),
        loading.future,
        Future.value([fresh]),
      ]);
      final cubit = await buildCubit(adapter);
      final before = adapter._call;
      cubit.schedulePluginEventsRefresh();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      for (var i = 0; i < 20; i++) {
        cubit.schedulePluginEventsRefresh();
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(adapter._call - before, 1);

      loading.complete([]);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(adapter._call - before, 2);
      expect(cubit.state.events.single.id, fresh.id);
    });

    test('שינוי ספר בזמן טעינה פוסל אירועים של הספר הקודם', () async {
      final loading = Completer<List<CustomEvent>>();
      final previous = _buildUserEvent(id: 'plugin:previous');
      final fresh = _buildUserEvent(id: 'plugin:fresh');
      final adapter = _SequencedPluginAdapter([
        Future.value([]),
        loading.future,
        Future.value([fresh]),
      ]);
      final cubit = await buildCubit(adapter);
      final emitted = <String>[];
      final subscription = cubit.stream.listen(
        (state) => emitted.addAll(state.events.map((event) => event.id)),
      );
      addTearDown(subscription.cancel);

      final before = adapter._call;
      cubit.schedulePluginEventsRefresh(currentBookUid: 'previous');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(adapter._call - before, 1);

      cubit.schedulePluginEventsRefresh(currentBookUid: 'current');
      loading.complete([previous]);
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(emitted, isNot(contains(previous.id)));
      expect(cubit.state.events.single.id, fresh.id);
    });
  });

  test('טעינה ארוכה של אירועי תוסף מפנה את חוט הממשק באמצע', () async {
    final adapter = PluginCalendarAdapter(
      recordsLoader: (_) async => _SlowRecords(40),
    );
    var turns = 0;
    final timer = Timer.periodic(Duration.zero, (_) => turns++);
    final events = await adapter.loadAllPluginEvents();
    timer.cancel();
    expect(events.map((e) => e.title), [for (var i = 0; i < 40; i++) '$i']);
    expect(turns, greaterThan(1));
  });

  group('refreshPluginEvents — העברת זהות הספר', () {
    test('currentBookUid מועבר למתאם התוספים', () async {
      final adapter = _RecordingPluginAdapter();
      final cubit = CalendarCubit(
        settingsRepository: _InMemorySettingsRepository(),
        notificationService: _FakeNotificationService(),
        pluginCalendarAdapter: adapter,
      );
      await Future.delayed(const Duration(milliseconds: 100));

      await cubit.refreshPluginEvents(
        currentWorkspaceId: 'ws-1',
        currentBookId: 'גיטין',
        currentBookUid: 'id:10',
      );

      expect(adapter.lastBookId, 'גיטין');
      expect(adapter.lastBookUid, 'id:10');
      expect(adapter.lastWorkspaceId, 'ws-1');

      await cubit.close();
    });
  });

  group('מחיקת אירוע של תוסף (#7429)', () {
    late Directory tempDir;
    late CalendarAlertsOwner owner;
    final db = PluginSystemDatabase.instance;
    const pluginId = 'org.example.vestot';
    const recordKey = 'evidence:1';
    const eventId = '$pluginId:$recordKey';

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('calendar_plugin_del_');
      AppPaths.debugOverrideDataRootPath(tempDir.path);
      db.resetForTests();
      await Settings.init(cacheProvider: HiveCache());
      await SettingsRepository().loadSettings();
      await Settings.setValue(CalendarAlertsKeys.enabled, false);
      owner = CalendarAlertsOwner(notifications: _FakeNotificationService());
    });

    tearDown(() async {
      await owner.idle;
      owner.dispose();
      db.resetForTests();
      await Hive.box<dynamic>(HiveCache.keyName).close();
      await Settings.init(cacheProvider: MemoryCacheProvider());
      AppPaths.debugOverrideDataRootPath(null);
      await tempDir.delete(recursive: true);
    });

    Future<void> publish(String owner, String scope, String title) =>
        db.publishRecord(
          owner,
          'calendar.event',
          scope,
          recordKey,
          jsonEncode({'title': title, 'startsAt': '2026-12-20T08:00'}),
          null,
        );

    CalendarCubit buildCubit() => CalendarCubit(
      alertsClient: LocalCalendarAlertsClient(owner),
      googleCalendarService: _FakeGoogleCalendarService(),
    );

    test('מחיקת אירוע תוסף משמרת רשומות של היקף או תוסף אחר', () async {
      final userEvent = _buildUserEvent();
      await Settings.setValue(
        CalendarAlertsKeys.events,
        jsonEncode([userEvent.toJson()]),
      );
      await publish(pluginId, 'global', 'אירוע למחיקה');
      await publish(pluginId, 'workspace:other', 'אירוע בסביבה אחרת');
      await publish('org.example.other', 'global', 'אירוע של תוסף אחר');
      await db.setPermission(pluginId, 'published_data.write', false);
      final cubit = buildCubit();
      addTearDown(cubit.close);
      await cubit.initialized;
      await cubit.refreshPluginEvents(currentWorkspaceId: 'other');
      expect(cubit.state.events.where((e) => e.id == eventId), hasLength(2));

      await cubit.deleteEvent(eventId, pluginScope: 'global');
      await owner.idle;
      await cubit.refreshPluginEvents(currentWorkspaceId: 'other');

      expect(
        cubit.state.events.map((e) => e.title),
        unorderedEquals([
          userEvent.title,
          'אירוע בסביבה אחרת',
          'אירוע של תוסף אחר',
        ]),
      );
      final records = await db.getPublishedRecordsFull('calendar.event');
      expect(
        records.map((r) => (r['plugin_id'], r['scope'])),
        unorderedEquals([
          (pluginId, 'workspace:other'),
          ('org.example.other', 'global'),
        ]),
      );

      final eventStore = Hive.box<dynamic>(HiveCache.keyName);
      expect(
        eventStore.get(CalendarAlertsKeys.events),
        jsonEncode([userEvent.toJson()]),
      );
      await cubit.deleteEvent(userEvent.id);
      expect(eventStore.get(CalendarAlertsKeys.events), '[]');
      expect(await db.getPublishedRecordsFull('calendar.event'), records);
    });

    test('כשל במחיקה משמר את האירוע ומאפשר ניסיון חוזר', () async {
      await publish(pluginId, 'global', 'אירוע למחיקה');
      final sqlite = await db.database;
      sqlite.execute("""
        CREATE TRIGGER reject_calendar_delete
        BEFORE DELETE ON plugin_published_record
        BEGIN SELECT RAISE(ABORT, 'test write failure'); END
      """);
      final cubit = buildCubit();
      addTearDown(cubit.close);
      await cubit.initialized;
      await cubit.refreshPluginEvents();

      await cubit.deleteEvent(eventId, pluginScope: 'global');
      expect(cubit.state.events.single.id, eventId);
      expect(await db.getPublishedRecordsFull('calendar.event'), hasLength(1));

      sqlite.execute('DROP TRIGGER reject_calendar_delete');
      await cubit.deleteEvent(eventId, pluginScope: 'global');
      expect(cubit.state.events, isEmpty);
      expect(await db.getPublishedRecordsFull('calendar.event'), isEmpty);
    });
  });

  group('setZmanEnabled — הפעלה/כיבוי זמנים', () {
    test('הפעלה וכיבוי מעדכנים את ה-state ושומרים ל-prefs', () async {
      final settings = _InMemorySettingsRepository();
      final cubit = CalendarCubit(
        settingsRepository: settings,
        notificationService: _FakeNotificationService(),
      );
      await Future.delayed(const Duration(milliseconds: 100));

      await cubit.setZmanEnabled('tzais', false);
      expect(cubit.state.enabledZmanim.contains('tzais'), isFalse);
      expect(settings.calendarEnabledZmanim, isNot(contains('tzais')));

      await cubit.setZmanEnabled('tzais', true);
      expect(cubit.state.enabledZmanim.contains('tzais'), isTrue);
      expect(settings.calendarEnabledZmanim, contains('tzais'));

      await cubit.close();
    });
  });

  group('changeTwelveHourClock — שעון 12 שעות', () {
    test('נטען מההגדרות, ושינוי מעדכן את ה-state ונשמר', () async {
      final settings = _InMemorySettingsRepository()
        ..calendarTwelveHourClock = true;
      final cubit = CalendarCubit(
        settingsRepository: settings,
        notificationService: _FakeNotificationService(),
      );
      await cubit.initialized;
      expect(cubit.state.twelveHourClock, isTrue);

      await cubit.changeTwelveHourClock(false);
      expect(cubit.state.twelveHourClock, isFalse);
      expect(settings.calendarTwelveHourClock, isFalse);

      await cubit.close();
    });
  });

  group('CustomEvent JSON — תאריך סיום (מרובה-ימים)', () {
    test('roundtrip שומר endGregorianDate', () {
      final base = DateTime(2026, 5, 15);
      final jewish = JewishDate.fromDateTime(base);
      final event = CustomEvent(
        id: 'e1',
        title: 'כנס',
        description: '',
        createdAt: DateTime(2026, 5, 1),
        baseGregorianDate: base,
        baseJewishYear: jewish.getJewishYear(),
        baseJewishMonth: jewish.getJewishMonth(),
        baseJewishDay: jewish.getJewishDayOfMonth(),
        recurrenceType: RecurrenceType.none,
        endGregorianDate: DateTime(2026, 5, 18),
      );

      final decoded = CustomEvent.fromJson(
        jsonDecode(jsonEncode(event.toJson())),
      );
      expect(decoded.endGregorianDate, DateTime(2026, 5, 18));
    });

    test('קובץ ישן ללא endGregorianDate נטען עם null (תאימות לאחור)', () {
      final oldJson = {
        'id': 'e2',
        'title': 'ישן',
        'description': '',
        'createdAt': DateTime(2026, 5, 1).millisecondsSinceEpoch,
        'baseGregorianDate': DateTime(2026, 5, 15).millisecondsSinceEpoch,
        'baseJewishYear': 5786,
        'baseJewishMonth': 2,
        'baseJewishDay': 1,
        'recurrenceType': RecurrenceType.none.index,
      };

      final decoded = CustomEvent.fromJson(oldJson);
      expect(decoded.endGregorianDate, isNull);
    });
  });

  group('CustomEvent JSON — שעת סיום', () {
    test('roundtrip שומר endTime', () {
      final event = _buildUserEvent().copyWith(
        eventTime: () => const TimeOfDay(hour: 9, minute: 30),
        endTime: () => const TimeOfDay(hour: 11, minute: 15),
      );

      final decoded = CustomEvent.fromJson(
        jsonDecode(jsonEncode(event.toJson())),
      );
      expect(decoded.eventTime, const TimeOfDay(hour: 9, minute: 30));
      expect(decoded.endTime, const TimeOfDay(hour: 11, minute: 15));
    });

    test('קובץ ישן ללא endTime נטען עם null', () {
      final json = _buildUserEvent().toJson()..remove('endTime');
      expect(CustomEvent.fromJson(json).endTime, isNull);
    });

    test('copyWith מאפשר להסיר במפורש את שעת ההתחלה והסיום', () {
      final event = _buildUserEvent().copyWith(
        eventTime: () => const TimeOfDay(hour: 9, minute: 30),
        endTime: () => const TimeOfDay(hour: 11, minute: 15),
      );

      final cleared = event.copyWith(
        eventTime: () => null,
        endTime: () => null,
      );

      expect(cleared.eventTime, isNull);
      expect(cleared.endTime, isNull);
    });
  });

  group('CustomEvent JSON — צבע אירוע (colorIndex)', () {
    test('roundtrip שומר colorIndex', () {
      final event = _buildUserEvent().copyWith(colorIndex: () => 3);
      final decoded = CustomEvent.fromJson(
        jsonDecode(jsonEncode(event.toJson())),
      );
      expect(decoded.colorIndex, 3);
    });

    test('roundtrip שומר מזהה Google וצבע שעבר בירושה', () {
      final event = _buildUserEvent().copyWith(
        googleColorId: () => '7',
        inheritedColorIndex: () => 3,
      );
      final decoded = CustomEvent.fromJson(
        jsonDecode(jsonEncode(event.toJson())),
      );

      expect(decoded.googleColorId, '7');
      expect(decoded.inheritedColorIndex, 3);
      expect(decoded.displayColorIndex, 3);
    });

    test('קובץ ישן ללא colorIndex נטען עם null (תאימות לאחור)', () {
      final oldJson = {
        'id': 'e3',
        'title': 'ישן',
        'description': '',
        'createdAt': DateTime(2026, 5, 1).millisecondsSinceEpoch,
        'baseGregorianDate': DateTime(2026, 5, 15).millisecondsSinceEpoch,
        'baseJewishYear': 5786,
        'baseJewishMonth': 2,
        'baseJewishDay': 1,
        'recurrenceType': RecurrenceType.none.index,
      };

      final decoded = CustomEvent.fromJson(oldJson);
      expect(decoded.colorIndex, isNull);
    });
  });

  group('CustomEvent.copyWith — colorIndex עם ValueGetter', () {
    final event = _buildUserEvent().copyWith(colorIndex: () => 5);

    test('איפוס מפורש ל-null', () {
      final cleared = event.copyWith(colorIndex: () => null);
      expect(cleared.colorIndex, isNull);
    });
  });

  group('eventsForDate — טווח אירוע מרובה-ימים', () {
    test('אירוע עם תאריך סיום מופיע בכל יום שבטווח בלבד', () async {
      final settings = _InMemorySettingsRepository();
      final cubit = CalendarCubit(
        settingsRepository: settings,
        notificationService: _FakeNotificationService(),
      );
      await Future.delayed(const Duration(milliseconds: 100));

      await cubit.addEvent(
        title: 'טיול',
        baseGregorianDate: DateTime(2026, 5, 15),
        recurrenceType: RecurrenceType.none,
        endGregorianDate: DateTime(2026, 5, 17),
        colorIndex: 2,
      );

      bool hasTiyul(DateTime d) =>
          cubit.eventsForDate(d).any((e) => e.title == 'טיול');

      expect(hasTiyul(DateTime(2026, 5, 14)), isFalse);
      expect(hasTiyul(DateTime(2026, 5, 15)), isTrue);
      expect(hasTiyul(DateTime(2026, 5, 16)), isTrue);
      expect(hasTiyul(DateTime(2026, 5, 17)), isTrue);
      expect(hasTiyul(DateTime(2026, 5, 18)), isFalse);

      // האירוע נשמר בפועל לאחסון, כולל השדות החדשים
      final saved = (jsonDecode(settings.savedEventsJson) as List)
          .cast<Map<String, dynamic>>();
      final savedEvent = saved.singleWhere((e) => e['title'] == 'טיול');
      expect(
        savedEvent['endGregorianDate'],
        DateTime(2026, 5, 17).millisecondsSinceEpoch,
      );
      expect(savedEvent['colorIndex'], 2);

      await cubit.close();
    });

    test('אירוע ללא תאריך סיום מופיע ביום ההתחלה בלבד', () async {
      final cubit = CalendarCubit(
        settingsRepository: _InMemorySettingsRepository(),
        notificationService: _FakeNotificationService(),
      );
      await Future.delayed(const Duration(milliseconds: 100));

      await cubit.addEvent(
        title: 'יום אחד',
        baseGregorianDate: DateTime(2026, 5, 15),
        recurrenceType: RecurrenceType.none,
      );

      bool hasEvent(DateTime d) =>
          cubit.eventsForDate(d).any((e) => e.title == 'יום אחד');

      expect(hasEvent(DateTime(2026, 5, 15)), isTrue);
      expect(hasEvent(DateTime(2026, 5, 16)), isFalse);

      await cubit.close();
    });

    test('אירוע חוזר נפסק בתאריך הסיום ואינו מופיע לפני תחילתו', () async {
      final cubit = CalendarCubit(
        settingsRepository: _InMemorySettingsRepository(),
        notificationService: _FakeNotificationService(),
      );
      await Future.delayed(const Duration(milliseconds: 100));

      await cubit.addEvent(
        title: 'שיעור שבועי',
        baseGregorianDate: DateTime(2026, 5, 15),
        recurrenceType: RecurrenceType.weekly,
        recurrenceEndDate: DateTime(2026, 5, 29),
        eventTime: const TimeOfDay(hour: 20, minute: 0),
        endTime: const TimeOfDay(hour: 21, minute: 0),
      );

      bool hasEvent(DateTime date) => cubit
          .eventsForDate(date)
          .any((event) => event.title == 'שיעור שבועי');

      expect(hasEvent(DateTime(2026, 5, 8)), isFalse);
      expect(hasEvent(DateTime(2026, 5, 15)), isTrue);
      expect(hasEvent(DateTime(2026, 5, 22)), isTrue);
      expect(hasEvent(DateTime(2026, 5, 29)), isTrue);
      expect(hasEvent(DateTime(2026, 6, 5)), isFalse);

      await cubit.close();
    });

    test(
      'אירוע שנתי חוזר עם טווח ימים מופיע בכל הטווח וגם בשנים הבאות',
      () async {
        final cubit = CalendarCubit(
          settingsRepository: _InMemorySettingsRepository(),
          notificationService: _FakeNotificationService(),
        );
        await Future.delayed(const Duration(milliseconds: 100));

        await cubit.addEvent(
          title: 'בין הזמנים',
          baseGregorianDate: DateTime(2026, 8, 3),
          recurrenceType: RecurrenceType.annualGregorian,
          endGregorianDate: DateTime(2026, 8, 13),
        );

        bool has(DateTime d) =>
            cubit.eventsForDate(d).any((e) => e.title == 'בין הזמנים');

        expect(has(DateTime(2026, 8, 2)), isFalse);
        expect(has(DateTime(2026, 8, 3)), isTrue);
        expect(has(DateTime(2026, 8, 8)), isTrue);
        expect(has(DateTime(2026, 8, 13)), isTrue);
        expect(has(DateTime(2026, 8, 14)), isFalse);
        expect(has(DateTime(2027, 8, 3)), isTrue);
        expect(has(DateTime(2027, 8, 10)), isTrue);
        expect(has(DateTime(2027, 8, 14)), isFalse);

        await cubit.close();
      },
    );

    test(
      'אירוע שנתי-עברי חוזר עם טווח ימים מופיע בטווח גם בשנה העברית הבאה',
      () async {
        final cubit = CalendarCubit(
          settingsRepository: _InMemorySettingsRepository(),
          notificationService: _FakeNotificationService(),
        );
        await Future.delayed(const Duration(milliseconds: 100));

        final base = DateTime(2026, 7, 24);
        await cubit.addEvent(
          title: 'בין הזמנים עברי',
          baseGregorianDate: base,
          recurrenceType: RecurrenceType.annualHebrew,
          endGregorianDate: base.add(const Duration(days: 3)),
        );

        bool has(DateTime d) =>
            cubit.eventsForDate(d).any((e) => e.title == 'בין הזמנים עברי');

        expect(has(base.subtract(const Duration(days: 1))), isFalse);
        expect(has(base), isTrue);
        expect(has(base.add(const Duration(days: 3))), isTrue);
        expect(has(base.add(const Duration(days: 4))), isFalse);

        // אותו יום עברי בשנה הבאה, כולל הטווח שאחריו
        final baseJd = JewishDate.fromDateTime(base);
        final nextYearStart =
            (JewishDate()..setJewishDate(
                  baseJd.getJewishYear() + 1,
                  baseJd.getJewishMonth(),
                  baseJd.getJewishDayOfMonth(),
                ))
                .getGregorianCalendar();
        expect(has(nextYearStart), isTrue);
        expect(has(nextYearStart.add(const Duration(days: 3))), isTrue);
        expect(has(nextYearStart.add(const Duration(days: 4))), isFalse);

        await cubit.close();
      },
    );

    test('סוף החזרה חוסם מופעים עתידיים אך לא את טווח המופע האחרון', () async {
      final cubit = CalendarCubit(
        settingsRepository: _InMemorySettingsRepository(),
        notificationService: _FakeNotificationService(),
      );
      await Future.delayed(const Duration(milliseconds: 100));

      await cubit.addEvent(
        title: 'טווח שבועי',
        baseGregorianDate: DateTime(2026, 5, 15),
        recurrenceType: RecurrenceType.weekly,
        endGregorianDate: DateTime(2026, 5, 17),
        recurrenceEndDate: DateTime(2026, 5, 22),
      );

      bool has(DateTime d) =>
          cubit.eventsForDate(d).any((e) => e.title == 'טווח שבועי');

      expect(has(DateTime(2026, 5, 16)), isTrue);
      // המופע שמתחיל ב-22/5 עוד בתוקף, וטווחו נמשך אחרי סוף החזרה
      expect(has(DateTime(2026, 5, 24)), isTrue);
      // המופע הבא (29/5) כבר אחרי סוף החזרה
      expect(has(DateTime(2026, 5, 29)), isFalse);

      await cubit.close();
    });
  });

  group(
    'eventsForDate (issue: סריקה מלאה של כל האירועים בכל תא בתצוגת חודש)',
    () {
      // רשת של 42 ימים החוצה את מעבר שעון הקיץ בסוף מרץ.
      List<DateTime> monthGridDays() {
        final days = <DateTime>[];
        var d = DateTime(2026, 3, 1);
        for (var i = 0; i < 42; i++) {
          days.add(d.add(Duration(days: i)));
        }
        return days;
      }

      // האירועים החד־פעמיים נמצאים ברשת כדי שהשוואת התוצאות אינה ריקה.
      List<CustomEvent> buildManyEvents(
        int count, {
        required double recurringFraction,
      }) {
        final gridStart = monthGridDays().first;
        final events = <CustomEvent>[];
        final recurringCount = (count * recurringFraction).round();
        for (var i = 0; i < count; i++) {
          final isRecurring = i < recurringCount;
          events.add(
            CustomEvent(
              id: 'evt-$i',
              title: 'אירוע מספר $i',
              description: 'תיאור $i',
              createdAt: DateTime(2026, 1, 1),
              baseGregorianDate: gridStart.add(Duration(days: i % 42)),
              baseJewishYear: 5786,
              baseJewishMonth: 1 + (i % 12),
              baseJewishDay: 1 + (i % 28),
              recurrenceType: isRecurring
                  ? RecurrenceType.values[1 +
                        (i % (RecurrenceType.values.length - 1))]
                  : RecurrenceType.none,
            ),
          );
        }
        return events;
      }

      // מימוש הלוגיקה הישנה: סריקה מלאה של כל האירועים לכל יום בנפרד,
      // בלי שום אינדקס או קאשינג.
      List<CustomEvent> eventsForDateLegacy(
        List<CustomEvent> all,
        DateTime date,
      ) {
        return all.where((e) => e.occursOn(date)).toList()
          ..sort(compareCalendarEventsByTime);
      }

      Future<CalendarCubit> cubitWithEvents(List<CustomEvent> events) async {
        final settings = _InMemorySettingsRepository();
        settings.storedEventsJson = jsonEncode(
          events.map((e) => e.toJson()).toList(),
        );
        final cubit = CalendarCubit(
          settingsRepository: settings,
          notificationService: _FakeNotificationService(),
          pluginCalendarAdapter: _SequencedPluginAdapter([Future.value([])]),
        );
        await cubit.initialized;
        return cubit;
      }

      test('מיון אירועים שווים שומר על הסדר של המסלול המקורי', () async {
        for (final count in [2, 40]) {
          final day = DateTime(2026, 3, 2);
          final events = [
            for (var i = 0; i < count; i++)
              _buildUserEvent(id: 'tie-$i').copyWith(
                title: 'אותה כותרת',
                baseGregorianDate: day,
                eventTime: () => const TimeOfDay(hour: 10, minute: 30),
                recurrenceType: i.isEven
                    ? RecurrenceType.weekly
                    : RecurrenceType.none,
              ),
          ];
          final cubit = await cubitWithEvents(events);
          try {
            expect(
              cubit.eventsForDate(day).map((e) => e.id),
              eventsForDateLegacy(events, day).map((e) => e.id),
            );
          } finally {
            await cubit.close();
          }
        }
      });

      test('אירוע ארוך נבדק רק לתאריכים שנצפו ונשמר לרינדור חוזר', () async {
        final event = _CountingEvent(
          start: DateTime(2010, 1, 1),
          end: DateTime(2011, 1, 2),
        );
        final cubit = CalendarCubit(
          settingsRepository: _InMemorySettingsRepository(),
          notificationService: _FakeNotificationService(),
          pluginCalendarAdapter: _SequencedPluginAdapter([
            Future.value([event]),
          ]),
        );
        await cubit.initialized;
        try {
          final days = monthGridDays();
          for (final day in days) {
            expect(cubit.eventsForDate(day), isEmpty);
          }
          expect(event.occurrenceChecks, days.length);
          for (final day in days) {
            expect(cubit.eventsForDate(day), isEmpty);
          }
          expect(event.occurrenceChecks, days.length);

          for (var i = 42; i < 100; i++) {
            cubit.eventsForDate(DateTime(2026, 3, 1 + i));
          }
          expect(event.occurrenceChecks, 100);
          cubit.eventsForDate(days.first);
          expect(event.occurrenceChecks, 101);
        } finally {
          await cubit.close();
        }
      });

      test('תוצאת eventsForDate זהה למימוש הישן על כל ימי החודש', () async {
        final events = buildManyEvents(300, recurringFraction: 0.1);
        final cubit = await cubitWithEvents(events);

        for (final day in monthGridDays()) {
          final current = cubit.eventsForDate(day).map((e) => e.id).toList();
          final legacy = eventsForDateLegacy(
            events,
            day,
          ).map((e) => e.id).toList();
          expect(current, legacy, reason: 'יום $day');
        }

        await cubit.close();
      });

      test(
        'המטמון מתעדכן בהוספה, שינוי ומחיקה ואינו משתנה בידי הקורא',
        () async {
          final day = DateTime(2026, 3, 2);
          final nextDay = DateTime(2026, 3, 3);
          final cubit = await cubitWithEvents([]);
          try {
            expect(cubit.eventsForDate(day), isEmpty);
            await cubit.addEvent(
              title: 'אירוע חדש',
              baseGregorianDate: day,
              recurrenceType: RecurrenceType.none,
            );
            final event = cubit.state.events.single;
            expect(cubit.eventsForDate(day), [event]);
            cubit.eventsForDate(day).clear();
            expect(cubit.eventsForDate(day), [event]);
            expect(cubit.eventsForDate(nextDay), isEmpty);

            final updated = event.copyWith(baseGregorianDate: nextDay);
            await cubit.updateEvent(updated);
            expect(cubit.eventsForDate(day), isEmpty);
            expect(cubit.eventsForDate(nextDay), [updated]);

            await cubit.deleteEvent(event.id);
            expect(cubit.eventsForDate(nextDay), isEmpty);
          } finally {
            await cubit.close();
          }
        },
      );

      test(
        'טווחים וגבולות תאריך נשארים שקולים גם לאחר פינוי מהמטמון',
        () async {
          final events = [
            for (final month in [3, 10])
              for (final duration in [-2, 0, 1, 7, 365, 400])
                _buildUserEvent(id: '$month/$duration').copyWith(
                  baseGregorianDate: DateTime(2026, month, 24),
                  endGregorianDate: () => DateTime(2026, month, 24 + duration),
                ),
          ];
          final cubit = await cubitWithEvents(events);
          try {
            for (var i = -1; i < 780; i++) {
              final day = DateTime(2026, 3, 23 + i);
              final expected = eventsForDateLegacy(events, day);
              expect(cubit.eventsForDate(day), expected, reason: '$day');
              expect(
                cubit.eventsForDate(DateTime.utc(day.year, day.month, day.day)),
                expected,
              );
            }
          } finally {
            await cubit.close();
          }
        },
      );

      test(
        'רינדור רשת חודש שלמה מהיר משמעותית מסריקה מלאה בכל יום',
        () async {
          final events = buildManyEvents(300, recurringFraction: 0.1);
          final cubit = await cubitWithEvents(events);
          final days = monthGridDays();

          // חימום
          for (final d in days) {
            cubit.eventsForDate(d);
            eventsForDateLegacy(events, d);
          }

          final legacySw = Stopwatch()..start();
          for (final d in days) {
            eventsForDateLegacy(events, d);
          }
          legacySw.stop();

          final currentSw = Stopwatch()..start();
          for (final d in days) {
            cubit.eventsForDate(d);
          }
          currentSw.stop();

          final legacyMicros = legacySw.elapsedMicroseconds;
          final currentMicros = currentSw.elapsedMicroseconds;

          // סף שמרני כדי לא להיות תלוי-רעש ב-CI.
          expect(
            currentMicros * 2,
            lessThan(legacyMicros),
            reason: 'legacy=$legacyMicros µs, current=$currentMicros µs',
          );

          await cubit.close();
        },
      );
    },
  );

  group('הגירת JSON ישן — endGregorianDate ששימש כסוף חזרה', () {
    test('טווח ארוך מהמחזור נודד ל-recurrenceEndDate', () {
      final json =
          _buildUserEvent()
              .copyWith(
                recurrenceType: RecurrenceType.weekly,
                endGregorianDate: () => DateTime(2026, 5, 29),
              )
              .toJson()
            ..remove('recurrenceEndDate');
      final decoded = CustomEvent.fromJson(json);
      expect(decoded.recurrenceEndDate, DateTime(2026, 5, 29));
      expect(decoded.endGregorianDate, isNull);
    });

    test('טווח קצר מהמחזור נשאר כמשך האירוע', () {
      final json =
          _buildUserEvent()
              .copyWith(
                recurrenceType: RecurrenceType.annualGregorian,
                endGregorianDate: () => DateTime(2026, 5, 20),
              )
              .toJson()
            ..remove('recurrenceEndDate');
      final decoded = CustomEvent.fromJson(json);
      expect(decoded.endGregorianDate, DateTime(2026, 5, 20));
      expect(decoded.recurrenceEndDate, isNull);
    });

    test('פורמט חדש (המפתח קיים) אינו מוגר', () {
      final decoded = CustomEvent.fromJson(
        _buildUserEvent()
            .copyWith(
              recurrenceType: RecurrenceType.weekly,
              endGregorianDate: () => DateTime(2026, 5, 17),
            )
            .toJson(),
      );
      expect(decoded.endGregorianDate, DateTime(2026, 5, 17));
      expect(decoded.recurrenceEndDate, isNull);
    });

    test('roundtrip שומר recurrenceEndDate', () {
      final decoded = CustomEvent.fromJson(
        jsonDecode(
          _encodeEvent(
            _buildUserEvent().copyWith(
              recurrenceType: RecurrenceType.weekly,
              recurrenceEndDate: () => DateTime(2026, 8, 31),
            ),
          ),
        ),
      );
      expect(decoded.recurrenceEndDate, DateTime(2026, 8, 31));
    });
  });

  group('CustomEvent.copyWith — endGregorianDate עם ValueGetter', () {
    final event = _buildUserEvent().copyWith(
      endGregorianDate: () => DateTime(2026, 5, 18),
    );

    test('איפוס מפורש ל-null', () {
      final cleared = event.copyWith(endGregorianDate: () => null);
      expect(cleared.endGregorianDate, isNull);
    });

    test('recurringYears מתאפס במפורש ל-null', () {
      final limited = event.copyWith(recurringYears: () => 5);
      expect(limited.recurringYears, 5);
      expect(
        limited.copyWith(recurringYears: () => null).recurringYears,
        isNull,
      );
    });
  });

  group('המרות גוגל — exclusive end', () {
    final google = GoogleCalendarRepository(_FakeGoogleCalendarService());

    cal.Event allDayEvent(DateTime start, DateTime end) => cal.Event()
      ..summary = 'אירוע'
      ..start = (cal.EventDateTime()..date = start)
      ..end = (cal.EventDateTime()..date = end);

    cal.Event timedEvent(DateTime start, DateTime end) => cal.Event()
      ..summary = 'אירוע'
      ..start = (cal.EventDateTime()..dateTime = start)
      ..end = (cal.EventDateTime()..dateTime = end);

    test('יום-שלם רב-ימי: end בלעדי מוחסר יום', () {
      final mapped = google.fromGoogleEvent(
        allDayEvent(DateTime(2026, 5, 15), DateTime(2026, 5, 18)),
      );
      expect(mapped!.endGregorianDate, DateTime(2026, 5, 17));
    });

    test('יום-שלם בן-יום: end = start+1 נשמר כ-null', () {
      final mapped = google.fromGoogleEvent(
        allDayEvent(DateTime(2026, 5, 15), DateTime(2026, 5, 16)),
      );
      expect(mapped!.endGregorianDate, isNull);
    });

    test('timed רב-ימי: היום האחרון נשמר כפי שהוא', () {
      final mapped = google.fromGoogleEvent(
        timedEvent(DateTime(2026, 5, 15, 22), DateTime(2026, 5, 17, 10)),
      );
      expect(mapped!.endGregorianDate, DateTime(2026, 5, 17));
    });

    test('timed שמסתיים בדיוק בחצות שומר את תאריך הסיום', () {
      final mapped = google.fromGoogleEvent(
        timedEvent(DateTime(2026, 5, 15, 22), DateTime(2026, 5, 16)),
      );
      expect(mapped!.endGregorianDate, DateTime(2026, 5, 16));
      expect(mapped.endTime, const TimeOfDay(hour: 0, minute: 0));
    });

    test('timed רב-ימי שמסתיים בחצות שומר את יום הסיום המדויק', () {
      final mapped = google.fromGoogleEvent(
        timedEvent(DateTime(2026, 5, 15, 22), DateTime(2026, 5, 18)),
      );
      expect(mapped!.endGregorianDate, DateTime(2026, 5, 18));
    });

    test('Google BYDAY roundtrip preserves selected weekdays', () {
      final event = _buildUserEvent().copyWith(
        recurrenceType: RecurrenceType.weekly,
        weeklyDays: () => [DateTime.monday, DateTime.wednesday],
      );
      final googleEvent = google.toGoogleEvent(event, 'Asia/Jerusalem');
      expect(googleEvent.recurrence!.single, contains('BYDAY=MO,WE'));
      final restored = google.fromGoogleEvent(googleEvent)!;
      expect(restored.recurrenceType, RecurrenceType.weekly);
      expect(restored.weeklyDays, [DateTime.monday, DateTime.wednesday]);
      expect(restored.occursOn(DateTime(2026, 5, 18)), isTrue);
      expect(restored.occursOn(DateTime(2026, 5, 19)), isFalse);
    });

    test('כתיבה לגוגל: end = היום האחרון + יום (בלעדי)', () {
      final event = _buildUserEvent().copyWith(
        endGregorianDate: () => DateTime(2026, 5, 17),
      );
      final gEvent = google.toGoogleEvent(event, 'Asia/Jerusalem');
      expect(gEvent.end!.date, DateTime(2026, 5, 18));
    });

    test('כתיבה לגוגל ללא טווח: end = start + יום', () {
      final gEvent = google.toGoogleEvent(_buildUserEvent(), 'Asia/Jerusalem');
      expect(gEvent.end!.date, DateTime(2026, 5, 16));
    });

    test('מיזוג אירוע Google מעדכן צבע אירוע ואת הטווח', () {
      final local = _buildUserEvent().copyWith(
        googleEventId: 'g-1',
        colorIndex: () => 4,
        endGregorianDate: () => DateTime(2026, 5, 17),
      );

      // אירוע גוגל יום-שלם עם end בלעדי 18 = יום אחרון 17 (אותו טווח)
      final gEvent = allDayEvent(DateTime(2026, 5, 15), DateTime(2026, 5, 18))
        ..id = 'g-1'
        ..summary = 'כותרת מעודכנת'
        ..colorId = '7';

      final merged = google.mergeGoogleEventPages(
        [local],
        [
          [gEvent],
        ],
      );

      expect(merged, hasLength(1));
      expect(merged.first.title, 'כותרת מעודכנת');
      expect(
        merged.first.colorIndex,
        5,
        reason: 'colorId=7 של Google הוא תכלת בפלטה המקומית',
      );
      expect(merged.first.googleColorId, '7');
      expect(merged.first.endGregorianDate, DateTime(2026, 5, 17));
    });

    test('מיזוג כמה דפים אינו משכפל אירוע שהופיע בשניהם', () {
      final firstPageEvent =
          allDayEvent(
              DateTime(2026, 5, 15),
              DateTime(2026, 5, 16),
            )
            ..id = 'g-paged'
            ..summary = 'כותרת ראשונה';
      final secondPageEvent =
          allDayEvent(
              DateTime(2026, 5, 15),
              DateTime(2026, 5, 16),
            )
            ..id = 'g-paged'
            ..summary = 'כותרת מעודכנת';

      final merged = google.mergeGoogleEventPages(
        const [],
        [
          [firstPageEvent],
          [secondPageEvent],
        ],
      );

      expect(merged, hasLength(1));
      expect(merged.single.title, 'כותרת מעודכנת');
      expect(merged.single.googleEventId, 'g-paged');
    });

    test('אירוע שנמחק בלוח אחד ועדיין פעיל בלוח נבחר אחר נשאר', () {
      final local = _buildUserEvent().copyWith(googleEventId: 'g-shared');
      final active = allDayEvent(DateTime(2026, 5, 15), DateTime(2026, 5, 16))
        ..id = 'g-shared';
      final cancelled = cal.Event()
        ..id = 'g-shared'
        ..status = 'cancelled';

      for (final pages in [
        [
          [cancelled],
          [active],
        ],
        [
          [active],
          [cancelled],
        ],
      ]) {
        final merged = google.mergeGoogleEventPages([local], pages);
        expect(merged.map((e) => e.googleEventId), ['g-shared']);
      }
      expect(
        google.mergeGoogleEventPages(
          [local],
          [
            [cancelled],
          ],
        ),
        isEmpty,
      );
    });

    test('מופע שבוטל בגוגל אינו מוחק סדרה מקומית ואירוע שלא סונכרן', () {
      final series = _buildUserEvent(id: 'series').copyWith(
        recurrenceType: RecurrenceType.annualGregorian,
        googleEventId: 'g-series_20260515',
      );
      final unsynced = _buildUserEvent(id: 'unsynced');
      final cancelled = cal.Event()
        ..id = 'g-series_20260515'
        ..recurringEventId = 'g-series'
        ..status = 'cancelled';

      final merged = google.mergeGoogleEventPages(
        [series, unsynced],
        [
          [cancelled],
        ],
      );

      expect(merged.map((e) => e.id), ['series', 'unsynced']);
    });

    // רגרסיה ל-DST: חשבון Duration של 24ש סביב יום מעבר שעון מזיז יום.
    // במכונה באזור זמן ישראל הבדיקות תופסות את הבאג; באחרות עוברות טריוויאלית.
    test('roundtrip סביב סוף שעון קיץ (אוקטובר)', () {
      final event = _buildUserEvent().copyWith(
        baseGregorianDate: DateTime(2026, 10, 23),
        endGregorianDate: () => DateTime(2026, 10, 25),
      );
      final gEvent = google.toGoogleEvent(event, 'Asia/Jerusalem');
      expect(gEvent.end!.date, DateTime(2026, 10, 26));

      final mapped = google.fromGoogleEvent(gEvent);
      expect(mapped!.endGregorianDate, DateTime(2026, 10, 25));
    });

    test('roundtrip סביב תחילת שעון קיץ (מרץ)', () {
      final event = _buildUserEvent().copyWith(
        baseGregorianDate: DateTime(2026, 3, 26),
        endGregorianDate: () => DateTime(2026, 3, 28),
      );
      final gEvent = google.toGoogleEvent(event, 'Asia/Jerusalem');
      expect(gEvent.end!.date, DateTime(2026, 3, 29));

      final mapped = google.fromGoogleEvent(gEvent);
      expect(mapped!.endGregorianDate, DateTime(2026, 3, 28));
    });

    test('קריאה מגוגל: יום-שלם שמסתיים מיד אחרי מעבר שעון (מרץ)', () {
      final mapped = google.fromGoogleEvent(
        allDayEvent(DateTime(2026, 3, 26), DateTime(2026, 3, 28)),
      );
      expect(mapped!.endGregorianDate, DateTime(2026, 3, 27));
    });

    test('אירוע מתוזמן חוזר נכתב עם שעת סיום וצבע ל-Google', () {
      final event = _buildUserEvent().copyWith(
        recurrenceType: RecurrenceType.weekly,
        eventTime: () => const TimeOfDay(hour: 9, minute: 30),
        endTime: () => const TimeOfDay(hour: 11, minute: 15),
        colorIndex: () => 5,
        recurrenceEndDate: () => DateTime(2026, 8, 31),
      );

      final googleEvent = google.toGoogleEvent(event, 'Asia/Jerusalem');

      expect(googleEvent.start!.dateTime, isNotNull);
      expect(googleEvent.start!.dateTime!.hour, 9);
      expect(googleEvent.start!.dateTime!.minute, 30);
      expect(googleEvent.end!.dateTime!.hour, 11);
      expect(googleEvent.end!.dateTime!.minute, 15);
      expect(googleEvent.colorId, '7');
      expect(googleEvent.recurrence!.single, contains('UNTIL=20260831'));
    });

    test('צבע יומן יורש רק כשלא הוגדר צבע באירוע Google', () {
      final mapped = google.fromGoogleEvent(
        allDayEvent(DateTime(2026, 5, 15), DateTime(2026, 5, 16)),
        inheritedColorIndex: 3,
      );
      expect(mapped!.colorIndex, isNull);
      expect(mapped.inheritedColorIndex, 3);
      expect(mapped.displayColorIndex, 3);

      final written = google.toGoogleEvent(mapped, 'Asia/Jerusalem');
      expect(
        written.colorId,
        isNull,
        reason: 'צבע יורש אינו הופך לצבע אירוע מפורש בעת כתיבה חזרה',
      );
    });

    test('תאריך UNTIL של Google מגביל אירוע חוזר', () {
      final event = timedEvent(
        DateTime(2026, 5, 15, 9),
        DateTime(2026, 5, 15, 10),
      )..recurrence = ['RRULE:FREQ=WEEKLY;UNTIL=20260831T205959Z'];

      final mapped = google.fromGoogleEvent(event);

      expect(mapped!.recurrenceType, RecurrenceType.weekly);
      expect(mapped.recurrenceEndDate, DateTime(2026, 8, 31));
      expect(mapped.endGregorianDate, isNull);
    });
  });

  group('CustomEvent notificationMinutes serialization', () {
    test('round-trips notificationMinutes through toJson/fromJson', () {
      final event = _buildUserEvent().copyWith(notificationMinutes: 1440);
      final decoded = CustomEvent.fromJson(jsonDecode(_encodeEvent(event)));
      expect(decoded.notificationMinutes, 1440);
    });

    test('legacy JSON without notificationMinutes decodes to null', () {
      final json = _buildUserEvent().toJson()..remove('notificationMinutes');
      expect(CustomEvent.fromJson(json).notificationMinutes, isNull);
    });
  });

  group('disconnectGoogleCalendar', () {
    late _InMemorySettingsRepository settings;
    late _FakeGoogleCalendarService google;
    late CalendarCubit cubit;

    setUp(() async {
      final importedFromGoogle = _buildUserEvent(
        id: 'g-imported',
      ).copyWith(title: 'יובא מגוגל', googleEventId: 'g-imported');
      final createdInOtzaria = _buildUserEvent(
        id: 'otzaria-local',
      ).copyWith(title: 'נוצר באוצריא', googleEventId: 'g-remote-copy');
      final plainLocal = _buildUserEvent(
        id: 'plain-local',
      ).copyWith(title: 'ללא גוגל');

      settings = _InMemorySettingsRepository();
      settings.storedEventsJson = jsonEncode(
        [
          importedFromGoogle,
          createdInOtzaria,
          plainLocal,
        ].map((e) => e.toJson()).toList(),
      );
      google = _FakeGoogleCalendarService();
      cubit = CalendarCubit(
        settingsRepository: settings,
        notificationService: _FakeNotificationService(),
        googleCalendarService: google,
      );
      await cubit.initialized;
    });

    tearDown(() => cubit.close());

    test('מוחק את האירועים שיובאו מגוגל ומשאיר את שאר האירועים', () async {
      expect(cubit.state.events.length, 3);

      await cubit.disconnectGoogleCalendar();

      expect(google.signedOut, isTrue);
      expect(cubit.state.googleCalendarConnected, isFalse);
      expect(
        cubit.state.events.map((e) => e.id),
        unorderedEquals(['otzaria-local', 'plain-local']),
      );
    });

    test('הרשימה המעודכנת נשמרת לאחסון', () async {
      await cubit.disconnectGoogleCalendar();

      final saved = (jsonDecode(settings.savedEventsJson) as List)
          .map((e) => (e as Map<String, dynamic>)['id'])
          .toList();
      expect(saved, unorderedEquals(['otzaria-local', 'plain-local']));
    });
  });
  group('תזמון התראות לאירוע חוזר לפי סוג החזרה', () {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);

    CustomEvent recurringEvent(
      RecurrenceType type,
      DateTime start, {
      DateTime? recurrenceEndDate,
      int? recurringYears,
    }) {
      final jewish = JewishDate.fromDateTime(start);
      return CustomEvent(
        id: 'recurring-$type',
        title: 'אירוע חוזר',
        description: '',
        createdAt: now,
        baseGregorianDate: start,
        baseJewishYear: jewish.getJewishYear(),
        baseJewishMonth: jewish.getJewishMonth(),
        baseJewishDay: jewish.getJewishDayOfMonth(),
        recurrenceType: type,
        eventTime: const TimeOfDay(hour: 10, minute: 0),
        recurrenceEndDate: recurrenceEndDate,
        recurringYears: recurringYears,
      );
    }

    Future<List<DateTime>> scheduledFor(
      CustomEvent event, {
      DateTime? notificationNow,
    }) async {
      final notifications = WindowsLikeNotifications();
      final owner = CalendarAlertsOwner(
        store: MemoryAlertsStore({
          CalendarAlertsKeys.events: jsonEncode([event.toJson()]),
        }),
        notifications: notifications,
        pluginEvents: () async => const [],
        now: () => notificationNow ?? DateTime.now(),
        dedupeDuplicates: false,
      );
      await owner.restoreIfNeeded();
      owner.dispose();
      return [for (final call in notifications.scheduled) call.eventDate];
    }

    DateTime at10(DateTime day, [int addDays = 0]) =>
        DateTime(day.year, day.month, day.day + addDays, 10);

    test('אירוע שבועי מתוזמן לכל שבוע ולא פעם בשנה', () async {
      final dates = await scheduledFor(
        recurringEvent(RecurrenceType.weekly, tomorrow),
      );

      expect(
        dates,
        containsAll([at10(tomorrow), at10(tomorrow, 7), at10(tomorrow, 14)]),
      );
      expect(dates.every((d) => d.weekday == tomorrow.weekday), isTrue);
    });

    test('אירוע שבועי אינו מתוזמן אחרי תאריך סוף החזרה', () async {
      final dates = await scheduledFor(
        recurringEvent(
          RecurrenceType.weekly,
          tomorrow,
          recurrenceEndDate: at10(tomorrow, 8),
        ),
      );

      expect(dates, [at10(tomorrow), at10(tomorrow, 7)]);
    });

    test('אירוע חודשי עברי מתוזמן גם בחודש העברי הבא', () async {
      // יום ל' חסר בחלק מהחודשים, ולכן מתחילים מיום שקיים בכל חודש.
      final start =
          JewishDate.fromDateTime(tomorrow).getJewishDayOfMonth() == 30
          ? DateTime(tomorrow.year, tomorrow.month, tomorrow.day + 1)
          : tomorrow;
      final monthLength = JewishDate.fromDateTime(start).getDaysInJewishMonth();

      final dates = await scheduledFor(
        recurringEvent(RecurrenceType.monthlyHebrew, start),
      );

      expect(dates, containsAll([at10(start), at10(start, monthLength)]));
    });

    test('אירוע חודשי גרגוריאני ביום 31 מתוזמן אחרי חודש חסר', () async {
      final dates = await scheduledFor(
        recurringEvent(RecurrenceType.monthlyGregorian, DateTime(2024, 1, 31)),
        notificationNow: DateTime(2025, 2, 1),
      );

      expect(dates, contains(DateTime(2025, 3, 31, 10)));
    });

    test('אירוע חודשי עברי ביום 30 מתוזמן אחרי חודש בן 29 יום', () async {
      DateTime? previousOccurrence;
      DateTime? nextOccurrence;
      for (
        var day = DateTime(2025, 1, 1);
        day.isBefore(DateTime(2030));
        day = day.add(const Duration(days: 1))
      ) {
        if (JewishDate.fromDateTime(day).getJewishDayOfMonth() != 30) {
          continue;
        }
        if (previousOccurrence != null &&
            day.difference(previousOccurrence).inDays > 45) {
          nextOccurrence = day;
          break;
        }
        previousOccurrence = day;
      }

      expect(previousOccurrence, isNotNull);
      expect(nextOccurrence, isNotNull);
      final previous = previousOccurrence!;
      final next = nextOccurrence!;
      final dates = await scheduledFor(
        recurringEvent(RecurrenceType.monthlyHebrew, previous),
        notificationNow: previous.add(const Duration(days: 1)),
      );

      expect(dates, contains(at10(next)));
    });

    test('אירוע שנתי ממשיך להיות מתוזמן לשנה זו ולשנה הבאה', () async {
      final base = DateTime(now.year - 1, 3, 15);
      final expected = [
        for (final year in [now.year, now.year + 1])
          if (DateTime(year, 3, 15, 10).isAfter(now)) DateTime(year, 3, 15, 10),
      ];

      final dates = await scheduledFor(
        recurringEvent(RecurrenceType.annualGregorian, base),
      );

      expect(dates, expected);
    });

    test('אירוע שנתי אינו מתוזמן אחרי מספר שנות החזרה', () async {
      final dates = await scheduledFor(
        recurringEvent(
          RecurrenceType.annualGregorian,
          DateTime(now.year - 1, 3, 15),
          recurringYears: 1,
        ),
      );

      expect(dates, isEmpty);
    });
  });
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
