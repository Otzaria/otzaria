import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/feedback/app_scrollbar.dart';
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
    EdgeInsets padding = EdgeInsets.zero,
    double scale = 1,
    bool reverse = false,
    bool explicit = false,
  }) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    tester.view.physicalSize = const Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final list = ListView.builder(
      key: ObjectKey(controller),
      controller: controller,
      reverse: reverse,
      itemCount: 100,
      itemBuilder: (context, i) => SizedBox(height: 40, child: Text('שורה $i')),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(
          Brightness.light,
        ).copyWith(platform: TargetPlatform.windows),
        scrollBehavior: EdgeScrollbarBehavior(side),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(padding: padding),
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.topLeft,
                  child: explicit
                      ? AppScrollbar(
                          controller: controller,
                          side: side,
                          child: list,
                        )
                      : list,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return controller;
  }

  Future<TestGesture> mouseDown(
    WidgetTester tester,
    Offset point, {
    int buttons = kPrimaryMouseButton,
  }) async {
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: buttons,
    );
    await gesture.addPointer(location: point - const Offset(0, 5));
    await tester.pump();
    await gesture.moveTo(point);
    await tester.pumpAndSettle();
    await gesture.down(point);
    await tester.pump();
    return gesture;
  }

  Future<void> mousePress(
    WidgetTester tester,
    Offset point, {
    Offset drag = Offset.zero,
    int buttons = kPrimaryMouseButton,
  }) async {
    final gesture = await mouseDown(tester, point, buttons: buttons);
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

      await mousePress(tester, edgeRight, drag: const Offset(0, 100));
      expect(controller.offset, greaterThan(0));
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

    for (final button in [kSecondaryMouseButton, kMiddleMouseButton]) {
      testWidgets('לחצן עכבר $button אינו גורר את האגודל', (tester) async {
        final controller = await pumpList(tester);
        await mousePress(
          tester,
          edgeRight,
          drag: const Offset(0, 100),
          buttons: button,
        );
        expect(controller.offset, 0);
      });
    }

    testWidgets('שוליים ליד אזור בטוח תופסים את האגודל', (tester) async {
      const padding = EdgeInsets.only(right: 12);
      final controller = await pumpList(tester, padding: padding);
      await mousePress(tester, edgeRight - Offset(padding.right, 0));
      expect(controller.offset, 0);
    });

    testWidgets('גרירה משתמשת במידות המקומיות של הפס', (tester) async {
      const scale = 0.5;
      const drag = Offset(0, 50);
      final controller = await pumpList(tester, scale: scale);
      await mousePress(tester, onThumb * scale, drag: drag);
      final expected = controller.offset;
      expect(expected, greaterThan(0));

      controller.jumpTo(0);
      await tester.pumpAndSettle();
      await mousePress(tester, edgeRight * scale, drag: drag);
      expect(controller.offset, closeTo(expected, 0.5));
    });

    testWidgets('פס שמאלי ברשימה הפוכה נגרר כלפי מעלה', (tester) async {
      final controller = await pumpList(
        tester,
        side: ScrollbarOrientation.left,
        reverse: true,
      );
      const drag = Offset(0, -100);
      await mousePress(
        tester,
        Offset(width - onThumb.dx, height - thumbY),
        drag: drag,
      );
      final expected = controller.offset;
      expect(expected, greaterThan(0));

      controller.jumpTo(0);
      await tester.pumpAndSettle();
      await mousePress(tester, const Offset(0.5, height - thumbY), drag: drag);
      expect(controller.offset, closeTo(expected, 0.5));
    });

    testWidgets('הגדלת חלון בזמן גרירה אינה הופכת את כיוון הגלילה', (
      tester,
    ) async {
      final controller = await pumpList(tester);
      controller.jumpTo(800);
      await tester.pumpAndSettle();
      final gesture = await mouseDown(tester, edgeRight.translate(0, 120));
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump();
      final beforeResize = controller.offset;
      expect(beforeResize, greaterThan(800));

      tester.view.physicalSize = const Size(width, height + 200);
      await tester.pump();
      await gesture.moveBy(const Offset(0, 10));
      await tester.pump();
      expect(controller.offset, greaterThan(beforeResize));
      await gesture.up();
      await gesture.removePointer();
      await tester.pumpAndSettle();
    });

    testWidgets('החלפת הרשימה מבטלת גרירה שהתחילה על המיקום הקודם', (
      tester,
    ) async {
      await pumpList(tester, explicit: true);
      final gesture = await mouseDown(tester, edgeRight);
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();

      final replacement = await pumpList(tester, explicit: true);
      await gesture.moveBy(const Offset(0, 50));
      await gesture.cancel();
      await gesture.removePointer();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(replacement.offset, 0);
    });

    testWidgets('פירוק הפס בזמן גרירה משחרר את המצביע', (tester) async {
      final controller = await pumpList(tester);
      final gesture = await mouseDown(tester, edgeRight);
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      expect(controller.offset, greaterThan(0));

      await tester.pumpWidget(const SizedBox.shrink());
      await gesture.moveBy(const Offset(0, 50));
      await gesture.cancel();
      await gesture.removePointer();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('ביטול גרירה מאפשר לתפוס שוב את האגודל עד סוף המסילה', (
      tester,
    ) async {
      final controller = await pumpList(tester);
      final gesture = await mouseDown(tester, edgeRight);
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      await gesture.cancel();
      await gesture.removePointer();
      await tester.pumpAndSettle();

      await mousePress(
        tester,
        edgeRight.translate(0, 20),
        drag: const Offset(0, height * 2),
      );
      expect(controller.offset, controller.position.maxScrollExtent);
    });

    testWidgets('מחווה באגודל פנימי גוללת רק את הרשימה הפנימית', (
      tester,
    ) async {
      final inner = ScrollController();
      final outer = ScrollController();
      addTearDown(inner.dispose);
      addTearDown(outer.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(Brightness.light).copyWith(
            platform: TargetPlatform.windows,
          ),
          home: Scaffold(
            body: AppScrollbar(
              controller: outer,
              thumbVisibility: true,
              child: ListView(
                controller: outer,
                children: [
                  SizedBox(
                    height: 400,
                    child: AppScrollbar(
                      controller: inner,
                      thumbVisibility: true,
                      child: ListView.builder(
                        controller: inner,
                        itemExtent: 40,
                        itemCount: 100,
                        itemBuilder: (_, index) => Text('שורה $index'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 1000),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await mousePress(
        tester,
        const Offset(800 - AppTokens.scrollbarGutter - 0.5, 25),
        drag: const Offset(0, 100),
      );
      expect(inner.offset, greaterThan(0));
      expect(outer.offset, 0);
    });
  });
}
