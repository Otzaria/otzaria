// רשת הספרייה בצפיפות "מצומצם": יותר כרטיסים באותו שטח (עמודות צרות יותר,
// כרטיסים נמוכים לפי התוכן, ריווח וריפוד קטנים). ברגיל המידות הקודמות בדיוק.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/grid_items.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/utils/book_versions_action.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/utils/ui/book_format_icon.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';

/// מחיקה מותרת: כפתור "אפשרויות נוספות" מוצג, וטור האייקונים בגובהו המלא.
class _DeletableFileSystemData extends FileSystemData {
  @override
  Future<bool> canDeleteUserBookFromLibrary({
    required String title,
    int? categoryId,
    String fileType = 'txt',
    required BookSource source,
  }) async => true;
}

Category _category(String title) => Category(
  title: title,
  description: '',
  shortDescription: '',
  order: 0,
  subCategories: [],
  books: [],
  parent: null,
);

ThemeData _theme(bool compact) => AppThemeData.light(
  AppThemeData.createColorScheme(AppSeedColors.defaultLight, Brightness.light),
  compactMenuMode: compact,
);

const _longTitle = 'שאלות ותשובות בענייני תפילה וברכות ומנהגי קהילות ישראל';
const _longAuthor = 'מאת הרב המחבר פירושים והערות לספרי הראשונים והאחרונים';

Future<void> _pump(
  WidgetTester tester, {
  required bool compact,
  required double width,
  double height = 900,
  double textScale = 1,
  List<Category> categories = const [],
  required List<Book> books,
  bool showTopics = false,
  bool scrollable = false,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: _theme(compact),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: Directionality(textDirection: TextDirection.rtl, child: child!),
      ),
      home: Scaffold(
        body: MyGridView(
          leadingCategoryCount: categories.length,
          scrollable: scrollable,
          items: [
            for (final c in categories)
              CategoryGridItem(category: c, onCategoryClickCallback: () {}),
            for (final b in books)
              BookGridItem(
                book: b,
                showTopics: showTopics,
                onBookClickCallback: () {},
              ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Size _iconBadge(WidgetTester tester) => tester.getSize(
  find
      .ancestor(
        of: find.byType(BookFormatIcon).first,
        matching: find.byType(Container),
      )
      .first,
);

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    await loadGoldenFonts();
    // הגופן של ערכת הנושא בבדיקה (Roboto) הוא גופן הממשק האמיתי.
    final roboto = FontLoader('Roboto')
      ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
    await roboto.load();
  });

  setUp(() {
    final originalFileSystem = FileSystemData.instance;
    final originalVersionsProbe = bookVersionsProbeForTesting;
    FileSystemData.instance = _DeletableFileSystemData();
    bookVersionsProbeForTesting = (_) async => true;
    addTearDown(() {
      FileSystemData.instance = originalFileSystem;
      bookVersionsProbeForTesting = originalVersionsProbe;
    });
  });

  final books = [
    for (var i = 0; i < 12; i++) TextBook(title: 'ספר $i', author: 'מחבר'),
  ];

  testWidgets('רגיל בתצוגה צרה: המידות הקודמות בדיוק', (tester) async {
    await _pump(tester, compact: false, width: 400, books: books);
    final first = tester.getRect(find.byType(BookGridItem).at(0));
    final second = tester.getRect(find.byType(BookGridItem).at(1));
    expect(first.width, closeTo(400 - 2 * 30, 0.5));
    expect(first.height, closeTo(kNarrowGridCardMinHeight, 0.5));
    expect(first.top, closeTo(24, 0.5));
    expect(second.top - first.bottom, closeTo(kLibraryGridSpacing, 0.5));
    expect(_iconBadge(tester), const Size(32, 32));
    expect(tester.takeException(), isNull);
  });

  testWidgets('רגיל בתצוגה רחבה: 4 עמודות ויחס 1.95', (tester) async {
    await _pump(tester, compact: false, width: 1200, books: books);
    final first = tester.getRect(find.byType(BookGridItem).at(0));
    final cell = (1200 - 2 * 30 - 3 * kLibraryGridSpacing) / 4;
    expect(first.width, closeTo(cell, 0.5));
    expect(first.height, closeTo(cell / 1.95, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('מצומצם בתצוגה צרה: כרטיס נמוך, ריווח וריפוד קטנים', (
    tester,
  ) async {
    await _pump(tester, compact: true, width: 360, books: books);
    final first = tester.getRect(find.byType(BookGridItem).at(0));
    final second = tester.getRect(find.byType(BookGridItem).at(1));
    expect(first.width, closeTo(360 - 2 * 16, 0.5));
    expect(first.height, lessThan(kNarrowGridCardMinHeight));
    expect(
      first.height,
      closeTo(
        compactBookCardHeight(tester.element(find.byType(MyGridView))),
        0.5,
      ),
    );
    expect(first.top, closeTo(8, 0.5));
    expect(second.top - first.bottom, closeTo(8, 0.5));
    expect(_iconBadge(tester), const Size(24, 24));
    expect(tester.takeException(), isNull);
  });

  testWidgets('מצומצם בתצוגה רחבה: 6 עמודות וכרטיס נמוך מהרגיל', (
    tester,
  ) async {
    await _pump(tester, compact: true, width: 1200, books: books);
    final first = tester.getRect(find.byType(BookGridItem).at(0));
    final cell = (1200 - 2 * 16 - 5 * 8) / 6;
    expect(first.width, closeTo(cell, 0.5));
    final regularCell = (1200 - 2 * 30 - 3 * kLibraryGridSpacing) / 4;
    expect(first.height, lessThan(regularCell / 1.95));
    expect(tester.takeException(), isNull);
  });

  testWidgets('ריווח הרשת לפי הצפיפות', (tester) async {
    late double regular, compact;
    for (final isCompact in [false, true]) {
      await tester.pumpWidget(
        Theme(
          data: _theme(isCompact),
          child: Builder(
            builder: (context) {
              if (isCompact) {
                compact = libraryGridSpacing(context);
              } else {
                regular = libraryGridSpacing(context);
              }
              return const SizedBox();
            },
          ),
        ),
      );
    }
    expect(regular, kLibraryGridSpacing);
    expect(compact, 8);
  });

  for (final width in [360.0, 1200.0]) {
    for (final textScale in [1.0, 1.3]) {
      testWidgets(
        'מצומצם: כותרת, מחבר ונתיב ארוכים נכנסים בלי גלישה '
        '(רוחב $width, טקסט $textScale)',
        (tester) async {
          final book = TextBook(
            title: _longTitle,
            author: _longAuthor,
            categoryPath: 'תורה, בראשית, פרשנים, ראשונים',
          );
          for (final showTopics in [false, true]) {
            await _pump(
              tester,
              compact: true,
              width: width,
              textScale: textScale,
              books: [book],
              showTopics: showTopics,
            );
            expect(tester.takeException(), isNull);
            final card = tester.getRect(find.byType(BookGridItem));
            final title = tester.getRect(find.text(book.title));
            final author = tester.getRect(find.text(book.author!));
            expect(title.top, greaterThanOrEqualTo(card.top));
            expect(author.top, greaterThan(title.bottom - 0.5));
            expect(author.bottom, lessThanOrEqualTo(card.bottom));
            if (showTopics) {
              final path = tester.getRect(find.text(book.categoryPath!));
              expect(path.top, greaterThanOrEqualTo(author.bottom - 0.5));
              expect(path.bottom, lessThanOrEqualTo(card.bottom));
            }
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }
  }

  testWidgets('מצומצם: שורות התיקיות נמוכות מהספרים גם ברוחב גדול', (
    tester,
  ) async {
    await _pump(
      tester,
      compact: true,
      width: 1200,
      categories: [_category('תנ"ך'), _category('הלכה')],
      books: books.take(3).toList(),
    );
    final folder = tester.getRect(find.byType(CategoryGridItem).first);
    final book = tester.getRect(find.byType(BookGridItem).first);
    expect(folder.height, lessThan(book.height));
    expect(
      folder.height,
      closeTo(
        narrowCategoryCardHeight(tester.element(find.byType(MyGridView))),
        0.5,
      ),
    );
    // הספרים מתחילים בשורה חדשה.
    expect(book.top - folder.bottom, closeTo(8, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('רגיל ברוחב גדול: התיקיות בגובה הספרים, כמו קודם', (
    tester,
  ) async {
    await _pump(
      tester,
      compact: false,
      width: 1200,
      categories: [_category('תנ"ך'), _category('הלכה')],
      books: books.take(3).toList(),
    );
    final folder = tester.getRect(find.byType(CategoryGridItem).first);
    final book = tester.getRect(find.byType(BookGridItem).first);
    expect(folder.height, closeTo(book.height, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrowCategoryCardHeight: מצומצם נמוך מהרגיל', (
    tester,
  ) async {
    late double regular, compact;
    for (final isCompact in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Theme(
            data: _theme(isCompact),
            child: Builder(
              builder: (context) {
                final h = narrowCategoryCardHeight(context);
                if (isCompact) {
                  compact = h;
                } else {
                  regular = h;
                }
                return const SizedBox();
              },
            ),
          ),
        ),
      );
    }
    expect(regular, greaterThanOrEqualTo(kNarrowCategoryCardHeight));
    expect(compact, lessThan(regular));
  });

  // אזור הספרייה בחלון 1024×600: רוחב בלי סרגל הניווט (74, במצומצם 52),
  // גובה בלי שורת הכותרת והסרגל העליון (40+56, במצומצם 32+44).
  testWidgets('בחלון 1024×600 מוצגים יותר כרטיסים במצומצם', (tester) async {
    final many = [
      for (var i = 0; i < 60; i++) TextBook(title: 'ספר $i', author: 'מחבר'),
    ];
    Future<int> visibleCards({
      required bool compact,
      required double width,
      required double height,
    }) async {
      await _pump(
        tester,
        compact: compact,
        width: width,
        height: height,
        books: many,
        scrollable: true,
      );
      final viewport = Offset.zero & Size(width, height);
      var count = 0;
      for (final element in find.byType(BookGridItem).evaluate()) {
        final box = element.renderObject! as RenderBox;
        final rect = box.localToGlobal(Offset.zero) & box.size;
        if (viewport.intersect(rect) == rect) count++;
      }
      return count;
    }

    final regular = await visibleCards(
      compact: false,
      width: 1024 - 74,
      height: 600 - 40 - 56,
    );
    final compactSameArea = await visibleCards(
      compact: true,
      width: 1024 - 74,
      height: 600 - 40 - 56,
    );
    final compact = await visibleCards(
      compact: true,
      width: 1024 - 52,
      height: 600 - 32 - 44,
    );
    debugPrint(
      '1024x600: regular $regular, compact $compactSameArea '
      '(same area), compact $compact (compact chrome)',
    );
    expect(compactSameArea, greaterThan(regular * 1.5));
    expect(compact, greaterThanOrEqualTo(compactSameArea));
  });
}
