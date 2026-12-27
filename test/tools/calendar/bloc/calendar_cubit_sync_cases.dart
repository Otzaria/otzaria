part of 'calendar_cubit_test.dart';

void _syncAndAlertTests() {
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
          allDayEvent(DateTime(2026, 5, 15), DateTime(2026, 5, 16))
            ..id = 'g-paged'
            ..summary = 'כותרת ראשונה';
      final secondPageEvent =
          allDayEvent(DateTime(2026, 5, 15), DateTime(2026, 5, 16))
            ..id = 'g-paged'
            ..summary = 'כותרת מעודכנת';

      final merged = google.mergeGoogleEventPages(const [], [
        [firstPageEvent],
        [secondPageEvent],
      ]);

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
      final importedFromGoogle = _buildUserEvent(id: 'g-imported')
          .copyWith(title: 'יובא מגוגל', googleEventId: 'g-imported');
      final createdInOtzaria = _buildUserEvent(id: 'otzaria-local')
          .copyWith(title: 'נוצר באוצריא', googleEventId: 'g-remote-copy');
      final plainLocal = _buildUserEvent(id: 'plain-local')
          .copyWith(title: 'ללא גוגל');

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
