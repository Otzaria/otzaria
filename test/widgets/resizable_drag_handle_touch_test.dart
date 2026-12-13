import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';

// ידית שינוי גודל במסך מגע (סעיף 12, החלטת הבעלים א): הידית גלויה גם כשלא
// נוגעים בה, ושטח הלחיצה 32 ויוצא החוצה מקצה החלונית; בעכבר שום דבר לא משתנה.
// מול חלונית מימין הידית לא נכנסת לתוכן גם במגע (#6751).

Widget _app(Widget child, {required bool touch}) => MaterialApp(
  theme: ThemeData(
    materialTapTargetSize: touch
        ? MaterialTapTargetSize.padded
        : MaterialTapTargetSize.shrinkWrap,
  ),
  home: Scaffold(body: SizedBox(height: 300, child: child)),
);

/// צבעי הפסים הגלויים בידית (DecoratedBox בצבע שאינו שקוף), לפי הגובה.
Map<double, Color> _visible(WidgetTester tester) => {
  for (final e in tester.widgetList<DecoratedBox>(
    find.descendant(
      of: find.byType(ResizableDragHandle),
      matching: find.byType(DecoratedBox),
    ),
  ))
    if ((e.decoration as BoxDecoration).color case final c? when c.a > 0)
      tester.getSize(find.byWidget(e)).height: c,
};

void main() {
  testWidgets('מגע: שטח הלחיצה 32 והידית גלויה במנוחה', (tester) async {
    await tester.pumpWidget(
      _app(
        ResizableDragHandle(
          isVertical: true,
          showDivider: false,
          onDragDelta: (_) {},
        ),
        touch: true,
      ),
    );

    expect(tester.getSize(find.byType(ResizableDragHandle)).width, 32);
    expect(_visible(tester).keys, [24.0]);
  });

  testWidgets('עכבר: שטח הלחיצה 24 והידית שקופה במנוחה', (tester) async {
    await tester.pumpWidget(
      _app(
        ResizableDragHandle(
          isVertical: true,
          showDivider: false,
          onDragDelta: (_) {},
        ),
        touch: false,
      ),
    );

    expect(tester.getSize(find.byType(ResizableDragHandle)).width, 24);
    expect(_visible(tester), isEmpty);
  });

  for (final paneOnRight in [true, false]) {
    testWidgets(
      'מגע בחלונית צד ${paneOnRight ? 'מימין' : 'משמאל'}: הקצה הפנימי של '
      'הידית במקומו',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Future<Rect> handleRect({required bool touch}) async {
          await tester.pumpWidget(
            _app(
              Directionality(
                textDirection: TextDirection.rtl,
                child: SizedBox(
                  width: 1000,
                  child: AdaptiveSidePane(
                    isOpen: true,
                    alignment: paneOnRight
                        ? AlignmentDirectional.centerEnd
                        : AlignmentDirectional.centerStart,
                    paneWidth: 300,
                    minMainContentWidth: 400,
                    isResizable: true,
                    onClose: () {},
                    onPaneWidthChanged: (_) {},
                    mainContent: const SizedBox.expand(),
                    paneContent: const SizedBox.expand(),
                  ),
                ),
              ),
              touch: touch,
            ),
          );
          await tester.pumpAndSettle();
          return tester.getRect(find.byType(ResizableDragHandle));
        }

        final mouse = await handleRect(touch: false);
        final touch = await handleRect(touch: true);

        // בעכבר הידית יוצאת מהחלונית רק עד התוכן, כמו לפני 57347abe7 (#6751).
        expect(mouse.width, lessThan(24));
        if (paneOnRight) {
          // מול חלונית מימין יושב פס הגלילה של התוכן: גם במגע הידית לא
          // נכנסת לתוכן (#6751, הכרעת Y-PLONI, אפשרות ב).
          expect(touch, mouse);
        } else {
          // משמאל קצה התוכן פנוי: שטח המגע 32, והתוספת יוצאת החוצה, אל התוכן.
          expect(touch.width, 32);
          expect(touch.left, mouse.left);
          expect(touch.right, mouse.left + 32);
        }
        expect(_visible(tester).keys, [24.0]);
      },
    );
  }
}
