// שמירת הגדרה שאף ספר לא מציג אינה בונה מחדש את הכותרות ואת שורות התוצאה
// של החיפוש בספר; הגופן, שהשורות מציגות, עדיין בונה אותן.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/search_results.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/reader_settings_rebuilds.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
  });

  testWidgets('שמירת הגדרה שאף ספר לא מציג אינה בונה מחדש את תוצאות החיפוש', (
    tester,
  ) async {
    final textBookBloc = StubTextBookBloc(_loadedState());
    final settings = EmittingSettingsBloc();
    final focusNode = FocusNode();
    addTearDown(textBookBloc.close);
    addTearDown(settings.close);
    addTearDown(focusNode.dispose);
    addTearDown(resetSectionSearchWorkerForTesting);

    Future<List<TextSearchResult>> runner(List<String> c, String q) async => [
      for (var i = 0; i < 3; i++)
        TextSearchResult(
          snippet: 'שולחן $i',
          index: i * 10,
          query: q,
          address: 'סימן $i',
          matchOffset: 0,
        ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settings),
          ],
          child: Scaffold(
            body: TextBookSearchView(
              contentLoader: () async => List.filled(40, 'שולחן'),
              lines: LineScrollController(),
              focusNode: focusNode,
              closeLeftPaneCallback: () {},
              initialQuery: 'שולחן',
              simpleSearchRunner: runner,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NavTreeContentRow), findsNWidgets(3));
    expect(find.byType(NavTreeHeader), findsWidgets);

    final rebuilds = countRebuildsUnder('TextBookSearchView');
    await saveSettingsNoReaderShows(tester, settings);
    expect(rebuilds(), 0);

    final grown = await saveSetting(
      tester,
      settings,
      rebuilds,
      (s) => s.copyWith(fontFamily: 'QaFont'),
    );
    expect(grown, greaterThan(0));
  });
}

TextBookLoaded _loadedState() => TextBookLoaded(
  book: TextBook(title: 'ספר בדיקה'),
  showLeftPane: true,
  content: List.filled(40, 'שולחן'),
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
