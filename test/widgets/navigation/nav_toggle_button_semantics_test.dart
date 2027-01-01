// כפתור "הצג ניווט" חייב לשאת את שמו בעצמו. כשה-peek פעיל והחלונית סגורה
// אין tooltip (החלונית שנפתחת בריחוף תופסת את מקומו), והתווית הייתה על
// Semantics בלי container: היא נחתה על סרגל הכלים ("הצג ניווט <שם הספר>"),
// והכפתור עצמו (40x40) נשאר בלי שם.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';

void main() {
  for (final (isOpen, withPeek, label) in [
    (false, true, 'הצג ניווט'),
    (true, true, 'הסתר ניווט'),
    (false, false, 'הצג ניווט'),
    (true, false, 'הסתר ניווט'),
  ]) {
    testWidgets('לכפתור יש שם: פתוח=$isOpen peek=$withPeek', (tester) async {
      final semantics = tester.ensureSemantics();
      final peek = withPeek ? NavPanelPeekController() : null;
      if (peek != null) addTearDown(peek.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Semantics(
                container: true,
                child: Row(
                  children: [
                    NavPanelToggleButton(
                      isOpen: isOpen,
                      onToggle: () {},
                      peek: peek,
                    ),
                    const Text('שם הספר'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      final button = tester
          .getSemantics(find.byType(IconButton))
          .getSemanticsData();
      expect(button.flagsCollection.isButton, isTrue);
      // השם הנגיש: התווית, או ה-tooltip כשאין תווית.
      expect(button.label.isNotEmpty ? button.label : button.tooltip, label);
      final bar = tester.getSemantics(find.text('שם הספר')).getSemanticsData();
      expect(bar.label, isNot(contains(label)));
      semantics.dispose();
    });
  }
}
