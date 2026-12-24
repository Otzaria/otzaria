import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bloc_test/bloc_test.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/plugins/services/plugin_search_dialog_registry.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:otzaria/search/search_dialog_query.dart';
import 'package:otzaria/search/view/enhanced_search_field.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/search/view/search_history_menu.dart';
import 'package:otzaria/search/view/search_scope_menu.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/semantic_search/bloc/semantic_search_bloc.dart';
import 'package:otzaria/search_feedback/search_feedback_api.dart';
import 'package:otzaria/search_feedback/semantic_search_strings.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show ResultsOrder;

import '../test_helpers/memory_cache_provider.dart';
import '../support/search_engine_test_init.dart';
import 'semantic_test_support.dart';
import 'semantic_ui_test_support.dart';

class _MockHistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  final events = <HistoryEvent>[];

  @override
  void add(HistoryEvent event) => events.add(event);
}

class _MockIndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

class _MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _MockTabsBloc extends MockBloc<TabsEvent, TabsState>
    implements TabsBloc {}

class _FakeTabsEvent extends Fake implements TabsEvent {}

class _FakeNavigationEvent extends Fake implements NavigationEvent {}

/// מאגר שמחזיר זמינות קבועה ורושם את פעולות ההורדה.
class _FakeRepository extends SemanticSearchRepository {
  _FakeRepository(this.current)
    : super(
        backend: FakeBackend(),
        consent: () => FakeConsentStore(),
        settings: FakeSettingsStore(),
      );

  SemanticAvailability current;
  final _controller = StreamController<SemanticAvailability>.broadcast();
  int downloads = 0;
  int cancels = 0;
  Completer<void>? coverageGate;
  Set<String>? coveredFilePaths;

  @override
  SemanticAvailability get availability => current;

  @override
  Stream<SemanticAvailability> get availabilityChanges => _controller.stream;

  @override
  Future<SemanticAvailability> refresh() async => current;

  /// הבדיקה הראשונה הסתיימה: המאגר משדר מצב חדש.
  void emit(SemanticAvailability next) {
    current = next;
    _controller.add(next);
  }

  @override
  Future<void> enableAndDownload() async => downloads++;

  @override
  Future<void> cancelDownload() async => cancels++;

  @override
  Future<Set<String>?> loadCoveredBookFilePaths() async {
    await coverageGate?.future;
    return coveredFilePaths;
  }
}

SemanticAvailability _availability(
  SemanticAvailabilityPhase phase, {
  bool consent = true,
  SemanticHiddenReason? hiddenReason,
  SemanticDownloadProgress? progress,
  SemanticFailure? failure,
}) => SemanticAvailability(
  phase: phase,
  consentGranted: consent,
  hiddenReason: hiddenReason,
  progress: progress,
  failure: failure,
);

final _semanticSegment = find.byKey(
  const ValueKey('search-dialog-semantic-mode'),
);
final _consentCard = find.byKey(const ValueKey('semantic-consent-card'));
final _statusCard = find.byKey(const ValueKey('semantic-status-card'));
final _queryField = find.byKey(const ValueKey('semantic-query-field'));
final _debugBanner = find.byKey(const ValueKey('semantic-debug-banner'));

class _DelayedConsent extends FakeConsentStore {
  _DelayedConsent() : super(SearchFeedbackConsent.unknown);
  final pending = Completer<void>();
  @override
  Future<void> grant() async {
    await pending.future;
    set(SearchFeedbackConsent.granted);
  }
}

void main() {
  setUpAll(() async {
    registerFallbackValue(_FakeTabsEvent());
    registerFallbackValue(_FakeNavigationEvent());
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final entry in manifest.cast<Map<String, dynamic>>()) {
      final family = entry['family'] as String;
      if (family == 'Rubik' ||
          family.contains('FluentSystemIcons') ||
          family.contains('OtzariaIcons')) {
        final loader = FontLoader(family);
        for (final font in (entry['fonts'] as List).cast<Map>()) {
          loader.addFont(rootBundle.load(font['asset'] as String));
        }
        await loader.load();
      }
    }
  });

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  tearDown(UiSnack.hide);

  Future<
    ({
      _FakeRepository repository,
      FakeConsentStore consent,
      _MockTabsBloc tabs,
      List<TabsEvent> addedEvents,
      _MockNavigationBloc navigation,
      _MockHistoryBloc history,
    })
  >
  pumpDialog(
    WidgetTester tester,
    SemanticAvailability availability, {
    bool debug = false,
    SearchMode? initialMode = SearchMode.exact,
    SearchingTab? existingTab,
    SearchingTab? editTab,
    FakeConsentStore? injectedConsent,
    Library? library,
    List<Bookmark> historyEntries = const [],
    bool showMessages = false,
    PluginSearchDialogRegistry? pluginSearchDialogRegistry,
    PluginSearchSubmitLauncher? pluginSearchSubmitLauncher,
    ThemeData? theme,
    TextScaler? textScaler,
    TextDirection? textDirection,
    GlobalKey? captureKey,
  }) async {
    final repository = _FakeRepository(availability);
    final consent =
        injectedConsent ??
        FakeConsentStore(
          availability.consentGranted
              ? SearchFeedbackConsent.granted
              : SearchFeedbackConsent.unknown,
        );
    final history = _MockHistoryBloc();
    final indexing = _MockIndexingBloc();
    final navigation = _MockNavigationBloc();
    final libraryBloc = _MockLibraryBloc();
    final tabs = _MockTabsBloc();
    final addedEvents = <TabsEvent>[];
    when(() => tabs.add(any())).thenAnswer((invocation) {
      addedEvents.add(invocation.positionalArguments.single as TabsEvent);
    });
    whenListen(
      history,
      const Stream<HistoryState>.empty(),
      initialState: HistoryLoaded(historyEntries),
    );
    whenListen(
      indexing,
      const Stream<IndexingState>.empty(),
      initialState: IndexingInitial(),
    );
    whenListen(
      navigation,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.library),
    );
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(library: library),
    );
    whenListen(
      tabs,
      const Stream<TabsState>.empty(),
      initialState: const TabsState(tabs: [], currentTabIndex: 0),
    );
    addTearDown(() async {
      await history.close();
      await indexing.close();
      await navigation.close();
      await libraryBloc.close();
      await tabs.close();
    });

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HistoryBloc>.value(value: history),
          BlocProvider<IndexingBloc>.value(value: indexing),
          BlocProvider<NavigationBloc>.value(value: navigation),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<TabsBloc>.value(value: tabs),
        ],
        child: RepaintBoundary(
          key: captureKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            builder: (context, child) {
              Widget result = child!;
              if (textScaler != null) {
                result = MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                  child: result,
                );
              }
              if (textDirection != null) {
                result = Directionality(
                  textDirection: textDirection,
                  child: result,
                );
              }
              return result;
            },
            navigatorKey: showMessages ? navigatorKey : null,
            home: Scaffold(
              body: Center(
                child: ElevatedButtonLauncher(
                  dialog: SearchDialog(
                    initialSearchMode: initialMode,
                    existingTab: existingTab,
                    editTab: editTab,
                    pluginSearchDialogRegistry: pluginSearchDialogRegistry,
                    pluginSearchSubmitLauncher: pluginSearchSubmitLauncher,
                    semanticRepository: repository,
                    semanticConsent: consent,
                    semanticDebugPreview: debug,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(ElevatedButtonLauncher.launchKey));
    await tester.pumpAndSettle();
    return (
      repository: repository,
      consent: consent,
      tabs: tabs,
      addedEvents: addedEvents,
      navigation: navigation,
      history: history,
    );
  }

  ActionButton submitButton(WidgetTester tester) => tester.widget<ActionButton>(
    find.byKey(const ValueKey('search-dialog-submit')),
  );

  for (final variant in [
    ('light', AppSeedColors.blue, Brightness.light),
    ('dark', AppSeedColors.blue, Brightness.dark),
    ('white', AppSeedColors.white, Brightness.light),
  ]) {
    for (final width in [320.0, 360.0, 900.0]) {
      testWidgets('בחירת סדר דורות — ${variant.$1}, רוחב $width, RTL וטקסט1.3', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 700);
        addTearDown(tester.view.reset);
        final theme = AppThemeData.light(
          AppThemeData.createColorScheme(variant.$2, variant.$3),
          compactMenuMode: false,
          variant: AppThemeVariant.ofSeed(variant.$2),
        );
        final captureKey = GlobalKey();
        final harness = await pumpDialog(
          tester,
          _availability(SemanticAvailabilityPhase.ready),
          theme: theme.copyWith(
            textTheme: theme.textTheme.apply(fontFamily: 'Rubik'),
            chipTheme: theme.chipTheme.copyWith(
              labelStyle: theme.chipTheme.labelStyle?.copyWith(
                fontFamily: 'Rubik',
              ),
            ),
          ),
          textScaler: const TextScaler.linear(1.3),
          textDirection: TextDirection.rtl,
          captureKey: captureKey,
        );
        await tester.tap(_semanticSegment);
        await tester.pumpAndSettle();
        await tester.enterText(_queryField, 'הלכות שבת');
        final order = find.byKey(const ValueKey('semantic-order'));
        await tester.ensureVisible(order);
        await tester.tap(order);
        await tester.pumpAndSettle();
        await tester.tap(find.text('לפי סדר הדורות').last);
        await tester.pumpAndSettle();
        expect(
          tester.widget<AppDropdownField<ResultsOrder>>(order).value,
          ResultsOrder.generation,
        );
        final bounds = tester.getRect(order);
        expect(bounds.left, greaterThanOrEqualTo(0));
        expect(bounds.right, lessThanOrEqualTo(width));
        expect(tester.takeException(), isNull);

        if (Platform.environment['OTZARIA_CAPTURE_UI'] == '1') {
          final boundary =
              captureKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final file = File(
              'docs/screenshots/issue-2445/order-${variant.$1}-${width.toInt()}.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }

        final submit = find.byKey(const ValueKey('search-dialog-submit'));
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pumpAndSettle();
        final tab =
            harness.addedEvents.whereType<AddTab>().single.tab
                as SemanticSearchTab;
        addTearDown(tab.dispose);
        expect(tab.options.query, 'הלכות שבת');
        expect(tab.options.order, ResultsOrder.generation);
      });
    }
  }

  Bookmark semanticHistory({
    String query = 'השבת אבדה',
    String? lockedBookFacet,
    String? order,
  }) => Bookmark.fromJson({
    'ref': 'חיפוש חכם: $query',
    'book': TextBook(title: query).toJson(),
    'index': 0,
    'isSearch': true,
    'semanticSearch': {
      'query': query,
      'facets': [lockedBookFacet ?? '/', '/era/ראשונים'],
      'includeLexical': false,
      'groupIdenticalText': false,
      'lockedBookFacet': ?lockedBookFacet,
      'order': ?order,
    },
  });

  Future<void> chooseHistory(WidgetTester tester, String title) async {
    await tester.tap(find.byTooltip('היסטוריית חיפושים'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(searchHistoryMenuKey),
        matching: find.text(title),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'semantic history restores the saved order and defaults legacy entries',
    (
      tester,
    ) async {
      final ordered = semanticHistory(order: 'generation');
      final legacy = semanticHistory(query: 'הלכות שבת');
      final harness = await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        historyEntries: [ordered, legacy],
      );
      final orderField = find.byKey(const ValueKey('semantic-order'));
      ResultsOrder selectedOrder() =>
          tester.widget<AppDropdownField<ResultsOrder>>(orderField).value!;

      await chooseHistory(tester, ordered.ref);
      expect(selectedOrder(), ResultsOrder.generation);
      await chooseHistory(tester, legacy.ref);
      expect(selectedOrder(), ResultsOrder.relevance);
      await chooseHistory(tester, ordered.ref);
      await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
      await tester.pumpAndSettle();

      final tab =
          harness.addedEvents.whereType<AddTab>().single.tab
              as SemanticSearchTab;
      addTearDown(tab.dispose);
      expect(tab.options.order, ResultsOrder.generation);
    },
  );

  testWidgets('semantic history: submitting a smart query records history', (
    tester,
  ) async {
    final harness = await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
    );
    await tester.tap(_semanticSegment);
    await tester.pumpAndSettle();
    await tester.enterText(_queryField, 'השבת אבדה');
    await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
    await tester.pumpAndSettle();
    final tab =
        harness.addedEvents.whereType<AddTab>().single.tab as SemanticSearchTab;
    addTearDown(tab.dispose);
    expect(
      harness.history.events.whereType<AddHistory>(),
      hasLength(1),
      reason: 'Semantic submission must publish history once.',
    );
    expect(
      harness.history.events.whereType<AddHistory>().single.tab,
      same(tab),
    );
    expect(tab.options.query, 'השבת אבדה');
    expect(tab.createdResultsBloc, isNull);
  });

  testWidgets('לחיצה על סמל החיפוש בשדה החכם מתחילה חיפוש', (tester) async {
    final harness = await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
    );
    await tester.tap(_semanticSegment);
    await tester.pumpAndSettle();
    await tester.enterText(_queryField, 'השבת אבדה');
    await tester.tap(find.byKey(const ValueKey('semantic-query-search')));
    await tester.pumpAndSettle();
    final tab =
        harness.addedEvents.whereType<AddTab>().single.tab as SemanticSearchTab;
    addTearDown(tab.dispose);
    expect(tab.options.query, 'השבת אבדה');
  });

  for (final lock in <String?>[null, '/הלכה/id:7']) {
    testWidgets(
      'semantic history: menu restores typed options and scope ($lock)',
      (tester) async {
        final saved = semanticHistory(lockedBookFacet: lock);
        final literal = Bookmark(
          ref: 'צדקה',
          book: TextBook(title: 'צדקה'),
          index: 0,
          isSearch: true,
          searchScopeFacets: const ['/מחשבה'],
        );
        final harness = await pumpDialog(
          tester,
          _availability(SemanticAvailabilityPhase.ready),
          historyEntries: [saved, literal],
        );
        expect(_queryField, findsNothing);
        await chooseHistory(tester, saved.ref);
        expect(
          _queryField,
          findsOneWidget,
          reason: 'Selecting smart history must restore the smart mode.',
        );
        expect(
          tester
              .widget<EditableText>(
                find.descendant(
                  of: _queryField,
                  matching: find.byType(EditableText),
                ),
              )
              .controller
              .text,
          'השבת אבדה',
        );
        expect(harness.addedEvents, isEmpty);
        expect(harness.history.events, isEmpty);
        for (final key in [
          'semantic-include-lexical',
          'semantic-group-identical',
        ]) {
          final chip = tester.widget<FilterChip>(find.byKey(ValueKey(key)));
          expect(chip.selected, isFalse);
        }
        await chooseHistory(tester, literal.ref);
        expect(_queryField, findsOneWidget);
        expect(
          tester
              .widget<EditableText>(
                find.descendant(
                  of: _queryField,
                  matching: find.byType(EditableText),
                ),
              )
              .controller
              .text,
          'צדקה',
        );
        for (final key in [
          'semantic-include-lexical',
          'semantic-group-identical',
        ]) {
          expect(
            tester.widget<FilterChip>(find.byKey(ValueKey(key))).selected,
            isFalse,
          );
        }
        expect(harness.addedEvents, isEmpty);
        expect(harness.history.events, isEmpty);
        await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
        await tester.pumpAndSettle();
        final tab =
            harness.addedEvents.whereType<AddTab>().single.tab
                as SemanticSearchTab;
        addTearDown(tab.dispose);
        expect(tab.options.query, 'צדקה');
        expect(tab.options.facets, [lock ?? '/', '/era/ראשונים']..sort());
        expect(tab.options.includeLexical, isFalse);
        expect(tab.options.groupIdenticalText, isFalse);
        expect(tab.lockedBookFacet, lock);
        expect(harness.history.events.whereType<AddHistory>(), hasLength(1));
      },
    );
  }

  testWidgets(
    'semantic history: restoration waits for availability without lexical fallback',
    (tester) async {
      final saved = semanticHistory();
      final harness = await pumpDialog(
        tester,
        SemanticAvailability.initial,
        historyEntries: [saved],
      );
      await chooseHistory(tester, saved.ref);
      expect(
        _semanticSegment,
        findsOneWidget,
        reason: 'Unverified availability must not turn smart history into a literal query.',
      );
      expect(submitButton(tester).onPressed, isNull);
      expect(harness.addedEvents, isEmpty);
      expect(harness.history.events, isEmpty);
      harness.repository.emit(_availability(SemanticAvailabilityPhase.ready));
      await tester.pumpAndSettle();
      expect(_queryField, findsOneWidget);
      expect(submitButton(tester).onPressed, isNotNull);
      expect(harness.addedEvents, isEmpty);
    },
  );

  testWidgets('חיפוש חכם מההיסטוריה משמר @ שהיה חלק מהשאילתה', (
    tester,
  ) async {
    const query = 'מה פירוש an@example.com';
    final saved = semanticHistory(query: query);
    final harness = await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
      historyEntries: [saved],
    );
    await chooseHistory(tester, saved.ref);
    await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
    await tester.pumpAndSettle();

    final tab =
        harness.addedEvents.whereType<AddTab>().single.tab as SemanticSearchTab;
    addTearDown(tab.dispose);
    expect(tab.options.query, query);
    expect(tab.options.facets, ['/', '/era/ראשונים']);
  });

  testWidgets(
    'semantic history: editing a locked book filters incompatible entries',
    (tester) async {
      const lock = '/הלכה/id:7';
      final tab = SemanticSearchTab(
        options: const SemanticQueryOptions(query: 'שאלה קודמת'),
        lockedBookFacet: lock,
        createResultsBloc: (_) =>
            buildResultsBloc(source: null, recorder: RecordingRecorder()),
      );
      addTearDown(tab.dispose);
      final matching = semanticHistory(lockedBookFacet: lock);
      final other = semanticHistory(
        query: 'ספר אחר',
        lockedBookFacet: '/הלכה/id:8',
      );
      final global = semanticHistory(query: 'כל הספרייה');
      final harness = await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        editTab: tab,
        historyEntries: [matching, other, global],
      );
      await tester.tap(find.byTooltip('היסטוריית חיפושים'));
      await tester.pumpAndSettle();
      expect(
        find.text(other.ref),
        findsNothing,
        reason: 'History cannot change the edited tab book owner.',
      );
      expect(find.text(global.ref), findsNothing);
      await tester.tap(find.text(matching.ref));
      await tester.pumpAndSettle();
      expect(tab.options.query, 'שאלה קודמת');
      await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
      await tester.pumpAndSettle();
      expect(tab.options.query, 'השבת אבדה');
      expect(tab.options.facets, ['/era/ראשונים', lock]);
      expect(tab.lockedBookFacet, lock);
      expect(harness.addedEvents, isEmpty);
      expect(harness.history.events.whereType<AddHistory>(), hasLength(1));
    },
  );

  testWidgets('בורר המצב: מקטעים באותו גובה, והסבר המצב החכם ב-tooltip', (
    tester,
  ) async {
    await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.consentRequired, consent: false),
    );

    double heightOf(Finder label) => tester
        .getSize(
          find.ancestor(of: label, matching: find.byType(InkWell)).first,
        )
        .height;
    // התווית של המצב החכם לפי המפתח: בגופן הבדיקות היא נכנסת רק כ"חכם".
    final heights = {
      for (final label in ['מדויק', 'מתקדם', 'מקורב'])
        label: heightOf(find.text(label)),
      'חכם': heightOf(_semanticSegment),
    };
    expect(heights.values.toSet(), hasLength(1), reason: '$heights');

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Tooltip &&
            (widget.message ?? '').startsWith('חיפוש חכם (ניסיוני)'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('חכם שמיש מסתיר את "מקורב" (#6679)', (tester) async {
    await pumpDialog(tester, _availability(SemanticAvailabilityPhase.ready));
    expect(find.text('מקורב'), findsNothing);
    expect(find.text('מתקדם'), findsOneWidget);
  });

  testWidgets('בלי נתוני חכם "מקורב" נשאר בבורר (#6679)', (tester) async {
    await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.needsDownload),
    );
    expect(find.text('מקורב'), findsOneWidget);
  });

  testWidgets('בעריכת חיפוש מקורב שמור המצב נשאר בבורר (#6679)', (
    tester,
  ) async {
    final tab = SearchingTab.newSearch('חיפוש', 'צדקה', mode: SearchMode.fuzzy);
    addTearDown(tab.dispose);
    await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
      editTab: tab,
    );
    expect(find.text('מקורב'), findsOneWidget);
    await tester.tap(find.text('מתקדם'));
    await tester.pumpAndSettle();
    expect(find.text('מקורב'), findsNothing);
    expect(tab.searchBloc.state.configuration.searchMode, SearchMode.fuzzy);
  });

  testWidgets('רשומת היסטוריה במקורב נשארת במקורב כשהחכם שמיש (#7686)', (
    tester,
  ) async {
    final saved = Bookmark(
      ref: 'צדקה',
      book: TextBook(title: 'צדקה'),
      index: 0,
      isSearch: true,
      searchMode: SearchMode.fuzzy,
    );
    final harness = await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
      historyEntries: [saved],
    );
    expect(find.text('מקורב'), findsNothing);
    await chooseHistory(tester, saved.ref);
    expect(find.text('מקורב'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
    await tester.pumpAndSettle();
    final tab =
        harness.addedEvents.whereType<AddTab>().single.tab as SearchingTab;
    addTearDown(tab.dispose);
    expect(tab.searchBloc.state.configuration.searchMode, SearchMode.fuzzy);
  });

  testWidgets('חיפוש חדש במצב מקורב: חכם שמיש מעביר למדויק (#7686)', (
    tester,
  ) async {
    await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
      initialMode: SearchMode.fuzzy,
    );
    expect(find.text('מקורב'), findsNothing);
  });

  testWidgets('טאב קיים במצב מקורב: חכם שמיש מעביר אותו למדויק (#7686)', (
    tester,
  ) async {
    final tab = SearchingTab.newSearch('חיפוש', 'צדקה', mode: SearchMode.fuzzy);
    addTearDown(tab.dispose);
    await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
      initialMode: null,
      existingTab: tab,
    );
    expect(find.text('מקורב'), findsNothing);
    expect(tab.searchBloc.state.configuration.searchMode, SearchMode.exact);
  });

  testWidgets('בלי נתוני חכם חיפוש חדש נשאר במקורב (#7686)', (tester) async {
    final tab = SearchingTab.newSearch('חיפוש', 'צדקה', mode: SearchMode.fuzzy);
    addTearDown(tab.dispose);
    await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.needsDownload),
      initialMode: null,
      existingTab: tab,
    );
    expect(find.text('מקורב'), findsOneWidget);
    expect(tab.searchBloc.state.configuration.searchMode, SearchMode.fuzzy);
  });

  testWidgets('בורר המצב בארבעה מקטעים אינו גולש במסך צר', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await pumpDialog(tester, _availability(SemanticAvailabilityPhase.ready));

    expect(tester.takeException(), isNull);
    expect(_semanticSegment, findsOneWidget);
  });

  testWidgets(
    'בטופס החכם: אייקון חיפוש רגיל; ניקוי רק עם טקסט, ובשדה הרגיל תמיד',
    (
      tester,
    ) async {
      await pumpDialog(tester, _availability(SemanticAvailabilityPhase.ready));
      final lexicalClear = find.descendant(
        of: find.byType(EnhancedSearchField),
        matching: find.byIcon(FluentIcons.dismiss_24_regular),
      );
      final clear = find.byKey(const ValueKey('semantic-query-clear'));
      expect(lexicalClear, findsOneWidget);

      await tester.enterText(find.byType(EditableText).first, 'צדקה');
      await tester.pump();
      expect(lexicalClear, findsOneWidget);

      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: _queryField,
          matching: find.byIcon(OtzariaIcons.search_24_regular),
        ),
        findsOneWidget,
      );
      // אייקון המצב החכם רק במקטע (כשיש לו מקום), לא בשדה.
      expect(
        find.descendant(
          of: _queryField,
          matching: find.byIcon(OtzariaIcons.search_in_star_24_regular),
        ),
        findsNothing,
      );
      expect(clear, findsOneWidget);

      await tester.tap(clear);
      await tester.pump();
      expect(clear, findsNothing);
    },
  );

  group('נראות המצב', () {
    testWidgets('בשחרור, כשהמצב מוסתר — אין מקטע רביעי', (tester) async {
      await pumpDialog(
        tester,
        _availability(
          SemanticAvailabilityPhase.hidden,
          hiddenReason: SemanticHiddenReason.engineNotInBuild,
        ),
      );
      expect(_semanticSegment, findsNothing);
    });

    testWidgets('בשחרור, כשנדרשת הסכמה — המקטע מוצג', (tester) async {
      await pumpDialog(
        tester,
        _availability(
          SemanticAvailabilityPhase.consentRequired,
          consent: false,
        ),
      );
      expect(_semanticSegment, findsOneWidget);
    });

    testWidgets('בפיתוח, מוסתר ועם הסכמה — תצוגה מקדימה עם באנר', (
      tester,
    ) async {
      await pumpDialog(
        tester,
        _availability(
          SemanticAvailabilityPhase.hidden,
          hiddenReason: SemanticHiddenReason.engineNotInBuild,
        ),
        debug: true,
      );
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();

      expect(_debugBanner, findsOneWidget);
      expect(_queryField, findsOneWidget);
      expect(submitButton(tester).onPressed, isNotNull);
    });

    testWidgets('בפיתוח, מוסתר בלי הסכמה — קודם מסך ההסכמה', (tester) async {
      await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.hidden, consent: false),
        debug: true,
      );
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();

      expect(_consentCard, findsOneWidget);
      expect(_queryField, findsNothing);
      expect(_debugBanner, findsNothing);
    });
  });

  group('שער ההסכמה', () {
    testWidgets('בלי הסכמה אין שדה חיפוש וכפתור החיפוש מושבת', (tester) async {
      final harness = await pumpDialog(
        tester,
        _availability(
          SemanticAvailabilityPhase.consentRequired,
          consent: false,
        ),
      );
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();

      expect(_consentCard, findsOneWidget);
      expect(_queryField, findsNothing);
      expect(submitButton(tester).onPressed, isNull);
      verifyNever(() => harness.tabs.add(any()));

      await tester.tap(find.byKey(const ValueKey('semantic-consent-grant')));
      await tester.pumpAndSettle();
      expect(harness.consent.consent, SearchFeedbackConsent.granted);
    });

    testWidgets('"לא עכשיו" רושם סירוב וחוזר לחיפוש הרגיל', (tester) async {
      final harness = await pumpDialog(
        tester,
        _availability(
          SemanticAvailabilityPhase.consentRequired,
          consent: false,
        ),
      );
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('semantic-consent-decline')));
      await tester.pumpAndSettle();

      expect(harness.consent.consent, SearchFeedbackConsent.declined);
      expect(_consentCard, findsNothing);
    });
  });

  group('כרטיס המצב', () {
    testWidgets('הורדה מפורשת בלבד, ממקש "הורד"', (tester) async {
      final harness = await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.needsDownload),
      );
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();

      expect(_statusCard, findsOneWidget);
      expect(_queryField, findsNothing);
      expect(harness.repository.downloads, 0);
      await tester.tap(find.byKey(const ValueKey('semantic-status-download')));
      await tester.pumpAndSettle();
      expect(harness.repository.downloads, 1);
    });

    testWidgets('בזמן הורדה — התקדמות וביטול', (tester) async {
      final harness = await pumpDialog(
        tester,
        _availability(
          SemanticAvailabilityPhase.downloading,
          progress: const SemanticDownloadProgress(
            item: SemanticDownloadItem.vectors,
            receivedBytes: 25,
            totalBytes: 100,
            step: 2,
            stepCount: 3,
          ),
        ),
      );
      await tester.tap(_semanticSegment);
      await tester.pump();

      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(
        find.text('מוריד את נתוני החיפוש (25%)'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('semantic-status-cancel')));
      await tester.pump();
      expect(harness.repository.cancels, 1);
    });

    testWidgets('בדיקת קבצים שהוכנו מראש — שלב בלי אחוז ופס בלי ערך', (
      tester,
    ) async {
      await pumpDialog(
        tester,
        _availability(
          SemanticAvailabilityPhase.downloading,
          progress: const SemanticDownloadProgress(
            item: SemanticDownloadItem.vectors,
            receivedBytes: 25,
            totalBytes: 100,
            step: 2,
            stepCount: 3,
            checking: true,
          ),
        ),
      );
      await tester.tap(_semanticSegment);
      await tester.pump();

      expect(
        find.text('בודק את הקבצים שהוכנו מראש'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        isNull,
      );
    });

    testWidgets('כשל — ההודעה העברית וניסיון חוזר', (tester) async {
      final harness = await pumpDialog(
        tester,
        _availability(
          SemanticAvailabilityPhase.failed,
          failure: const SemanticFailure(SemanticFailureKind.network),
        ),
      );
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();

      expect(
        find.text('ההורדה נכשלה בגלל בעיית רשת. נסו שוב מאוחר יותר.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('semantic-status-retry')));
      await tester.pumpAndSettle();
      expect(harness.repository.downloads, 1);
    });

    testWidgets('נתונים שאינם תואמים — כפתור "הורד מחדש" (#3689)', (
      tester,
    ) async {
      final harness = await pumpDialog(
        tester,
        _availability(
          SemanticAvailabilityPhase.failed,
          failure: const SemanticFailure(
            SemanticFailureKind.artifactIncompatible,
            '',
            'text.line_text_version',
          ),
        ),
      );
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('semantic-status-retry')), findsNothing);
      await tester.tap(find.text('הורד מחדש'));
      await tester.pumpAndSettle();
      expect(harness.repository.downloads, 1);
    });
  });

  testWidgets('כשהכול מוכן — שליחה פותחת כרטיסיית תוצאות סמנטית', (
    tester,
  ) async {
    final harness = await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
    );
    await tester.tap(_semanticSegment);
    await tester.pumpAndSettle();
    await tester.enterText(_queryField, 'כבוד אב ואם');
    await tester.tap(
      find.byKey(const ValueKey('semantic-include-lexical')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
    await tester.pumpAndSettle();

    final added = verify(
      () => harness.tabs.add(captureAny()),
    ).captured.whereType<AddTab>().single;
    final tab = added.tab as SemanticSearchTab;
    addTearDown(tab.dispose);
    expect(tab.options.query, 'כבוד אב ואם');
    expect(tab.options.includeLexical, isFalse);
    expect(tab.options.groupIdenticalText, isTrue);
    expect(tab.options.facets, ['/']);
    verify(
      () => harness.navigation.add(const NavigateToScreen(Screen.search)),
    ).called(1);
    expect(tab.runOnFirstShow, isTrue);
  });

  testWidgets('בלי מצב מבוקש — נפתח במצב הסמנטי שנזכר', (tester) async {
    SearchDefaults.rememberSessionSemantic(true);
    addTearDown(() => SearchDefaults.rememberSessionSemantic(false));
    await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
      initialMode: null,
    );
    expect(_queryField, findsOneWidget);
  });

  testWidgets('מצב מבוקש במפורש גובר על זיכרון הסשן', (tester) async {
    SearchDefaults.rememberSessionSemantic(true);
    addTearDown(() => SearchDefaults.rememberSessionSemantic(false));
    await pumpDialog(tester, _availability(SemanticAvailabilityPhase.ready));
    expect(_queryField, findsNothing);
  });

  testWidgets('טאב זמני מבחוץ (איתור/ספרייה) נסגר אחרי שליחה סמנטית', (
    tester,
  ) async {
    // הטאב מבחוץ גובר על זיכרון הסשן — ולכן הדיאלוג נפתח לא סמנטי.
    SearchDefaults.rememberSessionSemantic(true);
    addTearDown(() => SearchDefaults.rememberSessionSemantic(false));
    final existing = SearchingTab('חיפוש', 'צדקה');
    final harness = await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
      initialMode: null,
      existingTab: existing,
    );
    expect(_queryField, findsNothing);
    await tester.tap(_semanticSegment);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
    await tester.pumpAndSettle();

    final added = verify(
      () => harness.tabs.add(captureAny()),
    ).captured.whereType<AddTab>().single;
    addTearDown(added.tab.dispose);
    expect(existing.searchBloc.isClosed, isTrue);
  });
  testWidgets('סגירת הדיאלוג בזמן שמירת ההסכמה אינה שולחת אירוע מאוחר', (
    tester,
  ) async {
    final consent = _DelayedConsent();
    await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.consentRequired, consent: false),
      injectedConsent: consent,
    );
    await tester.tap(_semanticSegment);
    await tester.pumpAndSettle();
    final dialogState = tester.state(find.byType(SearchDialog));
    final capturedBloc = tester
        .widgetList<BlocBuilder<SemanticSearchBloc, SemanticSearchState>>(
          find.byType(BlocBuilder<SemanticSearchBloc, SemanticSearchState>),
        )
        .first
        .bloc!;
    final callback = tester
        .widget<ActionButton>(
          find.byKey(const ValueKey('semantic-consent-grant')),
        )
        .onPressed!;
    final pendingGrant = (callback as dynamic)() as Future<void>;
    await tester.pump();
    Navigator.of(tester.element(find.byType(SearchDialog))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(SearchDialog), findsNothing);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() async {
      for (var i = 0; i < 20 && !capturedBloc.isClosed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();

    expect(dialogState.mounted, isFalse);
    expect(capturedBloc.isClosed, isTrue);
    final completionCheck = expectLater(pendingGrant, completes);
    consent.pending.complete();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await completionCheck;
    expect(tester.takeException(), isNull);
  });
  testWidgets('חיפוש חכם בכל הספרייה נשלח בזמן שסריקת הכיסוי ממתינה', (
    tester,
  ) async {
    final harness = await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
    );
    final gate = harness.repository.coverageGate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    await tester.tap(_semanticSegment);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('semantic-include-lexical')));
    await tester.pumpAndSettle();

    await tester.enterText(_queryField, 'בריאת העולם');
    await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
    await tester.pump(const Duration(milliseconds: 300));

    final tab =
        harness.addedEvents.whereType<AddTab>().single.tab as SemanticSearchTab;
    addTearDown(tab.dispose);
    expect(tab.options.facets, ['/']);
    expect(tab.options.includeLexical, isFalse);
    gate.complete();
    await tester.pumpAndSettle();
  });

  for (final changeMode in [false, true]) {
    testWidgets(
      'שינוי ${changeMode ? "מצב" : "שאילתה"} מבטל שליחה שממתינה לכיסוי',
      (tester) async {
        final harness = await pumpDialog(
          tester,
          _availability(SemanticAvailabilityPhase.ready),
        );
        final gate = harness.repository.coverageGate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        await tester.tap(_semanticSegment);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('semantic-include-lexical')),
        );
        await tester.pumpAndSettle();
        tester
            .widget<SearchScopeMenuButton>(find.byType(SearchScopeMenuButton))
            .onChanged({'/הלכה'});
        await tester.enterText(_queryField, 'שאילתה ראשונה');
        await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
        await tester.pump();
        expect(submitButton(tester).isLoading, isTrue);

        if (changeMode) {
          await tester.tap(find.text('מדויק'));
          await tester.pump();
          await tester.tap(_semanticSegment);
        } else {
          await tester.enterText(_queryField, 'שאילתה אחרת');
        }
        gate.complete();
        await tester.pumpAndSettle();

        expect(harness.addedEvents.whereType<AddTab>(), isEmpty);
        expect(submitButton(tester).isLoading, isFalse);
      },
    );
  }

  testWidgets('עריכת חיפוש מתוך ספר שומרת את ההיקף ואת השאילתה עם @', (
    tester,
  ) async {
    const bookFacet = '/תנ״ך/id:1';
    final tab = SemanticSearchTab(
      options: const SemanticQueryOptions(query: 'בריאה', facets: [bookFacet]),
      lockedBookFacet: bookFacet,
      createResultsBloc: (_) =>
          buildResultsBloc(source: null, recorder: RecordingRecorder()),
    );
    addTearDown(tab.dispose);
    await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
      editTab: tab,
    );

    expect(find.byType(SearchScopeMenuButton), findsNothing);
    expect(find.text('מדויק'), findsNothing);
    await tester.enterText(_queryField, 'בריאת העולם@הלכה');
    await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
    await tester.pumpAndSettle();

    expect(tab.options.query, 'בריאת העולם@הלכה');
    expect(tab.options.facets, [bookFacet]);
  });

  testWidgets('ספר יחיד, ספר אישי וממד נשלחים כמו שהם בחיפוש משולב', (
    tester,
  ) async {
    final harness = await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
    );
    await tester.tap(_semanticSegment);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SearchScopeMenuButton>(find.byType(SearchScopeMenuButton))
          .officialBooksOnly,
      isFalse,
    );
    final facet = FacetHelper.buildBookFacet(
      '/הלכה',
      TextBook(id: 1, title: 'ספר 1'),
    );
    final hint = find.byKey(const ValueKey('semantic-narrow-scope-hint'));
    expect(hint, findsOneWidget);
    tester
        .widget<SearchScopeMenuButton>(find.byType(SearchScopeMenuButton))
        .onChanged({facet, '/author/רש״י', '/uid:4'});
    await tester.pumpAndSettle();
    expect(hint, findsNothing);
    expect(submitButton(tester).onPressed, isNotNull);
    const rawQuery = '  כָּבוֹד אב  ';
    await tester.enterText(_queryField, rawQuery);
    await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
    await tester.pumpAndSettle();
    final tab =
        verify(
              () => harness.tabs.add(captureAny()),
            ).captured.whereType<AddTab>().single.tab
            as SemanticSearchTab;
    addTearDown(tab.dispose);
    expect(tab.options.facets, ['/author/רש״י', '/uid:4', facet]);
    expect(tab.options.query, rawQuery);
  });
  testWidgets('תחביר @ מצמצם את החיפוש החכם לקטגוריה ונמחק מהשאילתה', (
    tester,
  ) async {
    final library = Library(
      categories: [
        Category(
          title: 'הלכה',
          description: '',
          shortDescription: '',
          order: 0,
          subCategories: const [],
          books: [TextBook(id: 1, title: 'ספר 1')],
          parent: null,
        ),
      ],
    );
    final harness = await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
      library: library,
    );
    await tester.tap(_semanticSegment);
    await tester.pumpAndSettle();
    await tester.enterText(_queryField, 'חסד@הלכה');
    await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
    await tester.pumpAndSettle();
    final tab =
        verify(
              () => harness.tabs.add(captureAny()),
            ).captured.whereType<AddTab>().single.tab
            as SemanticSearchTab;
    addTearDown(tab.dispose);
    expect(tab.options.query, 'חסד');
    expect(tab.options.facets, ['/הלכה']);
  });
  group('תחביר @ שומר על ההיקף המפורש', () {
    Library scopeLibrary({String? author}) {
      Category category(String title, List<Book> books) {
        final result = Category(
          title: title,
          description: '',
          shortDescription: '',
          order: 0,
          subCategories: const [],
          books: books,
          parent: null,
        );
        return result;
      }

      return Library(
        categories: [
          category('הלכה', [
            TextBook(
              id: 1,
              title: 'ספר רשמי',
              author: author,
              categoryPath: '/הלכה',
            ),
            TextBook(id: 5, title: 'שם משותף', categoryPath: '/הלכה'),
            TextBook(
              id: 6,
              title: 'שם משותף',
              categoryPath: '/הלכה',
              source: BookSource.user,
            ),
            TextBook(
              id: 2,
              title: 'מחברת פרטית',
              author: author,
              categoryPath: '/הלכה',
              source: BookSource.user,
            ),
            PdfBook(
              title: 'קובץ סרוק',
              categoryPath: '/הלכה',
              path: '/tmp/library/scan.pdf',
            ),
          ]),
          category('תנ״ך', [
            TextBook(id: 7, title: 'בראשית', categoryPath: '/תנ״ך'),
          ]),
          category('ספריית אוצריא', [TextBook(id: 4, title: 'ספר כולל')]),
          category('אוסף נוסף', [
            TextBook(
              id: 3,
              title: 'ספר מצורף',
              categoryPath: '/אוסף נוסף',
              source: BookSource.attached('lib'),
            ),
          ]),
        ],
      );
    }

    const unsupportedMessage =
        'הצמצום המבוקש אינו נתמך במלואו בחיפוש החכם. בחרו צמצום אחר או עברו לחיפוש רגיל.';

    for (final (query, coverage, expected) in [
      ('חסד@נפתלי צבי', {'id:1'}, ['/הלכה/id:1']),
      ('חסד@מחברת פרטית@נפתלי צבי', {'id:1'}, <String>[]),
      ('חסד@נפתלי צבי@בראשית', {'id:7'}, <String>[]),
    ]) {
      testWidgets('בחירת מחבר בחיפוש חכם בלבד: $query', (tester) async {
        final harness = await pumpDialog(
          tester,
          _availability(SemanticAvailabilityPhase.ready),
          library: scopeLibrary(author: 'נפתלי צבי'),
          showMessages: true,
        );
        harness.repository.coveredFilePaths = coverage;
        await tester.tap(_semanticSegment);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('semantic-include-lexical')),
        );
        await tester.enterText(_queryField, query);
        await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
        await tester.pumpAndSettle();

        if (expected.isEmpty) {
          expect(harness.addedEvents, isEmpty);
          expect(find.text(unsupportedMessage), findsOneWidget);
          UiSnack.hide();
          await tester.pump();
        } else {
          final tab =
              harness.addedEvents.whereType<AddTab>().single.tab
                  as SemanticSearchTab;
          addTearDown(tab.dispose);
          expect(tab.options.facets, expected);
        }
      });
    }

    testWidgets('סינון ספרים פתוח מתעדכן בלי לאבד הקלדה כשהכיסוי מגיע', (
      tester,
    ) async {
      expect(await tester.runAsync(tryInitSearchEngine), isTrue);
      final harness = await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        library: scopeLibrary(),
      );
      final gate = harness.repository.coverageGate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      harness.repository.coveredFilePaths = {'uid:2', 'db:lib:3'};

      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('semantic-include-lexical')));
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(SearchScopeMenuButton),
        matching: find.byType(EditableText),
      );
      await tester.enterText(field, 'מחברת');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('מחברת פרטית'), findsNothing);

      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final editable = tester.widget<EditableText>(field);
      expect(editable.controller.text, 'מחברת');
      expect(editable.focusNode.hasFocus, isTrue);
      expect(find.text('מחברת פרטית'), findsOneWidget);
      await tester.enterText(field, 'ספר');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('ספר מצורף'), findsOneWidget);
      expect(find.text('ספר רשמי'), findsNothing);
    });

    testWidgets('היקף משולב שומר ספרים אישיים ומצורפים (issue #2538)', (
      tester,
    ) async {
      final harness = await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        library: scopeLibrary(),
      );
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();
      final picker = tester.widget<SearchScopeMenuButton>(
        find.byType(SearchScopeMenuButton),
      );
      expect(picker.officialBooksOnly, isFalse);
      picker.onChanged({'/הלכה/uid:2', '/אוסף נוסף/db:lib:3'});
      await tester.enterText(_queryField, 'טקסט לחיפוש');
      await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
      await tester.pumpAndSettle();
      final tab =
          harness.addedEvents.whereType<AddTab>().single.tab
              as SemanticSearchTab;
      addTearDown(tab.dispose);
      expect(tab.options.includeLexical, isTrue);
      expect(tab.options.facets, ['/אוסף נוסף/db:lib:3', '/הלכה/uid:2']);
    });

    testWidgets('התאמת @ לשם רשמי ואישי אינה חוסמת חיפוש משולב (issue #3956)', (
      tester,
    ) async {
      final harness = await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        library: scopeLibrary(),
      );
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();
      await tester.enterText(_queryField, 'טקסט לחיפוש@שם משותף');
      await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
      await tester.pumpAndSettle();
      final tab =
          harness.addedEvents.whereType<AddTab>().single.tab
              as SemanticSearchTab;
      addTearDown(tab.dispose);
      expect(tab.options.query, 'טקסט לחיפוש');
      expect(tab.options.facets, ['/הלכה/id:5', '/הלכה/uid:6']);
    });

    testWidgets('כיבוי התאמה מילולית אינו מרחיב היקף אישי (issue #2538)', (
      tester,
    ) async {
      final harness = await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        library: scopeLibrary(),
        showMessages: true,
      );
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();
      tester
          .widget<SearchScopeMenuButton>(find.byType(SearchScopeMenuButton))
          .onChanged({'/הלכה/uid:2'});
      await tester.tap(find.byKey(const ValueKey('semantic-include-lexical')));
      await tester.enterText(_queryField, 'טקסט לחיפוש');
      await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
      await tester.pumpAndSettle();
      for (final event in harness.addedEvents.whereType<AddTab>()) {
        addTearDown(event.tab.dispose);
      }
      expect(harness.addedEvents, isEmpty);
      expect(find.text(unsupportedMessage), findsOneWidget);
      expect(
        tester
            .widget<SearchScopeMenuButton>(find.byType(SearchScopeMenuButton))
            .selected,
        {'/הלכה/uid:2'},
      );
      UiSnack.hide();
      await tester.tap(find.byKey(const ValueKey('semantic-include-lexical')));
      await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
      await tester.pumpAndSettle();
      final tab =
          harness.addedEvents.whereType<AddTab>().single.tab
              as SemanticSearchTab;
      addTearDown(tab.dispose);
      expect(tab.options.facets, ['/הלכה/uid:2']);
    });

    for (final suffix in [
      '@מחברת פרטית',
      '@שם משותף',
      '@ספר מצורף',
      '@אוסף נוסף',
      '@קובץ סרוק',
      '@ספר רשמי@מחברת פרטית',
      '@הלכה@ספר מצורף',
      '@ספריית אוצריא@מחברת פרטית',
    ]) {
      testWidgets('צמצום לא נתמך $suffix נעצר ואפשר לתקן ולהגיש', (
        tester,
      ) async {
        final harness = await pumpDialog(
          tester,
          _availability(SemanticAvailabilityPhase.ready),
          library: scopeLibrary(),
          showMessages: true,
        );
        await tester.tap(_semanticSegment);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('semantic-include-lexical')),
        );
        await tester.pumpAndSettle();
        tester
            .widget<SearchScopeMenuButton>(find.byType(SearchScopeMenuButton))
            .onChanged({'/הלכה', '/era/ראשונים'});
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('semantic-narrow-scope-hint')),
          findsNothing,
        );
        final rawQuery = 'חסד$suffix';
        await tester.enterText(_queryField, rawQuery);
        await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
        await tester.pumpAndSettle();
        final added = harness.addedEvents;
        for (final event in added.whereType<AddTab>()) {
          addTearDown(event.tab.dispose);
        }
        expect(
          added,
          isEmpty,
          reason: added
              .whereType<AddTab>()
              .map((event) => (event.tab as SemanticSearchTab).options.facets)
              .toString(),
        );
        verifyNever(() => harness.navigation.add(any()));
        expect(find.byType(SearchDialog), findsOneWidget);
        expect(find.text(unsupportedMessage), findsOneWidget);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText).first)
              .controller
              .text,
          rawQuery,
        );
        expect(
          tester
              .widget<SearchScopeMenuButton>(find.byType(SearchScopeMenuButton))
              .selected,
          {'/הלכה', '/era/ראשונים'},
        );
        UiSnack.hide();
        await tester.enterText(_queryField, 'חסד@ספר רשמי');
        await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
        await tester.pumpAndSettle();
        final tab =
            verify(
                  () => harness.tabs.add(captureAny()),
                ).captured.whereType<AddTab>().single.tab
                as SemanticSearchTab;
        addTearDown(tab.dispose);
        expect(tab.options.query, 'חסד');
        expect(tab.options.facets, ['/era/ראשונים', '/הלכה/id:1']);
      });
    }

    for (final sample in [
      (
        raw: 'חסד@ספריית אוצריא@ספר רשמי',
        query: 'חסד',
        facets: ['/', '/era/ראשונים'],
      ),
      (raw: 'חסד@הלכה', query: 'חסד', facets: ['/era/ראשונים', '/הלכה']),
      (
        raw: 'חסד@ספר רשמי',
        query: 'חסד',
        facets: ['/era/ראשונים', '/הלכה/id:1'],
      ),
      (
        raw: 'חסד@הלכה@ספר רשמי',
        query: 'חסד',
        facets: ['/era/ראשונים', '/הלכה', '/הלכה/id:1'],
      ),
      (
        raw: 'חסד@ספר רשמי@@ספר רשמי@',
        query: 'חסד',
        facets: ['/era/ראשונים', '/הלכה/id:1'],
      ),
      (raw: 'חסד@', query: 'חסד', facets: ['/era/ראשונים', '/תנ״ך']),
      (
        raw: '  כָּבוֹד אב  ',
        query: '  כָּבוֹד אב  ',
        facets: ['/era/ראשונים', '/תנ״ך'],
      ),
    ]) {
      testWidgets('צמצום תקין ${sample.raw} שומר על ממדים', (tester) async {
        final harness = await pumpDialog(
          tester,
          _availability(SemanticAvailabilityPhase.ready),
          library: scopeLibrary(),
          showMessages: true,
        );
        await tester.tap(_semanticSegment);
        await tester.pumpAndSettle();
        tester
            .widget<SearchScopeMenuButton>(find.byType(SearchScopeMenuButton))
            .onChanged({'/תנ״ך', '/era/ראשונים'});
        await tester.enterText(_queryField, sample.raw);
        await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
        await tester.pumpAndSettle();
        final tab =
            verify(
                  () => harness.tabs.add(captureAny()),
                ).captured.whereType<AddTab>().single.tab
                as SemanticSearchTab;
        addTearDown(tab.dispose);
        expect(tab.options.query, sample.query);
        expect(tab.options.facets, sample.facets);
      });
    }

    for (final raw in [
      'חסד@שם חסר לגמרי',
      'חסד@ספר רשמי@שם חסר לגמרי',
      '@הלכה',
      '@@',
    ]) {
      testWidgets('צמצום שגוי או שאילתה ריקה $raw אינם נשלחים', (tester) async {
        final harness = await pumpDialog(
          tester,
          _availability(SemanticAvailabilityPhase.ready),
          library: scopeLibrary(),
          showMessages: true,
        );
        await tester.tap(_semanticSegment);
        await tester.pumpAndSettle();
        await tester.enterText(_queryField, raw);
        await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
        await tester.pumpAndSettle();
        verifyNever(() => harness.tabs.add(any()));
        expect(find.byType(SearchDialog), findsOneWidget);
        expect(
          find.text(
            raw.startsWith('@')
                ? LibraryMessages.emptySearchQuery
                : LibraryMessages.categoryOrBookNotFound(['שם חסר לגמרי']),
          ),
          findsOneWidget,
        );
        UiSnack.hide();
        await tester.pump();
      });
    }

    testWidgets('בחירה מההיסטוריה משאירה את היקף החיפוש החכם', (
      tester,
    ) async {
      final tab = SemanticSearchTab(
        options: const SemanticQueryOptions(
          query: 'צדקה',
          facets: ['/הלכה', '/era/ראשונים'],
          includeLexical: false,
          groupIdenticalText: false,
        ),
        createResultsBloc: (_) =>
            buildResultsBloc(source: null, recorder: RecordingRecorder()),
      );
      addTearDown(tab.dispose);
      await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        editTab: tab,
        library: scopeLibrary(),
        historyEntries: [
          Bookmark(
            ref: 'חסד',
            book: TextBook(title: 'חסד'),
            index: 0,
            isSearch: true,
            searchScopeFacets: const ['/הלכה/uid:2'],
          ),
        ],
      );
      await tester.tap(find.byTooltip('היסטוריית חיפושים'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(searchHistoryMenuKey),
          matching: find.text('חסד'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
      await tester.pumpAndSettle();

      expect(tab.options.query, 'חסד');
      expect(tab.options.facets, ['/era/ראשונים', '/הלכה']);
    });

    testWidgets('עריכת חיפוש חכם אינה מחליפה את ההיקף כשהצמצום לא נתמך', (
      tester,
    ) async {
      final tab = SemanticSearchTab(
        options: const SemanticQueryOptions(
          query: 'צדקה',
          facets: ['/הלכה', '/era/ראשונים'],
          includeLexical: false,
          groupIdenticalText: false,
        ),
        createResultsBloc: (_) =>
            buildResultsBloc(source: null, recorder: RecordingRecorder()),
      );
      addTearDown(tab.dispose);
      final harness = await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        editTab: tab,
        library: scopeLibrary(),
        showMessages: true,
      );
      await tester.enterText(_queryField, 'חסד@מחברת פרטית');
      await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
      await tester.pumpAndSettle();
      expect(tab.options.query, 'צדקה');
      expect(tab.options.facets, ['/הלכה', '/era/ראשונים']);
      expect(find.text(unsupportedMessage), findsOneWidget);
      UiSnack.hide();
      await tester.enterText(_queryField, 'חסד@ספר רשמי');
      await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
      await tester.pumpAndSettle();
      verifyNever(() => harness.tabs.add(any()));
      expect(tab.options.query, 'חסד');
      expect(tab.options.facets, ['/era/ראשונים', '/הלכה/id:1']);
      expect(tab.options.includeLexical, isFalse);
      expect(tab.options.groupIdenticalText, isFalse);
    });
  });

  testWidgets(
    'קביעת המצב החכם כברירת מחדל — בלי סימון אפשרויות (issue #5185)',
    (tester) async {
      addTearDown(() => SearchDefaults.rememberSessionSemantic(false));
      await pumpDialog(tester, _availability(SemanticAvailabilityPhase.ready));
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('search-dialog-defaults-menu')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('search-dialog-default-mode')),
      );
      await tester.pumpAndSettle();
      expect(find.text('כולל האפשרויות הנוכחיות'), findsNothing);
      await tester.tap(find.text('קבע כברירת מחדל'));
      await tester.pumpAndSettle();
      expect(SearchDefaults.loadSemanticDefault(), isTrue);
      expect(SearchDefaults.loadDistanceDefault(SearchMode.exact), 0);
    },
  );

  testWidgets('בשדה החיפוש החכם יש ניקוי והיסטוריה', (tester) async {
    await pumpDialog(tester, _availability(SemanticAvailabilityPhase.ready));
    await tester.tap(_semanticSegment);
    await tester.pumpAndSettle();
    final clear = find.byKey(const ValueKey('semantic-query-clear'));
    expect(find.byTooltip('היסטוריית חיפושים'), findsOneWidget);
    await tester.enterText(_queryField, 'צדקה');
    await tester.pump();
    await tester.tap(clear);
    await tester.pump();
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller
          .text,
      isEmpty,
    );
    expect(clear, findsNothing);
  });

  testWidgets('עזרה לניסוח שאלה ליד השדה, ושאילתה קצרה עדיין נשלחת '
      '(issue #3170)', (tester) async {
    final harness = await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
    );
    await tester.tap(_semanticSegment);
    await tester.pumpAndSettle();

    final help = find.byTooltip('איך לנסח שאלה לחיפוש החכם');
    expect(help, findsOneWidget);
    await tester.tap(help);
    await tester.pumpAndSettle();
    expect(find.textContaining('במילים שלכם'), findsWidgets);
    expect(find.textContaining('פרטים רלוונטיים'), findsOneWidget);
    expect(find.textContaining('15 עד 30 מילים'), findsNothing);
    expect(find.textContaining('דוגמה:'), findsOneWidget);
    await tester.tap(find.byType(ActionButton).last);
    await tester.pumpAndSettle();
    expect(find.textContaining('דוגמה:'), findsNothing);

    // ההמלצה אינה חוסמת: שאילתה של מילה אחת נשלחת כרגיל.
    await tester.enterText(_queryField, 'צדקה');
    await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
    await tester.pumpAndSettle();
    final added = verify(
      () => harness.tabs.add(captureAny()),
    ).captured.whereType<AddTab>().single;
    final tab = added.tab as SemanticSearchTab;
    addTearDown(tab.dispose);
    expect(tab.options.query, 'צדקה');
  });

  testWidgets('מעבר מצבים: הקלדה נקלטת בלי לחיצה על השדה (issue #2536)', (
    tester,
  ) async {
    await pumpDialog(tester, _availability(SemanticAvailabilityPhase.ready));
    await tester.tap(_semanticSegment);
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('צדקה');
    await tester.pump();
    final field = find.descendant(
      of: _queryField,
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(field).controller.text, 'צדקה');

    await tester.tap(find.text('מדויק'));
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('חסד');
    await tester.pump();
    expect(find.text('חסד'), findsOneWidget);
  });

  group('בחירת השאילתה בפתיחת חיפוש חכם (issue #4257)', () {
    setUp(() {
      SearchDefaults.rememberSessionMode(SearchMode.exact);
      SearchDefaults.rememberSessionSemantic(false);
    });

    tearDown(() {
      SearchDefaults.rememberSessionMode(SearchMode.exact);
      SearchDefaults.rememberSessionSemantic(false);
    });

    EditableText queryField(WidgetTester tester) => tester.widget<EditableText>(
      find.descendant(of: _queryField, matching: find.byType(EditableText)),
    );

    testWidgets('פתיחה חוזרת בוחרת את החיפוש הקודם והקלדה מחליפה אותו', (
      tester,
    ) async {
      const previousQuery = 'צדקה לעני';
      Settings.setValue<String>('key-last-search-typing', previousQuery);
      await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        initialMode: null,
      );
      final regular = tester.widget<EditableText>(
        find.descendant(
          of: find.byType(EnhancedSearchField),
          matching: find.byType(EditableText),
        ),
      );
      expect(
        regular.controller.selection,
        TextSelection(baseOffset: 0, extentOffset: previousQuery.length),
      );
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();
      await tester.enterText(_queryField, previousQuery);
      Navigator.of(tester.element(_queryField)).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ElevatedButtonLauncher.launchKey));
      await tester.pumpAndSettle();
      final field = queryField(tester);
      expect(field.focusNode.hasFocus, isTrue);
      expect(field.controller.text, previousQuery);
      expect(
        field.controller.selection,
        TextSelection(baseOffset: 0, extentOffset: previousQuery.length),
      );
      tester.testTextInput.updateEditingValue(
        field.controller.value.replaced(field.controller.selection, 'חסד'),
      );
      await tester.pump();
      expect(field.controller.text, 'חסד');
      expect(Settings.getValue<String>('key-last-search-typing'), 'חסד');
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('השאילתה נבחרת גם כשהטופס מופיע רק אחרי בדיקת הזמינות', (
      tester,
    ) async {
      const previousQuery = 'צדקה לעני';
      Settings.setValue<String>('key-last-search-typing', previousQuery);
      SearchDefaults.rememberSessionSemantic(true);
      final harness = await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.needsDownload),
        initialMode: null,
      );
      expect(_queryField, findsNothing);

      harness.repository.emit(_availability(SemanticAvailabilityPhase.ready));
      await tester.pumpAndSettle();
      final field = queryField(tester);
      expect(field.focusNode.hasFocus, isTrue);
      expect(field.controller.text, previousQuery);
      expect(
        field.controller.selection,
        TextSelection(baseOffset: 0, extentOffset: previousQuery.length),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('בעריכת כרטיסייה נבחרת השאילתה בעותק הדיאלוג בלבד', (
      tester,
    ) async {
      const previousQuery = 'צדקה לעני';
      final tab = SemanticSearchTab(
        options: const SemanticQueryOptions(query: previousQuery),
        createResultsBloc: (_) =>
            buildResultsBloc(source: null, recorder: RecordingRecorder()),
      );
      addTearDown(tab.dispose);
      await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        editTab: tab,
      );
      final field = queryField(tester);
      expect(identical(field.controller, tab.queryController), isFalse);
      expect(field.focusNode.hasFocus, isTrue);
      expect(
        field.controller.selection,
        TextSelection(baseOffset: 0, extentOffset: previousQuery.length),
      );
      tester.testTextInput.updateEditingValue(
        field.controller.value.replaced(field.controller.selection, 'חסד'),
      );
      await tester.pump();
      expect(field.controller.text, 'חסד');
      expect(tab.queryController.text, previousQuery);
      expect(tab.options.query, previousQuery);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('עריכה ומיקום סמן נשמרים כשהזמינות מתעדכנת ובבנייה מחדש', (
      tester,
    ) async {
      Settings.setValue<String>('key-last-search-typing', 'צדקה לעני');
      SearchDefaults.rememberSessionSemantic(true);
      final harness = await pumpDialog(
        tester,
        SemanticAvailability.initial,
        initialMode: null,
      );
      expect(find.byType(EnhancedSearchField), findsOneWidget);
      const edited = TextEditingValue(
        text: 'חסד וצדקה',
        selection: TextSelection.collapsed(offset: 2),
      );
      tester.testTextInput.updateEditingValue(edited);
      await tester.pump();

      harness.repository.emit(_availability(SemanticAvailabilityPhase.ready));
      await tester.pumpAndSettle();
      expect(queryField(tester).controller.value, edited);
      tester
          .widget<FilterChip>(
            find.byKey(const ValueKey('semantic-include-lexical')),
          )
          .onSelected!(false);
      await tester.pumpAndSettle();
      expect(queryField(tester).controller.value, edited);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('שאילתה ריקה מקבלת סמן תקין והקלדה מיד בפתיחה', (tester) async {
      SearchDefaults.rememberSessionSemantic(true);
      await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        initialMode: null,
      );
      final field = queryField(tester);
      expect(field.focusNode.hasFocus, isTrue);
      expect(field.controller.text, isEmpty);
      expect(
        field.controller.selection,
        const TextSelection.collapsed(offset: 0),
      );
      tester.testTextInput.updateEditingValue(
        field.controller.value.replaced(field.controller.selection, 'חסד'),
      );
      await tester.pump();
      expect(field.controller.text, 'חסד');
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  testWidgets('עריכת חיפוש חכם מעדכנת את אותה כרטיסייה', (tester) async {
    final tab = SemanticSearchTab(
      options: const SemanticQueryOptions(
        query: 'צדקה',
        facets: ['/הלכה'],
        includeLexical: false,
        groupIdenticalText: false,
        order: ResultsOrder.generation,
      ),
      createResultsBloc: (_) =>
          buildResultsBloc(source: null, recorder: RecordingRecorder()),
    );
    addTearDown(tab.dispose);
    final harness = await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
      editTab: tab,
    );
    expect(
      tester
          .widget<SearchScopeMenuButton>(find.byType(SearchScopeMenuButton))
          .selected,
      {'/הלכה'},
    );
    await tester.enterText(_queryField, 'חסד');
    await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
    await tester.pumpAndSettle();
    verifyNever(() => harness.tabs.add(any()));
    expect(tab.options.query, 'חסד');
    expect(tab.options.facets, ['/הלכה']);
    expect(tab.options.includeLexical, isFalse);
    expect(tab.options.groupIdenticalText, isFalse);
    expect(tab.options.order, ResultsOrder.generation);
  });

  // issue #7860: דיאלוג חיפוש חדש נפתח עם ההקלדה האחרונה. עריכה שהוגשה —
  // גם של חיפוש חכם, וגם כשהיא פותחת כרטיסייה חדשה — היא ההקלדה האחרונה.
  group('עריכה שהוגשה היא ההקלדה האחרונה (issue #7860)', () {
    testWidgets('עריכת חיפוש חכם שהוגשה', (tester) async {
      await SearchDialogQuery.saveLastTyping('צדקה');
      final tab = SemanticSearchTab(
        options: const SemanticQueryOptions(query: 'צדקה', facets: ['/']),
        createResultsBloc: (_) =>
            buildResultsBloc(source: null, recorder: RecordingRecorder()),
      );
      addTearDown(tab.dispose);
      await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        editTab: tab,
      );
      await tester.enterText(_queryField, 'חסד');
      await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
      await tester.pumpAndSettle();

      expect(tab.options.query, 'חסד');
      expect(SearchDialogQuery.loadLastTyping(), 'חסד');
    });

    testWidgets('עריכת חיפוש רגיל שהוגשה כחיפוש חכם בכרטיסייה חדשה', (
      tester,
    ) async {
      addTearDown(() => SearchDefaults.rememberSessionSemantic(false));
      await SearchDialogQuery.saveLastTyping('צדקה');
      final edited = SearchingTab('חיפוש', 'צדקה');
      addTearDown(edited.dispose);
      final harness = await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        initialMode: null,
        editTab: edited,
      );
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();
      await tester.enterText(_queryField, 'חסד');
      await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
      await tester.pumpAndSettle();

      final added = verify(
        () => harness.tabs.add(captureAny()),
      ).captured.whereType<AddTab>().single;
      addTearDown(added.tab.dispose);
      expect(SearchDialogQuery.loadLastTyping(), 'חסד');
    });

    testWidgets('עריכת חיפוש חכם שנסגרה בלי חיפוש אינה דורסת', (tester) async {
      await SearchDialogQuery.saveLastTyping('צדקה');
      final tab = SemanticSearchTab(
        options: const SemanticQueryOptions(query: 'צדקה', facets: ['/']),
        createResultsBloc: (_) =>
            buildResultsBloc(source: null, recorder: RecordingRecorder()),
      );
      addTearDown(tab.dispose);
      await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        editTab: tab,
      );
      await tester.enterText(_queryField, 'חסד');
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(SearchDialog))).pop();
      await tester.pumpAndSettle();

      expect(tab.options.query, 'צדקה');
      expect(SearchDialogQuery.loadLastTyping(), 'צדקה');
    });

    testWidgets('עריכה שנשלחה לתוסף היא ההקלדה האחרונה', (tester) async {
      await SearchDialogQuery.saveLastTyping('צדקה');
      final tab = SearchingTab(
        'חיפוש',
        'צדקה',
        initialConfiguration: const SearchConfiguration(
          searchMode: SearchMode.exact,
        ),
      );
      addTearDown(tab.dispose);
      final registry = PluginSearchDialogRegistry.forTesting();
      addTearDown(registry.dispose);
      registry.registerPayload('test.plugin', {
        'id': 'open-on-submit',
        'type': 'checkbox',
        'title': 'חיפוש בתוסף',
        'defaultValue': true,
        'openPluginOnSubmit': true,
        'visibleInModes': ['exact'],
      });
      final launches = <(String, Map<String, dynamic>)>[];
      await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        editTab: tab,
        pluginSearchDialogRegistry: registry,
        pluginSearchSubmitLauncher: (pluginId, payload) {
          launches.add((pluginId, payload));
        },
      );
      await tester.enterText(
        find.descendant(
          of: find.byType(EnhancedSearchField),
          matching: find.byType(TextField),
        ),
        'חסד',
      );
      await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
      await tester.pumpAndSettle();

      expect(launches, hasLength(1));
      expect(launches.single.$1, 'test.plugin');
      expect(SearchDialogQuery.loadLastTyping(), 'חסד');
    });
  });

  group('זכירת אפשרויות החיפוש החכם (issue #2511)', () {
    final includeLexicalChip = find.byKey(
      const ValueKey('semantic-include-lexical'),
    );
    final groupIdenticalChip = find.byKey(
      const ValueKey('semantic-group-identical'),
    );
    bool chipSelected(WidgetTester tester, Finder chip) =>
        tester.widget<FilterChip>(chip).selected;

    testWidgets('כיבוי שתי האפשרויות נשמר לחיפוש החכם הבא', (tester) async {
      await pumpDialog(tester, _availability(SemanticAvailabilityPhase.ready));
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();
      expect(chipSelected(tester, includeLexicalChip), isTrue);
      expect(chipSelected(tester, groupIdenticalChip), isTrue);
      await tester.tap(includeLexicalChip);
      await tester.tap(groupIdenticalChip);
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      await pumpDialog(tester, _availability(SemanticAvailabilityPhase.ready));
      await tester.tap(_semanticSegment);
      await tester.pumpAndSettle();
      expect(chipSelected(tester, includeLexicalChip), isFalse);
      expect(chipSelected(tester, groupIdenticalChip), isFalse);
    });

    testWidgets('עריכת כרטיסייה חכמה אינה משנה את ברירת המחדל', (
      tester,
    ) async {
      SearchDefaults.saveSemanticIncludeLexicalDefault(false);
      SearchDefaults.saveSemanticGroupIdenticalDefault(false);
      final tab = SemanticSearchTab(
        options: const SemanticQueryOptions(query: 'צדקה', facets: ['/']),
        createResultsBloc: (_) =>
            buildResultsBloc(source: null, recorder: RecordingRecorder()),
      );
      addTearDown(tab.dispose);
      await pumpDialog(
        tester,
        _availability(SemanticAvailabilityPhase.ready),
        editTab: tab,
      );
      expect(chipSelected(tester, includeLexicalChip), isTrue);
      expect(chipSelected(tester, groupIdenticalChip), isTrue);
      for (var i = 0; i < 2; i++) {
        await tester.tap(includeLexicalChip);
        await tester.tap(groupIdenticalChip);
        await tester.pumpAndSettle();
      }

      expect(SearchDefaults.initialSemanticIncludeLexicalForNewSearch(), false);
      expect(SearchDefaults.initialSemanticGroupIdenticalForNewSearch(), false);
    });
  });
  // הסשן זוכר מצב חכם מהשליחות שלמעלה; עריכה נפתחת במצב של הכרטיסייה.
  testWidgets('עריכת חיפוש רגיל מציעה את המצב החכם, ושליחה בו פותחת '
      'כרטיסייה חכמה חדשה', (tester) async {
    final edited = SearchingTab('חיפוש', 'צדקה');
    addTearDown(edited.dispose);
    final harness = await pumpDialog(
      tester,
      _availability(SemanticAvailabilityPhase.ready),
      initialMode: null,
      editTab: edited,
    );
    expect(_queryField, findsNothing);
    expect(_semanticSegment, findsOneWidget);
    await tester.tap(_semanticSegment);
    await tester.pumpAndSettle();
    await tester.enterText(_queryField, 'חסד');
    await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
    await tester.pumpAndSettle();

    final added = verify(
      () => harness.tabs.add(captureAny()),
    ).captured.whereType<AddTab>().single;
    final tab = added.tab as SemanticSearchTab;
    addTearDown(tab.dispose);
    expect(tab.options.query, 'חסד');
    expect(edited.queryController.text, 'צדקה');
  });

  testWidgets('עריכת חיפוש חכם לפני שהזמינות נבדקה נשארת חכמה', (
    tester,
  ) async {
    final tab = SemanticSearchTab(
      options: const SemanticQueryOptions(query: 'צדקה'),
      createResultsBloc: (_) =>
          buildResultsBloc(source: null, recorder: RecordingRecorder()),
    );
    addTearDown(tab.dispose);
    final harness = await pumpDialog(
      tester,
      SemanticAvailability.initial,
      editTab: tab,
    );
    expect(_semanticSegment, findsOneWidget);
    expect(submitButton(tester).onPressed, isNull);
    await tester.tap(
      find.byKey(const ValueKey('search-dialog-submit')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    verifyNever(() => harness.tabs.add(any()));

    harness.repository.emit(_availability(SemanticAvailabilityPhase.ready));
    await tester.pumpAndSettle();
    await tester.enterText(_queryField, 'חסד');
    await tester.tap(find.byKey(const ValueKey('search-dialog-submit')));
    await tester.pumpAndSettle();
    verifyNever(() => harness.tabs.add(any()));
    expect(tab.options.query, 'חסד');
  });

  testWidgets('גם בדיבאג פלטפורמה לא נתמכת אינה מציגה מצב או הסכמה', (
    tester,
  ) async {
    await pumpDialog(
      tester,
      _availability(
        SemanticAvailabilityPhase.hidden,
        consent: false,
        hiddenReason: SemanticHiddenReason.unsupportedPlatform,
      ),
      debug: true,
    );
    expect(_semanticSegment, findsNothing);
    expect(_consentCard, findsNothing);
    expect(_debugBanner, findsNothing);
  });

  testWidgets('"קבע מצב זה" במצב החכם שומר את החכם ולא את המצב שלפניו', (
    tester,
  ) async {
    addTearDown(() {
      SearchDefaults.rememberSessionMode(SearchMode.exact);
      SearchDefaults.rememberSessionSemantic(false);
    });
    await pumpDialog(tester, _availability(SemanticAvailabilityPhase.ready));

    Future<void> setCurrentModeAsDefault() async {
      await tester.tap(
        find.byKey(const ValueKey('search-dialog-defaults-menu')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('search-dialog-default-mode')),
      );
      await tester.pumpAndSettle();
    }

    await tester.tap(_semanticSegment);
    await tester.pumpAndSettle();
    await setCurrentModeAsDefault();
    expect(
      find.text(
        'כל חיפוש חדש ייפתח מעכשיו במצב "$kSemanticSearchModeLabel". ניתן לשנות זאת שוב בכל עת.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('קבע כברירת מחדל'));
    await tester.pumpAndSettle();
    expect(SearchDefaults.loadSemanticDefault(), isTrue);

    await tester.tap(find.text('מתקדם'));
    await tester.pumpAndSettle();
    await setCurrentModeAsDefault();
    await tester.tap(find.text('קבע כברירת מחדל'));
    await tester.pumpAndSettle();
    expect(SearchDefaults.loadSemanticDefault(), isFalse);
    expect(SearchDefaults.loadModeDefault(), SearchMode.advanced);
  });
}

/// פותח את הדיאלוג כמו באפליקציה (showDialog), כדי ש-pop יעבוד.
class ElevatedButtonLauncher extends StatelessWidget {
  const ElevatedButtonLauncher({super.key, required this.dialog});

  static const launchKey = ValueKey('launch-search-dialog');
  final Widget dialog;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: launchKey,
      behavior: HitTestBehavior.opaque,
      onTap: () => showDialog<void>(
        context: context,
        builder: (_) => MediaQuery(
          data: const MediaQueryData(size: Size(1280, 900)),
          child: dialog,
        ),
      ),
      child: const SizedBox(width: 40, height: 40),
    );
  }
}
