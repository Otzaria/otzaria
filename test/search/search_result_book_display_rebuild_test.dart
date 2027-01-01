import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';

import '../test_helpers/memory_cache_provider.dart';

/// טעינת הגדרות התצוגה של ספר תוצאה שאינה משנה דבר (לא תנ"ך, בלי הגדרות
/// שמורות לספר) אינה בונה מחדש את כרטיסי התוצאות.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  /// מחזיר את מספר בניות הכרטיסים בפריים הראשון ואחרי סיום הטעינות.
  Future<(int, int)> pumpResults(
    WidgetTester tester, {
    required bool tanach,
  }) async {
    const bookCount = 8;
    final library = Library(categories: const []);
    library.books.addAll([
      for (var i = 1; i <= bookCount; i++) TextBook(id: i, title: 'ספר $i'),
    ]);
    DataRepository.instance.library = Future.value(library);
    final previousFiles = FileSystemData.instance;
    FileSystemData.instance = _TanachFileSystem(tanach);
    addTearDown(() => FileSystemData.instance = previousFiles);

    final searchBloc = _StaticSearchBloc(
      SearchState(
        searchQuery: 'שלום',
        totalResults: bookCount,
        configuration: const SearchConfiguration(searchMode: SearchMode.exact),
        results: [
          for (var i = 1; i <= bookCount; i++)
            SearchResult(
              id: BigInt.from(i),
              title: 'ספר $i',
              reference: 'ספר $i, פרק א',
              text: 'שלום',
              segment: BigInt.from(i),
              isPdf: false,
              filePath: 'id:$i',
              mergedCount: 1,
              merged: const [],
              textStatus: TextStatus.ok,
              continuesToNextLine: false,
            ),
        ],
      ),
    );
    final settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial(),
    );
    final searchingTab = SearchingTab('חיפוש', 'שלום', searchBloc: searchBloc);
    addTearDown(() async {
      searchingTab.dispose();
      await settingsBloc.close();
    });

    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    var cardBuilds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is EngineResultCard) cardBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SearchBloc>.value(value: searchBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: TantivySearchResults(tab: searchingTab),
          ),
        ),
      ),
    );
    expect(find.byType(EngineResultCard), findsNWidgets(bookCount));
    final firstFrame = cardBuilds;

    // הטעינות האסינכרוניות של כל ספר מסתיימות.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }

    expect(firstFrame, bookCount);
    return (firstFrame, cardBuilds - firstFrame);
  }

  testWidgets('הגדרות תצוגה כלליות של ספרי התוצאות אינן בונות כרטיסים מחדש', (
    tester,
  ) async {
    final (_, afterLoad) = await pumpResults(tester, tanach: false);
    expect(
      afterLoad,
      0,
      reason: 'ספר בלי שינוי תצוגה אינו מצדיק בנייה של כל הכרטיסים',
    );
  });

  testWidgets('ספר תנ"ך עדיין בונה את הכרטיסים בתצוגה שלו', (tester) async {
    final (_, afterLoad) = await pumpResults(tester, tanach: true);
    expect(afterLoad, greaterThan(0));
  });
}

class _StaticSearchBloc extends SearchBloc {
  _StaticSearchBloc(SearchState initialSearchState) {
    emit(initialSearchState);
  }

  @override
  void add(SearchEvent event) {}
}

class _TanachFileSystem implements FileSystemData {
  _TanachFileSystem(this.tanach);

  final bool tanach;

  @override
  Future<bool> isTanachBook(
    String title, {
    int? categoryId,
    String? fileType,
  }) async => tanach;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}
