import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_grid_size.dart';
import 'package:otzaria/library/view/grid_items.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/utils/book_versions_action.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';

import '../../support/golden_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';

class _ReadOnlyFileSystemData extends FileSystemData {
  @override
  Future<bool> canDeleteUserBookFromLibrary({
    required String title,
    int? categoryId,
    String fileType = 'txt',
    required BookSource source,
  }) async => false;
}

Future<void> _pumpGrid(
  WidgetTester tester, {
  required double width,
  required Book book,
  LibraryGridSize size = LibraryGridSize.large,
  double scale = 1.3,
  Brightness brightness = Brightness.light,
  AppThemeVariant variant = AppThemeVariant.standard,
  bool showTopics = false,
  List<(String, VoidCallback)> authorLinks = const [],
  List<(String, VoidCallback)> pathLinks = const [],
  VoidCallback? onBookTap,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemeData.light(
        AppThemeData.createColorScheme(
          AppSeedColors.defaultLight,
          brightness,
        ),
        compactMenuMode: false,
        variant: variant,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
        ),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: LibraryGridSizeScope(size: size, child: child!),
        ),
      ),
      home: Scaffold(
        body: MyGridView(
          leadingCategoryCount: 1,
          items: [
            CategoryGridItem(
              category: Category(
                title: 'ספרים חיצונים',
                description: '',
                shortDescription: '',
                order: 0,
                subCategories: [],
                books: [],
                parent: null,
              ),
              onCategoryClickCallback: () {},
            ),
            BookGridItem(
              book: book,
              showTopics: showTopics,
              authorLinks: authorLinks,
              pathLinks: pathLinks,
              onBookClickCallback: onBookTap ?? () {},
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await loadGoldenFonts();
  });
  setUp(() {
    final originalFileSystem = FileSystemData.instance;
    final originalVersionsProbe = bookVersionsProbeForTesting;
    FileSystemData.instance = _ReadOnlyFileSystemData();
    bookVersionsProbeForTesting = (_) async => false;
    addTearDown(() {
      FileSystemData.instance = originalFileSystem;
      bookVersionsProbeForTesting = originalVersionsProbe;
    });
  });

  testWidgets('ארבעה גדלים ברשת, ופרטי הספר בריחוף במצב שורה אחת', (
    tester,
  ) async {
    final book = TextBook(
      title: 'שאלות ותשובות בענייני תפילה וברכות ומנהגי קהילות ישראל',
      author: 'מחבר הספר',
      categoryPath: 'הלכה, תפילה',
    );
    final heights = <double>[];
    final columns = <int>[];
    for (final size in LibraryGridSize.values) {
      var opened = false;
      await _pumpGrid(
        tester,
        width: 1280,
        book: book,
        size: size,
        scale: 1,
        showTopics: true,
        onBookTap: () => opened = true,
      );
      final card = find.byType(BookGridItem);
      heights.add(tester.getSize(card).height);
      columns.add(
        tester.widget<LibraryGridKeyNavigator>(
          find.byType(LibraryGridKeyNavigator),
        ).crossAxisCount,
      );
      if (size == LibraryGridSize.small) {
        expect(tester.widget<Text>(find.text(book.title)).maxLines, 1);
        expect(tester.widget<Text>(find.text('ספרים חיצונים')).maxLines, 1);
        expect(find.text(book.author!), findsNothing);
        expect(
          find.byTooltip([book.title, book.author, book.categoryPath].join('\n')),
          findsOneWidget,
        );
        await tester.tap(find.text(book.title));
        expect(opened, isTrue);
      } else {
        expect(find.text(book.author!), findsOneWidget);
        expect(find.text(book.categoryPath!), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }
    expect(columns, [6, 6, 5, 3]);
    for (var i = 1; i < heights.length; i++) {
      expect(heights[i], greaterThan(heights[i - 1]));
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('הגדלים החדשים בחלון צר, בכתב מוגדל ועם כפתור גרסאות', (
    tester,
  ) async {
    bookVersionsProbeForTesting = (_) async => true;
    for (final size in [
      LibraryGridSize.small,
      LibraryGridSize.medium,
      LibraryGridSize.extraLarge,
    ]) {
      for (final width in [320.0, 360.0, 1200.0]) {
        await _pumpGrid(
          tester,
          width: width,
          size: size,
          scale: width == 320 ? 2 : 1.3,
          brightness: width == 360 ? Brightness.dark : Brightness.light,
          variant: width == 1200
              ? AppThemeVariant.white
              : AppThemeVariant.standard,
          book: TextBook(
            title: List.filled(8, 'אורח חיים').join(' '),
            author: List.filled(6, 'רבי יוסף קארו').join(' '),
            categoryPath: 'הלכה, שולחן ערוך, אורח חיים, הלכות תפילה',
          ),
          showTopics: true,
        );
        expect(find.byTooltip('אפשרויות נוספות'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final width in [360.0, 1200.0]) {
    testWidgets('כותרת ספר יחידה ממורכזת כמו תיקייה, ברוחב $width', (
      tester,
    ) async {
      final book = TextBook(title: 'מגילת תענית');
      var opened = false;
      await _pumpGrid(
        tester,
        width: width,
        book: book,
        onBookTap: () => opened = true,
      );
      for (final (card, title) in [
        (find.byType(CategoryGridItem), 'ספרים חיצונים'),
        (find.byType(BookGridItem), book.title),
      ]) {
        expect(
          tester.getCenter(find.text(title)).dy,
          closeTo(tester.getCenter(card).dy, 0.5),
          reason: title,
        );
      }
      await tester.tap(find.text(book.title));
      expect(opened, isTrue);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('כותרת ומחבר ארוכים נשארים קבוצה ממורכזת ברוחב $width', (
      tester,
    ) async {
      final book = TextBook(
        title: 'שאלות ותשובות בענייני תפילה וברכות ומנהגי קהילות ישראל',
        author: 'מאת הרב המחבר פירושים והערות לספרי הראשונים והאחרונים',
      );
      await _pumpGrid(tester, width: width, book: book);
      final card = tester.getRect(find.byType(BookGridItem));
      final title = tester.getRect(find.text(book.title));
      final author = tester.getRect(find.text(book.author!));
      final text = title.expandToInclude(author);
      expect(author.top, greaterThan(title.bottom));
      expect(text.top, greaterThanOrEqualTo(card.top));
      expect(text.bottom, lessThanOrEqualTo(card.bottom));
      expect(text.center.dy, closeTo(card.center.dy, 0.5));
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('תוצאת חיפוש שומרת כותרת למעלה ונתיב למטה ברוחב $width', (
      tester,
    ) async {
      final book = TextBook(
        title: 'תוצאת חיפוש',
        author: 'מחבר הספר',
        topics: 'נושא שאינו נתיב',
        categoryPath: 'תורה, בראשית',
      );
      await _pumpGrid(tester, width: width, book: book, showTopics: true);
      final card = tester.getRect(find.byType(BookGridItem));
      final title = tester.getRect(find.text(book.title));
      final author = tester.getRect(find.text(book.author!));
      final path = tester.getRect(find.text(book.categoryPath!));
      expect(title.top - card.top, closeTo(10, 0.5));
      expect(card.bottom - path.bottom, closeTo(10, 0.5));
      expect(author.top, greaterThan(title.bottom));
      expect(path.top, greaterThan(author.bottom));
      expect(find.text(book.topics), findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('מחברים בכרטיס צר מקבלים שתי שורות ושם מלא בריחוף', (
    tester,
  ) async {
    final long = List.filled(12, 'רבי יוסף קארו').join(' ');
    const short = 'רבי יואל';
    await _pumpGrid(
      tester,
      width: 360,
      book: TextBook(title: 'ספר', author: '$long, $short'),
      authorLinks: [(long, () {}), (short, () {})],
    );

    final first = find.text(long);
    final second = find.text(short);
    final firstRect = tester.getRect(first);
    final secondRect = tester.getRect(second);
    final card = tester.getRect(find.byType(BookGridItem));
    final paragraph = tester.renderObject<RenderParagraph>(first);
    expect(paragraph.didExceedMaxLines, isTrue);
    expect(secondRect.top, closeTo(firstRect.bottom, 0.5));
    expect(secondRect.bottom, lessThan(card.bottom));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: firstRect.center);
    await tester.pumpAndSettle();
    expect(find.text(long), findsNWidgets(2));
    await mouse.removePointer();
    expect(tester.takeException(), isNull);
  });

  testWidgets('נתיב בכרטיס תוצאה מנצל שלוש שורות בתוך הכרטיס', (
    tester,
  ) async {
    final long = List.filled(12, 'הלכות תפילה').join(' ');
    const short = 'ברכות';
    await _pumpGrid(
      tester,
      width: 1200,
      book: TextBook(title: 'ספר', categoryPath: '$long, $short'),
      showTopics: true,
      pathLinks: [(long, () {}), (short, () {})],
    );

    final first = tester.getRect(find.text(long));
    final second = tester.getRect(find.text(short));
    final card = tester.getRect(find.byType(BookGridItem));
    final paragraph = tester.renderObject<RenderParagraph>(find.text(long));
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: long.length),
      boxHeightStyle: ui.BoxHeightStyle.max,
    );
    expect(boxes.map((box) => box.top).toSet(), hasLength(2));
    expect(second.top, closeTo(first.bottom, 0.5));
    expect(card.bottom - second.bottom, closeTo(10, 0.5));
    // issue #7312: מקטע חתוך מציג בריחוף את כל הנתיב.
    expect(find.byTooltip('$long › $short'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
