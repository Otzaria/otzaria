import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tools/calendar/calendar_screen.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_events_panel.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../support/calendar_cubit_fakes.dart';

/// מקשי ניווט חודש/שנה בלוח השנה: Ctrl+חצים (המקורי) ו-PageUp/PageDown
/// (חלופה לכל הפלטפורמות; ב-macOS Ctrl+חצים הם קיצורי המערכת).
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
    await settingsBloc.close();
    await cubit.close();
  });

  Widget host({Widget? above}) => MaterialApp(
    home: Scaffold(
      body: MultiBlocProvider(
        providers: [
          BlocProvider.value(value: settingsBloc),
          BlocProvider.value(value: cubit),
        ],
        child: above == null
            ? const CalendarWidget()
            : Column(
                children: [
                  above,
                  const Expanded(child: CalendarWidget()),
                ],
              ),
      ),
    ),
  );

  Future<void> pumpAt(WidgetTester tester, DateTime date) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    cubit.jumpToDate(date);
    await tester.pumpAndSettle();
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    List<LogicalKeyboardKey> modifiers = const [],
  }) async {
    for (final m in modifiers) {
      await tester.sendKeyDownEvent(m);
    }
    await tester.sendKeyDownEvent(key);
    await tester.pump();
    await tester.sendKeyUpEvent(key);
    for (final m in modifiers.reversed) {
      await tester.sendKeyUpEvent(m);
    }
    await tester.pump();
  }

  final start = DateTime(2026, 6, 15);

  group('calendar month/year keys', () {
    testWidgets('PageDown moves one month forward, PageUp one back', (
      tester,
    ) async {
      await pumpAt(tester, start);
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(cubit.state.selectedGregorianDate, DateTime(2026, 7, 15));
      await press(tester, LogicalKeyboardKey.pageUp);
      await press(tester, LogicalKeyboardKey.pageUp);
      expect(cubit.state.selectedGregorianDate, DateTime(2026, 5, 15));
    });

    testWidgets('Shift+PageDown moves one year forward, Shift+PageUp back', (
      tester,
    ) async {
      await pumpAt(tester, start);
      await press(
        tester,
        LogicalKeyboardKey.pageDown,
        modifiers: [LogicalKeyboardKey.shiftLeft],
      );
      expect(cubit.state.selectedGregorianDate, DateTime(2027, 6, 15));
      await press(
        tester,
        LogicalKeyboardKey.pageUp,
        modifiers: [LogicalKeyboardKey.shiftLeft],
      );
      await press(
        tester,
        LogicalKeyboardKey.pageUp,
        modifiers: [LogicalKeyboardKey.shiftLeft],
      );
      expect(cubit.state.selectedGregorianDate, DateTime(2025, 6, 15));
    });

    testWidgets('חצים בשדה חיפוש האירועים אינם מזיזים את התאריך', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpAt(tester, start);
      if (find.byType(CalendarEventsPanel).evaluate().isEmpty) {
        await press(
          tester,
          LogicalKeyboardKey.keyE,
          modifiers: [LogicalKeyboardKey.controlLeft],
        );
        await tester.pumpAndSettle();
      }
      await tester.tap(
        find.descendant(
          of: find.byType(CalendarEventsPanel),
          matching: find.byType(TextField),
        ),
      );
      await tester.pumpAndSettle();
      expect(ShortcutHelper.isEditingText, isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(cubit.state.selectedGregorianDate, start);
    });

    testWidgets('Ctrl+arrows still navigate month and year', (tester) async {
      await pumpAt(tester, start);
      await press(
        tester,
        LogicalKeyboardKey.arrowLeft,
        modifiers: [LogicalKeyboardKey.controlLeft],
      );
      expect(cubit.state.selectedGregorianDate, DateTime(2026, 7, 15));
      await press(
        tester,
        LogicalKeyboardKey.arrowRight,
        modifiers: [LogicalKeyboardKey.controlLeft],
      );
      expect(cubit.state.selectedGregorianDate, DateTime(2026, 6, 15));
      await press(
        tester,
        LogicalKeyboardKey.arrowUp,
        modifiers: [LogicalKeyboardKey.controlLeft],
      );
      expect(cubit.state.selectedGregorianDate, DateTime(2027, 6, 15));
    });

    testWidgets('חץ עם Alt, Shift או Meta אינו מעביר יום', (tester) async {
      await pumpAt(tester, start);
      for (final modifier in const [
        LogicalKeyboardKey.altLeft,
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.metaLeft,
      ]) {
        await press(
          tester,
          LogicalKeyboardKey.arrowLeft,
          modifiers: [modifier],
        );
        expect(
          cubit.state.selectedGregorianDate,
          start,
          reason: '${modifier.debugName}',
        );
      }

      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(cubit.state.selectedGregorianDate, DateTime(2026, 6, 16));
    });

    for (final (isMac, modifier) in const [
      (false, LogicalKeyboardKey.controlLeft),
      (true, LogicalKeyboardKey.metaLeft),
    ]) {
      testWidgets(
        '${modifier.debugName} מפעיל קיצור כלי, גם על ספרה בלוח הספרות',
        (tester) async {
          ShortcutHelper.isMacForTesting = isMac;
          addTearDown(() => ShortcutHelper.isMacForTesting = null);
          DateTime selected() {
            final date = cubit.state.selectedGregorianDate;
            return DateTime(date.year, date.month, date.day);
          }

          // אחרי השקיעה "היום" של הלוח הוא כבר התאריך הלועזי הבא.
          cubit.jumpToToday();
          final today = selected();
          expect(today, isNot(DateUtils.dateOnly(start)));

          await pumpAt(tester, start);
          await press(tester, LogicalKeyboardKey.keyD, modifiers: [modifier]);
          expect(selected(), today);

          addTearDown(settingsBloc.close);
          settingsBloc = StubSettingsBloc(
            SettingsState.initial().copyWith(
              shortcuts: const {'key-shortcut-calendar-today': 'ctrl+1'},
            ),
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(host());
          await tester.pumpAndSettle();
          for (final key in [
            LogicalKeyboardKey.digit1,
            LogicalKeyboardKey.numpad1,
          ]) {
            cubit.jumpToDate(start);
            await tester.pumpAndSettle();
            await press(tester, key, modifiers: [modifier]);
            expect(selected(), today, reason: '${key.debugName}');
          }
        },
      );
    }

    testWidgets('page keys do nothing while a text field has focus', (
      tester,
    ) async {
      final fieldFocus = FocusNode();
      addTearDown(fieldFocus.dispose);
      await tester.pumpWidget(host(above: TextField(focusNode: fieldFocus)));
      await tester.pumpAndSettle();
      cubit.jumpToDate(start);
      fieldFocus.requestFocus();
      await tester.pumpAndSettle();
      expect(fieldFocus.hasPrimaryFocus, isTrue);
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(cubit.state.selectedGregorianDate, start);
    });
  });
}
