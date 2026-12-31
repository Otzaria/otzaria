import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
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
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/navigation/search_pane_base.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// בכל אות שמוקלדת החלונית מסמנת "מחפש" לפני שהתוצאות החדשות מגיעות.
/// הסימון הזה אינו אמור לחתוך ולהדגיש מחדש את הקטע של כל שורה גלויה:
/// השורות נבנות מחדש רק כשמגיעות תוצאות חדשות.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
  });

  List<TextSearchResult> resultsFor(String query) => [
    for (var i = 0; i < 4; i++)
      TextSearchResult(
        snippet: 'שורה $i שולחן ערוך',
        index: i * 10,
        query: query,
        address: 'סימן $i',
        matchOffset: 0,
      ),
  ];

  testWidgets('סימון "מחפש" אחרי אות אינו בונה מחדש את שורות התוצאות', (
    tester,
  ) async {
    final textBookBloc = StubTextBookBloc(_loadedState());
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final focusNode = FocusNode();
    addTearDown(textBookBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(focusNode.dispose);
    addTearDown(resetSectionSearchWorkerForTesting);

    final pending = <Completer<List<TextSearchResult>>>[];
    Future<List<TextSearchResult>> runner(List<String> c, String q) {
      final completer = Completer<List<TextSearchResult>>();
      pending.add(completer);
      return completer.future;
    }

    final theme = ValueNotifier(ThemeData.light());
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder<ThemeData>(
        valueListenable: theme,
        builder: (context, data, _) => MaterialApp(
          theme: data,
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: TextBookSearchView(
                contentLoader: () async => List.filled(60, 'שולחן'),
                lines: LineScrollController(),
                focusNode: focusNode,
                closeLeftPaneCallback: () {},
                initialQuery: 'שולח',
                simpleSearchRunner: runner,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    pending.removeLast().complete(resultsFor('שולח'));
    await tester.pumpAndSettle();
    expect(find.byType(NavTreeContentRow), findsNWidgets(4));

    var rowBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is NavTreeContentRow) rowBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    await tester.enterText(find.byType(TextField), 'שולחן');
    await tester.pump(kSearchFieldDebounce);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(rowBuilds, 0);

    pending.removeLast().complete(resultsFor('שולחן'));
    await tester.pump();
    await tester.pump();
    debugOnRebuildDirtyWidget = null;
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(rowBuilds, 4, reason: 'תוצאות חדשות בונות כל שורה פעם אחת');
    await tester.pumpAndSettle();

    // שינוי ערכת הנושא משנה את צבעי הקטע, ולכן השורות כן נבנות מחדש.
    rowBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is NavTreeContentRow) rowBuilds++;
    };
    theme.value = ThemeData.dark();
    await tester.pumpAndSettle();
    debugOnRebuildDirtyWidget = null;
    expect(rowBuilds, greaterThanOrEqualTo(4));
  });
}

TextBookLoaded _loadedState() {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: true,
    content: List.filled(60, 'שולחן'),
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}
