import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_times_panel.dart';

const mealTimeIds = {'fridayRegularMeal', 'melaveMalka'};
const mealPanelBaseIds = {'sunrise', 'chatzos', 'sunset', 'chatzosLayla'};
const mealPanelBoundaryKey = ValueKey('calendar-meal-times-panel');

CalendarState mealTimesState(
  DateTime date, {
  bool enabled = true,
  bool twelve = false,
}) {
  final jewish = JewishDate.fromDateTime(date);
  return CalendarState.initial().copyWith(
    selectedGregorianDate: date,
    currentGregorianDate: date,
    todayGregorianDate: date,
    selectedJewishDate: jewish,
    currentJewishDate: jewish,
    selectedCity: 'ירושלים',
    inIsrael: true,
    calendarView: CalendarView.day,
    dailyTimes: calculateDailyTimes(date, 'ירושלים'),
    enabledZmanim: {...mealPanelBaseIds, if (enabled) ...mealTimeIds},
    twelveHourClock: twelve,
  );
}

ThemeData mealTimesTheme(Brightness brightness) {
  final seed = brightness == Brightness.dark
      ? AppSeedColors.defaultDark
      : AppSeedColors.defaultLight;
  final scheme = AppThemeData.createColorScheme(seed, brightness);
  return brightness == Brightness.dark
      ? AppThemeData.dark(scheme, compactMenuMode: false)
      : AppThemeData.light(
          scheme,
          compactMenuMode: false,
          variant: AppThemeVariant.ofSeed(seed),
        );
}

Future<void> pumpMealTimesPanel(
  WidgetTester tester,
  CalendarState state, {
  required double width,
  required Brightness brightness,
}) async {
  final panelWidth = width < 840 ? width - 16 : 340.0;
  await tester.pumpWidget(
    MaterialApp(
      theme: mealTimesTheme(brightness),
      home: Scaffold(
        body: Directionality(
          textDirection: TextDirection.rtl,
          child: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 780),
              textScaler: const TextScaler.linear(1.3),
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: RepaintBoundary(
                key: mealPanelBoundaryKey,
                child: SizedBox(
                  width: panelWidth,
                  height: 740,
                  child: Builder(
                    builder: (context) => ColoredBox(
                      color: AppSurfaces.panelBackground(context),
                      child: CalendarTimesPanel(
                        state: state,
                        onOpenCalendarCalculationPage: (_) async {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> withMealTimesView(
  WidgetTester tester, {
  required double width,
  required Future<void> Function() body,
}) async {
  final previousPlatform = debugDefaultTargetPlatformOverride;
  final previousShadows = debugDisableShadows;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 780);
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  debugDisableShadows = false;
  try {
    await body();
  } finally {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      debugDefaultTargetPlatformOverride = previousPlatform;
      debugDisableShadows = previousShadows;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  }
}

Map<String, Object> mealLabelGeometry(WidgetTester tester, String label) {
  final finder = find.text(label);
  expect(finder, findsOneWidget);
  final rich = find.descendant(
    of: finder,
    matching: find.byWidgetPredicate((widget) => widget is RichText),
  );
  final paragraph = tester.renderObject<RenderParagraph>(rich);
  expect(paragraph.didExceedMaxLines, isFalse, reason: label);
  final transform = paragraph.getTransformTo(null);
  final rect = MatrixUtils.transformRect(transform, paragraph.paintBounds);
  final panel = tester.getRect(find.byKey(mealPanelBoundaryKey));
  expect(rect.left, greaterThanOrEqualTo(panel.left - 0.01), reason: label);
  expect(rect.right, lessThanOrEqualTo(panel.right + 0.01), reason: label);
  expect(rect.top, greaterThanOrEqualTo(panel.top - 0.01), reason: label);
  expect(rect.bottom, lessThanOrEqualTo(panel.bottom + 0.01), reason: label);
  return {
    'label': label,
    'rect': [
      rect.left - panel.left,
      rect.top - panel.top,
      rect.width,
      rect.height,
    ],
    'didExceedMaxLines': paragraph.didExceedMaxLines,
  };
}
