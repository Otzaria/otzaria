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
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/search_results.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';
import 'package:otzaria/widgets/navigation/search_pane_base.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// ניווט בין תוצאות החיפוש בספר דרך [TextBookSearchViewState.moveBetweenResults]
/// — הפעולה שקיצורי F3 / Shift+F3 מפעילים, זהה לחצי המקלדת בחלונית.
Future<void> main() async {
  final engineReady = await tryInitSearchEngine();
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
  });

  testWidgets(
    'ניווט בתוצאות נעצר בגבולות וממתין לתוצאות השאילתה הנוכחית',
    (tester) async {
      final bloc = _RecordingTextBookBloc(_loadedState());
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      final focusNode = FocusNode();
      final viewKey = GlobalKey<TextBookSearchViewState>();
      final pendingResults = Completer<List<TextSearchResult>>();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await settingsBloc.close();
        focusNode.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: bloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: TextBookSearchView(
                key: viewKey,
                contentLoader: () async => const ['אב', 'אב', 'אב'],
                lines: LineScrollController(),
                focusNode: focusNode,
                closeLeftPaneCallback: () {},
                initialQuery: '',
                simpleSearchRunner: (content, query) async {
                  if (query == 'אג') return pendingResults.future;
                  return [
                    for (var i = 0; i < 3; i++)
                      TextSearchResult(
                        snippet: 'תוצאה $i',
                        index: i,
                        query: query,
                        address: 'כתובת-$i',
                      ),
                  ];
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, 'אב');
      await tester.pump();
      await tester.pump(
        kSearchFieldDebounce + const Duration(milliseconds: 50),
      );
      await tester.pump();
      await tester.pump();

      // החיפוש מסמן את התוצאה הראשונה מעצמו, ולכן הצעד הראשון קדימה מגיע לשנייה.
      final view = viewKey.currentState!;
      view.moveBetweenResults(1);
      view.moveBetweenResults(1);
      view.moveBetweenResults(1);
      view.moveBetweenResults(1);
      view.moveBetweenResults(-1);
      view.moveBetweenResults(-1);
      view.moveBetweenResults(-1);

      expect(bloc.selectedIndexes, [1, 2, 1, 0]);

      await tester.enterText(find.byType(TextField).first, 'אג');
      view.moveBetweenResults(1);
      expect(bloc.selectedIndexes, [1, 2, 1, 0], reason: 'ההשהיה אחרי הקלדה');
      await tester.pump(kSearchFieldDebounce);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      view.moveBetweenResults(1);
      expect(bloc.selectedIndexes, [1, 2, 1, 0], reason: 'החיפוש עדיין ממתין');

      pendingResults.complete(const []);
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      view.moveBetweenResults(1);
      expect(bloc.selectedIndexes, [1, 2, 1, 0], reason: 'אין תוצאות');
    },
    skip: !engineReady,
  );
}

class _RecordingTextBookBloc extends StubTextBookBloc {
  _RecordingTextBookBloc(super.initialState);

  final selectedIndexes = <int>[];

  @override
  void add(TextBookEvent event) {
    if (event is SelectSearchResult) selectedIndexes.add(event.index!);
    super.add(event);
  }
}

TextBookLoaded _loadedState() {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: true,
    content: const ['שורה א', 'שורה ב', 'שורה ג'],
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
    visibleIndices: const [0, 1, 2],
    selectedIndex: 0,
    searchText: '',
  );
}
