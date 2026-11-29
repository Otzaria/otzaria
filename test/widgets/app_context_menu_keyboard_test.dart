import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

class _FakeWindow extends Fake
    implements AppWindowController, AppWindowGeometry {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final regionKey = GlobalKey<AppContextMenuRegionState>();
  final underlying = FocusNode();
  final reachedUnderlying = <LogicalKeyboardKey>[];
  final tapped = <String>[];

  tearDownAll(underlying.dispose);

  Future<void> pumpRegion(WidgetTester tester) async {
    reachedUnderlying.clear();
    tapped.clear();
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Focus(
              focusNode: underlying,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent) {
                  reachedUnderlying.add(event.logicalKey);
                }
                return KeyEventResult.ignored;
              },
              child: AppContextMenuRegion(
                key: regionKey,
                menuBuilder: (_, _) => [
                  AppContextMenuEntry(
                    label: 'העתק',
                    onTap: () => tapped.add('copy'),
                  ),
                  AppContextMenuEntry(
                    label: 'עוד',
                    children: [
                      AppContextMenuEntry(
                        label: 'פנימי',
                        onTap: () => tapped.add('inner'),
                      ),
                    ],
                  ),
                ],
                child: const SizedBox(width: 200, height: 100),
              ),
            ),
          ),
        ),
      ),
    );
    underlying.requestFocus();
    await tester.pumpAndSettle();
  }

  testWidgets('התפריט נפתח ממקש התפריט, והחצים ו-Enter מפעילים פריט', (
    tester,
  ) async {
    await pumpRegion(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('העתק'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(tapped, ['copy']);
    expect(find.text('העתק'), findsNothing);
    expect(
      reachedUnderlying,
      isNot(contains(LogicalKeyboardKey.arrowDown)),
      reason: 'המקש נבלע בזמן שהתפריט פתוח',
    );
  });

  testWidgets('Shift+F10 פותח, חץ שמאלה פותח תת-תפריט ו-Escape סוגר שכבה', (
    tester,
  ) async {
    await pumpRegion(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(find.text('עוד'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('פנימי'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('פנימי'), findsNothing);
    expect(
      find.text('עוד'),
      findsOneWidget,
      reason: 'Escape סוגר רק את תת-התפריט',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('עוד'), findsNothing);
  });

  group('כמה חלונות', () {
    setUp(AppWindowKeys.resetForTest);
    tearDown(AppWindowKeys.resetForTest);

    testWidgets('המקש פותח רק תפריט בחלון הפעיל, ותפריט ברקע לא חוסם', (
      tester,
    ) async {
      final background = AppWindowKeys(id: const AppWindowId('background'));
      final active = AppWindowKeys();
      AppWindowKeys.activate(active);
      final backgroundRegion = GlobalKey<AppContextMenuRegionState>();
      final backgroundFocus = FocusNode();
      final activeFocus = FocusNode();
      addTearDown(backgroundFocus.dispose);
      addTearDown(activeFocus.dispose);

      Widget window(
        AppWindowKeys keys,
        String label,
        FocusNode focus, [
        Key? regionKey,
      ]) => AppWindowScope(
        controller: _FakeWindow(),
        geometry: _FakeWindow(),
        keys: keys,
        child: AppContextMenuRegion(
          key: regionKey,
          menuBuilder: (_, _) => [
            AppContextMenuEntry(label: 'תפריט $label', onTap: () {}),
          ],
          child: TextField(focusNode: focus),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                window(background, 'רקע', backgroundFocus, backgroundRegion),
                window(active, 'פעיל', activeFocus),
              ],
            ),
          ),
        ),
      );
      backgroundFocus.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('תפריט רקע'), findsNothing);

      await backgroundRegion.currentState!.openMenuAt(const Offset(100, 300));
      await tester.pumpAndSettle();
      expect(find.text('תפריט רקע'), findsOneWidget);
      activeFocus.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('תפריט פעיל'), findsOneWidget);
    });
  });

  testWidgets('בלי תפריט פתוח החצים ממשיכים לתוכן', (tester) async {
    await pumpRegion(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(reachedUnderlying, contains(LogicalKeyboardKey.arrowDown));
  });
}
