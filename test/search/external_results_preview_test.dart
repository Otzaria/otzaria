import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/book_preview_panel.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/plugins/models/plugin_ui_area.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_external_search_service.dart';
import 'package:otzaria/plugins/services/plugin_runtime.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/services/plugin_search_dialog_registry.dart';
import 'package:otzaria/plugins/services/plugin_ui_area_access.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_preview_target.dart';
import 'package:otzaria/search/view/external_search_results_section.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/widgets/layout/result_card_frame.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperSliverList;

import '../plugins/ui_area_test_support.dart';
import '../test_helpers/memory_cache_provider.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _UnusedTabsBloc extends Fake implements TabsBloc {}

class _UnusedHistoryBloc extends Fake implements HistoryBloc {}

class _UnusedNavigationBloc extends Fake implements NavigationBloc {}

class _EnabledPluginRepository extends Fake
    implements PluginRegistryRepository {
  @override
  Future<bool> getIsEnabled(String pluginId) async => true;
}

class _ExternalSearchRuntime extends Fake implements PluginRuntime {
  _ExternalSearchRuntime(this.pluginId, this.results);

  final String pluginId;
  final List<Map<String, Object>> results;

  @override
  Future<void> evaluate(String source) async {
    final requestId = RegExp(r'"requestId":"([^"]+)"')
        .firstMatch(source)
        ?.group(1);
    if (requestId == null) return;
    expect(
      PluginExternalSearchService.instance.respond(
        pluginId,
        requestId,
        results: results,
        totalBooks: results.length,
        totalHits: results.length,
      ),
      isTrue,
    );
  }
}

class _StaticSearchBloc extends SearchBloc {
  _StaticSearchBloc(SearchState initialState) {
    emit(initialState);
  }

  void updateState(SearchState state) => emit(state);

  @override
  void add(SearchEvent event) {}
}

/// תצוגה מקדימה לתוצאות ממקור חיצוני (היברובוקס): המדור החיצוני מקבל את
/// מצב החלונית מהמסך, והפתיחה בעיון מתוכה עוברת במסלול של המקור — ולא
/// באימות מול אינדקס המנוע, שאין בו רשומה לספר חיצוני.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _StaticSearchBloc searchBloc;
  late _MockSettingsBloc settingsBloc;
  late SearchingTab tab;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
    searchBloc = _StaticSearchBloc(
      const SearchState(searchQuery: 'בדיקה', totalResults: 0, results: []),
    );
    settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(searchShowPreview: true),
    );
    tab = SearchingTab('חיפוש', 'בדיקה', searchBloc: searchBloc);
  });

  tearDown(() async {
    tab.dispose();
    await searchBloc.close();
    await settingsBloc.close();
  });

  void registerExternalResults(
    WidgetTester tester,
    List<Map<String, Object>> results,
    Future<List<Book>> books,
  ) {
    const pluginId = 'external.preview.test';
    final dispatcher = PluginRuntimeDispatcher.instance;
    dispatcher.repositoryForTesting = _EnabledPluginRepository();
    dispatcher.registerRuntime(
      pluginId,
      _ExternalSearchRuntime(pluginId, results),
    );
    PluginSearchDialogRegistry.instance.registerPayload(pluginId, {
      'id': 'external',
      'type': 'checkbox',
      'title': 'חיפוש חיצוני',
      'resultsProvider': 'hebrewbooks',
    });
    DataRepository.instance.localHebrewBooks = books;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      DataRepository.instance.localHebrewBooks = Future.value(const []);
      PluginSearchDialogRegistry.instance.removeAll(pluginId);
      PluginExternalSearchService.instance.removePlugin(pluginId);
      dispatcher.unregisterController(pluginId);
      dispatcher.repositoryForTesting = PluginRegistryRepository();
    });
    searchBloc.updateState(
      SearchState(
        searchQuery: 'בדיקה',
        configuration: SearchConfiguration(
          pluginSearchSelections: const {'$pluginId/external': true},
        ),
      ),
    );
  }

  Future<void> pumpResults(
    WidgetTester tester, {
    required bool showPreviewPane,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            RepositoryProvider<TabsBloc>.value(value: _UnusedTabsBloc()),
            RepositoryProvider<HistoryBloc>.value(value: _UnusedHistoryBloc()),
            RepositoryProvider<NavigationBloc>.value(
              value: _UnusedNavigationBloc(),
            ),
            BlocProvider<SearchBloc>.value(value: searchBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: SizedBox(
              width: 1200,
              height: 600,
              child: TantivySearchResults(
                tab: tab,
                showPreviewPane: showPreviewPane,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  ExternalSearchResultsSection externalSection(WidgetTester tester) {
    final scrollView = tester.widget<CustomScrollView>(
      find.byType(CustomScrollView),
    );
    return scrollView.slivers.whereType<ExternalSearchResultsSection>().single;
  }

  testWidgets('המדור החיצוני מקבל את מצב חלונית התצוגה המקדימה', (
    tester,
  ) async {
    await pumpResults(tester, showPreviewPane: true);
    expect(externalSection(tester).showPreviewPane, isTrue);
  });

  testWidgets('במסך צר המדור החיצוני יודע שאין חלונית', (tester) async {
    await pumpResults(tester, showPreviewPane: false);
    expect(externalSection(tester).showPreviewPane, isFalse);
  });

  testWidgets('פתיחה בעיון מהחלונית משתמשת במסלול של התוצאה החיצונית', (
    tester,
  ) async {
    await pumpResults(tester, showPreviewPane: true);

    var openedExternally = false;
    tab.previewTarget.value = SearchPreviewTarget(
      book: TextBook(title: 'ספר חיצוני'),
      title: 'ספר חיצוני',
      reference: 'ספר חיצוני',
      segment: 4,
      isPdf: false,
      filePath: 'hb:1234',
      openInReader: () => openedExternally = true,
    );
    await tester.pump();

    final panel = tester.widget<BookPreviewPanel>(
      find.byType(BookPreviewPanel),
    );
    panel.onOpenInReader!(4);

    expect(openedExternally, isTrue);
  });

  testWidgets('X סוגר תצוגת PDF חיצונית בלי לפתוח אותה בעיון', (
    tester,
  ) async {
    await pumpResults(tester, showPreviewPane: true);
    var openedExternally = false;
    tab.previewTarget.value = SearchPreviewTarget(
      book: PdfBook(title: 'ספר חיצוני', path: '/external-preview-test.pdf'),
      title: 'ספר חיצוני',
      reference: 'ספר חיצוני',
      segment: 4,
      isPdf: true,
      filePath: '/external-preview-test.pdf',
      openInReader: () => openedExternally = true,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('סגור תצוגה מקדימה'));
    await tester.pumpAndSettle();

    expect(tab.previewTarget.value, isNull);
    expect(openedExternally, isFalse);
  });

  testWidgets('חסימת האזור מנקה את התוצאות מיד, ופתיחתו מחפשת שוב', (
    tester,
  ) async {
    final areas = MemoryUiAreaRepository();
    final access = PluginUiAreaAccess.instance;
    addTearDown(() => access.load(MemoryUiAreaRepository()));
    registerExternalResults(tester, const [
      {'externalId': 1, 'title': 'תוצאה מהתוסף', 'firstPage': 1},
    ], Future.value(const []));
    await pumpResults(tester, showPreviewPane: false);
    await tester.pumpAndSettle();
    expect(find.text('תוצאה מהתוסף'), findsOneWidget);

    for (final area in [
      PluginUiArea.externalSearch,
      PluginUiArea.searchDialog,
    ]) {
      await access.setAllowed(
        areas,
        'external.preview.test',
        area,
        allowed: false,
      );
      await tester.pumpAndSettle();
      expect(find.text('תוצאה מהתוסף'), findsNothing, reason: area.name);
      // הבחירה השמורה בטאב נשארת, ולכן התוצאות חוזרות בלי סימון מחדש.
      expect(
        searchBloc.state.configuration.pluginSearchSelections,
        isNotEmpty,
      );

      await access.setAllowed(
        areas,
        'external.preview.test',
        area,
        allowed: true,
      );
      await tester.pumpAndSettle();
      expect(find.text('תוצאה מהתוסף'), findsOneWidget, reason: area.name);
    }
  });

  testWidgets('כרטיס PDF חיצוני נשאר במקומו בפתיחה ובסגירה בלחיצה', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 650);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final snippet = List.filled(3, 'ידע תדע כי גר יהיה זרעך').join(' ');
    registerExternalResults(
      tester,
      [
        for (var i = 1; i <= 20; i++)
          {
            'externalId': i,
            'title': 'תוצאה חיצונית $i',
            'firstPage': i,
            'snippet': snippet,
          },
      ],
      Future.value([
        PdfBook(
          title: 'ספר חיצוני',
          path: '/external-anchor-test.pdf',
          externalLibraryId: 'hb:7',
        ),
      ]),
    );
    await pumpResults(tester, showPreviewPane: true);
    await tester.pumpAndSettle();

    final title = find.text('תוצאה חיצונית 7');
    final card = find.ancestor(
      of: title,
      matching: find.byType(ResultCardFrame),
    );
    final list = tester.widget<SuperSliverList>(
      find.descendant(
        of: find.byType(ExternalSearchResultsSection),
        matching: find.byType(SuperSliverList),
      ),
    );
    unawaited(list.listController!.jumpToIndex(6, offset: 220));
    await tester.pumpAndSettle();
    expect(title.hitTestable(), findsOneWidget);
    final before = tester.getRect(card);

    await tester.tap(title);
    await tester.pumpAndSettle(kDoubleTapTimeout);
    expect(tab.previewTarget.value?.isPdf, isTrue);
    expect(tab.previewTarget.value?.segment, 6);
    expect(tester.widget<ResultCardFrame>(card).isPreviewed, isTrue);
    expect(tester.getSize(card).width, lessThan(before.width));
    expect(tester.getSize(card).height, greaterThan(before.height));
    expect(tester.getTopLeft(card).dy, closeTo(before.top, 2));

    await tester.tap(title.hitTestable());
    await tester.pumpAndSettle(kDoubleTapTimeout);
    expect(tab.previewTarget.value, isNull);
    expect(tester.widget<ResultCardFrame>(card).isPreviewed, isFalse);
    expect(tester.getSize(card).width, closeTo(before.width, 1));
    expect(tester.getTopLeft(card).dy, closeTo(before.top, 2));
    expect(title.hitTestable(), findsOneWidget);
  });

  for (final reopen in [false, true]) {
    testWidgets(
      'סגירה מבטלת פענוח חיצוני ממתין גם אם נפתחה שוב אותה תצוגה: $reopen',
      (tester) async {
        final pendingBooks = Completer<List<Book>>();
        registerExternalResults(tester, const [
          {'externalId': 42, 'title': 'תוצאה ממתינה', 'firstPage': 1},
        ], pendingBooks.future);
        addTearDown(() {
          if (!pendingBooks.isCompleted) pendingBooks.complete(const []);
        });
        await pumpResults(tester, showPreviewPane: true);
        await tester.pumpAndSettle();

        SearchPreviewTarget previousTarget() => SearchPreviewTarget(
          book: PdfBook(title: 'תצוגה קודמת', path: '/previous-preview.pdf'),
          title: 'תצוגה קודמת',
          reference: 'תצוגה קודמת',
          segment: 0,
          isPdf: true,
          filePath: '/previous-preview.pdf',
          openInReader: () {},
        );
        final previous = previousTarget();
        tab.previewTarget.value = previous;
        await tester.pumpAndSettle();
        final result = find.ancestor(
          of: find.text('תוצאה ממתינה'),
          matching: find.byType(InkWell),
        );
        tester.widget<InkWell>(result.first).onTap!();
        await tester.pump();
        expect(tab.previewTarget.value, same(previous));

        await tester.tap(find.byTooltip('סגור תצוגה מקדימה'));
        await tester.pump();
        expect(tab.previewTarget.value, isNull);
        final reopened = reopen ? previousTarget() : null;
        tab.previewTarget.value = reopened;
        await tester.pump();
        pendingBooks.complete([
          PdfBook(
            title: 'תוצאה ממתינה',
            path: '/pending-external-preview.pdf',
            externalLibraryId: 'hb:42',
          ),
        ]);
        await tester.pumpAndSettle();

        expect(tab.previewTarget.value, same(reopened));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'סינון בעץ משאיר תצוגה של תוצאה חיצונית, שאינה ברשימה הראשית (issue #3257)',
    (tester) async {
      await pumpResults(tester, showPreviewPane: true);
      tab.previewTarget.value = SearchPreviewTarget(
        book: TextBook(title: 'ספר חיצוני'),
        title: 'ספר חיצוני',
        reference: 'ספר חיצוני',
        segment: 4,
        isPdf: false,
        filePath: 'hb:1234',
        openInReader: () {},
      );
      await tester.pump();

      searchBloc.updateState(
        SearchState(
          searchQuery: 'בדיקה',
          totalResults: 0,
          results: const [],
          configuration: SearchConfiguration(currentFacets: const ['/תנ"ך']),
        ),
      );
      await tester.pump();

      final panel = tester.widget<BookPreviewPanel>(
        find.byType(BookPreviewPanel),
      );
      expect(panel.book?.title, 'ספר חיצוני');
    },
  );
}
