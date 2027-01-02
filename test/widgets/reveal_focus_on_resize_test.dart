import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/misc/reveal_focus_on_resize.dart';

void main() {
  const rowHeight = 48.0;

  Future<ScrollPosition> pump(
    WidgetTester tester, {
    required double height,
    double rows = rowHeight,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: height,
            child: RevealFocusOnResize(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (var i = 0; i < 20; i++)
                      SizedBox(
                        height: rows,
                        child: TextButton(
                          onPressed: () {},
                          child: Text('שורה $i'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return Scrollable.of(tester.element(find.text('שורה 0'))).position;
  }

  void focusRow(WidgetTester tester, int row) =>
      Focus.of(tester.element(find.text('שורה $row'))).requestFocus();

  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  testWidgets('האזור התקצר: השורה הממוקדת נשארת בתצוגה', (tester) async {
    final position = await pump(tester, height: 480);
    focusRow(tester, 9);
    await tester.pumpAndSettle();
    expect(position.pixels, 0);
    await pump(tester, height: 240);
    expect(position.pixels, 10 * rowHeight - 240);
  }, variant: windows);

  testWidgets('תוכן שהשתנה מעצמו, או מיקוד מחוץ לאזור: הגלילה במקומה', (
    tester,
  ) async {
    final position = await pump(tester, height: 480);
    await pump(tester, height: 240);
    expect(position.pixels, 0);
    focusRow(tester, 0);
    await tester.pumpAndSettle();
    position.jumpTo(300);
    await pump(tester, height: 240, rows: rowHeight + 4);
    expect(position.pixels, 300);
  }, variant: windows);

  testWidgets('מגע: סגירת המקלדת הווירטואלית אינה חוטפת את הגלילה', (
    tester,
  ) async {
    final position = await pump(tester, height: 240);
    focusRow(tester, 0);
    await tester.pumpAndSettle();
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    final scrolled = position.pixels;
    expect(scrolled, greaterThan(rowHeight));
    await pump(tester, height: 480);
    expect(position.pixels, scrolled);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
