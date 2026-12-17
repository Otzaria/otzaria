import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/selection/item_selection_container.dart';

/// #7666: גרירה שעוברת לצד שורה (בגובה השורה, מחוץ לטקסט) נשארת בשורה.
void main() {
  const paragraph =
      'ראש השנה הוא יום הדין לכל באי עולם ובו נחתמים הדברים '
      'ובמוצאי היום הזה מתחילים ימי התשובה עד יום הכיפורים';
  const english =
      'The quick brown fox jumps over the lazy dog and then '
      'runs back home across the wide green field again';

  for (final direction in TextDirection.values) {
    testWidgets('גרירה אל מעבר לסוף השורה, כיוון ${direction.name}', (
      tester,
    ) async {
      final rtl = direction == TextDirection.rtl;
      SelectedContent? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: direction,
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 220,
                  child: SelectableRegion(
                    selectionControls: emptyTextSelectionControls,
                    onSelectionChanged: (content) => selected = content,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: ItemSelectionContainer(
                        child: Text(rtl ? paragraph : english),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      final text = tester.getRect(find.byType(Text));
      final start = Offset(text.center.dx, text.top + 8);
      final rowY = start.dy + 40;
      // סוף השורה השנייה: בעברית בשמאל, באנגלית בימין.
      final lineEnd = rtl ? text.left + 2 : text.right - 2;
      final beside = rtl ? text.left - 30 : text.right + 30;

      Future<String?> dragTo(List<Offset> path) async {
        final gesture = await tester.startGesture(
          start,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 50));
        for (final point in path) {
          await gesture.moveTo(point);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.up();
        await tester.pumpAndSettle();
        return selected?.plainText;
      }

      final inside = [Offset(start.dx, rowY), Offset(lineEnd, rowY)];
      final expected = await dragTo(inside);
      expect(expected, isNotNull);
      expect(expected!.length, greaterThan(10));

      expect(
        await dragTo([...inside, Offset(beside, rowY)]),
        expected,
        reason: 'מעבר לקצה השורה הבחירה קפצה לקצה הפסקה',
      );
    });
  }
}
