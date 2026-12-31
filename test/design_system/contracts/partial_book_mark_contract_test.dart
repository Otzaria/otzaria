import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/text/partial_book_mark.dart';

import 'contract_harness.dart';

const _style = TextStyle(fontSize: 14, height: 1.4);
const _name = 'שיעורים על מסכת גיטין';

Widget _nameWithMark({VoidCallback? onTap, bool isPartial = true}) => Center(
  child: InkWell(
    onTap: onTap,
    child: Row(
      key: const Key('row'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        const Text(_name, style: _style),
        if (isPartial) const PartialBookMark(style: _style),
      ],
    ),
  ),
);

void main() {
  final icon = find.byIcon(PartialBookMark.icon);

  for (final brightness in Brightness.values) {
    testWidgets('ב-$brightness: אייקון 14 ב-onSurfaceVariant', (tester) async {
      await pumpInApp(tester, _nameWithMark(), brightness: brightness);
      final cs = schemeAt(tester, find.byType(PartialBookMark));
      expect(tester.widget<Icon>(icon).size, AppTokens.iconXS);
      expect(tester.widget<Icon>(icon).color, cs.onSurfaceVariant);
    });
  }

  testWidgets('אחרי השם, ממורכז על האותיות, והשורה לא גדלה', (tester) async {
    await pumpInApp(tester, _nameWithMark(isPartial: false));
    final plainHeight = tester.getSize(find.byKey(const Key('row'))).height;

    await pumpInApp(tester, _nameWithMark());
    expect(tester.getSize(find.byKey(const Key('row'))).height, plainHeight);

    final name = tester.getRect(find.text(_name));
    final mark = tester.getRect(icon);
    expect(name.left - mark.right, closeTo(AppTokens.spaceXS, 0.5));

    // קו הבסיס של טקסט מעוגל לפיקסל שלם.
    final box = tester.renderObject<RenderBox>(find.text(_name));
    final baseline =
        name.top +
        box.getDryBaseline(box.constraints, TextBaseline.alphabetic)!;
    expect(baseline - mark.center.dy, closeTo(0.3 * _style.fontSize!, 0.5));
  });

  testWidgets('לפני השם: הרווח בצד של השם', (tester) async {
    await pumpInApp(
      tester,
      const Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            PartialBookMark(style: _style, isBeforeName: true),
            Text(_name, style: _style),
          ],
        ),
      ),
    );
    expect(
      tester.getRect(icon).left - tester.getRect(find.text(_name)).right,
      closeTo(AppTokens.spaceXS, 0.5),
    );
  });

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets('dimensionsOf הוא הרוחב שהסימון תופס בהגדלת טקסט $scale', (
      tester,
    ) async {
      late Size expected;
      await pumpInApp(
        tester,
        MediaQuery.withClampedTextScaling(
          minScaleFactor: scale,
          maxScaleFactor: scale,
          child: Builder(
            builder: (context) {
              expected = PartialBookMark.dimensionsOf(context, _style).size;
              return const Center(child: PartialBookMark(style: _style));
            },
          ),
        ),
      );
      expect(expected.width, closeTo(18 * scale, 0.01));
      expect(
        tester.getSize(find.byType(PartialBookMark)).width,
        closeTo(expected.width, 0.5),
      );
    });
  }

  testWidgets('הרמז בריחוף הוא "ספר חלקי" בלבד', (tester) async {
    await pumpInApp(tester, _nameWithMark());
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(icon));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('ספר חלקי'), findsOneWidget);
  });

  testWidgets('לחיצה על הסימון מפעילה את השורה', (tester) async {
    var taps = 0;
    await pumpInApp(tester, _nameWithMark(onTap: () => taps++));
    await tester.tap(icon);
    expect(taps, 1);
  });

  testWidgets('קורא מסך שומע את השם ואחריו "ספר חלקי", פעם אחת', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpInApp(tester, _nameWithMark(onTap: () {}));
    final label = tester.getSemantics(find.byType(InkWell)).label;
    expect(label.split('\n'), [_name, 'ספר חלקי']);
    handle.dispose();
  });
}
