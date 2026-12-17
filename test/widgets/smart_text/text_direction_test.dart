import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/text/rtl_selection_shortcuts.dart';

import 'inline_parity_harness.dart';

void main() {
  const cases = [
    (
      'אות עברית מקודדת לפני ציטוט באנגלית',
      '&#1488; test.',
      'א test.',
      TextDirection.rtl,
    ),
    (
      'עברית אחרי פסקה אנגלית',
      '<p>English.</p><p>עברית.</p>',
      'עברית.',
      TextDirection.rtl,
    ),
    (
      'עברית עם ציטוט אנגלי במסלול המהיר',
      'עברית with English.',
      'עברית with English.',
      TextDirection.rtl,
    ),
    (
      'כיוון אנגלי מפורש',
      '<p dir="ltr">English.</p>',
      'English.',
      TextDirection.ltr,
    ),
    (
      'כיוון עברי מפורש לשורה מעורבת',
      '<p dir="rtl">English ועברית.</p>',
      'English ועברית.',
      TextDirection.rtl,
    ),
    (
      'שורה אנגלית במסלול המהיר',
      'Is one permitted to get it?',
      'Is one permitted to get it?',
      TextDirection.ltr,
    ),
    (
      'שורה אנגלית עם עברית באמצע',
      'There may be additional בין אדם לחבירו reasons.',
      'There may be additional בין אדם לחבירו reasons.',
      TextDirection.ltr,
    ),
    (
      'שורה אנגלית במסלול HtmlWidget',
      'Is one <font color="#336699">permitted</font>?',
      'Is one permitted?',
      TextDirection.ltr,
    ),
    (
      'שורה עברית שמתחילה במילה לועזית',
      "R' משה כתב בתשובה שמותר",
      "R' משה כתב בתשובה שמותר",
      TextDirection.rtl,
    ),
    (
      'פסקה עברית אחרי פסקה בעלת כיוון אנגלי מפורש',
      '<p dir="ltr">English.</p><p>עברית.</p>',
      'עברית.',
      TextDirection.rtl,
    ),
  ];

  for (final (description, html, plainText, direction) in cases) {
    testWidgets(description, (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: SmartTextWidget(
                text: html,
                settings: const RenderSettings(fontSize: 20),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final paragraph = find
          .byType(RichText)
          .evaluate()
          .map((element) => element.renderObject)
          .whereType<RenderParagraph>()
          .singleWhere(
            (paragraph) => paragraph.text.toPlainText() == plainText,
          );
      expect(paragraph.textDirection, direction);
    });
  }

  testWidgets('שורת הדיווח עם קישור, הערת שוליים וסמן מורם', (tester) async {
    final line = await expectInlineParity(
      tester,
      'Is one permitted to get <a href="https://example.com/directions" '
      'title="1 > 0">licensed software</a><sup>(א)</sup> without paying for it?'
      '<sup class="footnote-marker">1</sup><i class="footnote">גוף הערה</i>',
      width: 750,
    );
    expect(line.text, contains('licensed software'));
    expect(line.text, isNot(contains('גוף הערה')));
    expect(line.markers, hasLength(2));
    expect(line.carets.first.dx, lessThan(line.carets.last.dx));
  });

  for (final forceHtml in [false, true]) {
    testWidgets('כיוון מפורש עם רווח נשמר (HtmlWidget=$forceHtml)', (
      tester,
    ) async {
      final result = await renderLine(
        tester,
        'English <span title="1 > 0" dir = "rtl">ועברית</span> text',
        forceHtmlWidget: forceHtml,
      );
      expect(result.usedHtmlWidget, forceHtml);
      final paragraphs = tester.renderObjectList<RenderParagraph>(
        find.byWidgetPredicate((widget) => widget is RichText),
      );
      expect(paragraphs.single.textDirection, TextDirection.rtl);
    });
  }

  testWidgets('HtmlWidget מעדכן את היישור כשהטקסט נשאר זהה', (tester) async {
    const html = 'Is one <font color="#336699">permitted</font>?';
    const key = ValueKey('same-reader-line');
    final paragraphs = find.byWidgetPredicate((widget) => widget is RichText);
    for (final justify in [false, true, false]) {
      await tester.pumpWidget(
        parityApp(
          SmartTextWidget(
            text: html,
            widgetKey: key,
            settings: RenderSettings(justifyText: justify),
          ),
        ),
      );
      final paragraph = tester.renderObject<RenderParagraph>(paragraphs);
      expect(find.byType(HtmlWidget), findsOneWidget);
      expect(paragraph.textDirection, TextDirection.ltr);
      expect(paragraph.textAlign, justify ? TextAlign.justify : TextAlign.left);
    }
  });

  testWidgets('Shift+ימינה מרחיב בחירה בשורה אנגלית בתוך הקורא', (
    tester,
  ) async {
    const text =
        'Is one permitted to get licensed software without paying for it?';
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: RtlSelectionShortcuts(
              child: SelectableRegion(
                selectionControls: emptyTextSelectionControls,
                onSelectionChanged: (value) => selected = value?.plainText,
                child: const SmartTextWidget(
                  text: text,
                  settings: RenderSettings(fontSize: 16),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byWidgetPredicate((widget) => widget is RichText),
    );
    Offset caret(int index) {
      final box = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: index, extentOffset: index + 1),
          )
          .single;
      return paragraph.localToGlobal(
        Offset(box.left + 1, box.toRect().center.dy),
      );
    }

    final drag = await tester.startGesture(
      caret(0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await drag.moveTo(caret(9));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(selected, 'Is one pe');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(selected, 'Is one per');
  });

  // הבאג שדווח: שורה קצרה באנגלית נשארה צמודה לימין, וסימן השאלה שבסוף
  // המשפט הופיע בקצה הימני. בשני המסלולים ובשני מצבי היישור.
  for (final (path, html) in const [
    ('מהיר', 'Is one permitted?'),
    (
      'HtmlWidget',
      'Is one <font color="#336699">permitted</font>?',
    ),
  ]) {
    for (final justify in const [true, false]) {
      testWidgets('שורה אנגלית קצרה מתחילה בשמאל ($path, justify=$justify)', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: SizedBox(
                  width: 800,
                  child: SmartTextWidget(
                    text: html,
                    settings: RenderSettings(
                      fontSize: 20,
                      justifyText: justify,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final paragraph = find
            .byType(RichText)
            .evaluate()
            .map((element) => element.renderObject)
            .whereType<RenderParagraph>()
            .singleWhere((p) => p.text.toPlainText() == 'Is one permitted?');
        final text = paragraph.text.toPlainText();
        Offset left(int index) => paragraph.localToGlobal(
          Offset(
            paragraph
                .getBoxesForSelection(
                  TextSelection(baseOffset: index, extentOffset: index + 1),
                )
                .first
                .left,
            0,
          ),
        );
        final first = left(0).dx;
        final question = left(text.length - 1).dx;
        expect(
          find.byType(HtmlWidget),
          path == 'מהיר' ? findsNothing : findsOneWidget,
        );
        expect(paragraph.textDirection, TextDirection.ltr);
        expect(first, lessThan(1), reason: 'השורה מתחילה בקצה השמאלי');
        expect(question, greaterThan(first), reason: 'סימן השאלה בסוף המשפט');
      });
    }
  }
}
