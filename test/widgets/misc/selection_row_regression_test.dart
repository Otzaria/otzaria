import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';

void main() {
  Future<void> pumpArea(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: AppSelectionArea(
              additionalActionsBuilder: (_, text) => [
                (label: 'action', icon: null, onPressed: () {}),
              ],
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  String selection(WidgetTester tester) =>
      tester
          .widget<SelectedTextDragRegion>(find.byType(SelectedTextDragRegion))
          .selectedText() ??
      '';

  Rect wordRect(WidgetTester tester, String paragraphText, String word) {
    final paragraph = tester.allRenderObjects
        .whereType<RenderParagraph>()
        .firstWhere((p) => p.text.toPlainText() == paragraphText);
    final start = paragraphText.indexOf(word);
    final box = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: start + word.length),
        )
        .first
        .toRect();
    return Rect.fromPoints(
      paragraph.localToGlobal(box.topLeft),
      paragraph.localToGlobal(box.bottomRight),
    );
  }

  Future<void> doubleClick(WidgetTester tester, Offset at) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: at);
    await mouse.down(at);
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 50));
    await mouse.down(at);
    await mouse.up();
    await tester.pumpAndSettle();
    await mouse.removePointer();
  }

  Future<void> rightClick(WidgetTester tester, Offset at) async {
    final mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await mouse.addPointer(location: at);
    await mouse.down(at);
    await tester.pump(const Duration(milliseconds: 200));
    await mouse.up();
    await tester.pumpAndSettle();
    await mouse.removePointer();
  }

  testWidgets(
    'unselected paragraph sharing one letter clears selection',
    (tester) async {
      await pumpArea(
        tester,
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('ABC', textDirection: TextDirection.ltr),
            Text('CDEF', textDirection: TextDirection.ltr),
          ],
        ),
      );
      await doubleClick(tester, wordRect(tester, 'ABC', 'ABC').center);
      expect(selection(tester), 'ABC');
      await rightClick(tester, wordRect(tester, 'CDEF', 'EF').center);
      expect(selection(tester), isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'wrapped display row preserves selection across words only on that row',
    (tester) async {
      const text = 'AAAA BBBB CCCC DDDD';
      await pumpArea(
        tester,
        const SizedBox(
          width: 200,
          child: Text(
            text,
            textDirection: TextDirection.ltr,
            style: TextStyle(fontSize: 20),
          ),
        ),
      );
      final first = wordRect(tester, text, 'AAAA');
      final second = wordRect(tester, text, 'BBBB');
      final next = wordRect(tester, text, 'CCCC');
      expect(first.center.dy, second.center.dy);
      expect(next.center.dy, greaterThan(first.center.dy));
      await doubleClick(tester, first.center);
      final selected = selection(tester);
      expect(selected, 'AAAA');
      await rightClick(tester, second.center);
      expect(selection(tester), selected);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await rightClick(tester, next.center);
      expect(selection(tester), isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'selection across paragraphs preserves endpoint rows and clears unrelated row',
    (tester) async {
      const first = 'AAAA BBBB';
      const middle = 'CCCC DDDD';
      const last = 'EEEE FFFF';
      const other = 'GGGG HHHH';
      await pumpArea(
        tester,
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(first, textDirection: TextDirection.ltr),
            Text(middle, textDirection: TextDirection.ltr),
            Text(last, textDirection: TextDirection.ltr),
            Text(other, textDirection: TextDirection.ltr),
          ],
        ),
      );
      final start = wordRect(tester, first, 'BBBB');
      final end = wordRect(tester, last, 'EEEE');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: start.centerLeft);
      await mouse.down(start.centerLeft);
      await mouse.moveTo(end.centerRight);
      await mouse.up();
      await tester.pumpAndSettle();
      await mouse.removePointer();
      final selected = selection(tester);
      expect(selected, isNotEmpty);
      await rightClick(tester, wordRect(tester, first, 'AAAA').center);
      expect(selection(tester), selected);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await rightClick(tester, wordRect(tester, last, 'FFFF').center);
      expect(selection(tester), selected);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await rightClick(tester, wordRect(tester, other, 'HHHH').center);
      expect(selection(tester), isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
