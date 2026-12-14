import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';

void main() {
  final original = AppWindowKeys.current;
  tearDown(() => AppWindowKeys.activate(original));

  Widget host(AppWindowKeys keys) => Expanded(
    child: MaterialApp(navigatorKey: keys.navigator, home: const Scaffold()),
  );

  for (final closed in [false, true]) {
    testWidgets('פעולה שייכת לחלון המפורש, סגור=$closed', (tester) async {
      final a = AppWindowKeys();
      final b = AppWindowKeys();
      addTearDown(() {
        UiSnack.hide(window: a);
        UiSnack.hide(window: b);
      });
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: Row(children: [host(a), host(b)]),
        ),
      );
      AppWindowKeys.activate(b);
      UiSnack.showChecking('הודעה בב', window: b);
      if (closed) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.rtl,
            child: Row(children: [host(b)]),
          ),
        );
      }
      var calls = 0;
      UiSnack.showWithAction(
        message: 'הודעה בא',
        actionLabel: 'פעולה בא',
        onAction: () => calls++,
        window: a,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final inB = find.descendant(
        of: find.byKey(b.navigator),
        matching: find.text('פעולה בא'),
      );
      expect(inB, findsNothing);
      expect(find.text('הודעה בב.'), findsOneWidget);
      if (closed) {
        expect(find.text('פעולה בא'), findsNothing);
      } else {
        expect(
          find.descendant(
            of: find.byKey(a.navigator),
            matching: find.text('פעולה בא'),
          ),
          findsOneWidget,
        );
        final messageRect = tester.getRect(find.text('הודעה בא.'));
        final actionRect = tester.getRect(
          find.ancestor(
            of: find.text('פעולה בא'),
            matching: find.byType(TextButton),
          ),
        );
        expect(actionRect.center.dy, closeTo(messageRect.center.dy, 1));
        await tester.tap(find.text('פעולה בא'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(calls, 1);
        expect(find.text('הודעה בב.'), findsOneWidget);
      }
      UiSnack.hide(window: a);
      UiSnack.hide(window: b);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
}
