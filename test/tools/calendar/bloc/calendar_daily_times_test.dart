import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:timezone/data/latest_all.dart' as tz;

// Mock SettingsRepository
class MockSettingsRepository implements SettingsRepository {
  final Map<String, dynamic> _settings = {
    'calendarType': 'combined',
    'selectedCity': 'ירושלים',
    'calendarEvents': '[]',
    'calendarNotificationsEnabled': true,
    'calendarNotificationTime': 60,
    'calendarNotificationSound': true,
    'calendarZmanAlerts': '{}',
    'calendarEnabledZmanim': '',
    'calendarDayTransition': 'sunset',
    'googleCalendarEnabled': false,
    'googleCalendarSelectedIds': 'primary',
    'googleCalendarSyncPastDays': 60,
    'googleCalendarSyncFutureDays': 365,
    'googleCalendarLastSync': 0,
  };

  @override
  Future<Map<String, dynamic>> loadSettings() async => _settings;

  @override
  Future<void> updateSelectedCity(String city) async {
    _settings['selectedCity'] = city;
  }

  @override
  String getCalendarEventNotificationIdsJson() => '[]';

  @override
  Future<void> updateCalendarEventNotificationIdsJson(String json) async {}

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// Mock NotificationService
class MockNotificationService implements NotificationService {
  @override
  bool get isInitialized => true;

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const clockFormat = r'^\u2066?\d{2}:\d{2}[.:]\u2069?$';

  group('CalendarCubit Daily Times Timezone Tests', () {
    setUp(() {
      tz.initializeTimeZones();
    });

    Future<CalendarCubit> openCubit() async {
      final cubit = CalendarCubit(
        settingsRepository: MockSettingsRepository(),
        notificationService: MockNotificationService(),
      );
      addTearDown(cubit.close);
      await Future.delayed(const Duration(milliseconds: 100));
      return cubit;
    }

    test(
      'Daily times are displayed in correct timezone for New York',
      () async {
        final cubit = await openCubit();

        await cubit.changeCity('ניו יורק');
        await Future.delayed(const Duration(milliseconds: 100));

        final state = cubit.state;
        expect(state.selectedCity, 'ניו יורק');
        // הזמנים מחושבים לעיר החדשה (ולא נשארים של העיר הקודמת).
        expect(
          state.dailyTimes,
          calculateDailyTimes(state.selectedGregorianDate, 'ניו יורק'),
        );
        expect(state.dailyTimes['sunrise'], matches(clockFormat));
      },
    );

    test(
      'Daily times are displayed in correct timezone for Jerusalem',
      () async {
        final cubit = await openCubit();

        final state = cubit.state;
        expect(state.selectedCity, 'ירושלים');
        expect(
          state.dailyTimes,
          calculateDailyTimes(state.selectedGregorianDate, 'ירושלים'),
        );
        expect(state.dailyTimes['sunrise'], matches(clockFormat));
      },
    );

    test('Times differ between New York and Jerusalem', () async {
      final cubit = await openCubit();
      await cubit.changeCity('ניו יורק');
      await Future.delayed(const Duration(milliseconds: 100));

      // משווים לזמני ירושלים של אותו תאריך בדיוק: זמני הפתיחה של קוביט
      // ירושלים מחושבים לרגע אחר, ולכן נבדלים גם כשהעיר לא הוחלפה.
      final jerusalemTimes = calculateDailyTimes(
        cubit.state.selectedGregorianDate,
        'ירושלים',
      );
      expect(cubit.state.dailyTimes, isNot(equals(jerusalemTimes)));
      expect(cubit.state.dailyTimes['sunrise'], matches(clockFormat));
      expect(jerusalemTimes['sunrise'], matches(clockFormat));
    });
  });
}
