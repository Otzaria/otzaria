import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

/// #7855: בעץ הכותרות (תוכן העניינים, כותרות חלופיות, מתאר PDF) רמת הכותרת
/// מסומנת בקו אנכי דק לכל רמת אב, ולא רק בהזחה של 12 פיקסלים ובעובי הגופן.
void main() {
  const rowWidth = 300.0;

  Future<void> pumpRows(
    WidgetTester tester,
    List<Widget> rows, {
    TextDirection direction = TextDirection.rtl,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: rowWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: rows,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Finder rowOf(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(NavTreeTile));

  testWidgets('כותרת ברמה 0 בלי קווים; ברמה 2 שני קווים, אחד לכל רמת אב', (
    tester,
  ) async {
    await pumpRows(tester, [
      NavTreeTile.heading(title: 'שער א', level: 0),
      NavTreeTile.heading(title: 'פרק א', level: 1),
      NavTreeTile.heading(title: 'סעיף א', level: 2),
    ]);

    expect(rowOf('שער א'), paintsExactlyCountTimes(#drawLine, 0));
    expect(rowOf('פרק א'), paintsExactlyCountTimes(#drawLine, 1));
    expect(rowOf('סעיף א'), paintsExactlyCountTimes(#drawLine, 2));
  });

  testWidgets('הקווים בצד תחילת השורה (ימין ב-RTL), לכל גובה השורה, '
      'ולפני הטקסט של אותה רמה', (tester) async {
    await pumpRows(tester, [NavTreeTile.heading(title: 'סעיף א', level: 2)]);

    final row = tester.getRect(rowOf('סעיף א'));
    final height = row.height;
    // הטקסט מתחיל ב-12 + level * 12 מקצה התחילה; קו לכל רמת אב לפניו.
    expect(
      rowOf('סעיף א'),
      paints
        ..line(
          p1: Offset(rowWidth - 16, 0),
          p2: Offset(rowWidth - 16, height),
        )
        ..line(
          p1: Offset(rowWidth - 28, 0),
          p2: Offset(rowWidth - 28, height),
        ),
    );
    final textRight = tester.getRect(find.text('סעיף א')).right;
    expect(textRight, lessThanOrEqualTo(rowWidth - 28 - 4));
  });

  testWidgets('ב-LTR הקווים בצד שמאל', (tester) async {
    await pumpRows(tester, [
      NavTreeTile.heading(title: 'Chapter', level: 1),
    ], direction: TextDirection.ltr);

    final height = tester.getRect(rowOf('Chapter')).height;
    expect(
      rowOf('Chapter'),
      paints..line(p1: const Offset(16, 0), p2: Offset(16, height)),
    );
  });

  testWidgets('גם שורה נבחרת מציירת את הקווים', (tester) async {
    await pumpRows(tester, [
      NavTreeTile.heading(title: 'פרק א', level: 1, isSelected: true),
    ]);

    expect(rowOf('פרק א'), paintsExactlyCountTimes(#drawLine, 1));
  });

  testWidgets('שורות קטגוריה וספר (עץ החיפוש, הערות) לא משתנות: בלי קווים', (
    tester,
  ) async {
    await pumpRows(tester, [
      NavTreeTile.category(title: 'תנ"ך', level: 2),
      NavTreeTile.book(title: 'בראשית', level: 2),
    ]);

    expect(rowOf('תנ"ך'), paintsExactlyCountTimes(#drawLine, 0));
    expect(rowOf('בראשית'), paintsExactlyCountTimes(#drawLine, 0));
  });
}
