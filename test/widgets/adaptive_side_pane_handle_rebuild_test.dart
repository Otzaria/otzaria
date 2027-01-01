import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';

// פתיחת חלונית שאפשר לשנות את רוחבה (למשל התצוגה המקדימה של תוצאת חיפוש)
// מונפשת, וידית הגרירה זזה יחד איתה. בכל פריים משתנה רק מיקום הידית, ולכן
// הידית עצמה אינה נבנית מחדש.
void main() {
  testWidgets('אנימציית הפתיחה והסגירה אינה בונה מחדש את ידית הגרירה', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final isOpen = ValueNotifier(false);
    addTearDown(isOpen.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: isOpen,
            builder: (context, open, _) => AdaptiveSidePane(
              isOpen: open,
              paneWidth: 300,
              isResizable: true,
              onPaneWidthChanged: (_) {},
              onClose: () => isOpen.value = false,
              mainContent: const SizedBox.expand(),
              paneContent: const Text('תצוגה מקדימה'),
            ),
          ),
        ),
      ),
    );

    var handleBuilds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is ResizableDragHandle) handleBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);

    double handleX() => tester.getTopLeft(find.byType(ResizableDragHandle)).dx;

    isOpen.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final handlePositions = <double>{};
    for (var frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      handlePositions.add(handleX());
    }
    await tester.pumpAndSettle();
    expect(handlePositions.length, greaterThan(3), reason: 'הידית זזה בהדרגה');
    final openBuilds = handleBuilds;

    isOpen.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(ResizableDragHandle), findsNothing);

    expect(
      openBuilds,
      lessThanOrEqualTo(1),
      reason: 'בפתיחה הידית נבנית פעם אחת, ובכל פריים רק זזה',
    );
    expect(handleBuilds, openBuilds, reason: 'בסגירה הידית אינה נבנית מחדש');
  });
}
