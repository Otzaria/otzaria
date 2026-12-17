import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/toc_expansion_settings.dart';
import 'package:otzaria/text_book/view/toc_navigator_screen.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// פרקים ובתוכם דפים, כמו במסכת. שורה של כל ערך = האינדקס שלו.
TextBookLoaded _state() {
  final first = TocEntry(text: 'פרק ראשון', index: 0, level: 1);
  first.children = [
    TocEntry(text: 'דף ב.', index: 1, level: 2, parent: first),
    TocEntry(text: 'דף ב:', index: 2, level: 2, parent: first),
  ];
  final second = TocEntry(text: 'פרק שני', index: 3, level: 1);
  second.children = [
    TocEntry(text: 'דף ג.', index: 4, level: 2, parent: second),
    TocEntry(text: 'דף ה.', index: 5, level: 2, parent: second),
  ];
  return TextBookLoaded(
    book: TextBook(title: 'מסכת בדיקה'),
    showLeftPane: true,
    content: List.generate(10, (index) => 'שורת בדיקה $index'),
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: [first, second],
    removeNikud: false,
    visibleIndices: const [1],
    searchText: '',
  );
}

Future<void> _withViewer(
  WidgetTester tester,
  Future<void> Function() body,
) async {
  final bloc = StubTextBookBloc(_state());
  final focus = FocusNode();
  final lines = LineScrollController()..externalNavigator = (_) async {};
  try {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: BlocProvider<TextBookBloc>.value(
              value: bloc,
              child: TocViewer(
                lines: lines,
                focusNode: focus,
                closeLeftPaneCallback: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await body();
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    lines.dispose();
    focus.dispose();
    await tester.runAsync(bloc.close);
  }
}

List<String> _visibleTitles(WidgetTester tester) => tester
    .widgetList<NavTreeTile>(find.byType(NavTreeTile))
    .map((tile) => tile.title)
    .toList();

Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(TextField), query);
  await tester.pump(const Duration(milliseconds: 221));
  await tester.pumpAndSettle();
}

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    TocExpansionSettings.reload();
  });

  testWidgets(
    'issue #7269 search opens the branch of a page found under a collapsed chapter (saved level)',
    (tester) async {
      // "כווץ הכל" שנבחר פעם בתפריט ההרחבה נשמר לכל הספרים.
      await TocExpansionSettings.saveLevel(1);
      await _withViewer(tester, () async {
        expect(_visibleTitles(tester), isNot(contains('דף ה.')));
        await _search(tester, 'דף ה');
        final titles = _visibleTitles(tester);
        expect(titles.where((t) => t.contains('פרק שני')), hasLength(1));
        expect(titles.where((t) => t.contains('דף ה')), hasLength(1));
        // ניקוי החיפוש מחזיר את העץ כפי שהמשתמש השאיר אותו.
        await _search(tester, '');
        expect(_visibleTitles(tester), [
          'פרק ראשון',
          'דף ב.',
          'דף ב:',
          'פרק שני',
        ]);
      });
    },
    skip: !engineReady,
  );

  testWidgets(
    'issue #7269 search opens a chapter the user collapsed while reading',
    (tester) async {
      await _withViewer(tester, () async {
        // כיווץ בחץ של הענף, כמו משתמש שסגר אותו בזמן הקריאה.
        tester
            .widget<NavTreeTile>(
              find.ancestor(
                of: find.text('פרק ראשון'),
                matching: find.byType(NavTreeTile),
              ),
            )
            .onToggleExpand!();
        await tester.pumpAndSettle();
        expect(_visibleTitles(tester), [
          'פרק ראשון',
          'פרק שני',
          'דף ג.',
          'דף ה.',
        ]);
        await _search(tester, 'דף ב');
        expect(
          _visibleTitles(tester).where((t) => t.contains('דף ב')),
          hasLength(2),
        );
        await _search(tester, '');
        expect(_visibleTitles(tester), [
          'פרק ראשון',
          'פרק שני',
          'דף ג.',
          'דף ה.',
        ]);
      });
    },
    skip: !engineReady,
  );
}
