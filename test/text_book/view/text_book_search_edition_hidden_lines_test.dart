import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/search_results.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// issue #7861: במהדורה חלקית, חיפוש בספר לא מחזיר שורה שלא מוצגת. "תשובה
/// רסג" (שורה 11) מוסתרת במהדורת 1961, ולחיצה עליה לא הייתה מראה כלום.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  const content = [
    '<h1>תשובות הרמב"ם</h1>',
    'רמב"ם',
    '<h2>תשובה קלב</h2>',
    'קלב תשובה',
    '<h2>תשובה רסג</h2>',
    '',
  ];

  Future<void> pumpSearch(WidgetTester tester, Set<int> hidden) async {
    final textBookBloc = StubTextBookBloc(
      TextBookLoaded(
        book: TextBook(title: 'ספר בדיקה'),
        showLeftPane: true,
        content: content,
        fontSize: 18,
        showSplitView: false,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        visibleLinks: const [],
        linksByLine: const {},
        tableOfContents: const [],
        editionHiddenLines: hidden,
        removeNikud: false,
        visibleIndices: const [0],
        selectedIndex: 0,
        searchText: '',
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final focusNode = FocusNode();
    final lines = LineScrollController();
    addTearDown(textBookBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(focusNode.dispose);
    addTearDown(lines.dispose);
    addTearDown(resetSectionSearchWorkerForTesting);

    Future<List<TextSearchResult>> runner(List<String> c, String q) async => [
      for (final i in [2, 3, 4])
        TextSearchResult(
          snippet: 'שורה $i תשובה',
          index: i,
          query: q,
          address: 'תשובה',
          matchOffset: 0,
        ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: TextBookSearchView(
              contentLoader: () async => content,
              lines: lines,
              focusNode: focusNode,
              closeLeftPaneCallback: () {},
              initialQuery: 'תשובה',
              simpleSearchRunner: runner,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool listed(int i) => find
      .byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText().startsWith('שורה $i '),
      )
      .evaluate()
      .isNotEmpty;

  testWidgets('במהדורה: שורה מוסתרת אינה תוצאת חיפוש', (tester) async {
    await pumpSearch(tester, {4, 5});
    expect(listed(2), isTrue);
    expect(listed(3), isTrue);
    expect(listed(4), isFalse);
  });

  testWidgets('בלי מהדורה כל התוצאות מוצגות', (tester) async {
    await pumpSearch(tester, const {});
    expect([listed(2), listed(3), listed(4)], [true, true, true]);
  });
}
