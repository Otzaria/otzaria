import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria_context_menu/otzaria_context_menu.dart';

MenuPresentation _presentation() => MenuPresentation(
  metrics: AppMenuMetrics.create(compactMenus: false),
  borderRadius: BorderRadius.circular(8),
  iconBuilder: (context, icon, size, color, mirror) =>
      SizedBox.square(dimension: size),
  selectedMarkBuilder: (context, size, color) => const Text('✓'),
  submenuArrowBuilder: (context, right, size, color) => Text(right ? '›' : '‹'),
  downArrowBuilder: (context, size, color) => const Text('⌄'),
);

void main() {
  testWidgets('a color without an action is drawn and announced disabled', (
    tester,
  ) async {
    var tapped = 0;
    final key = GlobalKey<ContextMenuRegionState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ContextMenuRegion(
            key: key,
            presentation: _presentation(),
            registerEscape: (handler) {
              FocusManager.instance.addEarlyKeyEventHandler(handler);
              return () =>
                  FocusManager.instance.removeEarlyKeyEventHandler(handler);
            },
            menuBuilder: (_, _) => [
              AppContextMenuEntry.colorRow([
                AppContextMenuColorAction(
                  id: 'red',
                  color: Colors.red,
                  label: 'Red',
                  onTap: () => tapped++,
                ),
                const AppContextMenuColorAction(
                  id: 'blue',
                  color: Colors.blue,
                  label: 'Blue',
                ),
                const AppContextMenuColorAction(
                  id: 'erase',
                  color: Colors.transparent,
                  label: 'Erase',
                  icon: Icons.clear,
                ),
              ]),
            ],
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await key.currentState!.openMenuAt(const Offset(200, 100));
    await tester.pumpAndSettle();

    double opacity(String id) => tester
        .widget<Opacity>(
          find.descendant(
            of: find.byKey(ValueKey('context-color-$id')),
            matching: find.byType(Opacity),
          ),
        )
        .opacity;

    expect(opacity('red'), 1);
    expect(opacity('blue'), 0.38);
    expect(opacity('erase'), 0.38);

    final semantics = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.byKey(const ValueKey('context-color-blue'))),
      isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('context-color-red'))),
      isSemantics(isButton: true, hasEnabledState: false),
    );
    semantics.dispose();

    await tester.tap(find.byKey(const ValueKey('context-color-blue')));
    await tester.pumpAndSettle();
    expect(tapped, 0);
  });
}
