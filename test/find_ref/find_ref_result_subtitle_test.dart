import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/view/widgets/find_ref_result_subtitle.dart';

void main() {
  const hint = 'המיקום המדויק לא נמצא – מוצג הקרוב ביותר';

  Future<void> pump(WidgetTester tester, DbReferenceResult result) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: FindRefResultSubtitle(result: result)),
        ),
      );

  testWidgets('תוצאה חלקית מציגה שהמיקום המדויק לא נמצא', (tester) async {
    const result = DbReferenceResult(
      title: 'קצות החושן',
      reference: 'קצות החושן סימן נג',
      segment: 1,
      bookPath: 'הלכה, שולחן ערוך',
      isPartialTocMatch: true,
    );
    expect(FindRefResultSubtitle.hasContent(result), isTrue);
    await pump(tester, result);
    expect(find.text(hint), findsOneWidget);
    expect(find.text('הלכה, שולחן ערוך'), findsOneWidget);
  });

  testWidgets('תוצאה חלקית בלי נתיב מציגה את ההודעה בלבד', (tester) async {
    const result = DbReferenceResult(
      title: 'קצות החושן',
      reference: 'קצות החושן סימן נג',
      segment: 1,
      isPartialTocMatch: true,
    );
    expect(FindRefResultSubtitle.hasContent(result), isTrue);
    await pump(tester, result);
    expect(find.text(hint), findsOneWidget);
  });

  testWidgets('תוצאה מלאה אינה מציגה את ההודעה', (tester) async {
    const result = DbReferenceResult(
      title: 'קצות החושן',
      reference: 'קצות החושן סימן נד סעיף ב',
      segment: 1,
      bookPath: 'הלכה, שולחן ערוך',
    );
    await pump(tester, result);
    expect(find.text(hint), findsNothing);
    expect(find.text('הלכה, שולחן ערוך'), findsOneWidget);
    expect(
      FindRefResultSubtitle.hasContent(
        const DbReferenceResult(title: 'x', reference: 'x', segment: 0),
      ),
      isFalse,
    );
  });
}
