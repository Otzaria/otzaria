import 'package:flutter/foundation.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/search/active_lexical_searches.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';

import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';

class _HistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _IndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _NavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _TabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc {}

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  setUp(() {
    ActiveLexicalSearches.instance = ActiveLexicalSearches(
      stallThreshold: null,
    );
  });

  Future<TextEditingController> openDialog(
    WidgetTester tester, {
    SearchMode? mode,
  }) async {
    final historyBloc = _HistoryBloc();
    final indexingBloc = _IndexingBloc();
    final libraryBloc = _LibraryBloc();
    final navigationBloc = _NavigationBloc();
    final tabsBloc = _TabsBloc();
    whenListen(
      historyBloc,
      const Stream<HistoryState>.empty(),
      initialState: HistoryLoaded([]),
    );
    whenListen(
      indexingBloc,
      const Stream<IndexingState>.empty(),
      initialState: IndexingInitial(),
    );
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: const LibraryState(),
    );
    whenListen(
      navigationBloc,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.search),
    );
    whenListen(
      tabsBloc,
      const Stream<TabsState>.empty(),
      initialState: const TabsState(tabs: [], currentTabIndex: 0),
    );
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
      await historyBloc.close();
      await indexingBloc.close();
      await libraryBloc.close();
      await navigationBloc.close();
      await tabsBloc.close();
    });

    await tester.binding.setSurfaceSize(const Size(1400, 900));
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HistoryBloc>.value(value: historyBloc),
          BlocProvider<IndexingBloc>.value(value: indexingBloc),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<NavigationBloc>.value(value: navigationBloc),
          BlocProvider<TabsBloc>.value(value: tabsBloc),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => SearchDialog(initialSearchMode: mode),
                ),
                child: const Text('פתח'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('פתח'));
    await tester.pumpAndSettle();
    return tester.widget<TextField>(find.byType(TextField).first).controller!;
  }

  // Flutter בוחר את הטקסט בפוקוס רק בשולחן עבודה — במובייל חייבים לבחור ידנית.
  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.android,
    TargetPlatform.iOS,
  ]) {
    for (final mode in [null, SearchMode.exact]) {
      testWidgets(
        'פתיחת דיאלוג חדש בוחרת את ההקלדה האחרונה ($platform, $mode)',
        (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          try {
            await Settings.init(cacheProvider: MemoryCacheProvider());
            await Settings.setValue<String>(
              'key-last-search-typing',
              'בראשית ברא',
            );
            final controller = await openDialog(tester, mode: mode);
            expect(controller.text, 'בראשית ברא');
            expect(
              controller.selection,
              const TextSelection(baseOffset: 0, extentOffset: 10),
            );
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        },
        skip: !engineReady,
      );
    }
  }
}
