import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_shadows.dart';
import 'package:otzaria/widgets/layout/scroll_edge_shadow.dart';

import 'contract_harness.dart';

/// החוזה של [ScrollEdgeShadow]: צל רק כשיש תוכן מעל, בלי להפריע ללחיצות.
void main() {
  double strength(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(
        find.descendant(
          of: find.byType(ScrollEdgeShadow),
          matching: find.byType(AnimatedOpacity),
        ),
      )
      .opacity;

  Widget list(ScrollController? controller, {VoidCallback? onTap}) =>
      ListView.builder(
        controller: controller,
        itemCount: 40,
        itemExtent: 50,
        itemBuilder: (_, i) => i == 4
            ? ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: 30,
                itemExtent: 60,
                itemBuilder: (_, j) => Text('$j'),
              )
            : InkWell(onTap: onTap, child: Text('שורה $i')),
      );

  for (final brightness in Brightness.values) {
    testWidgets('העוצמה לפי הגלילה (${brightness.name})', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await pumpInApp(
        tester,
        ScrollEdgeShadow(child: list(controller)),
        brightness: brightness,
      );
      expect(strength(tester), 0);
      controller.jumpTo(AppShadows.scrollEdgeExtent / 4);
      await tester.pump();
      expect(strength(tester), closeTo(0.25, 0.01));
      controller.jumpTo(200);
      await tester.pump();
      expect(strength(tester), 1);
      controller.jumpTo(0);
      await tester.pump();
      expect(strength(tester), 0);
    });
  }

  testWidgets('רשימה שנפתחת במקום שמור מקבלת צל בלי אירוע גלילה', (
    tester,
  ) async {
    final controller = ScrollController(initialScrollOffset: 200);
    addTearDown(controller.dispose);
    await pumpInApp(tester, ScrollEdgeShadow(child: list(controller)));
    await tester.pump();
    expect(strength(tester), 1);
  });

  testWidgets('גלילה של רשימה פנימית אינה משנה את הצל', (tester) async {
    await pumpInApp(tester, ScrollEdgeShadow(child: list(null)));
    await tester.drag(find.byType(ListView).last, const Offset(200, 0));
    await tester.pumpAndSettle();
    expect(strength(tester), 0);
  });

  testWidgets('לחיצה באזור הצל מגיעה לשורה', (tester) async {
    final controller = ScrollController(initialScrollOffset: 300);
    addTearDown(controller.dispose);
    var taps = 0;
    await pumpInApp(
      tester,
      ScrollEdgeShadow(child: list(controller, onTap: () => taps++)),
    );
    await tester.tapAt(const Offset(600, 5));
    expect(taps, 1);
  });

  testWidgets('הצל נעלם כשהרשימה מוחלפת בתוכן שאינו נגלל', (tester) async {
    final controller = ScrollController(initialScrollOffset: 200);
    addTearDown(controller.dispose);
    await pumpInApp(tester, ScrollEdgeShadow(child: list(controller)));
    await tester.pumpAndSettle();
    expect(strength(tester), 1);
    await pumpInApp(tester, const ScrollEdgeShadow(child: Text('אין תוצאות')));
    await tester.pumpAndSettle();
    expect(strength(tester), 0);
  });
}
