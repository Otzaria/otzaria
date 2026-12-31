import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/dialogs/anchored_popover.dart';

const _screen = Size(1200, 800);

Rect _place(
  Rect anchor, {
  Size screen = _screen,
  EdgeInsets insets = EdgeInsets.zero,
  double contentHeight = 300,
}) {
  final layout = AnchoredPopoverLayout(anchor: anchor, insets: insets);
  final constraints = layout.getConstraintsForChild(
    BoxConstraints.tight(screen),
  );
  final size = constraints.constrain(Size(double.infinity, contentHeight));
  return layout.getPositionForChild(screen, size) & size;
}

void main() {
  test('נפתח לצד העוגן, בצד שבו יש יותר מקום', () {
    const right = Rect.fromLTWH(760, 200, 400, 50);
    expect(_place(right).right, lessThan(right.left));
    expect(_place(right).top, right.top);

    const left = Rect.fromLTWH(40, 200, 400, 50);
    expect(_place(left).left, greaterThan(left.right));
  });

  test('עוגן בתחתית המסך: החלון עולה במידה שנדרשת ואינו נחתך', () {
    final box = _place(const Rect.fromLTWH(760, 740, 400, 50));
    expect(box.bottom, lessThanOrEqualTo(_screen.height));
    expect(box.height, 300);
  });

  test('בלי מקום בצדדים: מתחת לעוגן או מעליו, ובלי לכסות אותו', () {
    const phone = Size(360, 640);
    for (final top in [80.0, 300.0, 540.0]) {
      final anchor = Rect.fromLTWH(10, top, 340, 50);
      final box = _place(anchor, screen: phone, contentHeight: 900);
      expect(box.overlaps(anchor), isFalse, reason: 'top=$top');
      expect((Offset.zero & phone).expandToInclude(box), Offset.zero & phone);
      expect(box.height, greaterThan(200), reason: 'top=$top');
    }
  });

  test('מסך נמוך: החלון נשאר שמיש ובתוך המסך', () {
    const landscape = Size(640, 360);
    final box = _place(
      const Rect.fromLTWH(10, 150, 420, 50),
      screen: landscape,
      contentHeight: 900,
    );
    expect(box.height, AnchoredPopoverLayout.minAvailableHeight);
    expect(
      (Offset.zero & landscape).expandToInclude(box),
      Offset.zero & landscape,
    );
  });

  test('המקלדת אינה מכסה את החלון', () {
    final box = _place(
      const Rect.fromLTWH(760, 600, 400, 50),
      insets: const EdgeInsets.only(bottom: 300),
    );
    expect(box.bottom, lessThanOrEqualTo(_screen.height - 300));
  });

  testWidgets('X סוגר, ולחיצה בחוץ אינה מגיעה למה שמתחת', (tester) async {
    var tapsBelow = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Builder(
                builder: (context) => TextButton(
                  onPressed: () => showAnchoredPopover(
                    context: context,
                    anchor: context,
                    title: 'אודות',
                    icon: Icons.info,
                    builder: (_) => const Text('תוכן'),
                  ),
                  child: const Text('פתח'),
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => tapsBelow++,
                child: const Text('מתחת'),
              ),
            ],
          ),
        ),
      ),
    );
    Future<void> open() async {
      await tester.tap(find.text('פתח'));
      await tester.pumpAndSettle();
      expect(find.text('תוכן'), findsOneWidget);
    }

    await open();
    await tester.tap(find.byTooltip('סגור'));
    await tester.pumpAndSettle();
    expect(find.text('תוכן'), findsNothing);

    await open();
    await tester.tapAt(tester.getCenter(find.text('מתחת')));
    await tester.pumpAndSettle();
    expect(find.text('תוכן'), findsNothing);
    expect(tapsBelow, 0);
  });

  testWidgets('תוכן ארוך נגלל במקלדת, ו-Escape סוגר', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAnchoredPopover(
                context: context,
                anchor: context,
                title: 'אודות',
                icon: Icons.info,
                builder: (_) => SingleChildScrollView(
                  controller: scroll,
                  child: Text(List.filled(100, 'שורה').join('\n')),
                ),
              ),
              child: const Text('פתח'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('פתח'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(scroll.offset, scroll.position.maxScrollExtent);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('אודות'), findsNothing);
  });
}
