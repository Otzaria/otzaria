import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';

// issue #6751: פס הגלילה של התוכן הראשי יושב בקצה הימני (EdgeScrollbarBehavior),
// ולכן חלונית מימין לתוכן (עץ התוצאות בחיפוש, centerEnd — תמיד מימין) פונה
// בדיוק אליו.
// ידית שינוי הגודל של החלונית לא אמורה לכסות אותו: גרירת האגודל גוללת את
// הרשימה ולא משנה את רוחב החלונית. גם במגע הידית לא נכנסת לתוכן כשהחלונית
// מימין (הכרעת Y-PLONI, אפשרות ב).

void main() {
  for (final attached in [true, false]) {
    for (final touch in [false, true]) {
      testWidgets(
        '${attached ? 'צמודה' : 'צפה'}, ${touch ? 'מגע' : 'עכבר'}: פס הגלילה '
        'של התוכן שליד חלונית מימין נגרר',
        (tester) async {
          tester.view.physicalSize = const Size(1000, 600);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final controller = ScrollController();
          addTearDown(controller.dispose);
          final widths = <double>[];
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(
                materialTapTargetSize: touch
                    ? MaterialTapTargetSize.padded
                    : MaterialTapTargetSize.shrinkWrap,
              ),
              scrollBehavior: const EdgeScrollbarBehavior.right(),
              home: Directionality(
                textDirection: TextDirection.rtl,
                child: Scaffold(
                  body: AdaptiveSidePane(
                    isOpen: true,
                    alignment: AlignmentDirectional.centerEnd,
                    // צמודה: כמו NavSidePanel (עץ התוצאות בחיפוש).
                    attachToTopEdge: attached,
                    paneWidth: 300,
                    minMainContentWidth: 400,
                    isResizable: true,
                    onClose: () {},
                    onPaneWidthChanged: widths.add,
                    mainContent: ListView.builder(
                      key: const Key('main-list'),
                      controller: controller,
                      itemCount: 200,
                      itemBuilder: (_, i) =>
                          SizedBox(height: 40, child: Text('שורה $i')),
                    ),
                    paneContent: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final list = tester.getRect(find.byKey(const Key('main-list')));
          final handle = tester.getRect(find.byType(ResizableDragHandle));
          expect(
            handle.left,
            greaterThanOrEqualTo(list.right),
            reason: 'הידית נכנסת לתוכן',
          );
          // האגודל בראש הפס, צמוד לקצה הימני של הרשימה.
          final gesture = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(gesture.removePointer);
          final thumb = Offset(list.right - 4, list.top + 20);
          // ריחוף מציג את הפס, כמו אצל המשתמש.
          await gesture.addPointer(location: thumb - const Offset(40, 0));
          await gesture.moveTo(thumb);
          await tester.pumpAndSettle();
          await gesture.down(thumb);
          await tester.pump();
          for (var i = 0; i < 10; i++) {
            await gesture.moveBy(const Offset(0, 10));
            await tester.pump();
          }
          await gesture.up();
          await tester.pumpAndSettle();

          expect(widths, isEmpty, reason: 'הגרירה הגיעה לידית החלונית');
          expect(controller.offset, greaterThan(0));
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }
  }
}
