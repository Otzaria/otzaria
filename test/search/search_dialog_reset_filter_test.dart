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
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:otzaria/search/search_scope_preferences.dart';
import 'package:otzaria/search/view/enhanced_search_field.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';

import '../test_helpers/memory_cache_provider.dart';

class _MockHistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _MockIndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

class _MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

final _resetButton = find.byKey(const ValueKey('search-dialog-reset-filter'));

/// "איפוס חיפוש" בדיאלוג החיפוש (issue #7145): כפתור אייקון בתוך שדה
/// החיפוש, שמוצג רק כשהסינון או האפשרויות שונים מברירת המחדל, מחזיר את
/// שניהם ושומר את מילות החיפוש.
void main() {
  late SearchingTab tab;

  setUp(() async {
    ActiveLexicalSearches.instance = ActiveLexicalSearches(
      stallThreshold: null,
    );
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<void> pumpDialog(WidgetTester tester, {String? bookTitle}) async {
    final scope = bookTitle == null
        ? SearchDefaultsScope.library
        : SearchDefaultsScope.inBook;
    final historyBloc = _MockHistoryBloc();
    final indexingBloc = _MockIndexingBloc();
    final navigationBloc = _MockNavigationBloc();
    final libraryBloc = _MockLibraryBloc();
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
      navigationBloc,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.search),
    );
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: const LibraryState(),
    );
    // טאב שכל אפשרויותיו הן ברירות המחדל השמורות.
    tab = SearchingTab(
      'חיפוש',
      '',
      initialConfiguration: SearchConfiguration(
        searchMode: SearchMode.advanced,
        distance: SearchDefaults.loadDistanceDefault(
          SearchMode.advanced,
          scope: scope,
        ),
        anyOrder: SearchDefaults.loadAnyOrderDefault(scope: scope),
      ),
    );
    tab.globalSearchOptions.addAll(SearchDefaults.loadDefaults(scope: scope));
    tab.useGlobalSearchOptions.value = true;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.binding.setSurfaceSize(null);
      tab.dispose();
      await historyBloc.close();
      await indexingBloc.close();
      await navigationBloc.close();
      await libraryBloc.close();
    });
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<IndexingBloc>.value(value: indexingBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
          ],
          child: Scaffold(
            body: SearchDialog(
              existingTab: tab,
              bookTitle: bookTitle,
              returnResultOnSubmit: bookTitle != null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tab.queryController.text = 'בראשית ברא';
    await tester.pumpAndSettle();
  }

  testWidgets('בברירת המחדל אין "איפוס חיפוש"', (tester) async {
    await pumpDialog(tester);
    expect(_resetButton, findsNothing);
  });

  testWidgets(
    'סינון ספרים מציג "איפוס חיפוש", ולחיצה מנקה אותו ושומרת מילים',
    (
      tester,
    ) async {
      SearchScopePreferences.saveDimensionFacets(const {'/base'});
      await pumpDialog(tester);
      expect(_resetButton, findsOneWidget);
      // בחלונית הוא בתחתית, לצד כפתור החיפוש.
      expect(
        find.descendant(of: _resetButton, matching: find.text('איפוס')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _resetButton,
          matching: find.byTooltip('איפוס חיפוש'),
        ),
        findsOneWidget,
      );

      await tester.tap(_resetButton);
      await tester.pumpAndSettle();

      expect(_resetButton, findsNothing);
      expect(SearchScopePreferences.loadDimensionFacets(), isEmpty);
      expect(tab.queryController.text, 'בראשית ברא');
    },
  );

  testWidgets('אפשרות חיפוש מציגה "איפוס חיפוש", ולחיצה מחזירה אותה', (
    tester,
  ) async {
    await pumpDialog(tester);
    final defaultDistance = tab.searchBloc.state.distance;
    tab.searchBloc.add(UpdateDistanceWithoutSearch(defaultDistance + 3));
    tab.searchBloc.add(UpdateWordOrderWithoutSearch(true));
    tab.globalSearchOptions['ראשי תיבות'] = true;
    tab.searchOptionsChanged.value++;
    await tester.pumpAndSettle();
    expect(_resetButton, findsOneWidget);

    await tester.tap(_resetButton);
    await tester.pumpAndSettle();

    expect(_resetButton, findsNothing);
    expect(tab.searchBloc.state.distance, defaultDistance);
    expect(tab.searchBloc.state.anyOrder, SearchDefaults.loadAnyOrderDefault());
    expect(tab.globalSearchOptions['ראשי תיבות'] ?? false, isFalse);
    expect(tab.queryController.text, 'בראשית ברא');
  });

  testWidgets(
    'בחיפוש בתוך ספר הסינון השמור של הספרייה אינו מציג את "איפוס חיפוש"',
    (
      tester,
    ) async {
      // בחיפוש בתוך ספר אין בורר סינון, ולכן אין מה לאפס — והסינון השמור של
      // חיפוש הספרייה לא אמור להימחק מכאן.
      SearchScopePreferences.saveDimensionFacets(const {'/base'});
      await pumpDialog(tester, bookTitle: 'בראשית');
      expect(_resetButton, findsNothing);
      expect(SearchScopePreferences.loadDimensionFacets(), {'/base'});
    },
  );

  testWidgets('בתוך ספר "איפוס חיפוש" נשאר כפתור אייקון בתוך השדה', (
    tester,
  ) async {
    await pumpDialog(tester, bookTitle: 'בראשית');
    tab.searchBloc.add(
      UpdateDistanceWithoutSearch(tab.searchBloc.state.distance + 3),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(EnhancedSearchField),
        matching: _resetButton,
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _resetButton, matching: find.byType(Text)),
      findsNothing,
    );
    await tester.tap(_resetButton);
    await tester.pumpAndSettle();
    expect(_resetButton, findsNothing);
  });
}
