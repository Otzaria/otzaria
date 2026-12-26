import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/view/pdf_outlines_screen.dart';
import 'package:otzaria/pdf_book/view/pdf_thumbnails_screen.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/view/search_navigation_tree.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/search_results.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';
import 'package:otzaria/text_book/view/toc_navigator_screen.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/lists/commentators_selection_panel.dart';
import 'package:otzaria/widgets/lists/items_list_view.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';
import 'density_harness.dart';

/// החלפת צפיפות תוך כדי שימוש (גם "אוטומטי" בשינוי גודל חלון): המצב, הפוקוס,
/// טקסט החיפוש, הבחירה והמקום ברשימה נשמרים.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  /// גולל כבר קרה; מחליף הלוך וחזור ובודק שהפריט העליון הנראה נשאר (עד
  /// [tolerance] שורות: ברשימה בלי עוגן נכנסות שורות מתוך האזור שמעליה).
  Future<void> expectPositionKept(
    WidgetTester tester,
    DensityHost host,
    Type panel,
    int? Function(String text) indexOf, {
    int tolerance = 1,
  }) async {
    int first() => indexOf(
      firstVisibleText(
        tester,
        find.byType(panel),
        (text) => indexOf(text) != null,
      )!,
    )!;
    final state = tester.state(find.byType(panel));
    final before = first();
    expect(before, greaterThan(10), reason: 'הבדיקה צריכה להתחיל אחרי גלילה');
    await host.switchTo(compact: true);
    expect(first(), closeTo(before, tolerance));
    await host.switchTo(compact: false);
    expect(first(), closeTo(before, tolerance));
    expect(identical(tester.state(find.byType(panel)), state), isTrue);
  }

  int? Function(String) numbered(String prefix) =>
      (text) => text.startsWith(prefix)
      ? int.tryParse(text.substring(prefix.length))
      : null;

  testWidgets('תמונות PDF: העמוד הנוכחי נשאר גלוי', (tester) async {
    final host = DensityHost(tester, size: const Size(250, 700));
    final ref = await loadFakePdf(tester, 200);
    await host.pump(
      ThumbnailsView(documentRef: ref, controller: FakePdfPageController(90)),
    );
    final area = tester.getRect(find.byType(ThumbnailsView));
    for (final compact in [true, false, true]) {
      await host.switchTo(compact: compact);
      final page = tester.getRect(find.text('90'));
      expect(page.top, greaterThan(area.top));
      expect(page.bottom, lessThan(area.bottom));
    }
  });

  testWidgets('תמונות PDF: שינוי בחלונית סגורה, והפתיחה בעמוד הנוכחי', (
    tester,
  ) async {
    final host = DensityHost(tester, size: const Size(250, 700));
    final ref = await loadFakePdf(tester, 200);
    final controller = FakePdfPageController(90);
    final open = ValueNotifier(true);
    addTearDown(open.dispose);
    await host.pump(
      ValueListenableBuilder<bool>(
        valueListenable: open,
        builder: (context, isOpen, _) => ThumbnailsView(
          documentRef: ref,
          controller: controller,
          isPaneOpen: isOpen,
        ),
      ),
    );
    open.value = false;
    await tester.pumpAndSettle();
    await host.switchTo(compact: true);
    open.value = true;
    await tester.pumpAndSettle();
    expect(find.text('90').hitTestable(), findsOneWidget);
  });

  testWidgets('תוכן עניינים של PDF: השורה העליונה נשארת', (tester) async {
    final host = DensityHost(tester, size: const Size(300, 600));
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    PdfOutlineNode node(
      String title,
      int page,
      List<PdfOutlineNode> children,
    ) => PdfOutlineNode(
      title: title,
      dest: PdfDest(page, PdfDestCommand.fit, null),
      children: children,
    );
    await host.pump(
      OutlineView(
        outline: [
          node('חלק', 1, [
            for (var i = 0; i < 800; i++) node('סימן $i', i + 1, const []),
          ]),
        ],
        controller: FakePdfPageController(5),
        focusNode: focusNode,
        isPaneOpen: true,
      ),
    );
    // המשתמש גלל הרחק מהעמוד הנוכחי.
    verticalPosition(tester, OutlineView).jumpTo(20000);
    await tester.pumpAndSettle();
    await expectPositionKept(tester, host, OutlineView, numbered('סימן '));
  });

  testWidgets('תוכן עניינים של ספר טקסט: השורה העליונה נשארת', (tester) async {
    final bloc = StubTextBookBloc(
      _loadedState([
        for (var i = 0; i < 400; i++)
          TocEntry(text: 'siman $i', index: i, level: 1),
      ]),
    );
    final focusNode = FocusNode();
    addTearDown(bloc.close);
    addTearDown(focusNode.dispose);
    final host = DensityHost(tester, size: const Size(340, 700));
    await host.pump(
      BlocProvider<TextBookBloc>.value(
        value: bloc,
        child: TocViewer(
          lines: LineScrollController(),
          closeLeftPaneCallback: () {},
          focusNode: focusNode,
        ),
      ),
    );
    await tester.drag(find.byType(NavTreeTile).at(3), const Offset(0, -4000));
    await tester.pumpAndSettle();
    await expectPositionKept(tester, host, TocViewer, numbered('siman '));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final query in ['', 'ספר']) {
    testWidgets('עץ תוצאות החיפוש (סינון: "$query"): השורה העליונה נשארת', (
      tester,
    ) async {
      final folder = Category(
        title: 'תיקייה',
        description: '',
        shortDescription: '',
        order: 1,
        subCategories: const [],
        parent: null,
        books: [
          for (var i = 0; i < 1000; i++)
            TextBook(id: i + 1, title: 'ספר $i', order: i),
        ],
      );
      final library = Library(categories: [folder]);
      folder.parent = library;
      final facet = FacetHelper.categoryFacet(folder);
      final host = DensityHost(tester, size: const Size(300, 600));
      await host.pump(
        SearchNavigationTree(
          library: library,
          facetCounts: {
            library.path: 1000,
            facet: 1000,
            for (final book in folder.books) ...{
              FacetHelper.buildBookFacet(facet, book): 1,
              FacetHelper.buildBookFacet(
                FacetHelper.resolveCategoryPath(book),
                book,
              ): 1,
            },
          },
          selectedFacets: const [],
          expansion: {folder.path: true},
          filterQuery: query,
          isLoading: false,
          hasResults: true,
          onSetFacet: (_) {},
          onToggleFacet: (_) {},
          onToggleExpand: (_, _) {},
          onClearAll: () {},
        ),
      );
      verticalPosition(tester, SearchNavigationTree).jumpTo(20000);
      await tester.pumpAndSettle();
      int first() => numbered('ספר ')(
        firstVisibleText(
          tester,
          find.byType(SearchNavigationTree),
          (text) => numbered('ספר ')(text) != null,
        )!,
      )!;
      final before = first();
      await host.switchTo(compact: true);
      expect(first(), closeTo(before, 1));
    });
  }

  testWidgets('בחירת מפרשים: המקום והבחירה נשארים', (tester) async {
    final host = DensityHost(tester, size: const Size(340, 700));
    await host.pump(
      CommentatorsSelectionPanel(
        groups: [
          CommentatorGroup(
            title: 'ראשונים',
            commentators: [for (var i = 0; i < 80; i++) 'מפרש $i'],
          ),
        ],
        selectedCommentators: const ['מפרש 30'],
        onSelectionChanged: (_) {},
        bookTitle: 'בראשית',
      ),
    );
    verticalPosition(tester, CommentatorsSelectionPanel).jumpTo(1500);
    await tester.pumpAndSettle();
    await expectPositionKept(
      tester,
      host,
      CommentatorsSelectionPanel,
      numbered('מפרש '),
      tolerance: 2,
    );
    expect(
      tester
          .widget<NavTreeTile>(find.widgetWithText(NavTreeTile, 'מפרש 30'))
          .isSelected,
      isTrue,
    );
  });

  testWidgets('חיפוש בספר: המונח, הפוקוס, התוצאה הנבחרת והמקום נשארים', (
    tester,
  ) async {
    final textBloc = StubTextBookBloc(_loadedState(const []));
    final settings = StubSettingsBloc(SettingsState.initial());
    final focusNode = FocusNode();
    addTearDown(textBloc.close);
    addTearDown(settings.close);
    addTearDown(focusNode.dispose);
    addTearDown(resetSectionSearchWorkerForTesting);
    final host = DensityHost(tester, size: const Size(340, 700));
    await host.pump(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBloc),
          BlocProvider<SettingsBloc>.value(value: settings),
        ],
        child: TextBookSearchView(
          contentLoader: () async => List.filled(100, 'אור'),
          lines: LineScrollController(),
          focusNode: focusNode,
          closeLeftPaneCallback: () {},
          initialQuery: 'אור',
          simpleSearchRunner: (content, query) async => [
            for (var i = 0; i < 100; i++)
              TextSearchResult(
                snippet: 'שורה $i אור',
                index: i,
                query: query,
                address: 'פרק $i',
                matchOffset: 0,
              ),
          ],
        ),
      ),
    );
    String selected() => tester
        .widget<RichText>(
          find
              .descendant(
                of: find.byWidgetPredicate(
                  (w) => w is NavTreeContentRow && w.isSelected,
                ),
                matching: find.byType(RichText),
              )
              .first,
        )
        .text
        .toPlainText();
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.byTooltip('התוצאה הבאה'));
      await tester.pumpAndSettle();
    }
    focusNode.requestFocus();
    await tester.pumpAndSettle();
    final before = selected();
    await host.switchTo(compact: true);
    expect(selected(), before);
    expect(focusNode.hasFocus, isTrue);
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller
          .text,
      'אור',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('היסטוריה וסימניות: סינון, פוקוס ומקום נשארים', (tester) async {
    final host = DensityHost(tester, size: const Size(500, 700));
    await host.pump(
      ItemsListView(
        items: [for (var i = 0; i < 200; i++) _Item('ספר $i')],
        onItemTap: (_, _, _) {},
        onDelete: (_, _) {},
        onClearAll: (_) {},
        hintText: 'חיפוש',
        emptyText: '',
        notFoundText: '',
        clearAllText: 'נקה',
        subtitleBuilder: (_) => 'תיאור',
        leadingIconBuilder: (_) => const Icon(FluentIcons.book_24_regular),
      ),
    );
    await tester.enterText(find.byType(TextField), 'ספר');
    await tester.pumpAndSettle();
    await tester.drag(find.text('ספר 3'), const Offset(0, -5000));
    await tester.pumpAndSettle();
    await expectPositionKept(tester, host, ItemsListView, numbered('ספר '));
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.focusNode.hasFocus, isTrue);
    expect(field.controller.text, 'ספר');
  });

  testWidgets('שורת עץ בפוקוס מקלדת: הפוקוס נשאר, והחיצים ממשיכים ממנה', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final host = DensityHost(tester);
      final tapped = <int>[];
      await host.pump(
        NavTreeFocusGroup(
          child: ListView(
            children: [
              for (var i = 0; i < 5; i++)
                NavTreeTile.category(
                  title: 'שורה $i',
                  level: 0,
                  isSelected: i == 1,
                  onTap: () => tapped.add(i),
                ),
            ],
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus;
      await host.switchTo(compact: true);
      expect(identical(FocusManager.instance.primaryFocus, focused), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(tapped, [1, 2]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('לשונית החלונית הנבחרת נשארת', (tester) async {
    final host = DensityHost(tester);
    late TabController controller;
    await host.pump(
      DefaultTabController(
        length: 2,
        child: Builder(
          builder: (context) => NavPanelTabHeader(
            controller: controller = DefaultTabController.of(context),
            tabs: const [
              (
                icon: FluentIcons.link_24_regular,
                iconFilled: FluentIcons.link_24_filled,
                label: 'קישורים',
              ),
              (
                icon: FluentIcons.note_24_regular,
                iconFilled: FluentIcons.note_24_filled,
                label: 'הערות',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('הערות'));
    await tester.pumpAndSettle();
    final before = controller;
    await host.switchTo(compact: true);
    expect(identical(controller, before), isTrue);
    expect(controller.index, 1);
  });

  testWidgets('דיאלוג פתוח: הטקסט, הסמן והפוקוס בשדה נשארים', (tester) async {
    final host = DensityHost(tester, size: const Size(1024, 600));
    await host.pump(
      const AppDialogFrame(
        title: 'כותרת',
        icon: FluentIcons.note_24_regular,
        size: AppDialogSize.medium,
        scrollable: true,
        actions: [Text('סגור')],
        child: TextField(),
      ),
    );
    await tester.enterText(find.byType(TextField), 'שלום עולם');
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    editable.controller.selection = const TextSelection.collapsed(offset: 4);
    await tester.pump();
    await host.switchTo(compact: true);
    final after = tester.widget<EditableText>(find.byType(EditableText));
    expect(after.controller.text, 'שלום עולם');
    expect(after.controller.selection.baseOffset, 4);
    expect(after.focusNode.hasFocus, isTrue);
  });
}

class _Item {
  const _Item(this.ref);
  final String ref;
  _ItemBook get book => _ItemBook(ref);
}

class _ItemBook {
  const _ItemBook(this.title);
  final String title;
}

TextBookLoaded _loadedState(List<TocEntry> toc) => TextBookLoaded(
  book: TextBook(title: 'ספר בדיקה'),
  showLeftPane: true,
  content: const ['שורה א', 'שורה ב'],
  fontSize: 18,
  showSplitView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: toc,
  removeNikud: false,
  visibleIndices: const [0],
  selectedIndex: null,
  searchText: '',
);
