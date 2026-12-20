import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/shamor_zachor/models/book_model.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tools/shamor_zachor/widgets/book_card_widget.dart';
import 'package:otzaria/tools/shamor_zachor/widgets/category_books_grid.dart';
import 'package:otzaria/tools/shamor_zachor/widgets/category_progress.dart';
import 'package:provider/provider.dart';

/// issue #7496: סיכום התקדמות לפי קטגוריה ב"שמור וזכור".
class _Progress extends ShamorZachorProgressProvider {
  _Progress(this.fractions);

  /// אחוז הלימוד (העמודה הראשונה) לכל ספר.
  final Map<int, double> fractions;

  final Map<int, int> percentageReads = {};

  @override
  double getLearnProgressPercentageById(int bookId, BookDetails bookDetails) {
    percentageReads.update(bookId, (count) => count + 1, ifAbsent: () => 1);
    return fractions[bookId] ?? 0;
  }

  void updateFraction(int bookId, double fraction) {
    fractions[bookId] = fraction;
    notifyListeners();
  }

  @override
  bool isBookConsideredInProgressById(int bookId, BookDetails bookDetails) =>
      (fractions[bookId] ?? 0) > 0;

  @override
  bool isBookCompletedById(int bookId, BookDetails bookDetails) =>
      fractions[bookId] == 1;
}

class _Data extends ShamorZachorDataProvider {
  @override
  bool isBookTrackedById(int bookId) => false;
}

/// ספר של 10 יחידות (עמודים 1–10, בלי עמודים) — כך הסכומים קבועים בבדיקה.
BookDetails _book(int id, String path) => BookDetails(
  contentType: 'פרק',
  id: id,
  categoryPath: path,
  parts: const [BookPart(name: '', startPage: 1, endPage: 10)],
);

BookCategory _category(
  String name, {
  Map<String, BookDetails> books = const {},
  List<BookCategory>? subcategories,
}) => BookCategory(
  name: name,
  contentType: 'פרק',
  books: books,
  defaultStartPage: 1,
  isCustom: false,
  sourceFile: '',
  subcategories: subcategories,
);

final _shas = _category(
  'תלמוד בבלי',
  subcategories: [
    _category('סדר זרעים', books: {'ברכות': _book(1, 'תלמוד בבלי/סדר זרעים')}),
    _category(
      'סדר מועד',
      books: {
        'שבת': _book(2, 'תלמוד בבלי/סדר מועד'),
        'עירובין': _book(3, 'תלמוד בבלי/סדר מועד'),
      },
    ),
  ],
);

Future<void> _pump(
  WidgetTester tester, {
  required BookCategory category,
  String? topLevelName,
  String filter = 'in_progress',
}) async {
  tester.view.physicalSize = const Size(1280, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ShamorZachorDataProvider>(
          create: (_) => _Data(),
        ),
        ChangeNotifierProvider<ShamorZachorProgressProvider>(
          create: (_) => _Progress({1: 0.5, 2: 0.2}),
        ),
      ],
      child: MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: CategoryBooksGrid(
              category: category,
              categoryName: category.name,
              topLevelName: topLevelName,
              selectedFilter: filter,
              onBookSelected: (_, _, _) {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('כרטיס הסיכום סופר את כל ספרי הקטגוריה, גם את המסוננים', (
    tester,
  ) async {
    await _pump(tester, category: _shas);

    expect(find.text('סה"כ תלמוד בבלי'), findsOneWidget);
    // 5 + 2 + 0 מתוך 30. עירובין לא מוצג בסינון "בלימוד", אבל נספר.
    expect(find.text('7 מתוך 30 · 2 מתוך 3 ספרים בלימוד'), findsOneWidget);
    expect(find.text('23%'), findsOneWidget);
  });

  testWidgets('הסיכומים חולקים את ספירת הספרים ומתעדכנים בסימון', (
    tester,
  ) async {
    await _pump(tester, category: _shas);
    final progress =
        tester
                .element(find.byType(CategoryBooksGrid))
                .read<ShamorZachorProgressProvider>()
            as _Progress;

    expect(progress.percentageReads, {1: 1, 2: 1, 3: 1});

    progress.updateFraction(1, 0.6);
    await tester.pumpAndSettle();

    expect(find.text('8 מתוך 30 · 2 מתוך 3 ספרים בלימוד'), findsOneWidget);
    expect(find.text('6 מתוך 10 · 1 מתוך 1 ספרים בלימוד'), findsOneWidget);
    expect(progress.percentageReads, {1: 2, 2: 2, 3: 2});
  });

  testWidgets('כל סדר מתחיל מקופל: כותרת והתקדמות, בלי הספרים', (tester) async {
    await _pump(tester, category: _shas);

    expect(find.text('סדר זרעים'), findsOneWidget);
    expect(find.text('5 מתוך 10 · 1 מתוך 1 ספרים בלימוד'), findsOneWidget);
    expect(find.text('סדר מועד'), findsOneWidget);
    expect(find.text('2 מתוך 20 · 1 מתוך 2 ספרים בלימוד'), findsOneWidget);
    expect(find.byType(BookCardWidget), findsNothing);
  });

  testWidgets('לחיצה על כותרת הסדר פותחת וסוגרת את הספרים שלו', (tester) async {
    await _pump(tester, category: _shas);

    await tester.tap(find.text('סדר מועד'));
    await tester.pumpAndSettle();
    expect(find.byType(BookCardWidget), findsOneWidget);
    expect(find.text('שבת'), findsOneWidget);
    expect(find.text('ברכות'), findsNothing);

    await tester.tap(find.text('סדר מועד'));
    await tester.pumpAndSettle();
    expect(find.byType(BookCardWidget), findsNothing);
  });

  testWidgets('הסיכום והסדרים מוצגים בעיגול, כמו כרטיס הספר, ולא בפס', (
    tester,
  ) async {
    await _pump(tester, category: _shas);

    // כרטיס הסיכום ושני הסדרים המקופלים.
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNWidgets(3));

    await tester.tap(find.text('סדר מועד'));
    await tester.pumpAndSettle();
    final cardRing = tester.widget<CircularProgressIndicator>(
      find.descendant(
        of: find.byType(BookCardWidget),
        matching: find.byType(CircularProgressIndicator),
      ),
    );
    final summaryRing = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator).first,
    );
    expect(summaryRing.strokeWidth, cardRing.strokeWidth);
    expect(summaryRing.backgroundColor, cardRing.backgroundColor);
    expect(
      tester.getSize(find.byType(CircularProgressIndicator).first),
      tester.getSize(
        find.descendant(
          of: find.byType(BookCardWidget),
          matching: find.byType(CircularProgressIndicator),
        ),
      ),
    );
  });

  testWidgets('ב"כל הספרים" אין סיכום ואין קיפול', (tester) async {
    await _pump(
      tester,
      category: _category('כל הספרים', subcategories: [_shas]),
      topLevelName: 'all_books_virtual',
    );

    expect(find.textContaining('סה"כ'), findsNothing);
    expect(find.textContaining('ספרים בלימוד'), findsNothing);
    expect(find.byType(BookCardWidget), findsNWidgets(2));
  });

  test('התקדמות חיובית שמתעגלת לאפס מוצגת כ-<0.1%, לא כ-0.0%', () {
    CategoryProgress progress(int learned, int total) => CategoryProgress(
      learned: learned,
      total: total,
      startedBooks: learned > 0 ? 1 : 0,
      bookCount: 37,
    );
    // סימון ראשון מתוך 5,349 היחידות של הבבלי.
    expect(progress(1, 5349).percentLabel, '<0.1%');
    expect(progress(0, 5349).percentLabel, '0.0%');
    expect(progress(6, 5349).percentLabel, '0.1%');
    expect(progress(2675, 5349).percentLabel, '50%');
  });

  testWidgets('תווית האחוז בטבעת: הסימן "<" לא מתהפך ב-RTL והתווית נכנסת '
      'לטבעת בהגדלה ×1.3', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: const Directionality(
            textDirection: TextDirection.rtl,
            child: Center(
              child: ProgressRing(progress: 0.0002, percentLabel: '<0.1%'),
            ),
          ),
        ),
      ),
    );

    final label = find.text('<0.1%');
    // תו "<" נוטרלי מקבל את כיוון הפסקה ומשתקף ב-RTL ל-">", ולכן התווית
    // נפרשת משמאל לימין כמו מספר.
    final paragraph = tester.renderObject<RenderParagraph>(label);
    expect(paragraph.textDirection, TextDirection.ltr);
    final ring = tester.getRect(find.byType(CircularProgressIndicator));
    final text = tester.getRect(label);
    expect(text.width, lessThanOrEqualTo(ring.width - 2 * 4));
    expect(text.center.dx, closeTo(ring.center.dx, 0.5));
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(tester.takeException(), isNull);
  });

  for (final width in [344.0, 320.0]) {
    testWidgets('כותרת סדר ארוכה לא גולשת ברוחב $width ובהגדלה ×1.3', (
      tester,
    ) async {
      const title = 'מכילתא דרבי שמעון בן יוחאי';
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    width: width,
                    child: CategoryProgressSection(
                      title: title,
                      progress: const CategoryProgress(
                        learned: 1,
                        total: 5349,
                        startedBooks: 1,
                        bookCount: 1,
                      ),
                      expanded: false,
                      onToggle: () {},
                      child: const SizedBox(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      // הכותרת מוצגת במלואה (נשברת לשורות), בתוך רוחב השורה.
      final paragraph = tester.renderObject<RenderParagraph>(find.text(title));
      expect(paragraph.didExceedMaxLines, isFalse);
      final section = tester.getRect(find.byType(CategoryProgressSection));
      final titleRect = tester.getRect(find.text(title));
      expect(titleRect.left, greaterThanOrEqualTo(section.left));
      expect(titleRect.right, lessThanOrEqualTo(section.right));
    });
  }
}
