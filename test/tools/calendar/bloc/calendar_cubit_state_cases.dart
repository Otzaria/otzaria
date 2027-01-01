part of 'calendar_cubit_test.dart';

void _cubitStateTests() {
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
    test('שומר אירועי משתמש מהאחסון כאשר נקרא במקביל ל-_initializeCalendar', () async {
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
    });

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
}
