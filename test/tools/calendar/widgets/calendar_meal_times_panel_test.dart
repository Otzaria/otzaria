import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/dialogs/zmanim_settings_dialog.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_print_helpers.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

import '../../../support/golden_fonts.dart';
import '../support/meal_times_fixture.dart';

class _TableSelection extends Cubit<CalendarState> implements CalendarCubit {
  _TableSelection(super.initialState);
  final calls = <(String, bool)>[];

  @override
  Future<void> setZmanEnabled(String id, bool enabled) async {
    calls.add((id, enabled));
    final selected = Set<String>.of(state.enabledZmanim);
    if (enabled) {
      selected.add(id);
    } else {
      selected.remove(id);
    }
    emit(state.copyWith(enabledZmanim: selected));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    tz_data.initializeTimeZones();
    await loadGoldenFonts();
  });

  for (final sample in [
    (
      day: DateTime(2026, 8, 7),
      id: 'fridayRegularMeal',
      title: 'הימנעות מסעודה רגילה',
      subtitle: 'תחילת שעה עשירית',
    ),
    (
      day: DateTime(2026, 8, 8),
      id: 'melaveMalka',
      title: 'מלווה מלכה לכתחילה',
      subtitle: 'סוף שעה רביעית',
    ),
  ]) {
    for (final width in [360.0, 1200.0]) {
      testWidgets(
        'Meal panel ${sample.id} at ${width.toInt()} keeps opt-in labels and print order',
        (tester) async {
          await withMealTimesView(
            tester,
            width: width,
            body: () async {
              final brightness = width == 360
                  ? Brightness.light
                  : Brightness.dark;
              final off = mealTimesState(sample.day, enabled: false);
              await pumpMealTimesPanel(
                tester,
                off,
                width: width,
                brightness: brightness,
              );
              expect(find.text(sample.title), findsNothing);
              final on = mealTimesState(sample.day, twelve: true);
              await pumpMealTimesPanel(
                tester,
                on,
                width: width,
                brightness: brightness,
              );
              mealLabelGeometry(tester, sample.title);
              mealLabelGeometry(tester, sample.subtitle);
              final time = zmanTimeForDisplay(
                on.dailyTimes[sample.id]!,
                twelveHourClock: true,
              );
              expect(find.text(time), findsWidgets);
              final labels = sample.id == 'fridayRegularMeal'
                  ? [
                      'הנץ הנראה',
                      'חצות היום',
                      sample.title,
                      'שקיעה',
                      'חצות לילה',
                    ]
                  : [
                      'הנץ הנראה',
                      'חצות היום',
                      'שקיעה',
                      sample.title,
                      'חצות לילה',
                    ];
              final points = [
                for (final label in labels)
                  tester.getTopRight(
                    find
                        .ancestor(
                          of: find.text(label),
                          matching: find.byType(Material),
                        )
                        .first,
                  ),
              ];
              for (var i = 1; i < points.length; i++) {
                final previous = points[i - 1];
                final next = points[i];
                expect(
                  next.dy > previous.dy ||
                      ((next.dy - previous.dy).abs() < 1 &&
                          next.dx < previous.dx),
                  isTrue,
                  reason:
                      '${labels[i - 1]} must precede ${labels[i]} in RTL reading order',
                );
              }
              final printed = calendarPrintedZmanimFor(
                on,
                sample.day,
                on.enabledZmanim,
              );
              final expectedIds = sample.id == 'fridayRegularMeal'
                  ? ['sunrise', 'chatzos', sample.id, 'sunset', 'chatzosLayla']
                  : ['sunrise', 'chatzos', 'sunset', sample.id, 'chatzosLayla'];
              expect(printed.map((row) => row.$1), [
                for (final id in expectedIds)
                  kZmanimRegistry.firstWhere((def) => def.id == id).fullName,
              ]);
              expect(printed.map((row) => row.$2), [
                for (final id in expectedIds)
                  zmanTimeForDisplay(on.dailyTimes[id]!, twelveHourClock: true),
              ]);
            },
          );
        },
      );
    }
  }

  testWidgets(
    'Additional times uses explicit opt-in checkboxes for both meal rows',
    (tester) async {
      await withMealTimesView(
        tester,
        width: 1200,
        body: () async {
          final table = _TableSelection(
            mealTimesState(DateTime(2026, 8, 8), enabled: false),
          );
          try {
            await tester.pumpWidget(
              MaterialApp(
                theme: mealTimesTheme(Brightness.light),
                home: BlocProvider<CalendarCubit>.value(
                  value: table,
                  child: const Directionality(
                    textDirection: TextDirection.rtl,
                    child: Scaffold(
                      body: Center(child: ZmanimSettingsContent()),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            for (final id in mealTimeIds) {
              final def = kZmanimRegistry.firstWhere((def) => def.id == id);
              final label = find.text(def.fullName);
              final scrollable = find.descendant(
                of: find.byType(ZmanimSettingsContent),
                matching: find.byType(Scrollable),
              );
              tester.state<ScrollableState>(scrollable).position.jumpTo(0);
              await tester.pump();
              await tester.scrollUntilVisible(
                label,
                300,
                scrollable: scrollable,
              );
              final row = find
                  .ancestor(of: label, matching: find.byType(Row))
                  .first;
              final checkbox = find.descendant(
                of: row,
                matching: find.byType(Checkbox),
              );
              expect(tester.widget<Checkbox>(checkbox).value, isFalse);
              await tester.tap(checkbox);
              await tester.pumpAndSettle();
              expect(table.calls.last, (id, true));
              expect(tester.widget<Checkbox>(checkbox).value, isTrue);
              await tester.tap(checkbox);
              await tester.pumpAndSettle();
              expect(table.calls.last, (id, false));
              expect(tester.widget<Checkbox>(checkbox).value, isFalse);
            }
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await table.close();
          }
        },
      );
    },
  );
}
