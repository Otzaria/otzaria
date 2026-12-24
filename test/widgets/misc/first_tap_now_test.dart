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

  // הלחיצה השנייה נקבעת לפי חותמות הזמן של האירועים, כמו במזהה של Flutter,
  // ולא לפי טיימרים שיורים באיחור כשה-thread עסוק. ב-Windows חותמת הזמן היא
  // רגע הטיפול באירוע, ולכן נוסף זמן העבודה של הלחיצה הראשונה.
  group('FirstTapNow: לחיצה שנייה לפי זמני האירועים', () {
    late List<String> taps;
    var busyFor = Duration.zero;

    Future<void> pump(WidgetTester tester) async {
      taps = [];
      busyFor = Duration.zero;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: Center(
            child: FirstTapNow(
              onTap: () {
                taps.add('A');
                final spin = Stopwatch()..start();
                while (spin.elapsed < busyFor) {}
              },
              onDoubleTap: () => taps.add('A x2'),
              builder: (onTap) => GestureDetector(
                onTap: onTap,
                child: const SizedBox(
                  width: 100,
                  height: 100,
                  child: Text('A'),
                ),
              ),
            ),
          ),
        ),
      );
    }

    /// לחיצת עכבר שהירידה שלה ב-[down] והשחרור ב-[up] (מ"ש), אחרי שהשעון
    /// התקדם עד [down] — כך גם טיימרים מבוססי זמן מתנהגים כמו באפליקציה.
    var clockAt = 0;
    Future<void> click(WidgetTester tester, int down, int up) async {
      final at = tester.getCenter(find.text('A'));
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await tester.pump(Duration(milliseconds: down - clockAt));
      await gesture.down(at, timeStamp: Duration(milliseconds: down));
      await tester.pump(Duration(milliseconds: up - down));
      await gesture.up(timeStamp: Duration(milliseconds: up));
      clockAt = up;
    }

    setUp(() => clockAt = 0);

    testWidgets(
      'לחיצה ראשונה שהעסיקה 400 מ"ש: שנייה אחרי 100 מ"ש עדיין כפולה',
      (
        tester,
      ) async {
        await pump(tester);
        busyFor = const Duration(milliseconds: 400);
        await click(tester, 0, 50);
        await tester.pump();
        busyFor = Duration.zero;
        // ב-Windows האירוע השני מוחתם כשמטופל: 400 מ"ש עבודה + 100 מ"ש פער.
        await click(tester, 550, 600);
        await tester.pump(kDoubleTapTimeout);

        expect(taps, ['A', 'A x2']);
      },
    );

    testWidgets('לחיצה שנייה עם לחיצה ארוכה (ירידה ב-250, שחרור ב-380) כפולה', (
      tester,
    ) async {
      await pump(tester);
      await click(tester, 0, 50);
      await click(tester, 250, 380);
      await tester.pump(kDoubleTapTimeout);

      expect(taps, ['A', 'A x2']);
    });

    testWidgets('פער של 350 מ"ש בלי עבודה: שתי לחיצות בודדות', (tester) async {
      await pump(tester);
      await click(tester, 0, 50);
      await click(tester, 400, 450);
      await tester.pump(kDoubleTapTimeout);

      expect(taps, ['A', 'A']);
    });

    testWidgets('כפתור קופץ (20 מ"ש בין הירידות) הוא לחיצה אחת', (
      tester,
    ) async {
      await pump(tester);
      await click(tester, 0, 10);
      await click(tester, 20, 30);
      await tester.pump(kDoubleTapTimeout);

      expect(taps, ['A']);
    });

    testWidgets('לחיצה משולשת פותחת פעם אחת', (tester) async {
      await pump(tester);
      await click(tester, 0, 30);
      await click(tester, 100, 130);
      await click(tester, 200, 230);
      await tester.pump(kDoubleTapTimeout);

      expect(taps, ['A', 'A x2']);
    });
  });
}
