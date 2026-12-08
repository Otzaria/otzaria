// בדיקות showCalendarDatePickerDialog: בורר תאריך יחיד לפי סוג הלוח שבהגדרות.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_date_picker_panel.dart';

void main() {
  DateTime? result;
  var completed = false;

  final initialDate = DateTime(2026, 12, 15);

  Future<void> open(
    WidgetTester tester,
    CalendarType type, {
    DateTime? firstDate,
    DateTime? lastDate,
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
                  initialDate: initialDate,
                  firstDate: firstDate ?? DateTime(2000),
                  lastDate: lastDate ?? DateTime(2030),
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

  testWidgets('יום בגבול הטווח ניתן לבחירה בלוח העברי', (tester) async {
    final bound = DateTime.utc(2026, 12, 15, 0, 0, 0, 0, 1);
    await open(
      tester,
      CalendarType.hebrew,
      firstDate: bound,
      lastDate: bound,
    );
    final dayLabel = formatHebrewDay(
      JewishDate.fromDateTime(initialDate).getJewishDayOfMonth(),
    );
    final day = find.ancestor(
      of: find.text(dayLabel),
      matching: find.byType(InkWell),
    );
    expect(tester.widget<InkWell>(day).onTap, isNotNull);
  });

  for (final type in [CalendarType.gregorian, CalendarType.hebrew]) {
    testWidgets('$type: בחירת שנה רחוקה מכותרת החודש', (tester) async {
      await open(tester, type, showTypeToggle: false);
      final year = type == CalendarType.gregorian
          ? '2000'
          : formatHebrewYear(
              JewishDate.fromDateTime(DateTime(2000)).getJewishYear(),
            );
      await tester.tap(find.byTooltip('בחר שנה'));
      await tester.pumpAndSettle();
      final currentYear = type == CalendarType.gregorian
          ? '${initialDate.year}'
          : formatHebrewYear(
              JewishDate.fromDateTime(initialDate).getJewishYear(),
            );
      expect(find.text(currentYear).hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text(year));
      await tester.tap(find.text(year));
      await tester.pumpAndSettle();
      final panel = find.byType(CalendarDatePickerPanel);
      expect(
        find.descendant(of: panel, matching: find.textContaining(year)),
        findsOneWidget,
      );
      expect(result, isNull);
    });
  }

  testWidgets('בחירת יום ואישור מחזירים את התאריך', (tester) async {
    await open(tester, CalendarType.gregorian);
    await tester.tap(find.text('5').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('אישור'));
    await tester.pumpAndSettle();
    expect(result, DateTime(2026, 12, 5));
  });
}
