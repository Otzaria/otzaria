import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/misc/hidden_content_ticker_mode.dart';

void main() {
  testWidgets('הסתרה כשתיאור צף פתוח סוגרת אותו, ו-Escape ממשיך לפעול', (
    tester,
  ) async {
    final shown = ValueNotifier(true);
    addTearDown(shown.dispose);
    var escapes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () => escapes++,
          },
          child: Focus(
            autofocus: true,
            child: ValueListenableBuilder<bool>(
              valueListenable: shown,
              builder: (_, isShown, child) => HiddenContentTickerMode(
                enabled: isShown,
                child: child!,
              ),
              child: const Center(
                child: Tooltip(message: 'רענן', child: Text('כפתור')),
              ),
            ),
          ),
        ),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('כפתור')));
    await tester.pumpAndSettle();
    expect(find.text('רענן'), findsOneWidget);

    shown.value = false;
    await tester.pumpAndSettle();
    expect(find.text('רענן'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    expect(
      TickerMode.valuesOf(tester.element(find.text('כפתור'))).enabled,
      isFalse,
      reason: 'האנימציות כבויות אחרי שהתיאור נסגר',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(escapes, 1);
  });
}
