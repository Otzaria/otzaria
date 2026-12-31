import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/view/widgets/find_ref_result_title.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/widgets/text/partial_book_mark.dart';

import '../support/partial_books_harness.dart';

void main() {
  final icon = find.byIcon(PartialBookMark.icon);
  tearDown(BooksCache.instance.clear);

  Future<void> pump(
    WidgetTester tester,
    DbReferenceResult result, {
    double width = 400,
    TextStyle style = const TextStyle(fontSize: 16),
  }) => tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Material(
          child: Center(
            child: SizedBox(
              width: width,
              child: FindRefResultTitle(result: result, style: style),
            ),
          ),
        ),
      ),
    ),
  );

  DbReferenceResult result({
    String title = 'גיטין',
    String reference = 'גיטין, דף מה',
    bool isPdf = false,
    BookSource source = BookSource.official,
  }) => DbReferenceResult(
    title: title,
    reference: reference,
    segment: 0,
    bookId: 1,
    isPdf: isPdf,
    source: source,
  );

  testWidgets('הסימון בין השם לפסיק', (tester) async {
    seedPartialBooks({1: 'גיטין'});
    await pump(tester, result());

    final paragraph = tester.renderObject<RenderParagraph>(
      find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText().contains('דף מה'),
      ),
    );
    final plain = paragraph.text.toPlainText();
    Rect boxOf(String part) {
      final start = plain.indexOf(part);
      final box = paragraph
          .getBoxesForSelection(
            TextSelection(
              baseOffset: start,
              extentOffset: start + part.length,
            ),
          )
          .first
          .toRect();
      return box.shift(paragraph.localToGlobal(Offset.zero));
    }

    final mark = tester.getRect(icon);
    expect(mark.right, lessThanOrEqualTo(boxOf('גיטין').left));
    expect(mark.left, greaterThanOrEqualTo(boxOf(', דף').right - 0.5));
  });

  testWidgets('ספר שאינו חלקי, PDF וספר אישי: בלי סימון', (tester) async {
    seedPartialBooks({2: 'קידושין'});
    await pump(tester, result());
    expect(icon, findsNothing);

    seedPartialBooks({1: 'גיטין'});
    await pump(tester, result(isPdf: true));
    expect(icon, findsNothing);
    await pump(tester, result(source: BookSource.user));
    expect(icon, findsNothing);
  });

  testWidgets('הפניה שאינה פותחת בשם הספר: הסימון בסופה', (tester) async {
    seedPartialBooks({1: 'גיטין'});
    await pump(tester, result(reference: 'פרק השולח'));
    expect(
      tester.getRect(icon).right,
      lessThan(tester.getRect(find.byType(FindRefResultTitle)).right - 50),
    );
  });

  testWidgets('מיקום ארוך נחתך, הסימון נשאר והרמז מציג את הכול', (
    tester,
  ) async {
    final reference = 'גיטין, ${'פרק ארוך מאוד ' * 12}';
    seedPartialBooks({1: 'גיטין'});
    await pump(tester, result(reference: reference), width: 200);
    expect(icon.hitTestable(), findsOneWidget);
    expect(find.byTooltip(reference), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('שם שאינו נכנס בשתי שורות נחתך, והסימון נשאר גלוי', (
    tester,
  ) async {
    final title = 'שם ספר ארוך ' * 12;
    seedPartialBooks({1: title});
    await pump(
      tester,
      result(title: title, reference: '$title, דף מה'),
      width: 200,
    );
    expect(icon.hitTestable(), findsOneWidget);
    expect(
      tester
          .getRect(find.byType(FindRefResultTitle))
          .inflate(0.5)
          .contains(tester.getRect(icon).topLeft),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });
}
