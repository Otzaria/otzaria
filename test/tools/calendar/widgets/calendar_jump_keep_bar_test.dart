// "מעבר לתאריך" בסרגל העליון (issue #7559): פתיחת השדה לא מעלימה את
// כפתורי הסרגל. רק התאריך מתחלף בתיבת ההקלדה, וכל הכפתורים נשארים במקומם.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_side_panel.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_top_bar.dart';
import 'package:otzaria/widgets/layout/floating_panel.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:timezone/data/latest.dart' as tz_data;

import '../../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    tz_data.initializeTimeZones();
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late SettingsBloc settingsBloc;
  setUp(() {
    settingsBloc = SettingsBloc(repository: SettingsRepository())
      ..add(LoadSettings());
  });
  tearDown(() async => settingsBloc.close());

  int closes = 0;
  int previous = 0;

  Future<void> pumpBar(
    WidgetTester tester, {
    required bool open,
    required double width,
    required CalendarView view,
  }) async {
    tester.view.physicalSize = Size(width, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: BlocProvider.value(
          value: settingsBloc,
          child: Scaffold(
            body: CalendarTopBar(
              state: CalendarState.initial().copyWith(
                selectedGregorianDate: DateTime(2026, 11, 17),
                calendarType: CalendarType.gregorian,
                calendarView: view,
              ),
              onJumpToToday: () {},
              onPreviousPeriod: () => previous++,
              onNextPeriod: () {},
              onViewChanged: (_) {},
              activeSidePanelView: CalendarSidePanelView.events,
              isSidePanelVisible: false,
              isSettingsPanelOpen: false,
              onToggleTimesPanel: () {},
              onToggleEventsPanel: () {},
              onToggleSettingsPanel: () {},
              onPrint: () {},
              isJumpToDateSearchOpen: open,
              onToggleJumpToDateSearch: () {},
              onCloseJumpToDateSearch: () => closes++,
              parseInputDate: (_) => null,
              onJumpToDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Finder jumpButton(bool open) =>
      find.byTooltip(open ? 'סגור מעבר לתאריך' : 'מעבר לתאריך');

  Map<String, Rect> buttonRects(WidgetTester tester, {required bool open}) => {
    'today': tester.getRect(find.text('היום')),
    'jump': tester.getRect(jumpButton(open)),
    'prev': tester.getRect(find.byTooltip('קודם')),
    'next': tester.getRect(find.byTooltip('הבא')),
  };

  for (final view in CalendarView.values) {
    for (final width in const [1600.0, 1100.0, 700.0, 420.0]) {
      testWidgets(
        'פתיחת השדה משאירה את הכפתורים במקומם ($view, רוחב $width)',
        (tester) async {
          await pumpBar(tester, open: false, width: width, view: view);
          final closed = buttonRects(tester, open: false);

          await pumpBar(tester, open: true, width: width, view: view);
          await tester.pump(const Duration(milliseconds: 300));
          final opened = buttonRects(tester, open: true);

          for (final key in closed.keys) {
            final a = closed[key]!;
            final b = opened[key]!;
            for (final (name, x, y) in [
              ('left', a.left, b.left),
              ('top', a.top, b.top),
              ('width', a.width, b.width),
              ('height', a.height, b.height),
            ]) {
              expect(
                y,
                moreOrLessEquals(x, epsilon: 0.5),
                reason: '$key: $name השתנה ($a -> $b)',
              );
            }
          }

          // השדה יושב במקום התאריך: בין "הקודם" ל"הבא".
          final field = tester.getRect(find.byType(OtzariaSearchField));
          final prev = opened['prev']!;
          final next = opened['next']!;
          final left = prev.left < next.left ? prev : next;
          final right = prev.left < next.left ? next : prev;
          expect(field.left, greaterThanOrEqualTo(left.right - 0.5));
          expect(field.right, lessThanOrEqualTo(right.left + 0.5));

          // כל גובה השדה מקבל לחיצות, גם הקצוות.
          final fieldBox = tester.renderObject(
            find.byType(OtzariaSearchField),
          );
          for (final dy in [field.top + 1, field.bottom - 1]) {
            final path = tester
                .hitTestOnBinding(Offset(field.center.dx, dy))
                .path;
            expect(
              path.any((entry) {
                final target = entry.target;
                if (target is! RenderObject) return false;
                for (RenderObject? o = target; o != null; o = o.parent) {
                  if (o == fieldBox) return true;
                }
                return false;
              }),
              isTrue,
              reason: 'לחיצה ב-y=$dy לא מגיעה לשדה',
            );
          }

          // הפופאפ ממשיך להיפתח מתחת לשדה.
          expect(
            tester.getRect(find.byType(FloatingPanel)).top,
            greaterThan(field.bottom - 0.5),
          );
        },
        variant: TargetPlatformVariant.desktop(),
      );
    }
  }

  testWidgets('"הקודם" כשהשדה פתוח סוגר אותו ומזיז את התקופה', (tester) async {
    closes = 0;
    previous = 0;
    await pumpBar(
      tester,
      open: true,
      width: 1100,
      view: CalendarView.month,
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('קודם'));
    await tester.pump();
    expect(closes, 1);
    expect(previous, 1);
  });

  testWidgets('Escape בשדה סוגר את מעבר התאריך', (tester) async {
    closes = 0;
    await pumpBar(
      tester,
      open: false,
      width: 1100,
      view: CalendarView.month,
    );
    await pumpBar(tester, open: true, width: 1100, view: CalendarView.month);
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester.binding.focusManager.primaryFocus?.debugLabel,
      'calendarJumpDateSearch',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(closes, 1);
  });
}
