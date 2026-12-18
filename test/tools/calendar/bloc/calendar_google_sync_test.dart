import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis_auth/googleapis_auth.dart' as auth;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/repository/google_calendar_repository.dart';
import 'package:otzaria/tools/calendar/services/google_calendar_diagnostics.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_client.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_owner.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_store.dart';
import 'package:otzaria/tools/calendar/services/google_calendar_service.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

class _Settings implements SettingsRepository {
  _Settings([this.eventsJson = '[]']) : savedEventsJson = eventsJson;

  final String eventsJson;
  int? lastSync;
  String savedEventsJson;
  String outboxJson = '{}';

  @override
  Future<Map<String, dynamic>> loadSettings() async => {
    'calendarType': 'combined',
    'selectedCity': 'ירושלים',
    'calendarEvents': savedEventsJson,
    'calendarGoogleOutbox': outboxJson,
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
  };

  @override
  Future<void> updateCalendarGoogleOutbox(String value) async =>
      outboxJson = value;

  @override
  Future<void> updateCalendarEvents(String json) async {
    savedEventsJson = json;
  }

  @override
  Future<void> updateGoogleCalendarSelectedIds(List<String> ids) async {}

  @override
  Future<void> updateGoogleCalendarLastSync(int value) async =>
      lastSync = value;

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

/// Hands out a client over [handler], or fails the way the test asks.
class _Google extends GoogleCalendarService {
  _Google({this.handler, this.error});

  final MockClientHandler? handler;
  final Object? error;

  @override
  bool replacesStoredAuthorization = false;

  @override
  Future<bool> isSignedIn() async => handler != null;

  @override
  Future<void> signOut() async {}

  @override
  Future<GoogleCalendarApiClient?> getApiClient({
    bool interactive = false,
  }) async {
    if (error != null) throw error!;
    if (handler == null) return null;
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
      client: auth.authenticatedClient(MockClient(handler!), credentials),
    );
  }
}

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _applyPatch(
  Map<String, dynamic> current,
  Map<String, dynamic> patch,
) {
  final updated = {...current};
  for (final MapEntry(:key, :value) in patch.entries) {
    if (value == null) {
      updated.remove(key);
      continue;
    }
    final stored = current[key];
    updated[key] = value is Map<String, dynamic>
        ? _applyPatch(stored is Map<String, dynamic> ? stored : {}, value)
        : value;
  }
  return updated;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tz_data.initializeTimeZones();

  final loggedFailures = <String>[];
  setUp(() {
    loggedFailures.clear();
    final previous = GoogleCalendarDiagnostics.instance;
    GoogleCalendarDiagnostics.instance = GoogleCalendarDiagnostics(
      writeLog: ({required title, required error, details = const {}}) =>
          loggedFailures.add('$title: $error'),
    );
    addTearDown(() => GoogleCalendarDiagnostics.instance = previous);
  });

  Future<(CalendarCubit, _Settings)> build(
    _Google google, {
    List<CustomEvent> events = const [],
    bool uploads = true,
    _Settings? stored,
    CalendarAlertsClient? alerts,
  }) async {
    final settings =
        stored ??
        _Settings(
          jsonEncode([for (final e in events) e.toJson()]),
        );
    final cubit = CalendarCubit(
      settingsRepository: settings,
      notificationService: _Notifications(),
      alertsClient: alerts,
      googleCalendarService: google,
      uploadsUnsyncedGoogleEvents: () => uploads,
    );
    addTearDown(cubit.close);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return (cubit, settings);
  }

  test('without an authorized client the sync reports it', () async {
    final (cubit, _) = await build(_Google());

    await cubit.syncGoogleCalendar(interactive: false);

    expect(
      cubit.state.googleCalendarSyncError,
      'לא הצלחנו להתחבר לחשבון Google.',
    );
    expect(cubit.state.googleCalendarConnected, isFalse);
    expect(cubit.state.googleCalendarSyncInProgress, isFalse);
  });

  test('an error while getting the client is shown as is', () async {
    final (cubit, _) = await build(_Google(error: Exception('ההרשאה נדחתה')));

    await cubit.syncGoogleCalendar(interactive: false);

    expect(cubit.state.googleCalendarSyncError, 'ההרשאה נדחתה');
    expect(cubit.state.googleCalendarConnected, isFalse);
  });

  test('a successful sync merges the events', () async {
    final (cubit, settings) = await build(
      _Google(
        handler: (request) async {
          if (request.url.path.contains('calendarList')) {
            return _json({'items': []});
          }
          return _json({
            'items': [
              {
                'id': 'g1',
                'summary': 'פגישה',
                'start': {'date': '2026-10-05'},
                'end': {'date': '2026-10-06'},
              },
            ],
          });
        },
      ),
    );

    await cubit.syncGoogleCalendar(interactive: false);

    expect(cubit.state.events.map((e) => e.title), contains('פגישה'));
    expect(cubit.state.googleCalendarConnected, isTrue);
    expect(cubit.state.googleCalendarSyncError, isNull);
    expect(settings.lastSync, isNotNull);
  });

  test(
    'selection changes during a sync do not restore deselected events',
    () async {
      final colorsStarted = Completer<void>();
      final releaseColors = Completer<void>();
      final requestedCalendars = <String>[];
      var holdColors = false;
      var colorRequests = 0;
      final (cubit, settings) = await build(
        _Google(
          handler: (request) async {
            if (request.url.path.contains('calendarList')) {
              if (holdColors && ++colorRequests == 1) {
                colorsStarted.complete();
                await releaseColors.future;
              }
              return _json({'items': []});
            }
            if (!holdColors) return _json({'items': []});
            final calendarId = request.url.pathSegments[3];
            requestedCalendars.add(calendarId);
            return _json({
              'items': [
                {
                  'id': 'event-$calendarId',
                  'summary': 'אירוע מ-$calendarId',
                  'start': {'date': '2026-10-05'},
                  'end': {'date': '2026-10-06'},
                },
              ],
            });
          },
        ),
      );
      // הסנכרון הראשון בעלייה מסתיים בשמירת זמן הסנכרון.
      while (settings.lastSync == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      holdColors = true;
      final olderSync = cubit.syncGoogleCalendar(interactive: false);
      await colorsStarted.future;
      await cubit.updateGoogleCalendarSelectedIds(['new-calendar']);
      await cubit.syncGoogleCalendar(interactive: false);
      final eventsAfterNewerSync = List<CustomEvent>.of(cubit.state.events);
      releaseColors.complete();
      await olderSync;

      expect(eventsAfterNewerSync.map((e) => e.title), [
        'אירוע מ-new-calendar',
      ]);
      expect(requestedCalendars, ['new-calendar', 'new-calendar']);
      expect(cubit.state.googleCalendarSelectedIds, ['new-calendar']);
      expect(cubit.state.events.map((e) => e.title), ['אירוע מ-new-calendar']);
      expect(
        (jsonDecode(settings.savedEventsJson) as List).map((e) => e['title']),
        ['אירוע מ-new-calendar'],
      );
    },
  );

  test('a calendar that fails to load is skipped', () async {
    final (cubit, _) = await build(
      _Google(handler: (request) async => _json({'error': 'boom'}, 500)),
    );

    await cubit.syncGoogleCalendar(interactive: false);

    expect(cubit.state.googleCalendarConnected, isTrue);
    expect(cubit.state.googleCalendarSyncError, isNull);
    expect(cubit.state.events, isEmpty);
  });

  test(
    'an import from the disconnected account cannot update the new account',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      var account = '';
      final (cubit, _) = await build(
        _Google(
          handler: (request) async {
            if (request.url.path.contains('calendarList') || account.isEmpty) {
              return _json({'items': []});
            }
            final source = account;
            if (source == 'old') {
              started.complete();
              await release.future;
            }
            return _json({
              'items': [
                {
                  'id': source,
                  'summary': source,
                  'start': {'date': '2026-12-18'},
                  'end': {'date': '2026-12-19'},
                },
              ],
            });
          },
        ),
      );
      await cubit.initialSyncDone;
      account = 'old';
      final oldSync = cubit.syncGoogleCalendar(interactive: false);
      await started.future;
      await cubit.disconnectGoogleCalendar();
      account = 'new';
      await cubit.connectGoogleCalendar();
      release.complete();
      await oldSync;
      expect(cubit.state.events.map((event) => event.id), ['new']);
    },
  );

  test(
    'an event deleted in Google is removed by the sync (issue #3288)',
    () async {
      var deletedInGoogle = false;
      var listFails = false;
      final (cubit, settings) = await build(
        _Google(
          handler: (request) async {
            if (request.url.path.contains('calendarList')) {
              return _json({'items': []});
            }
            if (request.method == 'POST') return _json({'id': 'google-event'});
            if (listFails) return _json({'error': 'boom'}, 500);
            // כמו גוגל: אירוע שנמחק חוזר רק כשמבקשים את המחוקים.
            final showDeleted =
                request.url.queryParameters['showDeleted'] == 'true';
            return _json({
              'items': [
                if (deletedInGoogle && showDeleted)
                  {'id': 'google-event', 'status': 'cancelled'},
              ],
            });
          },
        ),
      );
      while (settings.lastSync == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await cubit.addEvent(
        title: 'פגישה',
        baseGregorianDate: DateTime.now(),
        recurrenceType: RecurrenceType.none,
      );
      expect(cubit.state.events.single.googleEventId, 'google-event');

      deletedInGoogle = true;
      listFails = true;
      await cubit.syncGoogleCalendar(interactive: false);
      expect(cubit.state.events, hasLength(1));

      listFails = false;
      await cubit.syncGoogleCalendar(interactive: false);

      expect(cubit.state.googleCalendarSyncError, isNull);
      expect(cubit.state.events, isEmpty);
      expect(jsonDecode(settings.savedEventsJson), isEmpty);
    },
  );

  test(
    'a recurring event is removed only when its whole series was deleted '
    'in Google (issue #3288)',
    () async {
      // מופע מבוטל נראה אותו דבר כשנמחק מופע אחד וכשנמחקה הסדרה.
      for (final (master, removed) in [
        (_json({'id': 'series', 'status': 'cancelled'}), true),
        (_json({'id': 'series', 'status': 'confirmed'}), false),
        (_json({'error': 'boom'}, 500), false),
      ]) {
        var deletedInGoogle = false;
        final (cubit, settings) = await build(
          _Google(
            handler: (request) async {
              if (request.url.path.contains('calendarList')) {
                return _json({'items': []});
              }
              if (request.method == 'POST') return _json({'id': 'series'});
              if (request.url.path.endsWith('/events/series')) return master;
              return _json({
                'items': [
                  if (deletedInGoogle)
                    {
                      'id': 'series_20271103',
                      'recurringEventId': 'series',
                      'status': 'cancelled',
                    },
                ],
              });
            },
          ),
        );
        while (settings.lastSync == null) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await cubit.addEvent(
          title: 'יום הולדת',
          baseGregorianDate: DateTime.now(),
          recurrenceType: RecurrenceType.annualGregorian,
        );
        expect(cubit.state.events.single.googleEventId, 'series');

        deletedInGoogle = true;
        await cubit.syncGoogleCalendar(interactive: false);

        expect(cubit.state.events, hasLength(removed ? 0 : 1));
        expect(
          jsonDecode(settings.savedEventsJson),
          hasLength(removed ? 0 : 1),
        );
      }
    },
  );

  for (final recurring in [false, true]) {
    for (final failedPage in [1, 2]) {
      for (final activeFirst in [true, false]) {
        test(
          'partial sync preserves shared ${recurring ? 'series' : 'event'} '
          'and reminder (page $failedPage, active first: $activeFirst)',
          () async {
            var failActiveCalendar = false;
            var deletedInGoogle = false;
            var colorsFail = false;
            var revision = 0;
            var masterRequests = 0;
            String? localId;
            final date = DateTime.now().toIso8601String().split('T').first;
            final endDate = DateTime.now()
                .add(const Duration(days: 1))
                .toIso8601String()
                .split('T')
                .first;
            final googleId = recurring ? 'shared_instance' : 'shared';
            final (cubit, settings) = await build(
              _Google(
                handler: (request) async {
                  if (request.url.path.contains('calendarList')) {
                    return colorsFail
                        ? _json({'error': 'colors unavailable'}, 503)
                        : _json({'items': []});
                  }
                  if (request.method == 'POST') return _json({'id': 'shared'});
                  if (request.url.path.endsWith('/events/shared')) {
                    masterRequests++;
                    return _json({'id': 'shared', 'status': 'cancelled'});
                  }
                  final calendar = request.url.pathSegments[3];
                  if (calendar == 'primary') return _json({'items': []});
                  if (calendar == 'active') {
                    if (failedPage == 2 &&
                        request.url.queryParameters['pageToken'] == null) {
                      return _json({'items': [], 'nextPageToken': 'second'});
                    }
                    if (failActiveCalendar) {
                      return _json({'error': 'temporarily unavailable'}, 503);
                    }
                  }
                  return _json({
                    'items': [
                      {
                        'id': googleId,
                        if (recurring) 'recurringEventId': 'shared',
                        if (calendar != 'active' || deletedInGoogle)
                          'status': 'cancelled'
                        else ...{
                          'summary': 'Shared appointment',
                          'start': {'date': date},
                          'end': {'date': endDate},
                          'extendedProperties': {
                            'private': {'otzaria_event_id': localId},
                          },
                        },
                      },
                      if (calendar == 'removed-copy')
                        {
                          'id': 'other',
                          'summary': 'Other appointment $revision',
                          'start': {'date': date},
                          'end': {'date': endDate},
                        },
                    ],
                  });
                },
              ),
            );
            while (settings.lastSync == null) {
              await Future<void>.delayed(const Duration(milliseconds: 10));
            }
            await cubit.addEvent(
              title: 'Shared appointment',
              baseGregorianDate: DateTime.now(),
              recurrenceType: recurring
                  ? RecurrenceType.annualGregorian
                  : RecurrenceType.none,
              notificationMinutes: 17,
            );
            localId = cubit.state.events.single.id;
            await cubit.updateGoogleCalendarSelectedIds(
              activeFirst
                  ? ['active', 'removed-copy']
                  : ['removed-copy', 'active'],
            );
            await cubit.syncGoogleCalendar(interactive: false);
            expect(cubit.state.events, hasLength(2));

            failActiveCalendar = true;
            revision++;
            await cubit.syncGoogleCalendar(interactive: false);

            expect(cubit.state.events, hasLength(2));
            expect(
              cubit.state.events
                  .singleWhere((e) => e.id == localId)
                  .notificationMinutes,
              17,
            );
            expect(
              cubit.state.events.map((e) => e.title),
              contains('Other appointment 1'),
            );
            final saved = jsonDecode(settings.savedEventsJson) as List;
            expect(saved, hasLength(2));
            expect(
              saved.singleWhere(
                (e) => e['id'] == localId,
              )['notificationMinutes'],
              17,
            );
            expect(masterRequests, 0);

            failActiveCalendar = false;
            await cubit.syncGoogleCalendar(interactive: false);
            expect(
              cubit.state.events
                  .singleWhere((e) => e.id == localId)
                  .notificationMinutes,
              17,
            );

            deletedInGoogle = true;
            colorsFail = true;
            await cubit.syncGoogleCalendar(interactive: false);
            expect(cubit.state.events.map((e) => e.id), ['other']);
            expect(jsonDecode(settings.savedEventsJson), hasLength(1));
            expect(masterRequests, recurring ? 1 : 0);
          },
        );
      }
    }
  }

  test('a timed-out insert is found by its Otzaria id on the next write', () {
    fakeAsync((async) {
      final firstResponse = Completer<http.Response>();
      final methods = <String>[];
      var created = false;
      final repository = GoogleCalendarRepository(
        _Google(
          handler: (request) async {
            methods.add(request.method);
            if (request.method == 'GET') {
              return _json({
                'items': [
                  if (created) {'id': 'google-event'},
                ],
              });
            }
            if (request.method == 'POST') return firstResponse.future;
            return _json({'id': 'google-event'});
          },
        ),
      );
      final event = CustomEvent(
        id: 'local-event',
        title: 'פגישה',
        description: '',
        createdAt: DateTime(2026, 10, 18),
        baseGregorianDate: DateTime(2026, 10, 18),
        baseJewishYear: 5787,
        baseJewishMonth: 7,
        baseJewishDay: 7,
        recurrenceType: RecurrenceType.none,
      );
      Object? error;
      repository
          .upsertEvent(event, 'Asia/Jerusalem')
          .then<void>((_) {}, onError: (Object e) => error = e);
      async.flushMicrotasks();
      expect(methods, ['GET', 'POST']);
      async.elapse(const Duration(seconds: 21));
      expect(error, isA<GoogleCalendarWriteException>());

      // גוגל יצר את האירוע למרות ה-timeout; הכתיבה הבאה מעדכנת אותו.
      created = true;
      firstResponse.complete(_json({'id': 'google-event'}));
      String? googleId;
      repository
          .upsertEvent(event.copyWith(title: 'פגישה מעודכנת'), 'Asia/Jerusalem')
          .then((id) => googleId = id);
      async.flushMicrotasks();
      expect(methods, ['GET', 'POST', 'GET', 'PATCH']);
      expect(googleId, 'google-event');
    });
  });

  test(
    'an edit of an event whose Google copy is gone writes it again',
    () async {
      final writes = <String>[];
      final repository = GoogleCalendarRepository(
        _Google(
          handler: (request) async {
            if (request.method == 'PATCH' &&
                request.url.pathSegments.last == 'stale') {
              writes.add('PATCH stale');
              return _json({
                'error': {'code': 404, 'message': 'Not Found'},
              }, 404);
            }
            if (request.method == 'GET') return _json({'items': []});
            writes.add(request.method);
            return _json({'id': 'fresh'});
          },
        ),
      );
      final event = CustomEvent(
        id: 'local-event',
        title: 'פגישה',
        description: '',
        createdAt: DateTime(2026, 10, 18),
        baseGregorianDate: DateTime(2026, 10, 18),
        baseJewishYear: 5787,
        baseJewishMonth: 7,
        baseJewishDay: 7,
        recurrenceType: RecurrenceType.none,
        googleEventId: 'stale',
      );

      expect(await repository.upsertEvent(event, 'Asia/Jerusalem'), 'fresh');
      expect(writes, ['PATCH stale', 'POST']);
    },
  );

  test('a stalled calendar list still times out', () {
    fakeAsync((async) {
      final response = Completer<http.Response>();
      final repository = GoogleCalendarRepository(
        _Google(handler: (_) => response.future),
      );
      List<GoogleCalendarInfo>? calendars;
      repository.listCalendars().then((result) => calendars = result);
      async.flushMicrotasks();
      expect(calendars, isNull);
      async.elapse(const Duration(seconds: 21));
      expect(calendars, isEmpty);
      response.complete(_json({'items': []}));
      async.flushMicrotasks();
    });
  });

  group('upload of events that never reached Google (issue #7636)', () {
    CustomEvent localEvent(
      String id, {
      DateTime? date,
      String? googleEventId,
      String? icsSourceId,
    }) {
      final day = date ?? DateTime.now();
      return CustomEvent(
        id: id,
        title: 'אירוע $id',
        description: '',
        createdAt: day,
        baseGregorianDate: DateTime(day.year, day.month, day.day),
        baseJewishYear: 5787,
        baseJewishMonth: 9,
        baseJewishDay: 1,
        recurrenceType: RecurrenceType.none,
        googleEventId: googleEventId,
        icsSourceId: icsSourceId,
      );
    }

    bool isLookup(http.Request request) =>
        request.url.queryParametersAll.containsKey('privateExtendedProperty');

    Future<void> until(bool Function() done) async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (!done()) {
        if (DateTime.now().isAfter(deadline)) fail('timed out');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    bool uploadsIdle() =>
        GoogleCalendarDiagnostics.instance.collect()?['writesInFlight'] == 0;

    Future<void> untilSynced(CalendarCubit cubit) async {
      await cubit.initialSyncDone;
      await until(uploadsIdle);
    }

    test(
      'OAuth replacement does not replay old deletions in the new account',
      () async {
        final deletions = <String>[];
        var account = 'old';
        final google = _Google(
          handler: (request) async {
            if (request.method == 'DELETE') {
              deletions.add(account);
              return account == 'old'
                  ? _json({'error': 'unavailable'}, 503)
                  : http.Response('', 204);
            }
            return _json({'items': []});
          },
        );
        final (cubit, settings) = await build(
          google,
          events: [localEvent('local', googleEventId: 'old-copy')],
        );
        await untilSynced(cubit);
        await cubit.deleteEvent('local');
        expect(deletions, ['old']);
        expect(jsonDecode(settings.outboxJson), contains('local'));

        google.replacesStoredAuthorization = true;
        account = 'new';
        await cubit.syncGoogleCalendar(interactive: true);

        expect(deletions, ['old']);
        expect(jsonDecode(settings.outboxJson), isEmpty);
        expect(cubit.state.googleCalendarConnected, isTrue);
      },
    );

    test('the sync uploads a local event created before connecting', () async {
      final requests = <String>[];
      final (cubit, settings) = await build(
        _Google(
          handler: (request) async {
            if (request.url.path.contains('calendarList')) {
              return _json({'items': []});
            }
            if (isLookup(request)) {
              requests.add(
                'lookup ${request.url.queryParameters['privateExtendedProperty']}',
              );
              return _json({'items': []});
            }
            if (request.method == 'POST') {
              final body = jsonDecode(request.body) as Map;
              requests.add('insert ${body['summary']}');
              return _json({'id': 'g-new'});
            }
            return _json({'items': []});
          },
        ),
        events: [localEvent('local')],
      );
      await untilSynced(cubit);

      expect(requests, [
        'lookup otzaria_event_id=local',
        'insert אירוע local',
      ]);
      expect(cubit.state.events.single.googleEventId, 'g-new');
      expect(cubit.state.googleCalendarSyncError, isNull);

      requests.clear();
      await cubit.syncGoogleCalendar(interactive: false);
      expect(requests, isEmpty, reason: 'an uploaded event is not sent again');
    });

    test(
      'backfill preserves Google fields on a copy left by an earlier attempt',
      () async {
        final methods = <String>[];
        final attendees = [
          {'email': 'guest@example.test'},
        ];
        var remote = <String, dynamic>{
          'id': 'g-earlier',
          'attendees': attendees,
          'location': 'Set in Google',
          'colorId': '3',
          'recurrence': ['RRULE:FREQ=WEEKLY'],
          'start': {'dateTime': '2026-12-18T12:00:00+02:00'},
          'extendedProperties': {
            'private': {'another_app': 'kept', 'recurring_years': '2'},
          },
        };
        final (cubit, _) = await build(
          _Google(
            handler: (request) async {
              if (request.url.path.contains('calendarList')) {
                return _json({'items': []});
              }
              if (isLookup(request)) {
                return _json({
                  'items': [remote],
                });
              }
              if (request.method != 'GET') {
                methods.add(
                  '${request.method} ${request.url.pathSegments.last}',
                );
                final body = jsonDecode(request.body) as Map<String, dynamic>;
                remote = request.method == 'PATCH'
                    ? _applyPatch(remote, body)
                    : {...body, 'id': 'g-earlier'};
                return _json({'id': 'g-earlier'});
              }
              return _json({'items': []});
            },
          ),
          events: [localEvent('local')],
        );
        await untilSynced(cubit);

        expect(remote['attendees'], attendees);
        expect(remote['location'], 'Set in Google');
        expect(remote['summary'], 'אירוע local');
        expect(remote, isNot(contains('colorId')));
        expect(remote, isNot(contains('recurrence')));
        expect(remote['start'], contains('date'));
        expect(remote['start'], isNot(contains('dateTime')));
        final privateProperties = remote['extendedProperties']['private'];
        expect(privateProperties['another_app'], 'kept');
        expect(privateProperties, isNot(contains('recurring_years')));
        expect(methods, ['PATCH g-earlier']);
        expect(cubit.state.events.single.googleEventId, 'g-earlier');
      },
    );

    test('old, synced and subscribed events are not uploaded', () async {
      final lookups = <String>[];
      final (cubit, settings) = await build(
        _Google(
          handler: (request) async {
            if (isLookup(request)) {
              lookups.add(
                request.url.queryParameters['privateExtendedProperty']!,
              );
              return _json({'items': []});
            }
            if (request.method == 'POST') return _json({'id': 'g'});
            return _json({'items': []});
          },
        ),
        events: [
          localEvent(
            'old',
            date: DateTime.now().subtract(const Duration(days: 120)),
          ),
          localEvent('synced', googleEventId: 'g-synced'),
          localEvent('ics', icsSourceId: 'feed'),
          localEvent('ics_file_imported'),
          localEvent('fresh'),
        ],
      );
      await untilSynced(cubit);

      expect(lookups, ['otzaria_event_id=fresh']);
      expect(
        cubit.state.events.firstWhere((e) => e.id == 'old').googleEventId,
        isNull,
      );
    });

    test('a failed upload is shown, logged and retried', () async {
      var insertFails = true;
      final (cubit, settings) = await build(
        _Google(
          handler: (request) async {
            if (isLookup(request)) return _json({'items': []});
            if (request.method == 'POST') {
              return insertFails
                  ? _json({
                      'error': {'code': 403, 'message': 'Forbidden'},
                    }, 403)
                  : _json({'id': 'g-retry'});
            }
            return _json({'items': []});
          },
        ),
        events: [localEvent('local')],
      );
      await untilSynced(cubit);

      expect(cubit.state.events.single.googleEventId, isNull);
      expect(
        cubit.state.googleCalendarSyncError,
        startsWith('אירוע לא הועלה ל-Google Calendar'),
      );
      expect(loggedFailures, hasLength(1));
      final report = GoogleCalendarDiagnostics.instance.collect()!;
      expect(report['writeFailures'], 1);
      expect(report['userEventsWithoutGoogleId'], 1);
      expect((report['lastWriteFailure'] as Map)['operation'], 'export');

      insertFails = false;
      await cubit.syncGoogleCalendar(interactive: false);
      expect(cubit.state.events.single.googleEventId, 'g-retry');
      expect(cubit.state.googleCalendarSyncError, isNull);
    });

    test('adding an event while disconnected stays quiet', () async {
      final (cubit, _) = await build(_Google());

      await cubit.addEvent(
        title: 'פגישה',
        baseGregorianDate: DateTime.now(),
        recurrenceType: RecurrenceType.none,
      );

      expect(cubit.state.events.single.googleEventId, isNull);
      expect(cubit.state.googleCalendarSyncError, isNot(contains('הועלה')));
      expect(loggedFailures, isEmpty);
    });

    test('a failed write of a new event is shown and logged', () async {
      final (cubit, settings) = await build(
        _Google(
          handler: (request) async {
            if (request.method == 'POST') {
              return _json({
                'error': {'code': 403, 'message': 'Forbidden'},
              }, 403);
            }
            return _json({'items': []});
          },
        ),
      );
      await untilSynced(cubit);

      await cubit.addEvent(
        title: 'פגישה',
        baseGregorianDate: DateTime.now(),
        recurrenceType: RecurrenceType.none,
      );

      expect(cubit.state.events.single.googleEventId, isNull);
      expect(
        cubit.state.googleCalendarSyncError,
        startsWith('אירוע לא הועלה ל-Google Calendar'),
      );
      expect(loggedFailures, hasLength(1));
      final report = GoogleCalendarDiagnostics.instance.collect()!;
      expect((report['lastWriteFailure'] as Map)['operation'], 'upsert');
    });

    test('an event deleted while being added is removed from Google', () async {
      final insertStarted = Completer<void>();
      final releaseInsert = Completer<void>();
      final writes = <String>[];
      final (cubit, _) = await build(
        _Google(
          handler: (request) async {
            if (request.method == 'POST') {
              insertStarted.complete();
              await releaseInsert.future;
              return _json({'id': 'g-added'});
            }
            if (request.method == 'DELETE') {
              writes.add('DELETE ${request.url.pathSegments.last}');
              return http.Response('', 204);
            }
            return _json({'items': []});
          },
        ),
      );
      await untilSynced(cubit);

      final adding = cubit.addEvent(
        title: 'פגישה',
        baseGregorianDate: DateTime.now(),
        recurrenceType: RecurrenceType.none,
      );
      await insertStarted.future;
      await cubit.deleteEvent(cubit.state.events.single.id);
      releaseInsert.complete();
      await adding;

      expect(cubit.state.events, isEmpty);
      expect(writes, ['DELETE g-added']);
    });

    test('an add and a quick edit create one Google copy', () async {
      final releaseInsert = Completer<void>();
      final writes = <String>[];
      final (cubit, _) = await build(
        _Google(
          handler: (request) async {
            if (request.method == 'POST') {
              writes.add('POST');
              await releaseInsert.future;
              return _json({'id': 'g-one'});
            }
            if (request.method == 'PATCH') {
              writes.add('PATCH ${request.url.pathSegments.last}');
              return _json({'id': 'g-one'});
            }
            return _json({'items': []});
          },
        ),
      );
      await untilSynced(cubit);

      final adding = cubit.addEvent(
        title: 'פגישה',
        baseGregorianDate: DateTime.now(),
        recurrenceType: RecurrenceType.none,
      );
      await until(() => writes.isNotEmpty);
      final editing = cubit.updateEvent(
        cubit.state.events.single.copyWith(title: 'פגישה מעודכנת'),
      );
      releaseInsert.complete();
      await Future.wait([adding, editing]);

      expect(writes, ['POST', 'PATCH g-one']);
      expect(cubit.state.events.single.googleEventId, 'g-one');
    });

    test('only the window that owns uploads uploads', () async {
      var lookups = 0;
      final (cubit, settings) = await build(
        _Google(
          handler: (request) async {
            if (isLookup(request)) lookups++;
            return _json({'items': []});
          },
        ),
        events: [localEvent('local')],
        uploads: false,
      );
      await untilSynced(cubit);

      expect(lookups, 0);
      expect(cubit.state.events.single.googleEventId, isNull);
    });

    test('an event deleted during the upload is removed from Google', () async {
      final insertStarted = Completer<void>();
      final releaseInsert = Completer<void>();
      final writes = <String>[];
      final (cubit, settings) = await build(
        _Google(
          handler: (request) async {
            if (request.method == 'POST') {
              insertStarted.complete();
              await releaseInsert.future;
              return _json({'id': 'g-orphan'});
            }
            if (request.method == 'DELETE') {
              writes.add('DELETE ${request.url.pathSegments.last}');
              return http.Response('', 204);
            }
            return _json({'items': []});
          },
        ),
        events: [localEvent('local')],
      );
      await insertStarted.future;
      await cubit.deleteEvent('local');
      releaseInsert.complete();
      await untilSynced(cubit);

      expect(cubit.state.events, isEmpty);
      expect(writes, ['DELETE g-orphan']);
    });

    test('an event edited during the upload is updated after it', () async {
      final insertStarted = Completer<void>();
      final releaseInsert = Completer<void>();
      final writes = <String>[];
      final (cubit, settings) = await build(
        _Google(
          handler: (request) async {
            if (request.method == 'POST') {
              writes.add('POST');
              insertStarted.complete();
              await releaseInsert.future;
              return _json({'id': 'g-edited'});
            }
            if (request.method == 'PATCH') {
              final body = jsonDecode(request.body) as Map;
              writes.add('PATCH ${body['summary']}');
              return _json({'id': 'g-edited'});
            }
            return _json({'items': []});
          },
        ),
        events: [localEvent('local')],
      );
      await insertStarted.future;
      await cubit.updateEvent(
        cubit.state.events.single.copyWith(title: 'כותרת חדשה'),
      );
      releaseInsert.complete();
      await untilSynced(cubit);
      await until(() => writes.length == 2);

      expect(writes, ['POST', 'PATCH כותרת חדשה']);
      expect(cubit.state.events.single.googleEventId, 'g-edited');
      expect(cubit.state.events.single.title, 'כותרת חדשה');
    });

    test(
      'expanded instances do not overwrite an uploaded local series',
      () async {
        Map<String, dynamic>? master;
        final original = localEvent('series-local').copyWith(
          recurrenceType: RecurrenceType.weekly,
          recurrenceEndDate: () {
            final now = DateTime.now();
            return DateTime(now.year, now.month, now.day + 30);
          },
        );
        final (cubit, settings) = await build(
          _Google(
            handler: (request) async {
              if (request.method == 'POST') {
                master = {
                  ...jsonDecode(request.body) as Map<String, dynamic>,
                  'id': 'series',
                };
                return _json(master!);
              }
              if (request.url.pathSegments.last == 'series') {
                return _json(master!);
              }
              if (isLookup(request)) {
                return _json({
                  'items': master == null ? [] : [master],
                });
              }
              if (request.url.path.contains('calendarList')) {
                return _json({'items': []});
              }
              return _json({
                'items': master == null
                    ? []
                    : [
                        for (var i = 1; i <= 2; i++)
                          {
                            ...master!,
                            'id': 'series_instance$i',
                            'recurringEventId': 'series',
                            'recurrence': null,
                            'start': {
                              'date': original.baseGregorianDate
                                  .add(Duration(days: 7 * i))
                                  .toIso8601String()
                                  .substring(0, 10),
                            },
                          },
                      ],
              });
            },
          ),
          events: [original],
        );
        await untilSynced(cubit);
        master!['summary'] = 'Edited in Google';
        await cubit.syncGoogleCalendar(interactive: false);
        final stored = CustomEvent.fromJson(
          (jsonDecode(settings.savedEventsJson) as List).single,
        );
        expect(stored.baseGregorianDate, original.baseGregorianDate);
        expect(stored.recurrenceEndDate, original.recurrenceEndDate);
        expect(stored.googleEventId, 'series');
        expect(stored.title, 'Edited in Google');
        expect(cubit.state.events, hasLength(1));
      },
    );

    test(
      'an ambiguous insert and failed edit survive the next import',
      () async {
        Map<String, dynamic>? remote;
        var failing = true;
        final (cubit, settings) = await build(
          _Google(
            handler: (request) async {
              if (request.method == 'POST') {
                remote = {
                  ...jsonDecode(request.body) as Map<String, dynamic>,
                  'id': 'remote',
                };
                return _json({
                  'error': {'code': 504, 'message': 'Gateway timeout'},
                }, 504);
              }
              if (request.method == 'PATCH') {
                if (failing) {
                  return _json({
                    'error': {'code': 503, 'message': 'Unavailable'},
                  }, 503);
                }
                remote = _applyPatch(
                  remote!,
                  jsonDecode(request.body) as Map<String, dynamic>,
                );
                return _json(remote!);
              }
              if (request.url.path.contains('calendarList')) {
                return _json({'items': []});
              }
              return _json({
                'items': remote == null ? [] : [remote],
              });
            },
          ),
          events: [localEvent('local').copyWith(title: 'Original')],
        );
        await untilSynced(cubit);
        await cubit.updateEvent(
          cubit.state.events.single.copyWith(title: 'Edited'),
        );
        expect(cubit.state.events.single.title, 'Edited');
        failing = false;
        await cubit.syncGoogleCalendar(interactive: false);
        expect(cubit.state.events.single.title, 'Edited');
        expect(
          (jsonDecode(settings.savedEventsJson) as List).single['title'],
          'Edited',
        );
        expect(remote!['summary'], 'Edited');
      },
    );

    for (final recurring in [false, true]) {
      for (final deleted in [false, true]) {
        test(
          'a failed ${deleted ? 'delete' : 'edit'} (recurring: $recurring) is retried after reopening without importing stale data',
          () async {
            Map<String, dynamic>? remote;
            var failWrites = true;
            final google = _Google(
              handler: (request) async {
                if (request.method == 'POST') {
                  remote = {
                    ...jsonDecode(request.body) as Map<String, dynamic>,
                    'id': 'remote',
                  };
                  return _json({
                    'error': {'code': 504, 'message': 'Gateway timeout'},
                  }, 504);
                }
                if (request.method == 'PATCH' || request.method == 'DELETE') {
                  if (failWrites) {
                    return _json({
                      'error': {'code': 503, 'message': 'Unavailable'},
                    }, 503);
                  }
                  if (request.method == 'DELETE') {
                    remote = null;
                    return http.Response('', 204);
                  }
                  remote = _applyPatch(
                    remote!,
                    jsonDecode(request.body) as Map<String, dynamic>,
                  );
                  return _json(remote!);
                }
                if (request.url.path.contains('calendarList')) {
                  return _json({'items': []});
                }
                return _json({
                  'items': remote == null
                      ? []
                      : [
                          if (recurring && !isLookup(request))
                            {
                              ...remote!,
                              'id': 'remote_instance',
                              'recurringEventId': 'remote',
                              'recurrence': null,
                            }
                          else
                            remote,
                        ],
                });
              },
            );
            final (first, settings) = await build(
              google,
              events: [
                localEvent('local').copyWith(
                  title: 'Original',
                  recurrenceType: recurring
                      ? RecurrenceType.weekly
                      : RecurrenceType.none,
                ),
              ],
            );
            await untilSynced(first);
            if (deleted) {
              await first.deleteEvent('local');
            } else {
              await first.updateEvent(
                first.state.events.single.copyWith(title: 'Edited'),
              );
            }
            expect(jsonDecode(settings.outboxJson), contains('local'));
            await first.close();
            failWrites = false;
            final (reopened, _) = await build(google, stored: settings);
            await untilSynced(reopened);
            expect(reopened.state.events, deleted ? isEmpty : hasLength(1));
            if (deleted) {
              expect(remote, isNull);
            } else {
              expect(reopened.state.events.single.title, 'Edited');
              expect(remote!['summary'], 'Edited');
            }
            expect(jsonDecode(settings.outboxJson), isEmpty);
          },
        );
      }
    }

    test(
      'backfill in one window and an edit in another share one writer',
      () async {
        final settings = _Settings(jsonEncode([localEvent('local').toJson()]));
        final shared = CalendarAlertsOwner(
          store: RepositoryCalendarAlertsStore(settings),
          notifications: _Notifications(),
          pluginEvents: () async => [],
          dedupeDuplicates: false,
        );
        addTearDown(() async {
          await shared.idle;
          shared.dispose();
        });
        final started = Completer<void>();
        final release = Completer<void>();
        var inserts = 0;
        Map<String, dynamic>? remote;
        final google = _Google(
          handler: (request) async {
            if (request.method == 'POST') {
              inserts++;
              started.complete();
              await release.future;
              remote = {
                ...jsonDecode(request.body) as Map<String, dynamic>,
                'id': 'g',
              };
              return _json(remote!);
            }
            if (request.method == 'PATCH') {
              remote = _applyPatch(
                remote!,
                jsonDecode(request.body) as Map<String, dynamic>,
              );
              return _json(remote!);
            }
            return _json({'items': []});
          },
        );
        final (first, _) = await build(
          google,
          stored: settings,
          alerts: LocalCalendarAlertsClient(shared),
        );
        await started.future;
        final (second, _) = await build(
          google,
          stored: settings,
          alerts: LocalCalendarAlertsClient(shared),
          uploads: false,
        );
        await second.initialSyncDone;
        await second.updateEvent(
          second.state.events.single.copyWith(
            title: 'Edited in another window',
          ),
        );
        release.complete();
        await first.initialSyncDone;
        expect(inserts, 1);
        expect(remote!['summary'], 'Edited in another window');
        expect(first.state.events.single.title, 'Edited in another window');
        expect(second.state.events.single.googleEventId, 'g');
        expect(jsonDecode(settings.outboxJson), isEmpty);
      },
    );

    test('parallel repository writers use one server event identity', () async {
      final copies = <String, Map<String, dynamic>>{};
      final bothLookedUp = Completer<void>();
      var lookups = 0;
      var autoId = 0;
      final google = _Google(
        handler: (request) async {
          if (isLookup(request)) {
            if (++lookups == 2) {
              bothLookedUp.complete();
            }
            await bothLookedUp.future;
            return _json({'items': []});
          }
          if (request.method == 'POST') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final id = body['id'] as String? ?? 'auto${++autoId}';
            if (copies.containsKey(id)) {
              return _json({
                'error': {'code': 409, 'message': 'Duplicate'},
              }, 409);
            }
            copies[id] = {...body, 'id': id};
            return _json(copies[id]!);
          }
          final id = request.url.pathSegments.last;
          if (request.method == 'PATCH') {
            copies[id] = _applyPatch(
              copies[id]!,
              jsonDecode(request.body) as Map<String, dynamic>,
            );
          }
          return _json(copies[id]!);
        },
      );
      final event = localEvent('parallel');
      final result = await Future.wait([
        GoogleCalendarRepository(google)
            .exportEvents([event], 'Asia/Jerusalem'),
        GoogleCalendarRepository(google).upsertEvent(event, 'Asia/Jerusalem'),
      ]);
      expect(copies, hasLength(1));
      expect(copies.keys.single, matches(RegExp(r'^[0-9a-v]{5,1024}$')));
      expect(
        (result[0] as GoogleCalendarExportResult).ids[event.id],
        result[1],
      );
    });

    test('the diagnostics section goes away with the cubit', () async {
      final (cubit, _) = await build(_Google());
      expect(GoogleCalendarDiagnostics.instance.collect(), isNotNull);
      await cubit.close();
      expect(GoogleCalendarDiagnostics.instance.collect(), isNull);
    });
  });

  test('a rejected write throws instead of returning nothing', () async {
    final repository = GoogleCalendarRepository(
      _Google(
        handler: (_) async => _json({
          'error': {'code': 403, 'message': 'Forbidden'},
        }, 403),
      ),
    );
    final event = CustomEvent(
      id: 'local-event',
      title: 'פגישה',
      description: '',
      createdAt: DateTime(2026, 10, 18),
      baseGregorianDate: DateTime(2026, 10, 18),
      baseJewishYear: 5787,
      baseJewishMonth: 7,
      baseJewishDay: 7,
      recurrenceType: RecurrenceType.none,
    );

    await expectLater(
      repository.upsertEvent(event, 'Asia/Jerusalem'),
      throwsA(isA<GoogleCalendarWriteException>()),
    );
    await expectLater(
      GoogleCalendarRepository(_Google()).upsertEvent(event, 'Asia/Jerusalem'),
      throwsA(isA<GoogleCalendarWriteException>()),
    );
  });
}
