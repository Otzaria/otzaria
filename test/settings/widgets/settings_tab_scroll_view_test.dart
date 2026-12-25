import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/widgets/settings_tab_scroll_view.dart';

/// מתיחה אלסטית (מק) שנמחקת בפריסה מחדש הייתה הרעד של issue #1386.
void main() {
  testWidgets('מתיחה בסוף העמוד שורדת פריסה מחדש של התוכן', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final controller = ScrollController();
    addTearDown(controller.dispose);
    var extraHeight = 0.0;
    late StateSetter rebuild;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return Scaffold(
              body: PrimaryScrollController(
                controller: controller,
                child: SettingsTabScrollView(
                  child: Column(
                    children: [
                      for (var i = 0; i < 20; i++)
                        SizedBox(height: 50, child: Text('שורה $i')),
                      SizedBox(height: 10 + extraHeight),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();

    final pointer = TestPointer(1, PointerDeviceKind.trackpad);
    final center = tester.getCenter(find.byType(Scaffold));
    await tester.sendEventToBinding(pointer.panZoomStart(center));
    var pan = Offset.zero;
    for (var i = 0; i < 8; i++) {
      pan += const Offset(0, -12);
      await tester.sendEventToBinding(pointer.panZoomUpdate(center, pan: pan));
      await tester.pump(const Duration(milliseconds: 8));
    }
    final position = controller.position;
    final overscrollBefore = position.pixels - position.maxScrollExtent;
    expect(overscrollBefore, greaterThan(5));

    // שינוי זעיר בגובה התוכן — כמו שורה שנבנית מחדש תחת הסמן.
    rebuild(() => extraHeight = 0.02);
    await tester.pump();

    expect(
      position.pixels - position.maxScrollExtent,
      greaterThanOrEqualTo(overscrollBefore - 0.1),
      reason: 'הפריסה מחדש מחקה את המתיחה, והמסך היה קופץ לקצה',
    );

    await tester.sendEventToBinding(pointer.panZoomEnd());
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('בגלילה איטית התוכן מצויר תמיד על פיקסל שלם (issue #4278)', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.25;
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final painter = _PaintedTopRecorder();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PrimaryScrollController(
            controller: controller,
            child: SettingsTabScrollView(
              child: CustomPaint(
                painter: painter,
                child: const SizedBox(height: 3000, width: 100),
              ),
            ),
          ),
        ),
      ),
    );

    // משטח מגע וגלגלת חלקה עוברים דרך היסטים שבריים. שם הטקסט מתעגל לפיקסל
    // והמסגרות לא, וכל שורה קופצת ברגע אחר.
    for (var i = 0; i <= 20; i++) {
      final offset = 100 + i * 0.1;
      controller.jumpTo(offset);
      await tester.pump();
      final physical = painter.top * 1.25;
      expect(
        physical,
        moreOrLessEquals(physical.roundToDouble(), epsilon: 1e-3),
        reason: 'היסט $offset',
      );
      expect(
        painter.top,
        moreOrLessEquals(16 - offset, epsilon: 0.5 / 1.25 + 1e-3),
        reason: 'התוכן זז מהמקום שלו ביותר מחצי פיקסל (היסט $offset)',
      );
    }
  });

  testWidgets(
    'דף שנשמר ב-PageView ומצויר בפריים שבו עזבו אותו נשאר במקומו (issue #4278)',
    (tester) async {
      tester.view.devicePixelRatio = 1.25;
      addTearDown(tester.view.resetDevicePixelRatio);
      final pages = PageController();
      final scroll = ScrollController();
      final repaint = ValueNotifier(0);
      addTearDown(pages.dispose);
      addTearDown(scroll.dispose);
      addTearDown(repaint.dispose);
      final painter = _PaintedTopRecorder(repaint: repaint);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PageView(
              controller: pages,
              children: [
                _KeptAlive(
                  child: PrimaryScrollController(
                    controller: scroll,
                    child: SettingsTabScrollView(
                      child: CustomPaint(
                        painter: painter,
                        child: const SizedBox(height: 3000, width: 100),
                      ),
                    ),
                  ),
                ),
                const SizedBox(),
              ],
            ),
          ),
        ),
      );
      scroll.jumpTo(100.3);
      await tester.pump();
      final top = painter.top;

      // דף שנשמר ואינו מוצג: אין לו מיקום במסך, והשכבה שלו חוזרת כמו שצוירה.
      pages.jumpToPage(1);
      repaint.value++;
      painter.top = double.maxFinite;
      await tester.pump();
      expect(painter.top, top);
    },
  );
}

class _KeptAlive extends StatefulWidget {
  const _KeptAlive({required this.child});

  final Widget child;

  @override
  State<_KeptAlive> createState() => _KeptAliveState();
}

class _KeptAliveState extends State<_KeptAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _PaintedTopRecorder extends CustomPainter {
  _PaintedTopRecorder({super.repaint});

  double top = 0;

  @override
  void paint(Canvas canvas, Size size) => top = canvas.getTransform()[13];

  @override
  bool shouldRepaint(_PaintedTopRecorder oldDelegate) => false;
}
