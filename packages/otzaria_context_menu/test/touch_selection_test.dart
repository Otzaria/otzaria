import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria_context_menu/otzaria_context_menu.dart';

const _text = 'ראשית התורה אמת לעולם';
const _word = 'התורה';
const _menuLabel = 'פעולת התפריט';
const _textKey = ValueKey('selectable-text');

MenuPresentation _presentation() => MenuPresentation(
  metrics: AppMenuMetrics.create(compactMenus: false),
  borderRadius: BorderRadius.circular(8),
  iconBuilder: (context, icon, size, color, mirrorForRtl) =>
      SizedBox.square(dimension: size),
  selectedMarkBuilder: (context, size, color) => const Text('✓'),
  submenuArrowBuilder: (context, openToRight, size, color) => const Text('›'),
  downArrowBuilder: (context, size, color) => const Text('⌄'),
);

class _Harness {
  _Harness(this.tester);

  final WidgetTester tester;
  final scroll = ScrollController();
  String? selectedText;

  Future<void> mount({
    TouchLongPressBehavior behavior = TouchLongPressBehavior.selectText,
    bool selectable = true,
  }) async {
    addTearDown(() async {
      try {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);
      } finally {
        scroll.dispose();
      }
    });
    final child = ListView(
      controller: scroll,
      children: [
        ContextMenuRegion(
          presentation: _presentation(),
          registerEscape: (handler) {
            FocusManager.instance.addEarlyKeyEventHandler(handler);
            return () =>
                FocusManager.instance.removeEarlyKeyEventHandler(handler);
          },
          touchLongPressBehavior: behavior,
          shouldPreserveSelectionOnSecondaryTap: (position) {
            final selection = selectedText;
            return selection != null &&
                selection.isNotEmpty &&
                boundsFor(selection).contains(position);
          },
          menuBuilder: (_, _) => [
            AppContextMenuEntry(label: _menuLabel, onTap: () {}),
          ],
          child: const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              _text,
              key: _textKey,
              style: TextStyle(fontSize: 20),
            ),
          ),
        ),
        const SizedBox(height: 1600),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.windows),
        home: Scaffold(
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: selectable
                ? SelectionArea(
                    contextMenuBuilder: (_, _) => const SizedBox.shrink(),
                    onSelectionChanged: (content) =>
                        selectedText = content?.plainText,
                    child: child,
                  )
                : child,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Rect boundsFor(String selection) {
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byKey(_textKey),
        matching: find.byType(RichText),
      ),
    );
    final start = _text.indexOf(selection);
    expect(start, greaterThanOrEqualTo(0));
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: start + selection.length),
    );
    expect(boxes, isNotEmpty);
    final local = boxes
        .map((box) => box.toRect())
        .reduce((a, b) => a.expandToInclude(b));
    return local.shift(paragraph.localToGlobal(Offset.zero));
  }

  Future<TestGesture> hold(
    String word, {
    PointerDeviceKind kind = PointerDeviceKind.touch,
  }) async {
    final gesture = await tester.createGesture(kind: kind);
    addTearDown(gesture.removePointer);
    await gesture.down(boundsFor(word).center);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));
    return gesture;
  }

  Future<void> selectWord() async {
    final gesture = await hold(_word);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(selectedText, _word);
    expect(find.text(_menuLabel), findsNothing);
  }
}

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  testWidgets(
    'default behavior still opens a non-text menu on first touch hold',
    (tester) async {
      final host = _Harness(tester);
      await host.mount(
        behavior: TouchLongPressBehavior.openMenu,
        selectable: false,
      );
      final gesture = await host.hold(_word);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text(_menuLabel), findsOneWidget);
    },
    variant: windows,
  );

  testWidgets(
    'default behavior competes with selection on the first touch hold',
    (tester) async {
      final host = _Harness(tester);
      await host.mount(behavior: TouchLongPressBehavior.openMenu);
      final gesture = await host.hold(_word);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(host.selectedText, isEmpty);
      expect(find.text(_menuLabel), findsOneWidget);
    },
    variant: windows,
  );

  testWidgets(
    'selection behavior selects a word on the first touch hold',
    (tester) async {
      final host = _Harness(tester);
      await host.mount();
      await host.selectWord();
    },
    variant: windows,
  );

  testWidgets(
    'first touch hold can extend the actual text selection by dragging',
    (tester) async {
      final host = _Harness(tester);
      await host.mount();
      final gesture = await host.hold(_word);
      expect(host.selectedText, _word);
      await gesture.moveTo(host.boundsFor('לעולם').center);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(host.selectedText, 'התורה אמת לעולם');
      expect(find.text(_menuLabel), findsNothing);
    },
    variant: windows,
  );

  testWidgets(
    'holding an existing selection opens the menu and preserves its text',
    (tester) async {
      final host = _Harness(tester);
      await host.mount();
      await host.selectWord();
      final gesture = await host.hold(_word);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text(_menuLabel), findsOneWidget);
      expect(host.selectedText, _word);
    },
    variant: windows,
  );

  testWidgets(
    'holding outside the selection starts a new selection',
    (tester) async {
      final host = _Harness(tester);
      await host.mount();
      await host.selectWord();
      final gesture = await host.hold('לעולם');
      await gesture.up();
      await tester.pumpAndSettle();
      expect(host.selectedText, 'לעולם');
      expect(find.text(_menuLabel), findsNothing);
    },
    variant: windows,
  );

  testWidgets(
    'right click still opens the menu without clearing an existing selection',
    (tester) async {
      final host = _Harness(tester);
      await host.mount();
      await host.selectWord();
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      addTearDown(gesture.removePointer);
      await gesture.down(host.boundsFor(_word).center);
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text(_menuLabel), findsOneWidget);
      expect(host.selectedText, _word);
    },
    variant: windows,
  );

  for (final kind in [
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
  ]) {
    testWidgets(
      'selection behavior preserves the first-hold menu for $kind',
      (tester) async {
        final host = _Harness(tester);
        await host.mount();
        final gesture = await host.hold(_word, kind: kind);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.text(_menuLabel), findsOneWidget);
        expect(host.selectedText, isEmpty);
      },
      variant: windows,
    );
  }

  testWidgets(
    'ordinary touch swipe scrolls without selection or context menu',
    (tester) async {
      final host = _Harness(tester);
      await host.mount();
      final gesture = await tester.createGesture(kind: PointerDeviceKind.touch);
      addTearDown(gesture.removePointer);
      await gesture.down(host.boundsFor(_word).center);
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -90));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(host.scroll.offset, greaterThan(0));
      expect(host.selectedText, isNull);
      expect(find.text(_menuLabel), findsNothing);
    },
    variant: windows,
  );
}
