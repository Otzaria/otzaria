import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/view/pdf_outlines_screen.dart';
import 'package:pdfrx/pdfrx.dart';

class _PageController extends PdfViewerController {
  @override
  bool get isReady => true;

  @override
  int? get pageNumber => 1;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

PdfOutlineNode _node(
  String title,
  int page, [
  List<PdfOutlineNode> children = const [],
]) => PdfOutlineNode(
  title: title,
  dest: PdfDest(page, PdfDestCommand.fit, null),
  children: children,
);

/// issue #8225: בניווט של ספר PDF (ש"ס PDF) לא היה כפתור "כווץ הכל" /
/// "הרחב הכל" כמו בעצי הניווט של הטקסט והחיפוש.
void main() {
  Future<void> pumpOutline(
    WidgetTester tester,
    List<PdfOutlineNode> outline,
  ) async {
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: OutlineView(
              outline: outline,
              controller: _PageController(),
              focusNode: focusNode,
              title: 'ש"ס',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('"כווץ הכל" ו"הרחב הכל" בעץ עם ענפים', (tester) async {
    await pumpOutline(tester, [
      _node('ברכות', 1, [
        _node('פרק א', 1, [_node('דף ב', 1)]),
        _node('פרק ב', 5),
      ]),
      _node('שבת', 10, [_node('פרק א', 10), _node('פרק ב', 12)]),
    ]);

    // ברירת המחדל: השורשים ושרשרת הילד הראשון פתוחים.
    expect(find.text('דף ב'), findsOneWidget);
    expect(find.byTooltip('כווץ הכל'), findsOneWidget);

    await tester.tap(find.byTooltip('כווץ הכל'));
    await tester.pumpAndSettle();
    expect(find.text('ברכות'), findsOneWidget);
    expect(find.text('שבת'), findsOneWidget);
    expect(find.text('פרק א'), findsNothing);
    expect(find.text('דף ב'), findsNothing);
    expect(find.byTooltip('הרחב הכל'), findsOneWidget);

    await tester.tap(find.byTooltip('הרחב הכל'));
    await tester.pumpAndSettle();
    expect(find.text('פרק א'), findsNWidgets(2));
    expect(find.text('פרק ב'), findsNWidgets(2));
    expect(find.text('דף ב'), findsOneWidget);
    expect(find.byTooltip('כווץ הכל'), findsOneWidget);
  });

  testWidgets('עץ בלי ענפים: אין כפתור', (tester) async {
    await pumpOutline(tester, [_node('א', 1), _node('ב', 2)]);

    expect(find.byTooltip('כווץ הכל'), findsNothing);
    expect(find.byTooltip('הרחב הכל'), findsNothing);
  });
}
