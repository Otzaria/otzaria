import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/smart_text/selection_fill_text.dart';

/// המנוע מחזיר עמדות סמן גם בין אות לניקוד שלה; רק הגופן האמיתי מראה זאת.
Future<void> _loadFont() async {
  final bytes = await File('fonts/FrankRuehlCLM-Medium.ttf').readAsBytes();
  await (FontLoader(
    'FrankRuhlCLM',
  )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
}

const _style = TextStyle(fontFamily: 'FrankRuhlCLM', fontSize: 25);

/// ה"א עם מפיק בסוף המילה ואחריה פסיק — המצב מ-issue #6828 (נדה, בבלי מנוקד).
const _word = 'בְּעַצְמָהּ';
const _text = 'יוֹדַעַת $_word, כֵּן';

class _CountingTextSpan extends TextSpan {
  const _CountingTextSpan({required super.children, required this.onRead});

  final VoidCallback onRead;

  @override
  void computeToPlainText(
    StringBuffer buffer, {
    bool includeSemanticsLabels = true,
    bool includePlaceholders = true,
  }) {
    onRead();
    super.computeToPlainText(
      buffer,
      includeSemanticsLabels: includeSemanticsLabels,
      includePlaceholders: includePlaceholders,
    );
  }
}

void main() {
  setUpAll(_loadFont);

  Future<(RenderParagraph, SelectedContent? Function())> pump(
    WidgetTester tester,
  ) async {
    SelectedContent? content;
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SelectionArea(
              onSelectionChanged: (value) => content = value,
              child: const Center(
                child: SelectionFillText.rich(
                  TextSpan(text: _text),
                  style: _style,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byType(SelectionFillRichText),
    );
    return (paragraph, () => content);
  }

  Rect boxOf(RenderParagraph paragraph, int start, int end) => paragraph
      .getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: end))
      .first
      .toRect()
      .shift(paragraph.localToGlobal(Offset.zero));

  Future<RenderParagraph> pumpLtr(
    WidgetTester tester,
    InlineSpan text, {
    double? width,
  }) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: AlignmentDirectional.topStart,
          child: SizedBox(
            width: width,
            child: SelectionFillRichText(text: text),
          ),
        ),
      ),
    );
    return tester.renderObject<RenderParagraph>(
      find.byType(SelectionFillRichText),
    );
  }

  testWidgets(
    'גרירה שמסתיימת בחצי השני של האות האחרונה בוחרת אותה עם הניקוד שלה '
    '(issue #6828)',
    (tester) async {
      final (paragraph, selected) = await pump(tester);
      final start = _text.indexOf(_word);
      final heh = start + _word.length - 2; // ה, ואחריה מפיק
      final letter = boxOf(paragraph, heh, heh + 2);
      final first = boxOf(paragraph, start, start + 3);
      final y = letter.center.dy;

      // כל נקודה בין אמצע ה"א לקצה שלה (לפני הפסיק) — בכיוון הקריאה, שמאלה.
      for (var x = letter.center.dx - 1; x > letter.left + 0.5; x -= 1) {
        final gesture = await tester.startGesture(
          Offset(first.right - 1, y),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await gesture.moveTo(Offset(x, y));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle(const Duration(milliseconds: 400));
        expect(
          selected()?.plainText,
          _word,
          reason: 'x=$x (ה"א ${letter.left}..${letter.right})',
        );
      }
    },
  );

  testWidgets('עמדה מהמנוע בתוך צירוף אות וניקוד מוצמדת לגבול הצירוף', (
    tester,
  ) async {
    final (paragraph, _) = await pump(tester);
    final start = _text.indexOf(_word);
    final heh = start + _word.length - 2;
    final letter = boxOf(paragraph, heh, heh + 2);
    final origin = paragraph.localToGlobal(Offset.zero);
    for (var x = letter.left + 0.5; x < letter.right; x += 0.5) {
      final position = paragraph.getPositionForOffset(
        Offset(x, letter.center.dy) - origin,
      );
      expect(
        position.offset,
        isNot(heh + 1),
        reason: 'x=$x: בין ה"א למפיק שלה',
      );
      expect(
        position.offset,
        x < letter.center.dx ? heh + 2 : heh,
        reason: 'x=$x (ה"א ${letter.left}..${letter.right})',
      );
    }
  });

  testWidgets('גרירה בתוך אותה פסקה משאירה את הטקסט השטוח במטמון', (
    tester,
  ) async {
    var reads = 0;
    RenderParagraph? previous;
    for (final (content, expectedReads) in [
      ('def ghi', 1),
      ('def ghi', 0),
      ('école', 1),
    ]) {
      final paragraph = await pumpLtr(
        tester,
        _CountingTextSpan(
          children: [
            const TextSpan(text: 'abc '),
            TextSpan(text: content),
          ],
          onRead: () => reads++,
        ),
      );
      if (previous != null) expect(paragraph, same(previous));
      previous = paragraph;
      final point = glyphBoxesForSelection(
        paragraph,
        const TextSelection(baseOffset: 1, extentOffset: 2),
      ).single.toRect().center;
      final initialReads = reads;
      final first = paragraph.getPositionForOffset(point);
      for (var i = 0; i < 8; i++) {
        expect(paragraph.getPositionForOffset(point), first);
      }
      expect(reads - initialReads, expectedReads);
    }
  });

  testWidgets('בחירה בגרפמה שנפרסת על פני תיבות משתמשת במרכז הגרפמה', (
    tester,
  ) async {
    const start = 4;
    const end = start + '🧑🏽‍🔬'.length;
    const text = TextSpan(
      text: 'abc 🧑',
      style: _style,
      children: [
        TextSpan(text: '🏽‍', style: TextStyle(fontSize: 40)),
        TextSpan(text: '🔬, xyz'),
      ],
    );
    const range = TextSelection(baseOffset: start, extentOffset: end);
    final paragraph = await pumpLtr(tester, text);
    final boxes = glyphBoxesForSelection(paragraph, range);
    expect(boxes.length, greaterThan(1));
    final first = boxes.first.toRect();
    final center = (first.left + boxes.last.right) / 2;
    final x = (first.center.dx + first.right) / 2;
    expect(x, lessThan(center));
    expect(
      paragraph.getPositionForOffset(Offset(x, first.center.dy)),
      const TextPosition(offset: start),
    );

    final wrapped = await pumpLtr(tester, text, width: 20);
    final wrappedBoxes = glyphBoxesForSelection(wrapped, range);
    expect(wrappedBoxes, hasLength(3));
    final top = wrappedBoxes.first.toRect();
    final middle = wrappedBoxes[1].toRect();
    final bottom = wrappedBoxes.last.toRect();
    expect(top.bottom, lessThan(bottom.top));
    expect(
      wrapped.getPositionForOffset(
        Offset((top.center.dx + top.right) / 2, top.center.dy),
      ),
      const TextPosition(offset: start),
    );
    expect(
      wrapped.getPositionForOffset(
        Offset((middle.left + middle.center.dx) / 2, middle.center.dy),
      ),
      const TextPosition(offset: start),
    );
    expect(
      wrapped.getPositionForOffset(
        Offset((middle.center.dx + middle.right) / 2, middle.center.dy),
      ),
      const TextPosition(offset: end, affinity: TextAffinity.upstream),
    );
    expect(
      wrapped.getPositionForOffset(
        Offset((bottom.left + bottom.center.dx) / 2, bottom.center.dy),
      ),
      const TextPosition(offset: end, affinity: TextAffinity.upstream),
    );
  });

  testWidgets('סימן אחרי WidgetSpan אינו מצטרף למציין המקום בבחירה', (
    tester,
  ) async {
    final paragraph = await pumpLtr(
      tester,
      const TextSpan(
        text: 'a',
        style: _style,
        children: [
          WidgetSpan(child: SizedBox(width: 16, height: 16)),
          TextSpan(text: '\u0301b cd'),
        ],
      ),
    );
    final placeholder = glyphBoxesForSelection(
      paragraph,
      const TextSelection(baseOffset: 1, extentOffset: 2),
    ).single.toRect();
    final x = (placeholder.center.dx + placeholder.right) / 2;
    expect(
      paragraph.getPositionForOffset(Offset(x, placeholder.center.dy)),
      const TextPosition(offset: 2, affinity: TextAffinity.upstream),
    );
  });
}
