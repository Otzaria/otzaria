import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/misc/first_tap_now.dart';

void main() {
  // כרטיס שממתין (בחירה מרובה) מעכב גם לחיצות בכרטיסים אחרים, כדי שיפעלו
  // בסדר שבו נלחצו. הבדיקות כאן מוודאות שההמתנה הזו לעולם לא נשארת אחרי
  // שהכרטיס הממתין נעלם, אחרי שחלף החלון שלו, או אחרי לחיצה שבוטלה בגרירה.
  group('FirstTapNow: המתנה של כרטיס אחד אינה נשארת תקועה', () {
    late List<String> taps;
    late ValueNotifier<bool> showFirst;

    Widget card(String name, {bool waits = false}) => FirstTapNow(
      key: ValueKey(name),
      onTap: () => taps.add(name),
      onDoubleTap: () => taps.add('$name x2'),
      waitIf: () => waits,
      builder: (onTap) => GestureDetector(
        onTap: onTap,
        child: SizedBox(width: 100, height: 100, child: Text(name)),
      ),
    );

    Future<void> pump(WidgetTester tester) async {
      taps = [];
      showFirst = ValueNotifier(true);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: ValueListenableBuilder<bool>(
            valueListenable: showFirst,
            builder: (_, show, _) => Row(
              children: [
                if (show) card('A', waits: true),
                card('B'),
              ],
            ),
          ),
        ),
      );
    }

    Future<void> click(WidgetTester tester, String name) async {
      await tester.tap(find.text(name), kind: PointerDeviceKind.mouse);
      await tester.pump();
    }

    testWidgets('כרטיס ממתין שנעלם: לחיצה בכרטיס אחר פועלת מיד', (
      tester,
    ) async {
      await pump(tester);
      await click(tester, 'A');
      expect(taps, isEmpty, reason: 'A ממתין ללחיצה שנייה');

      showFirst.value = false;
      await tester.pump();
      await click(tester, 'B');

      expect(taps, ['B']);
      await tester.pump(kDoubleTapTimeout);
      expect(taps, ['B'], reason: 'הלחיצה של A הלכה עם הכרטיס, כמו קודם');
    });

    testWidgets('אחרי שחלף החלון של הכרטיס הממתין: לחיצה בכרטיס אחר מיד', (
      tester,
    ) async {
      await pump(tester);
      await click(tester, 'A');
      await tester.pump(kDoubleTapTimeout);
      expect(taps, ['A']);

      await click(tester, 'B');
      expect(taps, ['A', 'B']);
    });

    testWidgets('לחיצה בזמן שכרטיס אחר ממתין מחכה לו ופועלת אחריו', (
      tester,
    ) async {
      await pump(tester);
      await click(tester, 'A');
      await tester.pump(const Duration(milliseconds: 100));
      await click(tester, 'B');
      expect(taps, isEmpty);

      await tester.pump(kDoubleTapTimeout);
      expect(taps, ['A', 'B']);

      // ואחר כך אין המתנה שנשארה.
      await tester.pump(kDoubleTapTimeout);
      await click(tester, 'B');
      expect(taps, ['A', 'B', 'B']);
    });

    testWidgets('לחיצה שבוטלה בגרירה אינה משאירה המתנה', (tester) async {
      await pump(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('A')),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, 60));
      await gesture.cancel();
      await tester.pump();
      expect(taps, isEmpty);

      await click(tester, 'B');
      expect(taps, ['B']);
    });
  });
}
