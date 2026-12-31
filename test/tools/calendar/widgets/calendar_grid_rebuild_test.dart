// בחירת יום בלוח החודש בונה מחדש רק את שני התאים שהבחירה עוברת ביניהם.
// כל שינוי אחר שהלוח מציג (חודש, סוג לוח, אירועים) עדיין בונה את כולו.

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tools/calendar/calendar_screen.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_day_cell.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_main_panel.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../../../test_helpers/memory_cache_provider.dart';
import '../support/calendar_cubit_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    tz.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Jerusalem'));
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late CalendarCubit cubit;
  late SettingsBloc settingsBloc;

  setUp(() {
    settingsBloc = SettingsBloc(repository: SettingsRepository())
      ..add(LoadSettings());
    cubit = CalendarCubit(
      notificationService: FakeNotificationService(),
      googleCalendarService: FakeGoogleCalendarService(),
    );
  });

  tearDown(() async {
    await cubit.close();
    await settingsBloc.close();
  });

  Future<void> pumpCalendar(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: settingsBloc),
              BlocProvider.value(value: cubit),
            ],
            child: const CalendarWidget(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// כמה תאי יום נבנו מחדש בזמן [action].
  Future<int> dayCellBuilds(
    WidgetTester tester,
    void Function() action,
  ) async {
    var builds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is HoverableDayCell) builds++;
    };
    try {
      action();
      await tester.pumpAndSettle();
    } finally {
      debugOnRebuildDirtyWidget = previous;
    }
    return builds;
  }

  /// יום אחר באותו חודש עברי כמו היום הנבחר.
  (JewishDate, DateTime) otherDayInMonth() {
    final selected = cubit.state.selectedJewishDate;
    final day = selected.getJewishDayOfMonth() == 10 ? 20 : 10;
    final jd = JewishDate()
      ..setJewishDate(selected.getJewishYear(), selected.getJewishMonth(), day);
    return (jd, jd.getGregorianCalendar());
  }

  bool isSelectedCell(WidgetTester tester, DateTime date) => tester
      .widgetList<Semantics>(find.byType(Semantics))
      .any(
        (s) =>
            s.properties.label == formatEventDate(date) &&
            s.properties.selected == true,
      );

  testWidgets('בחירת יום באותו חודש בונה מחדש רק את שני התאים', (
    tester,
  ) async {
    await pumpCalendar(tester);
    final before = cubit.state.selectedGregorianDate;
    final (jd, date) = otherDayInMonth();

    final builds = await dayCellBuilds(
      tester,
      () => cubit.selectDate(jd, date),
    );

    expect(builds, 2);
    expect(isSelectedCell(tester, date), isTrue);
    expect(isSelectedCell(tester, before), isFalse);
  });

  testWidgets('מעבר לחודש הבא בונה את כל הלוח', (tester) async {
    await pumpCalendar(tester);

    final builds = await dayCellBuilds(tester, cubit.next);

    expect(builds, greaterThanOrEqualTo(42));
    expect(isSelectedCell(tester, cubit.state.selectedGregorianDate), isTrue);
  });

  testWidgets('שינוי סוג הלוח בונה את כל הלוח', (tester) async {
    await pumpCalendar(tester);

    final builds = await dayCellBuilds(
      tester,
      () => cubit.changeCalendarType(CalendarType.gregorian),
    );

    expect(builds, greaterThanOrEqualTo(42));
  });

  testWidgets('אירוע חדש מופיע בתא שלו', (tester) async {
    await pumpCalendar(tester);
    final (jd, date) = otherDayInMonth();
    final event = CustomEvent(
      id: 'grid-rebuild',
      title: 'שיעור בדיקה',
      description: '',
      createdAt: DateTime(2026),
      baseGregorianDate: date,
      baseJewishYear: jd.getJewishYear(),
      baseJewishMonth: jd.getJewishMonth(),
      baseJewishDay: jd.getJewishDayOfMonth(),
      recurrenceType: RecurrenceType.none,
      recurringYears: null,
    );

    final builds = await dayCellBuilds(
      tester,
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      () => cubit.emit(cubit.state.copyWith(events: [event])),
    );

    expect(builds, greaterThanOrEqualTo(42));
    expect(find.textContaining('שיעור בדיקה'), findsWidgets);
  });

  // פתיחת החלונית בצד וגרירת גבול החלון משנות את רוחב הלוח בכל פריים.
  testWidgets('שינוי רוחב הלוח אינו בונה מחדש את תאי הימים', (tester) async {
    await pumpCalendar(tester);

    final builds = await dayCellBuilds(
      tester,
      () => tester.view.physicalSize = const Size(1250, 900),
    );

    expect(builds, 0);
  });

  for (final size in [const Size(1400, 600), const Size(700, 900)]) {
    testWidgets('הלוח באמצע, ברוחב לכל היותר פי 1.52 מהגובה: $size', (
      tester,
    ) async {
      await pumpCalendar(tester);
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();

      final panel = tester.getRect(find.byType(CalendarMainPanel));
      final grid = tester.getRect(
        find
            .descendant(
              of: find.byType(CalendarMainPanel),
              matching: find.byType(Padding),
            )
            .first,
      );
      final tall = panel.height > panel.width * 1.15;
      final expected = tall
          ? panel.width
          : (panel.height * 1.52).clamp(0.0, panel.width);
      expect(grid.width, closeTo(expected, 0.01));
      expect(grid.height, closeTo(panel.height, 0.01));
      expect(grid.center.dx, closeTo(panel.center.dx, 0.01));
    });
  }
}
