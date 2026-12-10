import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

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
