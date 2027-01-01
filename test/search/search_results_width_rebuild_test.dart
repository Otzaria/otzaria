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
import 'package:otzaria/search/models/search_preview_target.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';

import '../test_helpers/memory_cache_provider.dart';

/// פתיחת התצוגה המקדימה וסגירתה מונפשות, ובכל פריים משתנה רוחב רשימת
/// התוצאות. רוחב חדש פורס מחדש את הכרטיסים, אבל אינו בונה אותם מחדש.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  testWidgets('אנימציית התצוגה המקדימה אינה בונה מחדש את כרטיסי התוצאות', (
    tester,
  ) async {
    const bookCount = 6;
    final library = Library(categories: const []);
    library.books.addAll([
      for (var i = 1; i <= bookCount; i++) TextBook(id: i, title: 'ספר $i'),
    ]);
    DataRepository.instance.library = Future.value(library);
    final previousFiles = FileSystemData.instance;
    FileSystemData.instance = _NoTanachFileSystem();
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

    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SearchBloc>.value(value: searchBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: TantivySearchResults(
              tab: searchingTab,
              showPreviewPane: true,
            ),
          ),
        ),
      ),
    );
    // הטעינות האסינכרוניות של כל ספר מסתיימות.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(find.byType(EngineResultCard), findsNWidgets(bookCount));

    var cardBuilds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is EngineResultCard) cardBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);

    double cardWidth() =>
        tester.getSize(find.byType(EngineResultCard).first).width;
    final fullWidth = cardWidth();

    // החלונית נפתחת בלי לטעון ספר: תוצאה שהסינון הסתיר מציגה בקשה לבחור.
    final target = SearchPreviewTarget(
      book: TextBook(title: 'ספר 1'),
      title: 'ספר 1',
      reference: 'ספר 1, פרק א',
      segment: 1,
      isPdf: false,
      filePath: 'id:1',
    );
    searchingTab.filteredOutPreview.value = target;
    searchingTab.previewTarget.value = target;
    final openWidths = <double>{};
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      openWidths.add(cardWidth());
    }
    expect(cardWidth(), lessThan(fullWidth), reason: 'החלונית נפתחה');
    expect(openWidths.length, greaterThan(3), reason: 'הרוחב השתנה בהדרגה');

    searchingTab.previewTarget.value = null;
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(cardWidth(), fullWidth, reason: 'החלונית נסגרה');

    expect(
      cardBuilds,
      0,
      reason: 'רוחב חדש דורש פריסה מחדש של הכרטיסים, לא בנייה שלהם',
    );
  });
}

class _StaticSearchBloc extends SearchBloc {
  _StaticSearchBloc(SearchState initialSearchState) {
    emit(initialSearchState);
  }

  @override
  void add(SearchEvent event) {}
}

class _NoTanachFileSystem implements FileSystemData {
  @override
  Future<bool> isTanachBook(
    String title, {
    int? categoryId,
    String? fileType,
  }) async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}
