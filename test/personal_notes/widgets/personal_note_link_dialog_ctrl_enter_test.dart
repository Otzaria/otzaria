import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/note_link_detection.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_link_dialog.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';

// #8478: Ctrl+Enter (במק Cmd+Enter) בדיאלוג "הוסף קישור" עושה בדיוק מה
// שכפתור "הוסף" עושה, מכל שדה ומכל לשונית.
void main() {
  final note = PersonalNote(
    id: 'n1',
    bookId: 'ספר',
    lineNumber: 1,
    lastKnownLineNumber: null,
    status: PersonalNoteStatus.located,
    content: 'תוכן ההערה',
    contentPlain: 'תוכן ההערה',
    contentFormat: PersonalNoteContentFormat.plain,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  late PersonalNoteLinkTarget? result;
  late bool closed;

  Future<void> openDialog(WidgetTester tester) async {
    result = null;
    closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showDialog<PersonalNoteLinkTarget>(
                  context: context,
                  builder: (_) =>
                      PersonalNoteLinkDialog(notes: [note], bookId: 'ספר'),
                );
                closed = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> ctrlEnter(WidgetTester tester) async {
    final modifier = ShortcutHelper.usesMacModifiers
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(modifier);
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextField, label);

  group('Enter', () {
    testWidgets('בשדה טקסט הקישור מוסיף', (tester) async {
      await openDialog(tester);
      await tester.enterText(field('כתובת הקישור'), 'https://example.com');
      await tester.enterText(field('טקסט לקישור (אופציונלי)'), 'דוגמה');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect((result?.url, result?.label), ('https://example.com', 'דוגמה'));
    });

    testWidgets('בשדה מספר השורה מוסיף', (tester) async {
      await openDialog(tester);
      await tester.tap(find.text('קישור לספר'));
      await tester.pumpAndSettle();
      await tester.enterText(field('מספר שורה'), '12');
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pumpAndSettle();
      expect(result?.url, 'otzaria://book?bookId=%D7%A1%D7%A4%D7%A8&line=12');
    });
  });

  group('Ctrl+Enter', () {
    testWidgets('משדה הכתובת מוסיף את הקישור', (tester) async {
      await openDialog(tester);
      await tester.enterText(field('כתובת הקישור'), 'https://example.com');
      await ctrlEnter(tester);

      expect(closed, isTrue);
      expect(result?.url, 'https://example.com');
    });

    testWidgets('משדה טקסט הקישור מוסיף עם הטקסט', (tester) async {
      await openDialog(tester);
      await tester.enterText(field('כתובת הקישור'), 'https://example.com');
      await tester.enterText(field('טקסט לקישור (אופציונלי)'), 'דוגמה');
      await ctrlEnter(tester);

      expect(result?.url, 'https://example.com');
      expect(result?.label, 'דוגמה');
    });

    testWidgets('כתובת שגויה: מציג שגיאה ולא סוגר, כמו הכפתור', (
      tester,
    ) async {
      await openDialog(tester);
      await tester.enterText(field('כתובת הקישור'), 'https:example.com');
      await ctrlEnter(tester);

      expect(closed, isFalse);
      expect(find.text('קישור לא תקין או לא נתמך'), findsOneWidget);
    });

    testWidgets('משדה מספר השורה מוסיף קישור לשורה', (tester) async {
      await openDialog(tester);
      await tester.tap(find.text('קישור לספר'));
      await tester.pumpAndSettle();
      await tester.enterText(field('מספר שורה'), '12');
      await ctrlEnter(tester);

      expect(result?.url, 'otzaria://book?bookId=%D7%A1%D7%A4%D7%A8&line=12');
    });

    testWidgets('אחרי מעבר לשונית, בלי שדה בפוקוס', (tester) async {
      await openDialog(tester);
      await tester.tap(find.text('קישור לספר'));
      await tester.pumpAndSettle();
      await tester.enterText(field('מספר שורה'), '7');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await ctrlEnter(tester);

      expect(result?.url, 'otzaria://book?bookId=%D7%A1%D7%A4%D7%A8&line=7');
    });

    testWidgets('בלשונית ההערות, אחרי בחירת הערה ברשימה', (tester) async {
      await openDialog(tester);
      await tester.tap(find.text('קישור להערה'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('תוכן ההערה').first);
      await tester.pumpAndSettle();
      await ctrlEnter(tester);

      expect(result?.url, personalNoteLinkUrl('n1'));
    });

    testWidgets('בלשונית ההערות, מתוך שדה החיפוש', (tester) async {
      await openDialog(tester);
      await tester.tap(find.text('קישור להערה'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('תוכן ההערה').first);
      await tester.pumpAndSettle();
      await tester.tap(field('חיפוש הערה'));
      await tester.pumpAndSettle();
      await ctrlEnter(tester);

      expect(result?.url, personalNoteLinkUrl('n1'));
    });

    testWidgets('בלשונית ההערות בלי הערה נבחרת: לא קורה כלום, כמו הכפתור', (
      tester,
    ) async {
      await openDialog(tester);
      await tester.tap(find.text('קישור להערה'));
      await tester.pumpAndSettle();
      await ctrlEnter(tester);

      expect(closed, isFalse);
    });
  });
}
