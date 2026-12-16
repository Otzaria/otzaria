// בורר "יום / קרובים / הכל" בפאנל האירועים ממורכז כשהוא יורד לשורה משלו
// (issue #7558).

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tools/calendar/services/google_calendar_service.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_events_panel.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../../test_helpers/memory_cache_provider.dart';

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

class _FakeGoogleCalendarService extends GoogleCalendarService {
  @override
  Future<bool> isSignedIn() async => false;

  @override
  Future<void> signOut() async {}

  @override
  Future<GoogleCalendarApiClient?> getApiClient({
    bool interactive = false,
  }) async => null;
}

class _InMemorySettingsRepository implements SettingsRepository {
  @override
  Future<void> updateCalendarEvents(String json) async {}

  @override
  Future<Map<String, dynamic>> loadSettings() async {
    return {
      'calendarType': 'combined',
      'selectedCity': 'ירושלים',
      'calendarEvents': '[]',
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
  Future<void> updateGoogleCalendarEnabled(bool enabled) async {}

  @override
  String getCalendarEventNotificationIdsJson() => '[]';

  @override
  Future<void> updateCalendarEventNotificationIdsJson(String json) async {}

  @override
  noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    tz_data.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Jerusalem'));
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late CalendarCubit cubit;

  setUp(() async {
    cubit = CalendarCubit(
      settingsRepository: _InMemorySettingsRepository(),
      notificationService: _FakeNotificationService(),
      googleCalendarService: _FakeGoogleCalendarService(),
    );
    await Future.delayed(const Duration(milliseconds: 100));
  });

  tearDown(() => cubit.close());

  Future<void> pumpEventsPanel(WidgetTester tester, double width) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: BlocProvider.value(
            value: cubit,
            child: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  height: 900,
                  child: BlocBuilder<CalendarCubit, CalendarState>(
                    builder: (context, state) => CalendarEventsPanel(
                      state: state,
                      onCreateEvent: ({existingEvent, specificDate}) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Rect selectorRect(WidgetTester tester) =>
      tester.getRect(find.byType(AppSegmentedControl<CalendarEventsView>));

  Rect createRect(WidgetTester tester) =>
      tester.getRect(find.widgetWithText(ActionButton, 'צור אירוע'));

  testWidgets('פאנל צר: הבורר בשורה משלו וממורכז', (tester) async {
    // בגופן הבדיקות הבורר רחב (כ-410px); ב-500 הוא יורד לשורה משלו.
    const width = 500.0;
    await pumpEventsPanel(tester, width);

    final selector = selectorRect(tester);
    // הבורר ירד מתחת ל"צור אירוע".
    expect(selector.top, greaterThan(createRect(tester).bottom));
    final leftGap = selector.left;
    final rightGap = width - selector.right;
    expect(
      (leftGap - rightGap).abs(),
      lessThanOrEqualTo(1),
      reason: 'left gap $leftGap, right gap $rightGap',
    );
  });

  testWidgets('פאנל רחב: הכפתור בימין והבורר בשמאל באותה שורה', (tester) async {
    const width = 800.0;
    await pumpEventsPanel(tester, width);

    final selector = selectorRect(tester);
    final create = createRect(tester);
    // אותה שורה.
    expect(selector.top, lessThan(create.bottom));
    // RTL: "צור אירוע" צמוד לימין והבורר לשמאל, עם אותו ריפוד בשני הצדדים.
    expect(width - create.right, moreOrLessEquals(selector.left, epsilon: 1));
  });

  testWidgets('חלונית ברוחב המינימלי עם כפתור Google: בלי גלישה', (
    tester,
  ) async {
    await cubit.setGoogleCalendarEnabled(true);
    // רוחב החלונית המינימלי (280) פחות הריפוד של calendar_screen (4+16).
    await pumpEventsPanel(tester, 260);

    expect(tester.takeException(), isNull);
    expect(find.byIcon(FluentIcons.arrow_sync_24_regular), findsOneWidget);
  });
}
