import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/calendar/v3.dart' as cal;
import 'package:googleapis_auth/auth_io.dart' show ClientId;
import 'package:googleapis_auth/googleapis_auth.dart' as auth;
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/dialogs/safer_mode_password_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/services/google_calendar_service.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

import '../../../helpers/memory_settings_cache.dart';
import '../support/calendar_cubit_fakes.dart';

auth.AccessCredentials credentialsWithScopes(List<String> scopes) =>
    auth.AccessCredentials(
      auth.AccessToken(
        'Bearer',
        'token',
        DateTime.now().toUtc().add(const Duration(hours: 1)),
      ),
      'refresh-token',
      scopes,
    );

void main() {
  group('GoogleCalendarService scopes', () {
    test('כולל הרשאת אירועים לסנכרון', () {
      expect(
        GoogleCalendarService.scopes,
        contains(cal.CalendarApi.calendarEventsScope),
      );
    });

    // בלי scope לרשימת היומנים calendarList.list מחזיר 403 ובחירת
    // היומנים מציגה תמיד "לא נמצאו לוחות שנה" (issue #1075)
    test('כולל הרשאת קריאה לרשימת היומנים', () {
      expect(
        GoogleCalendarService.scopes,
        contains(cal.CalendarApi.calendarCalendarlistReadonlyScope),
      );
    });
  });

  group('canUseStoredCredentials', () {
    final oldToken = credentialsWithScopes([
      cal.CalendarApi.calendarEventsScope,
    ]);
    final currentToken = credentialsWithScopes(GoogleCalendarService.scopes);

    test('טוקן ישן נדחה בפעולה יזומה כדי לחדש הסכמה', () {
      expect(
        GoogleCalendarService.canUseStoredCredentials(
          oldToken,
          interactive: true,
        ),
        isFalse,
      );
    });

    test('טוקן ישן ממשיך לשמש סנכרון רקע ולא מנתק את החשבון', () {
      expect(
        GoogleCalendarService.canUseStoredCredentials(
          oldToken,
          interactive: false,
        ),
        isTrue,
      );
    });

    test('טוקן מעודכן מתקבל בשני המסלולים', () {
      expect(
        GoogleCalendarService.canUseStoredCredentials(
          currentToken,
          interactive: true,
        ),
        isTrue,
      );
      expect(
        GoogleCalendarService.canUseStoredCredentials(
          currentToken,
          interactive: false,
        ),
        isTrue,
      );
    });

    test('הרשאות רחבות יותר מהנדרש מתקבלות', () {
      final broadToken = credentialsWithScopes([
        ...GoogleCalendarService.scopes,
        'https://www.googleapis.com/auth/userinfo.email',
      ]);
      expect(
        GoogleCalendarService.canUseStoredCredentials(
          broadToken,
          interactive: true,
        ),
        isTrue,
      );
    });
  });

  testWidgets('ביטול סייפר משחרר את החיבור ל-Google לפני פתיחת OAuth', (
    tester,
  ) async {
    tz_data.initializeTimeZones();
    await Settings.init(cacheProvider: MemorySettingsCache());
    final settings = SettingsRepository();
    await settings.updateProtectedModePassword('1234');
    await settings.updateProtectedModeEnabled(true);
    final settingsBloc = SettingsBloc(
      repository: settings,
      initialSettings: settings.readSettings(),
    );
    addTearDown(settingsBloc.close);
    final cubit = CalendarCubit(
      settingsRepository: InMemoryCalendarSettingsRepository(),
      notificationService: FakeNotificationService(),
      googleCalendarService: GoogleCalendarService(
        settingsRepository: settings,
        clientId: ClientId('test-client', 'test-secret'),
      ),
    );
    addTearDown(cubit.close);
    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: settings,
        child: BlocProvider<SettingsBloc>.value(
          value: settingsBloc,
          child: MaterialApp(
            navigatorKey: AppWindowKeys.current.navigator,
            home: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final connected = HttpOverrides.runZoned(
      cubit.connectGoogleCalendar,
      createHttpClient: (_) => fail('זרימת OAuth התחילה לפני האימות'),
    );
    await tester.pumpAndSettle();
    expect(cubit.state.googleCalendarSyncInProgress, isTrue);
    expect(find.byType(SaferModePasswordDialog), findsOneWidget);
    await tester.tap(find.text('ביטול'));
    await tester.pumpAndSettle();
    expect(await connected, isFalse);
    expect(cubit.state.googleCalendarSyncInProgress, isFalse);
  });
}
