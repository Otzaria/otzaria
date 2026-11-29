import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/shortcuts/shortcut_invocation_source.dart';
import 'package:otzaria/shortcuts/widgets/shortcut_activation_listener.dart';

void main() {
  late FocusNode focus;
  final sources = <ShortcutInvocationSource>[];

  setUp(() {
    focus = FocusNode();
    sources.clear();
  });
  tearDown(() => focus.dispose());

  Future<void> pumpButton(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ShortcutActivationListener(
              builder: (context, takeSource) => IconButton(
                focusNode: focus,
                tooltip: 'פעולה',
                onPressed: () => sources.add(takeSource()),
                icon: const Icon(Icons.search),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('הפעלת עכבר ראשית נספרת פעם אחת לכל onPressed', (tester) async {
    await pumpButton(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byType(IconButton), kind: PointerDeviceKind.mouse);
    }
    expect(sources, List.filled(3, ShortcutInvocationSource.mouse));
  });

  for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.stylus]) {
    testWidgets('$kind מפעיל את הכפתור ואינו מדווח כעכבר', (tester) async {
      await pumpButton(tester);
      await tester.tap(find.byType(IconButton), kind: kind);
      expect(sources, [ShortcutInvocationSource.other]);
    });
  }

  testWidgets('Enter אחרי עכבר וקריאה תוכנתית אינם יורשים את מקורו', (
    tester,
  ) async {
    await pumpButton(tester);
    await tester.tap(find.byType(IconButton), kind: PointerDeviceKind.mouse);
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    tester.widget<IconButton>(find.byType(IconButton)).onPressed!();
    expect(sources, [
      ShortcutInvocationSource.mouse,
      ShortcutInvocationSource.other,
      ShortcutInvocationSource.other,
    ]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Enter כשהעכבר מוחזק אינו לחיצת עכבר', (tester) async {
    await pumpButton(tester);
    focus.requestFocus();
    await tester.pump();
    final mouse = await tester.startGesture(
      tester.getCenter(find.byType(IconButton)),
      kind: PointerDeviceKind.mouse,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(sources, [ShortcutInvocationSource.other]);
    await mouse.up();
    expect(sources, [
      ShortcutInvocationSource.other,
      ShortcutInvocationSource.mouse,
    ]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('מחווה שבוטלה או נגררה החוצה אינה הפעלה', (tester) async {
    await pumpButton(tester);
    final center = tester.getCenter(find.byType(IconButton));
    final cancelled = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
    );
    await cancelled.cancel();
    final dragged = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
    );
    await dragged.moveBy(const Offset(200, 0));
    await dragged.up();
    await tester.pump();
    expect(sources, isEmpty);
    tester.widget<IconButton>(find.byType(IconButton)).onPressed!();
    expect(sources, [ShortcutInvocationSource.other]);
  });

  testWidgets('לחיצה ימנית אינה משאירה מקור עכבר להפעלה מאוחרת', (
    tester,
  ) async {
    await pumpButton(tester);
    final mouse = await tester.startGesture(
      tester.getCenter(find.byType(IconButton)),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await mouse.up();
    await tester.pump();
    expect(sources, isEmpty);
    tester.widget<IconButton>(find.byType(IconButton)).onPressed!();
    expect(sources, [ShortcutInvocationSource.other]);
  });

  testWidgets('מקור נצרך פעם אחת גם בקריאה נוספת מתוך אותו callback', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: ShortcutActivationListener(
            builder: (context, takeSource) => IconButton(
              onPressed: () => sources.addAll([takeSource(), takeSource()]),
              icon: const Icon(Icons.search),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(IconButton), kind: PointerDeviceKind.mouse);
    expect(sources, [
      ShortcutInvocationSource.mouse,
      ShortcutInvocationSource.other,
    ]);
  });
}
