// רשת הספרייה כשהצפיפות או הרוחב משתנים תוך כדי שימוש, ובתנאי קצה: שמות
// ארוכים ומנוקדים, הגדלת טקסט 1.3 ו-2.0, חלוניות צרות, RTL ו-LTR.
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
import 'package:otzaria/widgets/layout/app_card.dart';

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

ThemeData _theme(bool compact) => AppThemeData.light(
  AppThemeData.createColorScheme(AppSeedColors.defaultLight, Brightness.light),
  compactMenuMode: compact,
);

Category _category(String title) => Category(
  title: title,
  description: 'תיאור',
  shortDescription: 'תיאור קצר',
  order: 0,
  subCategories: [],
  books: [],
  parent: null,
);

const _oneLine = 'תניא';
const _twoLines = 'שולחן ערוך אורח חיים עם פירושים';
const _threeLines =
    'שאלות ותשובות בענייני תפילה וברכות ומנהגי קהילות ישראל בארץ ובתפוצות';
const _nikud = 'שֻׁלְחָן עָרוּךְ אֹרַח חַיִּים עִם פֵּרוּשֵׁי הָרִאשׁוֹנִים';
const _author = 'מאת הרב המחבר פירושים והערות לספרי הראשונים והאחרונים';

void main() {
  late ScrollController scroll;
  late List<FocusNode> nodes;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    await loadGoldenFonts();
    final roboto = FontLoader('Roboto')
      ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
    await roboto.load();
  });

  setUp(() {
    scroll = ScrollController();
    nodes = [];
    final originalFileSystem = FileSystemData.instance;
    final originalVersionsProbe = bookVersionsProbeForTesting;
    FileSystemData.instance = _DeletableFileSystemData();
    bookVersionsProbeForTesting = (_) async => true;
    addTearDown(() {
      FileSystemData.instance = originalFileSystem;
      bookVersionsProbeForTesting = originalVersionsProbe;
    });
  });

  tearDown(() {
    scroll.dispose();
    for (final node in nodes) {
      node.dispose();
    }
  });

  Future<void> pump(
    WidgetTester tester, {
    required bool compact,
    required double width,
    double height = 700,
    double textScale = 1,
    TextDirection direction = TextDirection.rtl,
    List<Category> categories = const [],
    required List<Book> books,
    bool showTopics = false,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final total = categories.length + books.length;
    while (nodes.length < total) {
      nodes.add(FocusNode(debugLabel: 'card${nodes.length}'));
    }
    await tester.pumpWidget(
      MaterialApp(
        themeAnimationDuration: Duration.zero,
        theme: _theme(compact),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(textDirection: direction, child: child!),
        ),
        home: Scaffold(
          body: MyGridView(
            leadingCategoryCount: categories.length,
            controller: scroll,
            scrollable: true,
            items: [
              for (final (i, c) in categories.indexed)
                CategoryGridItem(
                  category: c,
                  focusNode: nodes[i],
                  onCategoryClickCallback: () {},
                ),
              for (final (i, b) in books.indexed)
                BookGridItem(
                  book: b,
                  showTopics: showTopics,
                  focusNode: nodes[categories.length + i],
                  onBookClickCallback: () {},
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  int focused() => nodes.indexWhere((n) => n.hasPrimaryFocus);

  Rect cardRect(WidgetTester tester, int index) => nodes[index].rect;

  final many = [
    for (var i = 0; i < 80; i++) TextBook(title: 'ספר $i', author: 'מחבר'),
  ];

  group('החלפה בזמן שימוש', () {
    for (final direction in TextDirection.values) {
      testWidgets('הפוקוס נשאר על הכרטיס, והחצים לפי הפריסה החדשה '
          '(${direction.name})', (tester) async {
        await pump(
          tester,
          compact: false,
          width: 1000,
          books: many,
          direction: direction,
        );
        nodes[1].requestFocus();
        await tester.pump();

        // 1000: ארבע עמודות ברגיל, חמש במצומצם.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(focused(), 5);

        await pump(
          tester,
          compact: true,
          width: 1000,
          books: many,
          direction: direction,
        );
        expect(focused(), 5, reason: 'הפוקוס אבד בהחלפת הצפיפות');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(focused(), 10);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(focused(), 5);

        // הצרת החלונית לשתי עמודות (תצוגה מקדימה שנפתחה).
        await pump(
          tester,
          compact: true,
          width: 520,
          books: many,
          direction: direction,
        );
        expect(focused(), 5);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(focused(), 7);
      });
    }

    testWidgets('כרטיס ממוקד מחוץ לתצוגה: חץ חוזר אליו גם אחרי החלפה', (
      tester,
    ) async {
      await pump(tester, compact: false, width: 1000, books: many);
      nodes[2].requestFocus();
      await tester.pump();
      scroll.jumpTo(1500);
      await tester.pumpAndSettle();
      await pump(tester, compact: true, width: 1000, books: many);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(focused(), 7);
      final rect = cardRect(tester, 7);
      expect(rect.top, greaterThanOrEqualTo(-0.5));
      expect(rect.bottom, lessThanOrEqualTo(700.5));
    });

    testWidgets('הצפיפות מתחלפת: הפריט העליון שנראה נשאר בתצוגה', (
      tester,
    ) async {
      await pump(tester, compact: false, width: 1000, books: many);
      scroll.jumpTo(900);
      await tester.pumpAndSettle();
      int topVisible() {
        var best = -1;
        var top = double.infinity;
        for (final e in find.byType(BookGridItem).evaluate()) {
          final r = tester.getRect(find.byWidget(e.widget));
          if (r.top >= 0 && r.top < top) {
            top = r.top;
            best = many.indexOf((e.widget as BookGridItem).book as TextBook);
          }
        }
        return best;
      }

      final before = topVisible();
      await pump(tester, compact: true, width: 1000, books: many);
      final visible = [
        for (final e in find.byType(BookGridItem).evaluate())
          if (tester.getRect(find.byWidget(e.widget)) case final r
              when r.bottom > 0 && r.top < 700)
            many.indexOf((e.widget as BookGridItem).book as TextBook),
      ];
      expect(visible, contains(before));
    });

    /// הספר הראשון בשורה העליונה שנראית, גם חלקית.
    int topRow(WidgetTester tester) => [
      for (final e in find.byType(BookGridItem).evaluate())
        if (tester.getRect(find.byWidget(e.widget)).bottom > 0)
          many.indexOf((e.widget as BookGridItem).book as TextBook),
    ].reduce((a, b) => a < b ? a : b);

    testWidgets('שינוי מספר העמודות ברגיל: השורה העליונה נשארת, גם הלוך ושוב', (
      tester,
    ) async {
      await pump(tester, compact: false, width: 1000, books: many);
      scroll.jumpTo(900);
      await tester.pumpAndSettle();
      final before = topRow(tester);
      expect(before, greaterThan(0));
      for (var i = 0; i < 4; i++) {
        // שלוש עמודות, ובחזרה לארבע.
        await pump(tester, compact: false, width: 760, books: many);
        expect(topRow(tester), inInclusiveRange(before - 2, before));
        await pump(tester, compact: false, width: 1000, books: many);
        expect(topRow(tester), before);
      }
    });

    testWidgets('שינוי רוחב בלי שינוי בעמודות לא מזיז את הגלילה', (
      tester,
    ) async {
      await pump(tester, compact: false, width: 1000, books: many);
      scroll.jumpTo(900);
      await tester.pumpAndSettle();
      await pump(tester, compact: false, width: 1040, books: many);
      expect(scroll.offset, 900);
    });

    testWidgets('תיקיות וספרים: המקום נשמר גם כשפס התיקיות מתכווץ', (
      tester,
    ) async {
      final folders = [for (var i = 0; i < 10; i++) _category('תיקייה $i')];
      await pump(
        tester,
        compact: false,
        width: 1000,
        categories: folders,
        books: many,
      );
      scroll.jumpTo(1200);
      await tester.pumpAndSettle();
      final before = topRow(tester);
      await pump(
        tester,
        compact: true,
        width: 1000,
        categories: folders,
        books: many,
      );
      expect(topRow(tester), inInclusiveRange(before - 4, before));
    });

    testWidgets('בראש הרשת נשארים בראש', (tester) async {
      await pump(tester, compact: false, width: 1000, books: many);
      await pump(tester, compact: true, width: 1000, books: many);
      expect(scroll.offset, 0);
    });
  });

  group('גובה כרטיס', () {
    testWidgets('שורה, שתיים ושלוש שורות: אותו גובה, בלי גלישה', (
      tester,
    ) async {
      final books = [
        for (final title in [_oneLine, _twoLines, _threeLines, _nikud])
          TextBook(title: title, author: _author, categoryPath: 'הלכה, שו"ת'),
      ];
      for (final showTopics in [false, true]) {
        await pump(
          tester,
          compact: true,
          width: 360,
          books: books,
          showTopics: showTopics,
        );
        expect(tester.takeException(), isNull);
        final heights = {
          for (var i = 0; i < books.length; i++)
            cardRect(tester, i).height.roundToDouble(),
        };
        expect(heights, hasLength(1));
      }
    });
  });

  // רוחבי החלונית של הספרייה כשהתצוגה המקדימה פתוחה, וטלפונים צרים.
  for (final width in [320.0, 360.0, 440.0, 520.0, 600.0, 972.0]) {
    for (final textScale in [1.0, 1.3, 2.0]) {
      for (final direction in TextDirection.values) {
        testWidgets(
          'מצומצם $width, טקסט $textScale, ${direction.name}: בלי גלישה '
          'ובלי טקסט חתוך',
          (tester) async {
            final books = [
              for (final title in [_oneLine, _twoLines, _threeLines, _nikud])
                TextBook(
                  title: title,
                  author: _author,
                  categoryPath: 'תורה, בראשית, פרשנים, ראשונים',
                ),
            ];
            for (final showTopics in [false, true]) {
              await pump(
                tester,
                compact: true,
                width: width,
                height: 1600,
                textScale: textScale,
                direction: direction,
                categories: [
                  _category(_oneLine),
                  _category(_threeLines),
                  _category(_nikud),
                ],
                books: books,
                showTopics: showTopics,
              );
              expect(tester.takeException(), isNull);
              // כל טקסט בתוך הכרטיס שלו.
              for (final type in [BookGridItem, CategoryGridItem]) {
                for (final e in find.byType(type).evaluate()) {
                  final item = find.byWidget(e.widget);
                  final card = tester.getRect(
                    find
                        .descendant(of: item, matching: find.byType(AppCard))
                        .first,
                  );
                  for (final t
                      in find
                          .descendant(of: item, matching: find.byType(RichText))
                          .evaluate()) {
                    final box = t.renderObject! as RenderBox;
                    final rect = box.localToGlobal(Offset.zero) & box.size;
                    expect(rect.top, greaterThanOrEqualTo(card.top - 0.5));
                    expect(rect.bottom, lessThanOrEqualTo(card.bottom + 0.5));
                  }
                }
              }
            }
          },
        );
      }
    }
  }
}
