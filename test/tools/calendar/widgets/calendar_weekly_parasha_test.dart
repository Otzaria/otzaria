// issue #8227: בלוח השנה יש קישור לפרשת השבוע, כמו הקישור לדף היומי.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_times_panel.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

Future<void> _pumpPanel(
  WidgetTester tester,
  DateTime date, {
  bool inIsrael = true,
}) async {
  final state = CalendarState.initial().copyWith(
    selectedGregorianDate: date,
    inIsrael: inIsrael,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemeData.light(
        AppThemeData.createColorScheme(
          AppSeedColors.defaultLight,
          Brightness.light,
        ),
        compactMenuMode: false,
      ),
      home: Scaffold(
        body: Directionality(
          textDirection: TextDirection.rtl,
          child: SingleChildScrollView(
            child: SizedBox(
              width: 360,
              child: CalendarTimesPanel(
                state: state,
                onOpenCalendarCalculationPage: (_) async {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(tz_data.initializeTimeZones);

  final cases = <({String name, DateTime date, bool inIsrael, String label})>[
    (
      name: 'אמצע השבוע',
      date: DateTime(2026, 12, 17),
      inIsrael: true,
      label: 'פרשת השבוע: ויגש',
    ),
    (
      name: 'פרשות מחוברות',
      date: DateTime(2026, 3, 12),
      inIsrael: true,
      label: 'פרשת השבוע: ויקהל-פקודי',
    ),
    (
      name: 'ארץ ישראל וחו"ל שונות',
      date: DateTime(2027, 6, 17),
      inIsrael: false,
      label: 'פרשת השבוע: נשא',
    ),
  ];

  for (final c in cases) {
    testWidgets('קישור לפרשת השבוע בלוח השנה: ${c.name} (issue #8227)', (
      tester,
    ) async {
      await _pumpPanel(tester, c.date, inIsrael: c.inIsrael);
      expect(find.text(c.label), findsOneWidget);
    });
  }
}
