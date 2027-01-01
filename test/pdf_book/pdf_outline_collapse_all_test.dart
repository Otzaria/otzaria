import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/view/pdf_outlines_screen.dart';
import 'package:pdfrx/pdfrx.dart';

class _PageController extends PdfViewerController {
  @override
  bool get isReady => true;

  @override
  int? get pageNumber => page;

  int page = 1;
  final listeners = <VoidCallback>{};

  void setPage(int value) {
    page = value;
    for (final listener in listeners.toList()) {
      listener();
    }
  }

  @override
  void addListener(VoidCallback listener) => listeners.add(listener);

  @override
  void removeListener(VoidCallback listener) => listeners.remove(listener);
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

  testWidgets('מעבר לילד ישיר פותח שורש שכֻווץ', (tester) async {
    final controller = _PageController();
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: OutlineView(
              outline: [
                _node('שורש', 1, [_node('ילד', 5), _node('ילד אחר', 10)]),
                _node('שורש נוסף', 20),
              ],
              controller: controller,
              focusNode: focusNode,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('כווץ הכל'));
    await tester.pumpAndSettle();
    expect(find.text('ילד'), findsNothing);
    controller.setPage(5);
    await tester.pumpAndSettle();
    expect(find.text('ילד'), findsOneWidget);
    await tester.tap(find.byTooltip('כווץ הכל'));
    await tester.pumpAndSettle();
    controller.setPage(6);
    await tester.pumpAndSettle();
    expect(find.text('ילד'), findsNothing);
    expect(find.byTooltip('הרחב הכל'), findsOneWidget);
    controller.setPage(10);
    await tester.pumpAndSettle();
    expect(find.text('ילד אחר'), findsOneWidget);
    expect(find.byTooltip('כווץ הכל'), findsOneWidget);
  });

  // ש"ס PDF: מסכת > פרק > דף. דפדוף בתוך אותו דף אינו פותח שוב את מה שכֻווץ,
  // כמו בעץ של שתי רמות; מעבר לדף אחר כן פותח את השרשרת.
  testWidgets('שלוש רמות: "כווץ הכל" נשמר בדפדוף בתוך אותו ערך', (
    tester,
  ) async {
    final controller = _PageController();
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: OutlineView(
              outline: [
                _node('ברכות', 1, [
                  _node('פרק א', 1, [_node('דף ב', 1), _node('דף ג', 5)]),
                ]),
                _node('שבת', 10),
              ],
              controller: controller,
              focusNode: focusNode,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('כווץ הכל'));
    await tester.pumpAndSettle();
    expect(find.text('דף ב'), findsNothing);
    controller.setPage(2);
    await tester.pumpAndSettle();
    expect(find.text('דף ב'), findsNothing);
    expect(find.byTooltip('הרחב הכל'), findsOneWidget);
    controller.setPage(5);
    await tester.pumpAndSettle();
    expect(find.text('דף ג'), findsOneWidget);
  });

  // עמוד שהתחלף בזמן גרירת הרשימה מזיז רק את ההדגשה. הדפדוף הבא באותו ערך
  // עדיין צריך לפתוח את השרשרת שלו, אחרת השורה המודגשת נשארת מוסתרת.
  testWidgets('שלוש רמות: ערך שהתחלף בזמן גרירת הרשימה נפתח בדפדוף הבא', (
    tester,
  ) async {
    final controller = _PageController();
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: OutlineView(
              outline: [
                _node('ברכות', 1, [
                  _node('פרק א', 1, [_node('דף ב', 1), _node('דף ג', 5)]),
                ]),
                for (var i = 0; i < 60; i++) _node('מסכת $i', 10 + i),
              ],
              controller: controller,
              focusNode: focusNode,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('כווץ הכל'));
    await tester.pumpAndSettle();
    expect(find.text('דף ג'), findsNothing);

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('מסכת 3')),
    );
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    controller.setPage(5);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    controller.setPage(6);
    await tester.pumpAndSettle();
    expect(find.text('דף ג'), findsOneWidget);
  });
}
