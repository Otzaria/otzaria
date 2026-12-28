// PR #8312 (בקשת Nathaniel-260): כפתורי הדף היומי ופרשת השבוע קבועים בתחתית
// חלונית הזמנים — גלויים בלי גלילה בחלונית נמוכה, ובתחתית שלה בחלונית גבוהה.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_times_panel.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

const _panelKey = Key('times-panel');

Future<void> _pumpPanel(
  WidgetTester tester, {
  required double height,
  DateTime? date,
}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = CalendarState.initial().copyWith(
    selectedGregorianDate: date ?? DateTime(2026, 12, 17),
    inIsrael: true,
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
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              key: _panelKey,
              width: 360,
              height: height,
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

Finder _daf() => find.textContaining('דף היומי');
Finder _parasha() => find.text('פרשת השבוע: ויגש');

void main() {
  setUpAll(tz_data.initializeTimeZones);

  testWidgets('חלונית נמוכה: שני הכפתורים גלויים בלי גלילה (PR #8312)', (
    tester,
  ) async {
    await _pumpPanel(tester, height: 200);
    final panel = tester.getRect(find.byKey(_panelKey));
    for (final button in [_daf(), _parasha()]) {
      expect(button.hitTestable(), findsOneWidget);
      final rect = tester.getRect(button);
      expect(rect.bottom, lessThanOrEqualTo(panel.bottom));
      expect(rect.top, greaterThanOrEqualTo(panel.top));
    }
  });

  testWidgets('חלונית גבוהה: הכפתורים בתחתית החלונית (PR #8312)', (
    tester,
  ) async {
    await _pumpPanel(tester, height: 2200);
    final panel = tester.getRect(find.byKey(_panelKey));
    final parasha = tester.getRect(_parasha());
    final daf = tester.getRect(_daf());
    expect(panel.bottom - parasha.bottom, lessThan(48));
    expect(daf.bottom, lessThan(parasha.top));
  });

  testWidgets('בשבת בלי פרשה נשאר רק הדף היומי, בתחתית (PR #8312)', (
    tester,
  ) async {
    // שבת סוכות תשפ"ז — אין פרשה; הכפתור מציג את הפרשה הבאה או נעלם, ובשני
    // המקרים הכפתור האחרון בתחתית.
    await _pumpPanel(tester, height: 2200, date: DateTime(2026, 9, 26));
    final panel = tester.getRect(find.byKey(_panelKey));
    final last = find.textContaining('פרשת השבוע').evaluate().isEmpty
        ? _daf()
        : find.textContaining('פרשת השבוע');
    expect(panel.bottom - tester.getRect(last).bottom, lessThan(48));
  });

  testWidgets('חלונית נמוכה מהכפתורים: בלי גלישה, והכול נגלל כמו קודם', (
    tester,
  ) async {
    // לוח בטלפון לרוחב (700x300): החלונית מתחת ללוח בגובה של כ-105 פיקסלים,
    // נמוך מגובה שני הכפתורים. כפתורים קבועים כאן גלשו מהחלונית ולא השאירו
    // מקום לזמנים.
    await _pumpPanel(tester, height: 105);
    expect(tester.takeException(), isNull);
    // הזמנים בראש החלונית, והכפתורים מתחתם — מחוץ לתצוגה עד שגוללים.
    final panel = tester.getRect(find.byKey(_panelKey));
    expect(tester.getRect(_daf()).top, greaterThan(panel.bottom));
    await tester.scrollUntilVisible(_parasha(), 50);
    expect(_parasha().hitTestable(), findsOneWidget);
  });
}
