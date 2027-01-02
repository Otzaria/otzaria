import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/panels/calendar_settings_panel.dart';
import 'package:otzaria/tools/calendar/repository/google_calendar_repository.dart';
import 'package:otzaria/widgets/lists/marked_list_row.dart';

/// בחירת לוחות Google: אותו חוזה מקלדת של SelectionDialog, עם סימון מרובה.
void main() {
  late List<String>? result;
  late bool closed;

  Future<void> open(WidgetTester tester, {int count = 30}) async {
    result = null;
    closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await pickGoogleCalendars(context, [
                    for (var i = 0; i < count; i++)
                      GoogleCalendarInfo(
                        id: 'id$i',
                        name: 'לוח $i',
                        isPrimary: i == 0,
                      ),
                  ], const []);
                  closed = true;
                },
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

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, [
    int times = 1,
  ]) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
  }

  bool? checked(WidgetTester tester, String name) => tester
      .widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, name))
      .value;

  testWidgets('חיצים ו-Enter מהשדה מסמנים לוחות, ו-Tab מגיע לאישור', (
    tester,
  ) async {
    await open(tester);
    await press(tester, LogicalKeyboardKey.enter);
    expect(closed, isFalse, reason: 'בלי סימון ועם כמה התאמות');

    await press(tester, LogicalKeyboardKey.arrowDown, 2);
    await press(tester, LogicalKeyboardKey.enter);
    expect(checked(tester, 'לוח 1'), isTrue);
    await press(tester, LogicalKeyboardKey.arrowDown, 19);
    await press(tester, LogicalKeyboardKey.numpadEnter);
    expect(checked(tester, 'לוח 20'), isTrue);

    // על השורה עצמה רווח מחליף את הסימון.
    await press(tester, LogicalKeyboardKey.tab);
    await press(tester, LogicalKeyboardKey.space);
    expect(checked(tester, 'לוח 20'), isFalse);
    await press(tester, LogicalKeyboardKey.space);

    bool confirmFocused() =>
        Focus.of(tester.element(find.text('אישור'))).hasPrimaryFocus;
    for (var i = 0; i < 4 && !confirmFocused(); i++) {
      await press(tester, LogicalKeyboardKey.tab);
    }
    expect(confirmFocused(), isTrue);
    await press(tester, LogicalKeyboardKey.enter);
    expect(closed, isTrue);
    expect(result, ['id1', 'id20']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('רווח בשדה מקליד; התאמה יחידה נבחרת ב-Enter; Escape מבטל', (
    tester,
  ) async {
    await open(tester);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.space);
    expect(checked(tester, 'לוח 0'), isFalse);

    await tester.enterText(find.byType(TextField), 'לוח 17');
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate((w) => w is MarkedListRow && w.isMarked),
      findsNothing,
    );
    await press(tester, LogicalKeyboardKey.enter);
    expect(checked(tester, 'לוח 17'), isTrue);
    await press(tester, LogicalKeyboardKey.escape);
    expect(closed, isTrue);
    expect(result, isNull);
  });
}
