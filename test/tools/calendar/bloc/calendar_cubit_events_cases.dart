part of 'calendar_cubit_test.dart';

void _eventTests() {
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

      test('רינדור רשת חודש שלמה מהיר משמעותית מסריקה מלאה בכל יום', () async {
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
      });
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
}
