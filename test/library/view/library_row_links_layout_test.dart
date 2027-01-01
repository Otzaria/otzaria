import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/view/library_items.dart';

/// נתיב קטגוריות שנכנס כולו ברוחב הזמין אינו נקטע (issue #4231): מקטע ארוך
/// לא מוגבל לחלק שווה מהשורה כשהמקטעים הקצרים משאירים מקום פנוי.
void main() {
  const style = TextStyle(fontSize: 10);

  Future<void> pumpLinks(
    WidgetTester tester,
    List<String> texts, {
    double width = 500,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Material(
          child: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              width: width,
              child: LibraryRowLinks(
                links: [for (final text in texts) (text, () {})],
                tooltip: 'הצג את התיקייה בעץ',
                style: style,
              ),
            ),
          ),
        ),
      ),
    ),
  );

  bool isTruncated(WidgetTester tester, String text) {
    final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
    return paragraph.didExceedMaxLines;
  }

  testWidgets('מקטע ארוך לצד קצרים — נכנס כולו כשיש מקום', (tester) async {
    const long = 'קיצור בעל הטורים';
    await pumpLinks(tester, ['תנך', 'ראשונים', long, 'תורה']);

    expect(isTruncated(tester, long), isFalse);
    expect(isTruncated(tester, 'תנך'), isFalse);
    expect(isTruncated(tester, 'תורה'), isFalse);
  });

  testWidgets('כשאין מקום לכולם — נקטע ולא גולש מהשורה', (tester) async {
    final long = 'א' * 60;
    await pumpLinks(tester, ['תנך', long]);

    expect(isTruncated(tester, long), isTrue);
    expect(tester.takeException(), isNull);
  });

  // issue #7392: בכרטיס צר כל מקטע בנתיב נקטע בנפרד ("תל...", "א...",
  // "סדר...") ולא נשאר אף שם קריא. מקטעים שנכנסים נשארים שלמים, ורק המקטע
  // שבו נגמר המקום נקטע בסופו — כמו טקסט אחד עם שלוש נקודות.
  testWidgets('כשאין מקום לכולם — המקטעים הראשונים שלמים ורק אחד נקטע', (
    tester,
  ) async {
    const texts = ['תלמוד בבלי', 'אחרונים', 'סדר קדשים', 'מסכת חולין'];
    await pumpLinks(tester, texts, width: 160);

    expect(tester.takeException(), isNull);
    expect(isTruncated(tester, 'תלמוד בבלי'), isFalse);
    final cut = tester
        .renderObjectList<RenderParagraph>(find.byType(RichText))
        .where((p) => p.didExceedMaxLines)
        .map((p) => p.text.toPlainText())
        .toList();
    expect(cut, hasLength(1));
    expect(cut.single, endsWith('מסכת חולין'));
  });

  // issue #7392: מקטע נשאר שלם רק כשאחריו נשאר מקום להתחלת ההמשך ולשלוש
  // הנקודות. אחרת השורה מסתיימת בפסיק שאחריו כמעט כלום.
  testWidgets('הטקסט שנקטע מציג לפחות את תחילתו ושלוש נקודות בכל רוחב', (
    tester,
  ) async {
    const texts = ['תלמוד בבלי', 'אחרונים', 'סדר קדשים', 'מסכת חולין'];
    for (var width = 130.0; width <= 300; width += 2) {
      await pumpLinks(tester, texts, width: width);
      expect(tester.takeException(), isNull);
      for (final paragraph in tester.renderObjectList<RenderParagraph>(
        find.byType(RichText),
      )) {
        if (!paragraph.didExceedMaxLines) continue;
        final text = paragraph.text.toPlainText();
        final painter = TextPainter(
          text: TextSpan(text: '${text[0]}…', style: style),
          textDirection: TextDirection.rtl,
        )..layout();
        final minimum = painter.width;
        painter.dispose();
        expect(
          paragraph.size.width,
          greaterThanOrEqualTo(minimum),
          reason: 'רוחב $width: "$text"',
        );
      }
    }
  });
}
