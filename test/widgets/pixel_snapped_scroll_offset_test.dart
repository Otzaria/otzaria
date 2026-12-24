import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/misc/pixel_snapped_scroll_offset.dart';

const _dpr = 1.25;

/// פריטים בגובה 40 = 50 פיקסלים פיזיים, שחור ולבן לסירוגין: בהיסט מעוגל כל
/// קצה נופל על פיקסל שלם ואין שורת מעבר אפורה.
Future<ScrollController> _pump(
  WidgetTester tester, {
  required GlobalKey boundaryKey,
  required void Function() onAncestorPaint,
}) async {
  tester.view.physicalSize = const Size(300 * _dpr, 400 * _dpr);
  tester.view.devicePixelRatio = _dpr;
  addTearDown(tester.view.reset);
  final controller = ScrollController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.rtl,
      child: RepaintBoundary(
        key: boundaryKey,
        child: CustomPaint(
          painter: _CountingPainter(onAncestorPaint),
          child: PixelSnappedScrollOffset(
            child: ListView.builder(
              controller: controller,
              itemCount: 200,
              itemBuilder: (_, i) => Container(
                height: 40,
                color: i.isEven ? Colors.black : Colors.white,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return controller;
}

class _CountingPainter extends CustomPainter {
  _CountingPainter(this.onPaint);
  final void Function() onPaint;

  @override
  void paint(Canvas canvas, Size size) => onPaint();

  @override
  bool shouldRepaint(_CountingPainter oldDelegate) => false;
}

/// מספר הפיקסלים בעמודה האמצעית שאינם שחור או לבן נקיים.
Future<int> _blurredRows(WidgetTester tester, GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final bytes = (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: _dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final width = image.width;
    final height = image.height;
    image.dispose();
    return (data!, width, height);
  }))!;
  final (data, width, height) = bytes;
  var blurred = 0;
  for (var y = 0; y < height; y++) {
    final red = data.getUint8((y * width + width ~/ 2) * 4);
    if (red != 0 && red != 255) blurred++;
  }
  return blurred;
}

void main() {
  testWidgets(
    'צעד גלילה אינו מצייר מחדש את מה שמעל הרשימה (issue #4278)',
    (tester) async {
      var ancestorPaints = 0;
      final controller = await _pump(
        tester,
        boundaryKey: GlobalKey(),
        onAncestorPaint: () => ancestorPaints++,
      );
      ancestorPaints = 0;
      for (final offset in [100.1, 100.4, 101.2, 103.0, 103.7]) {
        controller.jumpTo(offset);
        await tester.pump();
      }
      expect(ancestorPaints, 0);
    },
  );

  testWidgets(
    'תיקון היסט בזמן פריסה, בלי הודעה, מצויר מעוגל באותה תמונה (issue #4278)',
    (tester) async {
      final key = GlobalKey();
      final controller = await _pump(
        tester,
        boundaryKey: key,
        onAncestorPaint: () {},
      );
      controller.jumpTo(100.3);
      await tester.pump();
      expect(await _blurredRows(tester, key), 0);

      // כמו correctBy של ה-viewport כששורה מעל משנה גובה: בלי מאזינים.
      controller.position.correctPixels(100.7);
      tester.renderObject(find.byType(Viewport)).markNeedsLayout();
      await tester.pump();
      expect(controller.position.pixels, 100.7);
      expect(await _blurredRows(tester, key), 0);

      // בדיקת פגיעה ומיקום על המסך משתמשים באותה הזזה שצוירה.
      final item = tester.renderObjectList<RenderBox>(find.byType(Container));
      final top = item.first.localToGlobal(Offset.zero).dy * _dpr;
      expect(top, moreOrLessEquals(top.roundToDouble(), epsilon: 1e-6));
    },
  );
}
