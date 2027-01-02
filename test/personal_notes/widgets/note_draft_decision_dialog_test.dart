import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/widgets/note_draft_decision_dialog.dart';

void main() {
  testWidgets('שאלת הטיוטה נפתחת על "ביטול", ו-Enter חוזר לעריכה', (
    tester,
  ) async {
    NoteDraftDecision? decision;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                decision = await showNoteDraftDecisionDialog(context),
            child: const Text('פתח'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('פתח'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(decision, NoteDraftDecision.cancel);
  });
}
