import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/widgets/settings_tab_scroll_view.dart';

void main() {
  testWidgets('הלחיצות תואמות לשני קצות הפס המצויר', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.25;
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    const strip = ValueKey('strip');
    final painter = _StripPainter();
    final semantics = tester.ensureSemantics();
    var taps = 0;

    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PrimaryScrollController(
              controller: controller,
              child: SettingsTabScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 200),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => taps++,
                      child: CustomPaint(
                        key: strip,
                        painter: painter,
                        child: const SizedBox(height: 24),
                      ),
                    ),
                    const SizedBox(height: 1500),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final box = tester.renderObject<RenderBox>(find.byKey(strip));
      for (final scroll in [100.3, 100.5]) {
        controller.jumpTo(scroll);
        await tester.pump();
        final paintedTop = _paintedTop(box, painter);
        final paintedBottom = paintedTop + box.size.height;
        final hitBounds = [paintedTop + 0.1, paintedBottom - 0.1];
        final outsideBounds = [paintedTop - 0.1, paintedBottom + 0.1];
        for (final y in hitBounds) {
          taps = 0;
          await tester.tapAt(Offset(80, y));
          expect(taps, 1, reason: 'scroll=$scroll pointerY=$y');
        }
        for (final y in outsideBounds) {
          taps = 0;
          await tester.tapAt(Offset(80, y));
          expect(taps, 0, reason: 'scroll=$scroll pointerY=$y');
        }
        expect(box.localToGlobal(Offset.zero).dy, closeTo(paintedTop, 1e-4));
      }
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('במעבר אנכי להגדרות היישור נשמר בנחיתה ללא ציור מחדש', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.25;
    addTearDown(tester.view.resetDevicePixelRatio);
    final pages = PageController();
    addTearDown(pages.dispose);
    const strip = ValueKey('strip');
    final painter = _StripPainter();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageView(
            controller: pages,
            scrollDirection: Axis.vertical,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              const SizedBox(),
              SettingsTabScrollView(
                child: CustomPaint(
                  key: strip,
                  painter: painter,
                  child: const SizedBox(height: 1600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final pageExtent = pages.position.viewportDimension;
    pages.jumpTo(pageExtent - 2.3);
    await tester.pump();
    expect(pages.position.pixels, closeTo(pageExtent - 2.3, 1e-6));

    final box = tester.renderObject<RenderBox>(find.byKey(strip));
    final paintCount = painter.paintCount;

    pages.jumpToPage(1);
    await tester.pumpAndSettle();
    expect(painter.paintCount, paintCount);
    final after = _paintedTop(box, painter) * 1.25;
    expect(after, closeTo(after.roundToDouble(), 1e-6));
  });
}

double _paintedTop(RenderBox box, _StripPainter painter) {
  RenderObject boundary = box;
  while (!boundary.isRepaintBoundary) {
    boundary = boundary.parent!;
  }
  return (boundary as RenderBox).localToGlobal(Offset.zero).dy + painter.top;
}

class _StripPainter extends CustomPainter {
  int paintCount = 0;
  double top = 0;

  @override
  void paint(Canvas canvas, Size size) {
    paintCount++;
    top = canvas.getTransform()[13];
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, 24),
      Paint()..color = const Color(0xffff0000),
    );
  }

  @override
  bool shouldRepaint(_StripPainter oldDelegate) => false;
}
