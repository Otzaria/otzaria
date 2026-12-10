import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis_auth/googleapis_auth.dart' as auth;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/services/google_calendar_service.dart';
import 'package:otzaria/tools/calendar/services/ics_calendar_service.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

import '../../../helpers/memory_settings_cache.dart';

/// מצב מנותק נקרא מ-[Settings] האמיתי, כמו באפליקציה.
class _ObservableSettings extends MemorySettingsCache {
  final controller = StreamController<String>.broadcast();

  @override
  Stream<String> get changes => controller.stream;

  @override
  Future<void> setObject<T>(String key, T? value) async {
    await super.setObject(key, value);
    controller.add(key);
  }
}

class _Settings implements SettingsRepository {
  @override
  Future<Map<String, dynamic>> loadSettings() async => {
    'calendarType': 'combined',
    'selectedCity': 'ירושלים',
    'calendarEvents': '[]',
    'calendarNotificationsEnabled': false,
    'calendarNotificationTime': 60,
    'calendarNotificationSound': false,
    'calendarZmanAlerts': '{}',
    'calendarEnabledZmanim': '',
    'calendarDayTransition': 'sunset',
    'googleCalendarEnabled': true,
    'googleCalendarSelectedIds': 'primary',
    'googleCalendarSyncPastDays': 60,
    'googleCalendarSyncFutureDays': 365,
    'googleCalendarLastSync': 0,
    'calendarIcsSubscriptions': jsonEncode([
      const IcsSubscription(
        id: 'icssub_1',
        name: 'חגים',
        url: 'https://example.com/holidays.ics',
      ).toJson(),
    ]),
  };

  @override
  Future<void> updateCalendarEvents(String json) async {}

  @override
  Future<void> updateCalendarIcsSubscriptions(String value) async {}

  @override
  Future<void> updateGoogleCalendarLastSync(int value) async {}

  @override
  String getCalendarEventNotificationIdsJson() => '[]';

  @override
  Future<void> updateCalendarEventNotificationIdsJson(String json) async {}

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Notifications implements NotificationService {
  @override
  bool get isInitialized => true;

  @override
  Future<void> cancelNotifications(Iterable<int> ids) async {}

  @override
  Future<bool> checkPermissions() async => false;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// כל קריאת רשת ל-Google עוברת דרך [getApiClient]; סופר אותן.
class _Google extends GoogleCalendarService {
  int apiRequests = 0;
  final requests = <Uri>[];
  Future<void> Function()? waitForResponse;

  @override
  Future<bool> isSignedIn() async => true;

  @override
  Future<GoogleCalendarApiClient?> getApiClient({
    bool interactive = false,
  }) async {
    apiRequests++;
    final credentials = auth.AccessCredentials(
      auth.AccessToken(
        'Bearer',
        'token',
        DateTime.now().toUtc().add(const Duration(hours: 1)),
      ),
      null,
      const [],
    );
    return GoogleCalendarApiClient(
      client: auth.authenticatedClient(
        MockClient(
          (request) async {
            requests.add(request.url);
            await waitForResponse?.call();
            return http.Response(
              jsonEncode({'id': 'g1', 'items': []}),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          },
        ),
        credentials,
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tz_data.initializeTimeZones();

  late _ObservableSettings store;
  late _Google google;
  late List<Uri> icsFetches;
  Future<void> Function()? waitForIcsResponse;

  setUp(() async {
    store = _ObservableSettings();
    await Settings.init(cacheProvider: store);
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
    google = _Google();
    icsFetches = [];
    waitForIcsResponse = null;
  });

  Future<CalendarCubit> build() async {
    final cubit = CalendarCubit(
      settingsRepository: _Settings(),
      notificationService: _Notifications(),
      googleCalendarService: google,
      icsCalendarService: IcsCalendarService(
        httpFetcher: (uri) async {
          icsFetches.add(uri);
          await waitForIcsResponse?.call();
          return 'BEGIN:VCALENDAR\nEND:VCALENDAR\n';
        },
      ),
    );
    addTearDown(cubit.close);
    await cubit.initialized;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return cubit;
  }

  test('במצב מנותק הפתיחה לא מסנכרנת Google ולא מורידה ICS', () async {
    await build();

    expect(google.apiRequests, 0);
    expect(icsFetches, isEmpty);
  });

  test('חזרה למצב מקוון משלימה את הסנכרון שהוקפא', () async {
    await build();
    google.apiRequests = 0;
    icsFetches.clear();

    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(google.apiRequests, greaterThan(0));
    expect(icsFetches, hasLength(1));
  });
  test('מעבר למנותק עוצר בקשות נוספות מסנכרון שכבר התחיל', () async {
    final cubit = await build();
    final started = Completer<void>();
    final response = Completer<void>();
    google.waitForResponse = () {
      if (!started.isCompleted) started.complete();
      return response.future;
    };

    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
    await started.future;
    final stopped = cubit.stream.firstWhere(
      (state) => !state.googleCalendarSyncInProgress,
    );

    // כתיבה נוספת של אותו ערך מקוון לא מפעילה סנכרון נוסף.
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
    response.complete();
    await stopped;

    expect(google.apiRequests, 1);
    expect(google.requests, hasLength(1));
    expect(icsFetches, isEmpty);
    expect(cubit.state.googleCalendarLastSync, isNull);
  });

  test('תשובת ICS שמגיעה במצב מנותק אינה מעדכנת מנוי', () async {
    final cubit = await build();
    final started = Completer<void>();
    final response = Completer<void>();
    waitForIcsResponse = () {
      started.complete();
      return response.future;
    };

    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
    await started.future;
    final stopped = cubit.stream.firstWhere(
      (state) => !state.icsRefreshInProgress,
    );

    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
    response.complete();
    await stopped;

    expect(icsFetches, hasLength(1));
    expect(cubit.state.icsSubscriptions.single.lastRefresh, isNull);
  });
}
