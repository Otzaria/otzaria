import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_link_dialog.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';

// #7254: קישור שהודבק לשדה מספר השורה לא נוסף, ובלי שום הודעה.
void main() {
  Future<PersonalNoteLinkTarget?> submitLineTab(
    WidgetTester tester,
    String input, {
    bool lineTab = true,
  }) async {
    PersonalNoteLinkTarget? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showDialog<PersonalNoteLinkTarget>(
                  context: context,
                  builder: (_) =>
                      const PersonalNoteLinkDialog(notes: [], bookId: 'ספר'),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    if (lineTab) {
      await tester.tap(find.text('קישור לספר'));
      await tester.pumpAndSettle();
    }
    await tester.enterText(
      find.widgetWithText(TextField, lineTab ? 'מספר שורה' : 'כתובת הקישור'),
      input,
    );
    await tester.tap(find.widgetWithText(ActionButton, 'הוסף'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('קישור אוצריא בשדה מספר השורה נוסף כקישור', (tester) async {
    const url = 'otzaria://open/book/1961?index=3&mark';

    final result = await submitLineTab(tester, url);

    expect(result?.url, url);
    expect(result?.label, url);
  });

  testWidgets('מספר שורה נשאר קישור לשורה בספר', (tester) async {
    final result = await submitLineTab(tester, '12');

    expect(result?.url, 'otzaria://book?bookId=%D7%A1%D7%A4%D7%A8&line=12');
  });

  testWidgets('קלט שאינו מספר ואינו קישור מציג שגיאה', (tester) async {
    final result = await submitLineTab(tester, 'דף ב');

    expect(result, isNull);
    expect(find.text('יש להזין מספר שורה או קישור'), findsOneWidget);
  });

  for (final lineTab in [true, false]) {
    for (final invalidUrl in ['https:example.com', 'otzaria://open/book/%FF']) {
      testWidgets(
        'קישור שגוי בשדה ${lineTab ? 'שורה' : 'קישור'} ($invalidUrl)',
        (
          tester,
        ) async {
          final result = await submitLineTab(
            tester,
            invalidUrl,
            lineTab: lineTab,
          );

          expect(result, isNull);
          expect(
            find.text(
              lineTab
                  ? 'יש להזין מספר שורה או קישור'
                  : 'קישור לא תקין או לא נתמך',
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
