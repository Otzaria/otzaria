import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/external_search_status.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_snippet_density.dart';
import 'package:otzaria/search/utils/snippet_builder.dart';
import 'package:otzaria/search/view/search_result_rank_badge.dart';
import 'package:otzaria/search/view/search_result_source_tag.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show SearchResult, TextStatus;

const _plain = TextStyle(color: Colors.black);
// Same colour the card uses to recognise a match.
final _hit = TextStyle(
  color: ThemeData().colorScheme.error,
  fontWeight: FontWeight.bold,
);

bool _isHit(TextStyle? style) => style?.color == _hit.color;

String _text(List<InlineSpan> spans) =>
    spans.whereType<TextSpan>().map((span) => span.text ?? '').join();

SearchResult _result({
  String title = 'בראשית',
  int mergedCount = 1,
  bool isPdf = false,
}) => SearchResult(
  id: BigInt.one,
  title: title,
  reference: 'בראשית, א',
  text: 'טקסט',
  segment: BigInt.one,
  isPdf: isPdf,
  filePath: 'book.txt',
  mergedCount: mergedCount,
  merged: const [],
  textStatus: TextStatus.ok,
  continuesToNextLine: false,
);

final _full = [
  TextSpan(
    text:
        'פתיחה ארוכה מאוד ועוד הרבה מילים שאינן קשורות כלל לחיפוש '
        'ועוד כמה מילים לפני ההתאמה ',
    style: _plain,
  ),
  TextSpan(text: 'משה', style: _hit),
  TextSpan(text: ' וסוף הקטע', style: _plain),
];

Widget _host({
  required SearchSnippetDensity density,
  int lines = 2,
  bool expanded = false,
  VoidCallback? onToggleExpanded,
  String title = 'בראשית',
  int mergedCount = 1,
  String location = 'תורה / בראשית',
  double width = 600,
  List<InlineSpan>? spans,
  bool isPdf = false,
  ExternalSearchStatus? external,
}) => MaterialApp(
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: width,
          child: EngineResultCard(
            result: _result(
              title: title,
              mergedCount: mergedCount,
              isPdf: isPdf,
            ),
            rank: 1,
            titleText: title,
            wrappedTitleText: location,
            snippetSpans: spans ?? _full,
            density: density,
            snippetLines: lines,
            expanded: expanded,
            onToggleExpanded: onToggleExpanded ?? () {},
            externalSearchStatus: ValueNotifier<ExternalSearchStatus?>(
              external,
            ),
            groupingMode: ResultGroupingMode.none,
            onCopy: () async => true,
            onOpenSibling: (_) {},
            onOpenSiblingInBackground: (_) {},
            onPreviewSibling: null,
          ),
        ),
      ),
    ),
  ),
);

RichText _snippet(WidgetTester tester) => tester.widget<RichText>(
  find.byWidgetPredicate(
    (widget) =>
        widget is RichText && widget.text.toPlainText().contains('וסוף הקטע'),
  ),
);

void main() {
  group('SnippetBuilder.focusOnFirstHighlight', () {
    test('מקצר את הפתיחה בגבול מילה ומשאיר את ההתאמה וההמשך', () {
      final spans = SnippetBuilder.focusOnFirstHighlight(
        _full,
        isHighlight: _isHit,
        leadingChars: 10,
      );
      // 10 התווים האחרונים הם "ני ההתאמה " — המילה החלקית נשמטת.
      expect(_text(spans), '... ההתאמה משה וסוף הקטע');
      final hit = spans.whereType<TextSpan>().singleWhere(
        (span) => _isHit(span.style),
      );
      expect(hit.text, 'משה');
    });

    test('פתיחה קצרה מהתקציב נשארת כמו שהיא', () {
      final spans = SnippetBuilder.focusOnFirstHighlight(
        _full,
        isHighlight: _isHit,
        leadingChars: 200,
      );
      expect(_text(spans), _text(_full));
    });

    test('מעברי שורה הופכים לרווחים, גם בלי התאמה', () {
      final spans = SnippetBuilder.focusOnFirstHighlight(
        const [TextSpan(text: 'שורה א\nשורה ב', style: _plain)],
        isHighlight: _isHit,
        leadingChars: 5,
      );
      expect(_text(spans), 'שורה א שורה ב');
    });

    test('התקציב נספר על פני כמה קטעים לפני ההתאמה', () {
      final spans = SnippetBuilder.focusOnFirstHighlight(
        [
          TextSpan(text: 'אאא בבב ', style: _plain),
          TextSpan(text: 'גגג ', style: _plain),
          TextSpan(text: 'דבר', style: _hit),
        ],
        isHighlight: _isHit,
        leadingChars: 9,
      );
      expect(_text(spans), '... בבב גגג דבר');
    });
  });

  group('SearchSnippetDensity', () {
    test('שם לא מוכר נופל לתצוגה הרגילה', () {
      expect(SearchSnippetDensity.fromName(null), SearchSnippetDensity.regular);
      expect(SearchSnippetDensity.fromName('x'), SearchSnippetDensity.regular);
      expect(
        SearchSnippetDensity.fromName('singleLine'),
        SearchSnippetDensity.singleLine,
      );
    });

    test('מספר השורות נחסם ל-1–3', () {
      expect(clampSearchSnippetLines(null), defaultSearchSnippetLines);
      expect(clampSearchSnippetLines(0), 1);
      expect(clampSearchSnippetLines(9), 3);
    });
  });

  group('EngineResultCard בתצוגת גזירים', () {
    testWidgets('תצוגה רגילה: כל הטקסט, בלי כפתור הרחבה', (tester) async {
      await tester.pumpWidget(_host(density: SearchSnippetDensity.regular));

      final snippet = _snippet(tester);
      expect(snippet.maxLines, isNull);
      expect(snippet.text.toPlainText(), contains('פתיחה ארוכה'));
      expect(find.byTooltip('הרחב גזיר'), findsNothing);
    });

    testWidgets('גזירים: מוגבל לשורות שנבחרו וממוקד בהתאמה', (tester) async {
      await tester.pumpWidget(
        _host(density: SearchSnippetDensity.snippets, lines: 3),
      );

      final snippet = _snippet(tester);
      expect(snippet.maxLines, 3);
      expect(snippet.overflow, TextOverflow.ellipsis);
      expect(snippet.text.toPlainText(), isNot(contains('פתיחה ארוכה')));
      expect(find.text('תורה / בראשית'), findsOneWidget);
    });

    testWidgets('כפתור ההרחבה מפעיל את הקריאה, וכרטיס מורחב מציג הכל', (
      tester,
    ) async {
      var toggled = 0;
      await tester.pumpWidget(
        _host(
          density: SearchSnippetDensity.snippets,
          onToggleExpanded: () => toggled++,
        ),
      );
      await tester.tap(find.byTooltip('הרחב גזיר'));
      expect(toggled, 1);

      await tester.pumpWidget(
        _host(density: SearchSnippetDensity.snippets, expanded: true),
      );
      final snippet = _snippet(tester);
      expect(snippet.maxLines, isNull);
      expect(snippet.text.toPlainText(), contains('פתיחה ארוכה'));
      expect(find.byTooltip('צמצם גזיר'), findsOneWidget);
    });

    testWidgets('שורה אחת: הספר, המיקום והגזיר באותה שורה', (tester) async {
      await tester.pumpWidget(
        _host(density: SearchSnippetDensity.singleLine, lines: 3),
      );

      expect(tester.takeException(), isNull);
      final snippet = _snippet(tester);
      expect(snippet.maxLines, 1);
      final badge = tester.getRect(find.byType(SearchResultRankBadge));
      final title = tester.getRect(
        find.textContaining('בראשית', findRichText: true).first,
      );
      final text = tester.getRect(find.byWidget(snippet));
      expect(title.center.dy, closeTo(badge.center.dy, 2));
      expect(text.center.dy, closeTo(badge.center.dy, 2));
      // RTL: הגזיר משמאל לשם הספר.
      expect(text.right, lessThanOrEqualTo(title.left));
    });

    for (final title in ['אב', 'ספר בעל שם ארוך במיוחד ' * 8]) {
      testWidgets('שורה אחת: הגזיר מתחיל מיד אחרי הכותרת (${title.length})', (
        tester,
      ) async {
        await tester.pumpWidget(
          _host(
            density: SearchSnippetDensity.singleLine,
            title: title,
            location: title.length > 2 ? 'תורה / בראשית' : '',
          ),
        );
        final titleBox = tester.getRect(
          find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText().startsWith(title),
          ),
        );
        final snippet = tester.getRect(
          find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText().contains('וסוף הקטע'),
          ),
        );
        final expand = tester.getRect(find.byType(IconButton).first);
        // בכיוון RTL: כותרת, רווח קטן, גזיר עד הכפתורים.
        expect(titleBox.left - snippet.right, moreOrLessEquals(8, epsilon: 1));
        expect(snippet.left - expand.right, lessThanOrEqualTo(4));
        // הכפתור האחרון צמוד לקצה הכרטיס: לא נשאר רווח ריק משמאל.
        final card = tester.getRect(find.byType(EngineResultCard));
        final copy = tester.getRect(find.byType(IconButton).last);
        expect(copy.left - card.left, lessThanOrEqualTo(8));
        expect(titleBox.width, lessThanOrEqualTo(600 * 0.3));
      });
    }

    for (final density in [
      SearchSnippetDensity.snippets,
      SearchSnippetDensity.singleLine,
    ]) {
      testWidgets('כרטיס מאוחד מכווץ מציג מספר שפותח אותו (${density.name})', (
        tester,
      ) async {
        var toggled = 0;
        await tester.pumpWidget(
          _host(
            density: density,
            mergedCount: 4,
            onToggleExpanded: () => toggled++,
          ),
        );
        await tester.tap(find.text('4'));
        expect(toggled, 1);
        expect(find.byType(MergedSiblingsSection), findsNothing);

        await tester.pumpWidget(
          _host(density: density, mergedCount: 4, expanded: true),
        );
        expect(find.text('4'), findsNothing);
        expect(find.byType(MergedSiblingsSection), findsOneWidget);
      });
    }

    for (final density in [
      SearchSnippetDensity.snippets,
      SearchSnippetDensity.singleLine,
    ]) {
      testWidgets('שורה צרה: ההתאמה נשארת בתוך הגזיר (${density.name})', (
        tester,
      ) async {
        final error = ThemeData().colorScheme.error;
        final spans = [
          const TextSpan(
            text: 'פתיחה ארוכה מאוד מאוד לפני ההתאמה ',
            style: _plain,
          ),
          TextSpan(
            text: 'משה',
            style: TextStyle(color: error),
          ),
          const TextSpan(text: ' וסוף הקטע', style: _plain),
        ];
        await tester.pumpWidget(
          _host(density: density, lines: 1, width: 420, spans: spans),
        );
        final paragraph = tester.renderObject<RenderParagraph>(
          find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText().contains('משה'),
          ),
        );
        final start = paragraph.text.toPlainText().indexOf('משה');
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: start + 3),
        );
        expect(paragraph.didExceedMaxLines, isTrue);
        expect(boxes, isNotEmpty);
        expect(boxes.first.left, greaterThanOrEqualTo(0));
      });
    }

    testWidgets('שתי שורות בכרטיס צר: ההתאמה לא נחתכת', (tester) async {
      final error = ThemeData().colorScheme.error;
      await tester.pumpWidget(
        _host(
          density: SearchSnippetDensity.snippets,
          width: 300,
          spans: [
            TextSpan(text: 'מילה ' * 30, style: _plain),
            TextSpan(
              text: 'משה',
              style: TextStyle(color: error),
            ),
            const TextSpan(text: ' וסוף הקטע', style: _plain),
          ],
        ),
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText().contains('משה'),
        ),
      );
      final start = paragraph.text.toPlainText().indexOf('משה');
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + 3),
      );
      expect(boxes, isNotEmpty);
      expect(boxes.first.bottom, lessThanOrEqualTo(paragraph.size.height));
    });

    testWidgets('גופן גדול בכרטיס צר: ההתאמה לא נחתכת', (tester) async {
      const big = TextStyle(fontSize: 30);
      final error = ThemeData().colorScheme.error;
      await tester.pumpWidget(
        _host(
          density: SearchSnippetDensity.snippets,
          width: 760,
          spans: [
            TextSpan(text: 'מילה ' * 30, style: big),
            TextSpan(
              text: 'משה',
              style: big.copyWith(color: error),
            ),
            const TextSpan(text: ' וסוף הקטע', style: big),
          ],
        ),
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText().contains('משה'),
        ),
      );
      final start = paragraph.text.toPlainText().indexOf('משה');
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + 3),
      );
      expect(boxes, isNotEmpty);
      expect(boxes.first.bottom, lessThanOrEqualTo(paragraph.size.height));
    });

    for (final width in [300.0, 360.0, 440.0, 520.0, 600.0]) {
      testWidgets(
        'שורה אחת צרה ($width): סימונים ומאוחדים לא דוחקים את ההתאמה',
        (
          tester,
        ) async {
          await tester.pumpWidget(
            _host(
              density: SearchSnippetDensity.singleLine,
              width: width,
              isPdf: true,
              mergedCount: 2,
              external: const ExternalSearchStatus(
                sourceTitle: 'x',
                loading: false,
                books: 1,
                hits: 1,
              ),
              // Test-font glyphs are about twice as wide as real Hebrew ones.
              spans: [
                TextSpan(text: 'משה', style: _hit.copyWith(fontSize: 8)),
                TextSpan(
                  text: ' וסוף הקטע',
                  style: _plain.copyWith(fontSize: 8),
                ),
              ],
            ),
          );
          expect(tester.takeException(), isNull);
          final paragraph = tester.renderObject<RenderParagraph>(
            find.byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText().contains('משה'),
            ),
          );
          expect(
            paragraph.getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 3),
            ),
            isNotEmpty,
          );
        },
      );
    }

    testWidgets('שורה אחת: תוצאת PDF ומקור חיצוני מסומנים', (tester) async {
      await tester.pumpWidget(
        _host(
          density: SearchSnippetDensity.singleLine,
          isPdf: true,
          external: const ExternalSearchStatus(
            sourceTitle: 'x',
            loading: false,
            books: 1,
            hits: 1,
          ),
        ),
      );
      expect(find.byIcon(OtzariaIcons.book_pdf_24_regular), findsOneWidget);
      expect(find.byType(SearchResultSourceTag), findsOneWidget);
    });
  });
}
