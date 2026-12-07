// בדיקות showCalendarDatePickerDialog: בורר תאריך יחיד לפי סוג הלוח שבהגדרות.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_date_picker_panel.dart';

void main() {
  DateTime? result;
  var completed = false;

  Future<void> open(
    WidgetTester tester,
    CalendarType type, {
    bool showTypeToggle = true,
  }) async {
    result = null;
    completed = false;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showCalendarDatePickerDialog(
                  context: context,
                  initialDate: DateTime(2026, 12, 15),
                  firstDate: DateTime(2000),
                  lastDate: DateTime(2030),
                  calendarType: type,
                  showTypeToggle: showTypeToggle,
                );
                completed = true;
              },
              child: const Text('פתח'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('פתח'));
    await tester.pumpAndSettle();
  }

  bool showHebrew(WidgetTester tester) => tester
      .widget<CalendarDatePickerPanel>(find.byType(CalendarDatePickerPanel))
      .showHebrew;

  testWidgets('לוח לועזי: רשת לועזית וכפתור מעבר לעברי', (tester) async {
    await open(tester, CalendarType.gregorian);
    expect(showHebrew(tester), isFalse);
    expect(find.text('הצג בלוח עברי'), findsOneWidget);
  });

  for (final type in [CalendarType.hebrew, CalendarType.combined]) {
    testWidgets('$type: רשת עברית, והכפתור מחליף ללועזי', (tester) async {
      await open(tester, type);
      expect(showHebrew(tester), isTrue);
      await tester.tap(find.text('הצג בלוח לועזי'));
      await tester.pumpAndSettle();
      expect(showHebrew(tester), isFalse);
    });
  }

  testWidgets('בלי כפתור החלפה: הרשת לפי הגדרת הלוח בלבד', (tester) async {
    await open(tester, CalendarType.combined, showTypeToggle: false);
    expect(showHebrew(tester), isTrue);
    expect(find.text('הצג בלוח לועזי'), findsNothing);
    expect(find.text('הצג בלוח עברי'), findsNothing);
  });

  testWidgets('ביטול מחזיר null', (tester) async {
    await open(tester, CalendarType.gregorian);
    await tester.tap(find.text('ביטול'));
    await tester.pumpAndSettle();
    expect(completed, isTrue);
    expect(result, isNull);
  });

  testWidgets('בחירת יום ואישור מחזירים את התאריך', (tester) async {
    await open(tester, CalendarType.gregorian);
    await tester.tap(find.text('5').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('אישור'));
    await tester.pumpAndSettle();
    expect(result, DateTime(2026, 12, 5));
  });
}
