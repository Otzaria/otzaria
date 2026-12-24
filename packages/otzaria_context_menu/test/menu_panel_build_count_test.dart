import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria_context_menu/otzaria_context_menu.dart';

void main() {
  testWidgets(
    'opening a menu builds each item once: placing and showing the panel '
    'after it was measured does not rebuild it',
    (tester) async {
      var iconBuilds = 0;
      final presentation = MenuPresentation(
        metrics: AppMenuMetrics.create(compactMenus: false),
        borderRadius: BorderRadius.circular(8),
        iconBuilder: (context, icon, size, color, mirrorForRtl) {
          iconBuilds++;
          return SizedBox.square(dimension: size);
        },
        selectedMarkBuilder: (context, size, color) =>
            SizedBox.square(dimension: size),
        submenuArrowBuilder: (context, openToRight, size, color) =>
            SizedBox.square(dimension: size),
        downArrowBuilder: (context, size, color) =>
            SizedBox.square(dimension: size),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: ContextMenuRegion(
                presentation: presentation,
                registerEscape: (OnKeyEventCallback _) => () {},
                menuBuilder: (_, _) => [
                  for (var i = 0; i < 5; i++)
                    AppContextMenuEntry(
                      label: 'פעולה $i',
                      icon: Icons.copy,
                      onTap: () {},
                    ),
                ],
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      iconBuilds = 0;

      final mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.down(const Offset(300, 200));
      await mouse.up();
      await tester.pumpAndSettle();

      expect(find.text('פעולה 4'), findsOneWidget);
      // הפאנל מוצג (לא נשאר מוסתר אחרי המדידה) ומקבל לחיצות.
      expect(find.text('פעולה 0').hitTestable(), findsOneWidget);
      expect(iconBuilds, 5);
    },
  );
}
