import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';

/// בוחר את כל הטקסט באזור הגרירה, גורר את הבחירה החוצה במצביע עכבר ובודק
/// שהבחירה לא נמחקה — לא בלחיצה, לא בתחילת הגרירה ולא בסיומה (issue #7731).
Future<void> expectSelectedTextDragKeepsSelection(WidgetTester tester) async {
  final dragFinder = find.byType(SelectedTextDragRegion);
  final drag = tester.widget<SelectedTextDragRegion>(dragFinder);
  final region = tester.state<SelectableRegionState>(
    find.descendant(
      of: dragFinder,
      matching: find.bySubtype<SelectableRegion>(),
    ),
  );
  final root = tester.element(
    find
        .descendant(
          of: find.bySubtype<SelectableRegion>(),
          matching: find.byType(SelectionContainer),
        )
        .first,
  );
  final delegate = (root.widget as SelectionContainer).delegate!;

  region.selectAll();
  await tester.pump();
  final selected = drag.selectedText();
  expect(selected, isNotNull);
  expect(selected!.trim(), isNotEmpty);
  final range = delegate.getSelection();
  expect(delegate.value.status, SelectionStatus.uncollapsed);

  void expectKept(String stage) {
    expect(drag.selectedText(), selected, reason: 'הבחירה נמחקה $stage');
    expect(delegate.value.status, SelectionStatus.uncollapsed, reason: stage);
    expect(delegate.getSelection(), range, reason: stage);
  }

  final box = root.findRenderObject()! as RenderBox;
  final rect = delegate.value.selectionRects.firstWhere(
    (rect) => rect.width > 4 && rect.height > 4,
  );
  final gesture = await tester.startGesture(
    box.localToGlobal(rect.center),
    kind: PointerDeviceKind.mouse,
  );
  addTearDown(gesture.removePointer);
  await tester.pump(kPressTimeout + const Duration(milliseconds: 10));
  expectKept('בלחיצה על הטקסט המסומן');
  await gesture.moveBy(const Offset(2 * kTouchSlop, 0));
  await tester.pump();
  expectKept('בתחילת הגרירה');
  // מערכת ההפעלה לוקחת את המצביע כשהגרירה מתחילה.
  await gesture.cancel();
  await tester.pump();
  expectKept('בסיום הגרירה');
  // מסיים טיימרים של ריחוף (טעינה מוקדמת של קישורים) שהמצביע הפעיל.
  await tester.pump(const Duration(milliseconds: 500));
}
