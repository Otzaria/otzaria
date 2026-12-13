import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';

import '../design_system/contracts/contract_harness.dart';

/// issue #7114: האגודל מצויר במרחק [AppTokens.scrollbarMargin] מקצה החלון,
/// והשוליים האלה שייכים למסילה. לחיצת עכבר בקצה, בגובה האגודל, דפדפה מסך
/// שלם במקום לתפוס את האגודל.
void main() {
  const width = 400.0;
  const height = 600.0;

  Future<ScrollController> pumpList(
    WidgetTester tester, {
    ScrollbarOrientation side = ScrollbarOrientation.right,
  }) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    tester.view.physicalSize = const Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(
          Brightness.light,
        ).copyWith(platform: TargetPlatform.windows),
        scrollBehavior: EdgeScrollbarBehavior(side),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: ListView.builder(
              controller: controller,
              itemCount: 100,
              itemBuilder: (context, i) =>
                  SizedBox(height: 40, child: Text('שורה $i')),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return controller;
  }

  /// מרחף ליד [point] (כדי שהפס יופיע, כמו בעכבר אמיתי), לוחץ, גורר ב-[drag]
  /// ומשחרר.
  Future<void> mousePress(
    WidgetTester tester,
    Offset point, {
    Offset drag = Offset.zero,
  }) async {
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: point - const Offset(0, 5));
    await tester.pump();
    await gesture.moveTo(point);
    await tester.pumpAndSettle();
    await gesture.down(point);
    await tester.pump();
    if (drag != Offset.zero) {
      await gesture.moveBy(drag / 2);
      await tester.pump();
      await gesture.moveBy(drag / 2);
      await tester.pump();
    }
    await gesture.up();
    await gesture.removePointer();
    await tester.pumpAndSettle();
  }

  // האגודל בראש המסילה כשהרשימה בתחילתה: 4000 פיקסלים של תוכן בחלון של 600.
  const thumbY = 40.0;
  const edgeRight = Offset(width - 0.5, thumbY);
  const onThumb = Offset(
    width - AppTokens.scrollbarMargin - AppTokens.scrollbarThickness / 2,
    thumbY,
  );

  group('לחיצה בקצה החלון בגובה האגודל (issue #7114)', () {
    testWidgets('לחיצת עכבר בפיקסל הקצה לא מדפדפת', (tester) async {
      final controller = await pumpList(tester);
      await mousePress(tester, edgeRight);
      expect(controller.offset, 0);
    });

    testWidgets('גרירה מפיקסל הקצה מזיזה כמו גרירה של האגודל עצמו', (
      tester,
    ) async {
      var controller = await pumpList(tester);
      await mousePress(tester, onThumb, drag: const Offset(0, 100));
      final expected = controller.offset;
      expect(expected, greaterThan(0));

      controller = await pumpList(tester);
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      await mousePress(tester, edgeRight, drag: const Offset(0, 100));
      expect(controller.offset, moreOrLessEquals(expected, epsilon: 0.5));
    });

    testWidgets('פס בצד שמאל: לחיצה בפיקסל הקצה לא מדפדפת', (tester) async {
      final controller = await pumpList(
        tester,
        side: ScrollbarOrientation.left,
      );
      await mousePress(tester, const Offset(0.5, thumbY));
      expect(controller.offset, 0);
    });

    testWidgets('לחיצה בקצה מתחת לאגודל עדיין מדפדפת (ללא שינוי)', (
      tester,
    ) async {
      final controller = await pumpList(tester);
      await mousePress(tester, const Offset(width - 0.5, 400));
      expect(controller.offset, greaterThan(0));
    });

    testWidgets('מגע בקצה בגובה האגודל לא מדפדף (ללא שינוי)', (tester) async {
      final controller = await pumpList(tester);
      // במגע הפס מופיע רק בגלילה, ואזור האגודל במגע כבר מורחב.
      controller.jumpTo(1);
      await tester.pump();
      await tester.tapAt(const Offset(width - 0.5, thumbY));
      await tester.pumpAndSettle();
      expect(controller.offset, 1);
    });
  });
}
