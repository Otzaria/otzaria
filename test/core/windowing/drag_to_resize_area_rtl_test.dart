import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:window_manager/window_manager.dart';

import '../../test_helpers/fake_native_window.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // #3187: תחת RTL של האפליקציה, גרירת הקצה השמאלי שינתה את הקצה הימני.
  testWidgets('קצוות שינוי הגודל לפי המסך גם תחת RTL', (tester) async {
    final window = FakeNativeWindow();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: DragToResizeArea(window: window, child: const SizedBox.expand()),
      ),
    );
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;

    await tester.dragFrom(Offset(2, size.height / 2), const Offset(-40, 0));
    await tester.dragFrom(
      Offset(size.width - 2, size.height / 2),
      const Offset(40, 0),
    );
    await tester.dragFrom(const Offset(2, 2), const Offset(-40, -40));
    await tester.dragFrom(
      Offset(size.width - 2, size.height - 2),
      const Offset(40, 40),
    );

    await tester.pump(kDoubleTapTimeout);

    expect(window.resizeEdges, [
      ResizeEdge.left,
      ResizeEdge.right,
      ResizeEdge.topLeft,
      ResizeEdge.bottomRight,
    ]);
  });

  testWidgets('קצוות שינוי הגודל אינם פריטים בעץ הנגישות', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: DragToResizeArea(
          window: FakeNativeWindow(),
          child: const SizedBox.expand(),
        ),
      ),
    );

    expect(
      find.semantics.byPredicate(
        (node) => node.getSemanticsData().actions != 0,
      ),
      findsNothing,
    );
    semantics.dispose();
  });
}
