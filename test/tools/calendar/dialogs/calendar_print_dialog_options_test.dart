import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/dialogs/calendar_print_dialog.dart';
import 'package:otzaria/tools/calendar/dialogs/calendar_print_zmanim_picker.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_print_options.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';

import '../../../test_helpers/memory_cache_provider.dart';

class _DelayedPrintSettings extends MemoryCacheProvider {
  Completer<void>? pendingSave;

  @override
  Future<void> setObject<T>(String key, T? value) async {
    await pendingSave?.future;
    await super.setObject(key, value);
  }
}

void main() {
  final settings = _DelayedPrintSettings();
  setUpAll(() => Settings.init(cacheProvider: settings));
  setUp(() => CalendarPrintZmanimStore.save(null));

  /// פותח את הדיאלוג דרך [showCalendarPrintDialog] ומחזיר מה שנבחר.
  Future<void> open(
    WidgetTester tester,
    CalendarView view,
    void Function(CalendarPrintRequest?) onResult,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async => onResult(
                  await showCalendarPrintDialog(
                    context: context,
                    calendarView: view,
                  ),
                ),
                child: const Text('פתח'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('פתח'));
    await tester.pumpAndSettle();
  }

  Future<void> tapSegment(WidgetTester tester, String label) async {
    await tester.tap(
      find.descendant(
        of: find.byType(AppSegmentedControl<CalendarPrintView>),
        matching: find.text(label),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> print(WidgetTester tester) async {
    await tester.tap(find.text('הדפס'));
    await tester.pumpAndSettle();
  }

  for (final (calendarView, printView) in [
    (CalendarView.day, CalendarPrintView.day),
    (CalendarView.week, CalendarPrintView.week),
    (CalendarView.month, CalendarPrintView.month),
  ]) {
    testWidgets('ברירת המחדל היא התצוגה הנוכחית: ${calendarView.name}', (
      tester,
    ) async {
      CalendarPrintRequest? result;
      await open(tester, calendarView, (r) => result = r);
      final control = tester.widget<AppSegmentedControl<CalendarPrintView>>(
        find.byType(AppSegmentedControl<CalendarPrintView>),
      );
      expect(control.currentValue, printView);
      await print(tester);
      expect(result?.view, printView);
    });
  }

  testWidgets('אפשר להחליף לכל תצוגה, כולל שנה', (tester) async {
    CalendarPrintRequest? result;
    await open(tester, CalendarView.week, (r) => result = r);
    for (final (label, view) in [
      ('יום', CalendarPrintView.day),
      ('חודש', CalendarPrintView.month),
      ('שנה', CalendarPrintView.year),
      ('שבוע', CalendarPrintView.week),
    ]) {
      await tapSegment(tester, label);
      expect(
        tester
            .widget<AppSegmentedControl<CalendarPrintView>>(
              find.byType(AppSegmentedControl<CalendarPrintView>),
            )
            .currentValue,
        view,
      );
    }
    await tapSegment(tester, 'שנה');
    await print(tester);
    expect(result?.view, CalendarPrintView.year);
  });

  testWidgets('החלפת תצוגה מתאימה את תקרת הכמות', (tester) async {
    CalendarPrintRequest? result;
    await open(tester, CalendarView.month, (r) => result = r);
    await tester.drag(find.byType(Slider), const Offset(600, 0));
    await tester.pumpAndSettle();
    await tapSegment(tester, 'שנה');
    expect(tester.widget<Slider>(find.byType(Slider)).max, 5);
    await print(tester);
    expect(result?.count, lessThanOrEqualTo(5));
  });

  testWidgets('מתג האירועים דלוק כברירת מחדל והטקסט משתנה', (tester) async {
    CalendarPrintRequest? result;
    await open(tester, CalendarView.month, (r) => result = r);
    expect(find.text('מדפיס אירועים בלוח שנה'), findsOneWidget);
    await tester.tap(find.text('מדפיס אירועים בלוח שנה'));
    await tester.pumpAndSettle();
    expect(find.text('לא מדפיס אירועים בלוח שנה'), findsOneWidget);
    expect(find.text('מדפיס אירועים בלוח שנה'), findsNothing);
    await print(tester);
    expect(result?.includeEvents, isFalse);
  });

  testWidgets('מתג זמני היום כבוי כברירת מחדל והטקסט משתנה', (tester) async {
    CalendarPrintRequest? result;
    await open(tester, CalendarView.week, (r) => result = r);
    expect(find.text('לא מדפיס זמני היום'), findsOneWidget);
    await tester.tap(find.text('לא מדפיס זמני היום'));
    await tester.pumpAndSettle();
    expect(find.text('מדפיס זמני היום שנבחרו'), findsOneWidget);
    await print(tester);
    expect(result?.zmanim, isNotEmpty);
  });

  testWidgets('בלי הדלקת המתג לא מודפסים זמני יום', (tester) async {
    CalendarPrintRequest? result;
    await open(tester, CalendarView.week, (r) => result = r);
    await print(tester);
    expect(result?.zmanim, isEmpty);
  });

  testWidgets('מתג דלוק בלי בחירה עובר לברירת המחדל של התצוגה החדשה', (
    tester,
  ) async {
    CalendarPrintRequest? result;
    await open(tester, CalendarView.month, (r) => result = r);
    await tester.ensureVisible(find.text('לא מדפיס זמני היום'));
    await tester.tap(find.text('לא מדפיס זמני היום'));
    await tester.pumpAndSettle();
    await tapSegment(tester, 'שבוע');
    await print(tester);
    expect(result?.zmanim, {'sunrise', 'sunset'});
  });

  testWidgets('ניקוי ידני של הזמנים נשמר במעבר בין תצוגות', (tester) async {
    CalendarPrintRequest? result;
    await open(tester, CalendarView.week, (r) => result = r);
    await tester.tap(find.text('לא מדפיס זמני היום'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('נקה בחירה'));
    await tester.pumpAndSettle();
    await tapSegment(tester, 'חודש');
    await tapSegment(tester, 'שבוע');
    await print(tester);
    expect(result?.zmanim, isEmpty);
  });

  testWidgets('בשנה אין בחירת זמני יום, ומוצגת הסבר', (tester) async {
    CalendarPrintRequest? result;
    await open(tester, CalendarView.month, (r) => result = r);
    await tapSegment(tester, 'שנה');
    expect(find.byType(CalendarPrintZmanimPicker), findsNothing);
    expect(
      find.text('דף שנה מציג את כל החודשים, ולכן בלי זמני יום.'),
      findsOneWidget,
    );
    await print(tester);
    expect(result?.zmanim, isEmpty);
  });

  testWidgets('אישור שומר את הבחירה מרגע הלחיצה גם בכתיבה מושהית', (
    tester,
  ) async {
    CalendarPrintRequest? result;
    await open(tester, CalendarView.week, (r) => result = r);
    await tester.tap(find.text('לא מדפיס זמני היום'));
    await tester.pumpAndSettle();
    final pending = settings.pendingSave = Completer<void>();
    addTearDown(() => settings.pendingSave = null);

    await tester.tap(find.text('הדפס'));
    await tester.pumpAndSettle();
    await tapSegment(tester, 'שנה');
    pending.complete();
    await tester.pumpAndSettle();

    expect(result?.view, CalendarPrintView.week);
    expect(result?.zmanim, {'sunrise', 'sunset'});
  });

  testWidgets('הדיאלוג ברוחב הבינוני המקובל', (tester) async {
    await open(tester, CalendarView.month, (_) {});
    expect(
      tester.widget<AppDialogFrame>(find.byType(AppDialogFrame)).size,
      AppDialogSize.medium,
    );
  });
}
