import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/view/grid_items.dart';

/// נתיב קטגוריות שנכנס כולו ברוחב הזמין אינו נקטע (issue #4231): מקטע ארוך
/// לא מוגבל לחלק שווה מהשורה כשהמקטעים הקצרים משאירים מקום פנוי.
void main() {
  const style = TextStyle(fontSize: 10);

  Future<void> pumpLinks(WidgetTester tester, List<String> texts) =>
      tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Material(
              child: Align(
                alignment: Alignment.topRight,
                child: SizedBox(
                  width: 500,
                  child: LibraryRowLinks(
                    links: [for (final text in texts) (text, () {})],
                    tooltip: 'עבור לקטגוריה',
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
}
