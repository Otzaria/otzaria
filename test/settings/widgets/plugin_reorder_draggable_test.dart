import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/widgets/plugin_reorder_draggable.dart';

Widget _list({
  required ScrollController scrollController,
  required List<String> moves,
  VoidCallback? onTap,
  bool canReorder = true,
}) => MaterialApp(
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      body: SingleChildScrollView(
        controller: scrollController,
        child: Column(
          children: [
            for (var index = 0; index < 20; index++)
              DragTarget<String>(
                onWillAcceptWithDetails: (details) => details.data != '$index',
                onAcceptWithDetails: (details) =>
                    moves.add('${details.data}->$index'),
                builder: (_, _, _) {
                  final tile = SizedBox(
                    height: 72,
                    child: ListTile(title: Text('תוסף $index'), onTap: onTap),
                  );
                  return canReorder
                      ? PluginReorderDraggable(
                          data: '$index',
                          feedback: const Material(child: Text('גרירה')),
                          child: tile,
                        )
                      : tile;
                },
              ),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  late ScrollController scrollController;
  late List<String> moves;

  setUp(() {
    scrollController = ScrollController();
    moves = [];
  });

  tearDown(() => scrollController.dispose());

  testWidgets(
    'a short touch swipe scrolls without reordering on Windows and Android',
    (tester) async {
      await tester.pumpWidget(
        _list(scrollController: scrollController, moves: moves),
      );
      await tester.timedDrag(
        find.text('תוסף 3'),
        const Offset(0, -180),
        const Duration(milliseconds: 200),
      );
      await tester.pumpAndSettle();

      expect(scrollController.offset, greaterThan(100));
      expect(moves, isEmpty);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
  );

  testWidgets('touch reorders after a long press without scrolling', (
    tester,
  ) async {
    await tester.pumpWidget(
      _list(scrollController: scrollController, moves: moves),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('תוסף 1')),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 1));
    await gesture.moveTo(tester.getCenter(find.text('תוסף 3')));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(moves, ['1->3']);
    expect(scrollController.offset, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'a second touch cannot start a drag after its row stops dragging',
    (
      tester,
    ) async {
      await tester.pumpWidget(
        _list(scrollController: scrollController, moves: moves),
      );
      final source = tester.getCenter(find.text('תוסף 1'));
      final first = await tester.startGesture(source);
      await tester.pump(const Duration(milliseconds: 300));
      final second = await tester.startGesture(source);
      await tester.pump(const Duration(milliseconds: 300));
      await first.moveTo(tester.getCenter(find.text('תוסף 3')));
      await tester.pump();
      expect(find.text('גרירה'), findsOneWidget);

      await tester.pumpWidget(
        _list(
          scrollController: scrollController,
          moves: moves,
          canReorder: false,
        ),
      );
      await tester.pump(kLongPressTimeout);

      expect(tester.takeException(), isNull);
      await second.cancel();
      await first.cancel();
      await tester.pumpAndSettle();
      expect(find.text('גרירה'), findsNothing);
      expect(moves, isEmpty);
    },
  );

  testWidgets('a mouse drag still reorders without a long press', (
    tester,
  ) async {
    await tester.pumpWidget(
      _list(scrollController: scrollController, moves: moves),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('תוסף 1')),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveTo(tester.getCenter(find.text('תוסף 3')));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(moves, ['1->3']);
    expect(scrollController.offset, 0);
  });

  testWidgets('trackpad scrolling does not start a reorder', (tester) async {
    await tester.pumpWidget(
      _list(scrollController: scrollController, moves: moves),
    );
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    await gesture.panZoomStart(tester.getCenter(find.text('תוסף 3')));
    await gesture.panZoomUpdate(
      tester.getCenter(find.text('תוסף 3')),
      pan: const Offset(0, -180),
    );
    await tester.pump();
    await gesture.panZoomEnd();
    await tester.pumpAndSettle();

    expect(scrollController.offset, greaterThan(100));
    expect(moves, isEmpty);
  });

  testWidgets('tapping a row keeps its normal action', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _list(
        scrollController: scrollController,
        moves: moves,
        onTap: () => taps++,
      ),
    );
    await tester.tap(find.text('תוסף 1'));
    await tester.pumpAndSettle();

    expect(taps, 1);
    expect(moves, isEmpty);
    expect(scrollController.offset, 0);
  });
}
