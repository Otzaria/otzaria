import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/selection/drag_preserving_selection.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';

final _handles = find.byWidgetPredicate(
  (widget) =>
      widget is CustomPaint &&
      widget.painter.runtimeType.toString() == '_TextSelectionHandlePainter',
);

void main() {
  Future<void> pumpArea(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('he', 'IL'),
        theme: ThemeData(platform: TargetPlatform.windows),
        home: const Scaffold(
          body: AppSelectionArea(child: Text('בראשית ברא אלהים')),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('ב-Windows החזקת אצבע על טקסט מציגה ידיות בחירה (#7687)', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await pumpArea(tester);
      await tester.longPress(find.byType(Text), kind: PointerDeviceKind.touch);
      await tester.pumpAndSettle();

      expect(_handles, findsNWidgets(2));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('ב-Windows גרירת ידית באצבע מרחיבה את הבחירה', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    String? selected;
    try {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('he', 'IL'),
          theme: ThemeData(platform: TargetPlatform.windows),
          home: Scaffold(
            body: Center(
              child: DragPreservingSelectionArea(
                onSelectionChanged: (content) => selected = content?.plainText,
                child: const Text('בראשית ברא אלהים'),
              ),
            ),
          ),
        ),
      );
      await tester.longPress(find.byType(Text), kind: PointerDeviceKind.touch);
      await tester.pumpAndSettle();
      expect(selected, 'ברא');

      final leftHandle =
          tester.getCenter(_handles.first).dx <
              tester.getCenter(_handles.last).dx
          ? _handles.first
          : _handles.last;
      await tester.drag(
        leftHandle,
        Offset(
          tester.getTopLeft(find.text('בראשית ברא אלהים')).dx -
              tester.getCenter(leftHandle).dx,
          0,
        ),
        kind: PointerDeviceKind.touch,
      );
      await tester.pumpAndSettle();

      expect(selected!.length, greaterThan('ברא'.length));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('ב-Windows לחיצה ימנית בעכבר לא מציגה ידיות בחירה', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await pumpArea(tester);
      await tester.tap(
        find.byType(Text),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();

      expect(_handles, findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
