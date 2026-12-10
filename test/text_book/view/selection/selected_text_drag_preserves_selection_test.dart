import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';

const _text = 'alpha beta gamma delta';
const _textKey = ValueKey('drag-selection-text');
const _secondText = 'second paragraph';
const _secondTextKey = ValueKey('second-drag-selection-text');

class _Harness {
  _Harness(this.tester);

  final WidgetTester tester;
  final areaKey = GlobalKey<SelectionAreaState>();
  final regionKey = GlobalKey<SelectableRegionState>();
  String? selected;
  int preparations = 0;
  SelectedTextDragPreparation? Function(String)? capture;
  bool _closed = false;

  Future<void> mount({
    bool directRegion = false,
    bool multipleParagraphs = false,
  }) async {
    addTearDown(close);
    const text = Text(
      _text,
      key: _textKey,
      textDirection: TextDirection.ltr,
      style: TextStyle(fontSize: 24),
    );
    final content = multipleParagraphs
        ? const Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              text,
              Text(
                _secondText,
                key: _secondTextKey,
                textDirection: TextDirection.ltr,
                style: TextStyle(fontSize: 24),
              ),
            ],
          )
        : text;
    void onChanged(SelectedContent? value) => selected = value?.plainText;
    final child = directRegion
        ? DragPreservingSelectableRegion(
            key: regionKey,
            selectionControls: emptyTextSelectionControls,
            onSelectionChanged: onChanged,
            child: content,
          )
        : DragPreservingSelectionArea(
            key: areaKey,
            onSelectionChanged: onChanged,
            child: content,
          );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.windows),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SelectedTextDragRegion(
              selectedText: () => selected,
              captureContent: (value) =>
                  capture?.call(value) ??
                  (capture == null
                      ? () async {
                          preparations++;
                          return null;
                        }
                      : null),
              child: child,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  SelectableRegionState get region =>
      regionKey.currentState ?? areaKey.currentState!.selectableRegion;

  RenderParagraph get paragraph => tester.renderObject<RenderParagraph>(
    find.descendant(
      of: find.byKey(_textKey),
      matching: find.byType(RichText),
    ),
  );

  SelectionContainerDelegate get root => tester
      .widget<SelectionContainer>(
        find
            .descendant(
              of: find.bySubtype<SelectableRegion>(),
              matching: find.byType(SelectionContainer),
            )
            .first,
      )
      .delegate!;

  Offset pointFor(String word) {
    final start = _text.indexOf(word);
    final box = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: start + word.length),
        )
        .single
        .toRect();
    return paragraph.localToGlobal(box.center);
  }

  Future<void> selectAll() async {
    region.selectAll();
    await tester.pump();
    expectFullSelection();
  }

  void expectFullSelection() {
    expect(selected, _text);
    expect(paragraph.selections, [
      TextSelection(baseOffset: 0, extentOffset: _text.length),
    ]);
    expect(
      root.getSelection(),
      SelectedContentRange(startOffset: 0, endOffset: _text.length),
    );
    expect(root.value.status, SelectionStatus.uncollapsed);
    expect(root.value.selectionRects, isNotEmpty);
  }

  Future<TestGesture> down({Offset? at}) async {
    final gesture = await tester.startGesture(
      at ?? pointFor('beta'),
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(gesture.removePointer);
    await tester.pump(kPressTimeout + const Duration(milliseconds: 10));
    return gesture;
  }

  Future<void> click() async {
    final gesture = await tester.startGesture(
      pointFor('beta'),
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(gesture.removePointer);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  }
}

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  for (final directRegion in [false, true]) {
    for (final cancel in [false, true]) {
      testWidgets(
        'root range survives drag and release/cancel '
        '(direct=$directRegion, cancel=$cancel)',
        (tester) async {
          final host = _Harness(tester);
          await host.mount(directRegion: directRegion);
          await host.selectAll();
          final gesture = await host.down();
          host.expectFullSelection();
          await gesture.moveBy(const Offset(2 * kTouchSlop, 0));
          await tester.pump();
          expect(host.preparations, 1);
          host.expectFullSelection();
          if (cancel) {
            await gesture.cancel();
          } else {
            await gesture.up();
          }
          await tester.pump();
          host.expectFullSelection();
          expect(tester.takeException(), isNull);
        },
        variant: windows,
      );
    }
  }

  testWidgets('ordinary click collapses the retained range at the click', (
    tester,
  ) async {
    final host = _Harness(tester);
    await host.mount();
    await host.selectAll();
    final gesture = await host.down();
    host.expectFullSelection();
    await gesture.up();
    await tester.pump();
    expect(host.selected, anyOf(isNull, isEmpty));
    expect(
      host.paragraph.selections.every((range) => range.isCollapsed),
      isTrue,
    );
    expect(host.root.value.status, SelectionStatus.collapsed);
    expect(host.preparations, 0);
  }, variant: windows);

  testWidgets(
    'double and triple click retain Flutter word/paragraph tracking',
    (
      tester,
    ) async {
      final host = _Harness(tester);
      await host.mount();
      await host.selectAll();
      await host.click();
      expect(host.selected, anyOf(isNull, isEmpty));
      await host.click();
      expect(host.selected, 'beta');
      expect(host.paragraph.selections, [
        const TextSelection(baseOffset: 6, extentOffset: 10),
      ]);
      await host.click();
      host.expectFullSelection();
      expect(host.preparations, 0);
    },
    variant: windows,
  );

  testWidgets('shift click uses the live original selection anchor', (
    tester,
  ) async {
    final host = _Harness(tester);
    await host.mount();
    await host.selectAll();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    try {
      await host.click();
    } finally {
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    }
    expect(host.selected, isNot(_text));
    final range = host.root.getSelection()!;
    expect(range.startOffset, 0);
    expect(range.endOffset, inInclusiveRange(6, 10));
    expect(host.preparations, 0);
  }, variant: windows);

  for (final throws in [false, true]) {
    testWidgets(
      'unavailable capture leaves ordinary selection behavior (throws=$throws)',
      (tester) async {
        final host = _Harness(tester)
          ..capture = (_) {
            if (throws) throw StateError('capture unavailable');
            return null;
          };
        await host.mount();
        await host.selectAll();
        await host.click();
        expect(host.selected, anyOf(isNull, isEmpty));
        expect(
          host.paragraph.selections.every((range) => range.isCollapsed),
          isTrue,
        );
        expect(host.preparations, 0);
        expect(tester.takeException(), isNull);
      },
      variant: windows,
    );
  }

  testWidgets('late preparation after unmount is ignored', (
    tester,
  ) async {
    final pending = Completer<SelectedTextDragContent?>();
    final host = _Harness(tester)
      ..capture = (_) =>
          () => pending.future;
    TestGesture? gesture;
    try {
      await host.mount();
      await host.selectAll();
      gesture = await host.down();
      await gesture.moveBy(const Offset(2 * kTouchSlop, 0));
      await tester.pump();
      host.expectFullSelection();
      await host.close();
    } finally {
      if (!pending.isCompleted) pending.complete(null);
      await gesture?.up();
      await tester.pump(Duration.zero);
    }
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets('a modifier during preparation does not release the held range', (
    tester,
  ) async {
    final pending = Completer<SelectedTextDragContent?>();
    final host = _Harness(tester)
      ..capture = (_) =>
          () => pending.future;
    await host.mount();
    await host.selectAll();
    final gesture = await host.down();
    await gesture.moveBy(const Offset(2 * kTouchSlop, 0));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    try {
      await gesture.cancel();
    } finally {
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      pending.complete(null);
      await tester.pump();
    }
    host.expectFullSelection();
  }, variant: windows);

  testWidgets('an actual partial mouse selection is preserved through a drag', (
    tester,
  ) async {
    final host = _Harness(tester);
    await host.mount();
    final box = host.paragraph
        .getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 5),
        )
        .single
        .toRect();
    final select = await tester.startGesture(
      host.paragraph.localToGlobal(Offset(box.left + 0.1, box.center.dy)),
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(select.removePointer);
    await select.moveTo(
      host.paragraph.localToGlobal(Offset(box.right + 0.1, box.center.dy)),
    );
    await tester.pump();
    await select.up();
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
    expect(host.selected, 'alpha');
    final ranges = List<TextSelection>.of(host.paragraph.selections);
    final rootRange = host.root.getSelection();
    final drag = await host.down(at: host.pointFor('alpha'));
    await drag.moveBy(const Offset(2 * kTouchSlop, 0));
    await tester.pump();
    expect(host.preparations, 1);
    await drag.cancel();
    await tester.pump();
    expect(host.selected, 'alpha');
    expect(host.paragraph.selections, ranges);
    expect(host.root.getSelection(), rootRange);
    expect(host.root.value.status, SelectionStatus.uncollapsed);
  }, variant: windows);

  testWidgets(
    'one retained range spans two independently rendered paragraphs',
    (
      tester,
    ) async {
      final host = _Harness(tester);
      await host.mount(multipleParagraphs: true);
      host.region.selectAll();
      await tester.pump();
      final second = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(_secondTextKey),
          matching: find.byType(RichText),
        ),
      );
      final firstRange = List<TextSelection>.of(host.paragraph.selections);
      final secondRange = List<TextSelection>.of(second.selections);
      final rootRange = host.root.getSelection();
      final rectangles = List<Rect>.of(host.root.value.selectionRects);
      expect(firstRange, [
        TextSelection(baseOffset: 0, extentOffset: _text.length),
      ]);
      expect(secondRange, [
        TextSelection(baseOffset: 0, extentOffset: _secondText.length),
      ]);
      expect(
        rootRange,
        SelectedContentRange(
          startOffset: 0,
          endOffset: _text.length + _secondText.length,
        ),
      );
      expect(rectangles.length, greaterThanOrEqualTo(2));

      void expectRetained() {
        expect(host.selected, '$_text$_secondText');
        expect(host.paragraph.selections, firstRange);
        expect(second.selections, secondRange);
        expect(host.root.getSelection(), rootRange);
        expect(host.root.value.selectionRects, rectangles);
      }

      final gesture = await host.down();
      expectRetained();
      await gesture.moveBy(const Offset(2 * kTouchSlop, 0));
      await tester.pump();
      expect(host.preparations, 1);
      expectRetained();
      await gesture.up();
      await tester.pump();
      expectRetained();
    },
    variant: windows,
  );
}
