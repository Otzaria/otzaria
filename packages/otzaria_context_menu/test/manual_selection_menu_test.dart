import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria_context_menu/otzaria_context_menu.dart';

MenuPresentation _presentation() => MenuPresentation(
  metrics: AppMenuMetrics.create(compactMenus: false),
  borderRadius: BorderRadius.circular(8),
  iconBuilder: (_, icon, size, color, mirrorForRtl) =>
      Icon(icon, size: size, color: color),
  selectedMarkBuilder: (_, size, color) =>
      Icon(Icons.check, size: size, color: color),
  submenuArrowBuilder: (_, right, size, color) => Icon(
    right ? Icons.chevron_right : Icons.chevron_left,
    size: size,
    color: color,
  ),
  downArrowBuilder: (_, size, color) =>
      Icon(Icons.expand_more, size: size, color: color),
);

void main() {
  for (final consumeOutsidePointer in [false, true]) {
    testWidgets(
      'manual menu outside pointer consumption=$consumeOutsidePointer',
      (tester) async {
        final key = GlobalKey<ContextMenuRegionState>();
        final events = <PointerEvent>[];
        var actions = 0;
        var closed = 0;
        var outsideTaps = 0;
        final handlers = <OnKeyEventCallback>[];
        final focus = FocusNode();
        addTearDown(focus.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Focus(
                focusNode: focus,
                autofocus: true,
                child: ContextMenuRegion(
                  key: key,
                  manualOnly: true,
                  consumeOutsidePointer: consumeOutsidePointer,
                  presentation: _presentation(),
                  registerEscape: (handler) {
                    handlers.add(handler);
                    FocusManager.instance.addEarlyKeyEventHandler(handler);
                    return () {
                      handlers.remove(handler);
                      FocusManager.instance.removeEarlyKeyEventHandler(handler);
                    };
                  },
                  onMenuClosed: () => closed++,
                  menuBuilder: (_, _) => [
                    AppContextMenuEntry.iconRow([
                      AppContextMenuIconAction(
                        icon: Icons.copy,
                        label: 'Copy',
                        onTap: () => actions++,
                      ),
                    ]),
                  ],
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: events.add,
                    onPointerMove: events.add,
                    onPointerUp: events.add,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => outsideTaps++,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.tapAt(
          const Offset(400, 300),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
        await tester.pumpAndSettle();
        expect(
          find.text('Copy'),
          findsNothing,
          reason:
              'manual-only menus do not replace native right-click or keyboard menus',
        );

        await key.currentState!.openMenuAt(const Offset(100, 100));
        await tester.pumpAndSettle();
        expect(find.text('Copy'), findsOneWidget);
        expect(focus.hasPrimaryFocus, isTrue);
        events.clear();
        final pointer = await tester.startGesture(
          const Offset(600, 400),
          kind: PointerDeviceKind.mouse,
        );
        await pointer.moveBy(const Offset(-50, 0));
        await pointer.up();
        await tester.pumpAndSettle();
        expect(find.text('Copy'), findsNothing);
        expect(
          events.whereType<PointerDownEvent>().length,
          1,
        );
        expect(
          events.whereType<PointerMoveEvent>().length,
          1,
        );
        expect(
          events.whereType<PointerUpEvent>().length,
          1,
        );
        expect(handlers, isEmpty);
        expect(closed, 1);

        await key.currentState!.openMenuAt(const Offset(100, 100));
        await tester.pumpAndSettle();
        outsideTaps = 0;
        await tester.tapAt(const Offset(600, 400));
        await tester.pumpAndSettle();
        expect(outsideTaps, consumeOutsidePointer ? 0 : 1);
        expect(closed, 2);

        await key.currentState!.openMenuAt(const Offset(100, 100));
        await tester.pumpAndSettle();
        events.clear();
        await tester.tap(find.text('Copy'));
        await tester.pumpAndSettle();
        expect(actions, 1);
        expect(events, isEmpty);
        expect(handlers, isEmpty);
        expect(closed, 3);

        await key.currentState!.openMenuAt(const Offset(100, 100));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('Copy'), findsNothing);
        expect(handlers, isEmpty);
        expect(closed, 4);
        key.currentState!.closeMenu();
        expect(closed, 4);
        await key.currentState!.openMenuAt(const Offset(100, 100));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const MaterialApp(home: SizedBox.expand()));
        expect(handlers, isEmpty);
        expect(closed, 5);
        await tester.tapAt(const Offset(600, 400));
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
