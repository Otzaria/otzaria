import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/selection/drag_preserving_selection.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';

import '../test_helpers/second_test_view.dart';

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

      final region = tester.state<SelectableRegionState>(
        find.byType(DragPreservingSelectableRegion),
      );
      final endpointsBefore = region.selectionEndpoints
          .map((point) => point.point)
          .toSet();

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
      final endpointsAfter = region.selectionEndpoints
          .map((point) => point.point)
          .toSet();
      expect(endpointsAfter.intersection(endpointsBefore), hasLength(1));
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

  testWidgets('לחיצה ימנית אחרי מגע מסתירה ידיות ושומרת את הבחירה', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await pumpArea(tester);
    final text = find.text('בראשית ברא אלהים');
    await tester.longPress(text, kind: PointerDeviceKind.touch);
    await tester.pumpAndSettle();
    expect(_handles, findsNWidgets(2));
    final region = tester.state<SelectableRegionState>(
      find.byType(DragPreservingSelectableRegion),
    );
    final endpoints = region.selectionEndpoints;

    await tester.tap(
      text,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();

    expect(region.selectionEndpoints, endpoints);
    expect(_handles, findsNothing);
  });

  testWidgets('מגע בחלון אחר לא מציג ידיות לבחירת עכבר', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final secondary = SecondTestView(tester.view);
    const touchTarget = ValueKey('touch target');
    const text = 'alpha beta gamma delta epsilon zeta theta';
    String? selected;
    int? touchedViewId;
    await tester.pumpWidget(
      ViewCollection(
        views: [
          View(
            view: tester.view,
            child: MaterialApp(
              home: Scaffold(
                body: Center(
                  child: DragPreservingSelectionArea(
                    contextMenuBuilder: (_, _) => const SizedBox.shrink(),
                    onSelectionChanged: (content) =>
                        selected = content?.plainText,
                    child: const Text(text),
                  ),
                ),
              ),
            ),
          ),
          View(
            view: secondary,
            child: MaterialApp(
              home: Scaffold(
                body: Center(
                  child: Listener(
                    key: touchTarget,
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (event) => touchedViewId = event.viewId,
                    child: const SizedBox(width: 100, height: 100),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      wrapWithView: false,
    );

    final start = tester.getTopLeft(find.text(text)) + const Offset(2, 8);
    await tester.dragFrom(
      start,
      const Offset(210, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(selected, isNotEmpty);
    await tester.tapAt(
      start + const Offset(40, 0),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(selected, isNotEmpty);
    expect(_handles, findsNothing);

    await tester.tap(find.byKey(touchTarget), kind: PointerDeviceKind.touch);
    expect(touchedViewId, secondary.viewId);
    final before = selected;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();

    expect(selected, isNot(before));
    expect(_handles, findsNothing);
  });
}
