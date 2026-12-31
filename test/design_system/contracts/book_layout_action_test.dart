import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/widgets/navigation/book_layout_action.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

void main() {
  Future<List<PdfLayoutMode>> open(
    WidgetTester tester,
    PdfLayoutMode mode, {
    String? unavailable,
    bool reversible = true,
  }) async {
    final selected = <PdfLayoutMode>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: BookLayoutMenuButton(
              mode: mode,
              onSelected: selected.add,
              bookViewUnavailable: unavailable,
              reversible: reversible,
            ),
          ),
        ),
      ),
    );
    expect(find.byIcon(BookLayoutMenuButton.iconOf(mode)), findsOneWidget);
    await tester.tap(find.byTooltip('בחר מצב תצוגה'));
    await tester.pumpAndSettle();
    return selected;
  }

  testWidgets('בחירת תצוגת ספר מהתצוגה הרגילה', (tester) async {
    final selected = await open(tester, PdfLayoutMode.regularView);
    expect(find.textContaining('היפוך כיוון'), findsNothing);
    await tester.tap(find.text('תצוגת ספר'));
    await tester.pumpAndSettle();
    expect(selected, [PdfLayoutMode.bookView]);
  });

  testWidgets('בתצוגת ספר אפשר להפוך כיוון, ובחירה חוזרת אינה משנה דבר', (
    tester,
  ) async {
    var selected = await open(tester, PdfLayoutMode.bookViewNoCover);
    await tester.tap(find.text('תצוגת ספר'));
    await tester.pumpAndSettle();
    expect(selected, isEmpty);

    selected = await open(tester, PdfLayoutMode.bookViewNoCover);
    await tester.tap(find.textContaining('היפוך כיוון'));
    await tester.pumpAndSettle();
    expect(selected, [PdfLayoutMode.bookView]);
  });

  testWidgets('כשהמהדורה קובעת את הצד אין היפוך כיוון', (tester) async {
    await open(tester, PdfLayoutMode.bookView, reversible: false);
    expect(find.text('תצוגת ספר'), findsOneWidget);
    expect(find.textContaining('היפוך כיוון'), findsNothing);
    final action = buildBookLayoutAction(
      mode: PdfLayoutMode.bookView,
      onSelected: (_) {},
      compact: false,
      reversible: false,
    );
    expect(action.submenuItems, hasLength(2));
  });

  testWidgets('בחלון צר תצוגת ספר כבויה והתפריט מסביר למה', (tester) async {
    final selected = await open(
      tester,
      PdfLayoutMode.regularView,
      unavailable: 'אין מקום',
    );
    await tester.tap(find.text('אין מקום'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(selected, isEmpty);
  });

  test('בתפריט "..." הלחצן הוא תת-תפריט עם אותן אפשרויות', () {
    final selected = <PdfLayoutMode>[];
    final action = buildBookLayoutAction(
      mode: PdfLayoutMode.regularView,
      onSelected: selected.add,
      compact: false,
    );
    expect(action.icon, OtzariaIcons.book_24_regular);
    expect(action.submenuItems!.map((a) => a.tooltip), [
      'תצוגה רגילה',
      'תצוגת ספר',
    ]);
    action.submenuItems!.last.onPressed!();
    expect(selected, [PdfLayoutMode.bookView]);
  });
}
