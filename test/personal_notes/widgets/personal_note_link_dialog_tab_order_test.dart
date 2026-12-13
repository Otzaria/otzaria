import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_link_dialog.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';

/// issue #6978: הדבקת קישור היא הלשונית הראשונה בדיאלוג, ולכן גם הנבחרת
/// בפתיחה; קישור לשורה בספר עבר לסוף.
void main() {
  Future<AppSegmentedControl<int>> pumpDialog(
    WidgetTester tester, {
    String? bookId,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PersonalNoteLinkDialog(notes: const [], bookId: bookId),
        ),
      ),
    );
    return tester.widget<AppSegmentedControl<int>>(
      find.byType(AppSegmentedControl<int>),
    );
  }

  List<String> labels(AppSegmentedControl<int> control) => [
    for (final option in control.options) option.label,
  ];

  testWidgets('בהערה על ספר: הדבקת קישור ראשונה ונבחרת, קישור לספר אחרון', (
    tester,
  ) async {
    final control = await pumpDialog(tester, bookId: 'ספר');

    expect(labels(control), ['הדבקת קישור', 'קישור להערה', 'קישור לספר']);
    expect(control.currentValue, control.options.first.value);
    expect(find.widgetWithText(TextField, 'כתובת הקישור'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'מספר שורה'), findsNothing);
  });

  testWidgets('בהערה כללית: הדבקת קישור ראשונה ונבחרת', (tester) async {
    final control = await pumpDialog(
      tester,
      bookId: PersonalNote.generalBookId,
    );

    expect(labels(control), ['הדבקת קישור', 'קישור להערה']);
    expect(control.currentValue, control.options.first.value);
    expect(find.widgetWithText(TextField, 'כתובת הקישור'), findsOneWidget);
  });
}
