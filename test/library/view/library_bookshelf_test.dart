import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/grid_items.dart';
import 'package:otzaria/library/view/widgets/book_spine_content.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/utils/book_versions_action.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _FileSystem extends FileSystemData {
  bool canDelete = false;

  @override
  Future<bool> canDeleteUserBookFromLibrary({
    required String title,
    int? categoryId,
    String fileType = 'txt',
    required BookSource source,
  }) async => canDelete;
}

Category _category(int index) => Category(
  title: 'תיקייה $index',
  description: '',
  shortDescription: '',
  order: index,
  subCategories: [],
  books: [],
  parent: null,
);

PdfBook _book(int index) => PdfBook(
  title: 'ספר $index עם כותרת ארוכה לבדיקת שדרת הספר',
  author: 'מחבר $index',
  categoryPath: 'מדף ראשי / מדף משנה / נושא ארוך',
  path: '/books/book-$index.pdf',
  source: index == 0 ? BookSource.user : BookSource.official,
);

ThemeData _theme(String name) {
  final dark = name == 'dark';
  final seed = name == 'white'
      ? AppSeedColors.white
      : AppSeedColors.defaultLight;
  final scheme = AppThemeData.createColorScheme(
    seed,
    dark ? Brightness.dark : Brightness.light,
  );
  return dark
      ? AppThemeData.dark(scheme, compactMenuMode: false)
      : AppThemeData.light(
          scheme,
          compactMenuMode: false,
          variant: AppThemeVariant.ofSeed(seed),
        );
}

Future<void> _pumpGrid(
  WidgetTester tester, {
  double width = 600,
  double scale = 1,
  String theme = 'light',
  TextDirection direction = TextDirection.rtl,
  int categories = 3,
  int books = 5,
  List<FocusNode>? nodes,
  ValueNotifier<bool>? presentation,
  ScrollController? controller,
  ValueChanged<int>? onBook,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(() async {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      tester.view.reset();
    }
  });

  Widget buildGrid(bool bookshelf) => MyGridView.builder(
    bookshelf: bookshelf,
    leadingCategoryCount: categories,
    scrollable: true,
    controller: controller,
    itemCount: categories + books,
    itemBuilder: (context, index) => index < categories
        ? CategoryGridItem(
            key: ValueKey('category-$index'),
            category: _category(index),
            onCategoryClickCallback: () {},
            focusNode: nodes?[index],
          )
        : BookGridItem(
            key: ValueKey('book-${index - categories}'),
            book: _book(index - categories),
            bookshelf: bookshelf,
            showTopics: true,
            isSelected: index == categories,
            isChecked: index == categories,
            focusNode: nodes?[index],
            onBookClickCallback: () => onBook?.call(index - categories),
          ),
  );

  await tester.pumpWidget(
    MaterialApp(
      theme: _theme(theme),
      home: MediaQuery(
        data: MediaQueryData(
          size: Size(width, 900),
          textScaler: TextScaler.linear(scale),
        ),
        child: Directionality(
          textDirection: direction,
          child: Material(
            child: presentation == null
                ? buildGrid(true)
                : ValueListenableBuilder<bool>(
                    valueListenable: presentation,
                    builder: (_, value, _) => buildGrid(value),
                  ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  late FileSystemData originalFileSystem;
  late _FileSystem fileSystem;
  final originalProbe = bookVersionsProbeForTesting;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    originalFileSystem = FileSystemData.instance;
    FileSystemData.instance = fileSystem = _FileSystem();
    bookVersionsProbeForTesting = (_) async => false;
  });

  tearDown(() {
    FileSystemData.instance = originalFileSystem;
    bookVersionsProbeForTesting = originalProbe;
  });

  for (final width in [360.0, 1440.0]) {
    for (final scale in [1.0, 1.3]) {
      for (final theme in ['light', 'dark', 'white']) {
        testWidgets(
          'spines fit $width / $scale / $theme with readable metadata',
          (
            tester,
          ) async {
            await _pumpGrid(
              tester,
              width: width,
              scale: scale,
              theme: theme,
              categories: 1,
              books: 2,
            );
            expect(tester.takeException(), isNull);
            expect(find.byType(BookSpineContent), findsNWidgets(2));
            final spine = tester.getRect(find.byKey(const ValueKey('book-0')));
            expect(spine.height, greaterThan(spine.width));
            final title = tester.getRect(find.text(_book(0).title));
            final author = tester.getRect(find.text('מחבר 0'));
            expect(spine.contains(title.topLeft), isTrue);
            expect(spine.contains(title.bottomRight), isTrue);
            expect(spine.contains(author.center), isTrue);
            expect(find.byTooltip('ספר אישי'), findsOneWidget);
            expect(
              find.descendant(
                of: find.byKey(const ValueKey('category-0')),
                matching: find.byType(RotatedBox),
              ),
              findsNothing,
            );
            final rotation = tester.widget<RotatedBox>(
              find.descendant(
                of: find.byKey(const ValueKey('book-0')),
                matching: find.byType(RotatedBox),
              ),
            );
            expect(rotation.quarterTurns, 3);
          },
        );
      }
    }
  }

  for (final direction in [TextDirection.rtl, TextDirection.ltr]) {
    testWidgets('mode change preserves focus and band navigation: $direction', (
      tester,
    ) async {
      final nodes = List.generate(8, (_) => FocusNode());
      final presentation = ValueNotifier(false);
      addTearDown(() {
        presentation.dispose();
        for (final node in nodes) {
          node.dispose();
        }
      });
      var opened = -1;
      await _pumpGrid(
        tester,
        nodes: nodes,
        presentation: presentation,
        direction: direction,
        onBook: (index) => opened = index,
      );
      nodes[2].requestFocus();
      await tester.pump();
      expect(nodes[2].hasPrimaryFocus, isTrue);
      expect(find.byType(BookSpineContent), findsNothing);

      presentation.value = true;
      await tester.pumpAndSettle();
      expect(nodes[2].hasPrimaryFocus, isTrue);
      expect(find.byType(BookSpineContent), findsNWidgets(5));
      // 600px: two wide category columns, then five narrow book columns.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(nodes[4].hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(opened, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(nodes[2].hasPrimaryFocus, isTrue);

      presentation.value = false;
      await tester.pumpAndSettle();
      expect(nodes[2].hasPrimaryFocus, isTrue);
      expect(find.byType(BookSpineContent), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'spine actions stay outside rotation at the screen edge: $direction',
      (
        tester,
      ) async {
        fileSystem.canDelete = true;
        var opened = 0;
        await _pumpGrid(
          tester,
          width: 360,
          categories: 0,
          books: 1,
          direction: direction,
          onBook: (_) => opened++,
        );
        await tester.tap(find.byTooltip('אפשרויות נוספות'));
        await tester.pumpAndSettle();
        final item = find.text('מחק מהספרייה');
        expect(item, findsOneWidget);
        final rect = tester.getRect(item);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(360));
        expect(opened, 0);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(item, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('focused spine is kept alive and revealed after scrolling away', (
    tester,
  ) async {
    final nodes = List.generate(150, (_) => FocusNode());
    final controller = ScrollController();
    addTearDown(() {
      controller.dispose();
      for (final node in nodes) {
        node.dispose();
      }
    });
    await _pumpGrid(
      tester,
      categories: 0,
      books: nodes.length,
      nodes: nodes,
      controller: controller,
    );
    nodes[0].requestFocus();
    await tester.pump();
    expect(find.byType(BookSpineContent).evaluate().length, lessThan(150));

    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(nodes[0].hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(nodes[1].hasPrimaryFocus, isTrue);
    expect(controller.offset, lessThan(100));
    expect(find.byKey(const ValueKey('book-1')).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
