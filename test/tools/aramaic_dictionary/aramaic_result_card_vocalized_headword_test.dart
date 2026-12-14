import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/aramaic_dictionary/widgets/aramaic_result_card.dart';

/// issue #6676 — במילון הארמי הערך (הכותרת) הוצג בלי ניקוד, והצורה המנוקדת
/// הוצגה לידו בנפרד, אפורה ונטויה וקשה לקריאה. כשבנתונים יש צורה מנוקדת
/// שתואמת לערך, הכותרת עצמה מוצגת מנוקדת.
void main() {
  Future<void> pump(WidgetTester tester, {required String hebrew}) =>
      tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: AramaicResultCard(
                aramaic: 'אחרנא',
                hebrew: hebrew,
                query: 'אחרנא',
                queryIsAramaic: true,
              ),
            ),
          ),
        ),
      );

  Iterable<String> italicTexts(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .where((t) => t.style?.fontStyle == FontStyle.italic)
      .map((t) => t.data ?? '');

  String headword(WidgetTester tester) {
    final rich = tester
        .widgetList<Text>(find.byType(Text))
        .firstWhere(
          (t) => t.textSpan != null,
        );
    return rich.textSpan!.toPlainText();
  }

  testWidgets('ערך עם צורה מנוקדת: הכותרת מנוקדת, בלי עותק נטוי', (
    tester,
  ) async {
    await pump(tester, hebrew: '{אָחֲרָנָא} אַחֵר');

    expect(headword(tester), 'אָחֲרָנָא');
    expect(italicTexts(tester), isEmpty);
  });

  testWidgets('ערך בלי צורה מנוקדת: הכותרת כמו שהיא', (tester) async {
    await pump(tester, hebrew: 'אחר');

    expect(headword(tester), 'אחרנא');
  });
}
