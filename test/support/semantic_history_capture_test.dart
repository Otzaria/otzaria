import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/history/view/history_screen.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/search/view/search_history_menu.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:path/path.dart' as p;

import '../helpers/memory_settings_cache.dart';
import '../semantic_search/semantic_test_support.dart';
import 'golden_fonts.dart';

const _query = 'השבת אבדה';
const _smartTitle = 'חיפוש חכם: השבת אבדה';
const _openDialogKey = ValueKey('capture-open-search');

class _IndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _NavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {
  @override
  void add(NavigationEvent event) {}
}

class _TabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc {
  final events = <TabsEvent>[];

  @override
  void add(TabsEvent event) => events.add(event);
}

class _FileSystem implements FileSystemData {
  @override
  Future<Library> getLibrary({bool sharePendingReaderMetadata = false}) async =>
      Library(categories: []);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SemanticRepository extends SemanticSearchRepository {
  _SemanticRepository()
    : super(
        backend: FakeBackend(),
        consent: () => FakeConsentStore(),
        settings: FakeSettingsStore(),
      );

  @override
  SemanticAvailability get availability => const SemanticAvailability(
    phase: SemanticAvailabilityPhase.ready,
    consentGranted: true,
  );

  @override
  Stream<SemanticAvailability> get availabilityChanges => const Stream.empty();

  @override
  Future<SemanticAvailability> refresh() async => availability;

  @override
  Future<Set<String>?> loadCoveredBookFilePaths() async => <String>{};
}

class _Resources {
  final indexing = _IndexingBloc();
  final navigation = _NavigationBloc();
  final library = _LibraryBloc();
  final tabs = _TabsBloc();
  final semantic = _SemanticRepository();
  Directory? directory;
  UserStateDatabase? database;
  UserStateListStore? store;
  HistoryBloc? history;
  SemanticSearchTab? submitted;
  TantivyDataProvider? provider;
  final previousInline = UserStateDatabase.debugWriteInline;

  Future<void> open() async {
    final root = AppPaths.debugProfileDataRootPath;
    if (root == null || AppPaths.cachedDataRootPath != root) {
      throw StateError('Captures require the isolated test profile.');
    }
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = await Directory.systemTemp.createTemp(
      'semantic_history_capture_',
    );
    FileSystemData.instance = _FileSystem();
    final index = await Directory(p.join(directory!.path, 'index')).create();
    final engine = await SearchEngine.newInstance(path: index.path);
    await RustSearchEngineOperations.prepareCancellation(engine);
    provider = TantivyDataProvider.forTesting(Future.value(engine));
    TantivyDataProvider.instance = provider!;
    await provider!.engine;
    final emptyLibrary = Library(categories: []);
    DataRepository.instance.library = Future.value(emptyLibrary);
    database = UserStateDatabase.openAt(p.join(directory!.path, 'state.db'));
    UserStateDatabase.debugWriteInline = true;
    store = UserStateListStore(database: database!);
    final repository = HistoryRepository(store: store!);
    await repository.mutateHistory(
      (_) => [
        Bookmark(
          ref: 'צדקה',
          book: TextBook(title: 'צדקה'),
          index: 0,
          isSearch: true,
        ),
      ],
    );
    history = HistoryBloc(repository);
    await history!.stream.firstWhere((state) => state is HistoryLoaded);
    submitted = SemanticSearchTab(
      options: const SemanticQueryOptions(
        query: _query,
        facets: ['/הלכה'],
        includeLexical: false,
        groupIdenticalText: true,
      ),
    );
    history!.add(AddHistory(submitted!));
    await pumpEventQueue();
    expect(history!.state, isA<HistoryLoaded>());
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
      library,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(library: emptyLibrary),
    );
    whenListen(
      tabs,
      const Stream<TabsState>.empty(),
      initialState: const TabsState(tabs: [], currentTabIndex: 0),
    );
  }

  Future<void> close() async {
    Object? firstError;
    StackTrace? firstStack;
    Future<void> attempt(FutureOr<void> Function() cleanup) async {
      try {
        await cleanup();
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
    }

    await attempt(() async => history?.close());
    final tab = submitted;
    if (tab != null) {
      final closing = tab.searchBloc.stream.drain<void>();
      await attempt(tab.dispose);
      await attempt(() => closing);
    }
    for (final bloc in [indexing, navigation, library, tabs]) {
      await attempt(bloc.close);
    }
    await attempt(() => store?.dispose());
    await attempt(() => database?.close());
    await attempt(() async => provider?.dispose());
    DataRepository.instance.invalidateLibraryCache();
    UserStateDatabase.debugWriteInline = previousInline;
    await attempt(() async => directory?.delete(recursive: true));
    if (firstError != null) Error.throwWithStackTrace(firstError!, firstStack!);
  }
}

Map<String, Object> _fontWitness() {
  double measure(String family) {
    final painter = TextPainter(
      text: TextSpan(
        text: _smartTitle,
        style: TextStyle(fontFamily: family, fontSize: 16),
      ),
      textDirection: TextDirection.rtl,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  final actual = measure(goldenUiFontFamily);
  final ahem = measure('Ahem');
  expect((actual - ahem).abs(), greaterThan(1));
  return {
    'family': goldenUiFontFamily,
    'actualWidth': actual,
    'ahemWidth': ahem,
  };
}

Future<void> _capture(
  WidgetTester tester,
  GlobalKey key,
  String destination,
  String name,
  Map<String, Object?> evidence,
) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final rgba = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      var transparent = 0;
      for (var i = 3; i < rgba.lengthInBytes; i += 4) {
        if (rgba.getUint8(i) != 255) transparent++;
      }
      expect(
        transparent,
        0,
        reason: 'The existing Scaffold surface must be captured.',
      );
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await Directory(destination).create(recursive: true);
      await File(p.join(destination, '$name.png'))
          .writeAsBytes(png.buffer.asUint8List());
      await File(p.join(destination, '$name.json')).writeAsString(
        const JsonEncoder.withIndent('  ')
            .convert({...evidence, 'transparentPixels': transparent}),
      );
    } finally {
      image.dispose();
    }
  });
}

void main() {
  final destination = Platform.environment['ISSUE6508_CAPTURE_OUTPUT'];
  if (destination == null) return;
  final phase = Platform.environment['ISSUE6508_CAPTURE_PHASE'];
  if (!['before', 'after'].contains(phase)) {
    throw StateError('An explicit capture phase is required.');
  }
  setUpAll(loadGoldenFonts);
  for (final variant in [
    (name: 'light', dark: false, seed: AppSeedColors.defaultLight),
    (name: 'dark', dark: true, seed: AppSeedColors.defaultDark),
    (name: 'white', dark: false, seed: AppSeedColors.white),
  ]) {
    for (final width in [360.0, 1200.0]) {
      testWidgets('issue6508 capture $phase ${variant.name} ${width.toInt()}', (
        tester,
      ) async {
        final previousShadows = debugDisableShadows;
        final previousPlatform = debugDefaultTargetPlatformOverride;
        final resources = _Resources();
        debugDisableShadows = false;
        debugDefaultTargetPlatformOverride = goldenPlatform;
        Object? primary;
        StackTrace? primaryStack;
        try {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 800);
          await tester.runAsync(resources.open);
          final entries = resources.history!.state.history;
          expect(
            entries.map((entry) => entry.ref).toList(),
            phase == 'after' ? [_smartTitle, 'צדקה'] : ['צדקה'],
          );
          expect(resources.submitted!.createdResultsBloc, isNull);
          final scheme = AppThemeData.createColorScheme(
            variant.seed,
            variant.dark ? Brightness.dark : Brightness.light,
          );
          final appTheme = variant.dark
              ? AppThemeData.dark(scheme, compactMenuMode: true)
              : AppThemeData.light(
                  scheme,
                  compactMenuMode: true,
                  variant: AppThemeVariant.ofSeed(variant.seed),
                );
          final boundary = GlobalKey();
          await tester.pumpWidget(
            MultiBlocProvider(
              providers: [
                BlocProvider<HistoryBloc>.value(value: resources.history!),
                BlocProvider<IndexingBloc>.value(value: resources.indexing),
                BlocProvider<NavigationBloc>.value(value: resources.navigation),
                BlocProvider<LibraryBloc>.value(value: resources.library),
                BlocProvider<TabsBloc>.value(value: resources.tabs),
              ],
              child: RepaintBoundary(
                key: boundary,
                child: MaterialApp(
                  theme: appTheme.copyWith(
                    platform: goldenPlatform,
                    textTheme: appTheme.textTheme.apply(
                      fontFamily: goldenUiFontFamily,
                    ),
                  ),
                  builder: (context, child) => Directionality(
                    textDirection: TextDirection.rtl,
                    child: MediaQuery(
                      data: MediaQuery.of(context)
                          .copyWith(textScaler: const TextScaler.linear(1.3)),
                      child: child!,
                    ),
                  ),
                  home: Scaffold(
                    appBar: AppBar(title: const Text('היסטוריה')),
                    body: Column(
                      children: [
                        Builder(
                          builder: (context) => TextButton(
                            key: _openDialogKey,
                            onPressed: () => showDialog<void>(
                              context: context,
                              builder: (_) => SearchDialog(
                                semanticRepository: resources.semantic,
                                semanticConsent: FakeConsentStore(),
                              ),
                            ),
                            child: const Text('פתיחת חיפוש'),
                          ),
                        ),
                        const Expanded(child: HistoryView()),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.text(_smartTitle),
            phase == 'after' ? findsOneWidget : findsNothing,
          );
          expect(find.text('צדקה'), findsOneWidget);
          final evidence = <String, Object?>{
            'phase': phase,
            'theme': variant.name,
            'width': width,
            'height': 800,
            'textScale': 1.3,
            'direction': 'rtl',
            'fonts': _fontWitness(),
            'profileRoot': AppPaths.debugProfileDataRootPath,
            'history': entries.map((entry) => entry.toJson()).toList(),
            'scope': 'Real HistoryBloc/repository and real HistoryView/SearchDialog; isolated empty index and semantic availability fixture.',
          };
          final name = '$phase-${variant.name}-${width.toInt()}';
          await _capture(
            tester,
            boundary,
            destination,
            '$name-history',
            evidence,
          );
          await tester.tap(find.byKey(_openDialogKey).hitTestable());
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('היסטוריית חיפושים').hitTestable());
          await tester.pumpAndSettle();
          final menu = find.byKey(searchHistoryMenuKey);
          expect(menu, findsOneWidget);
          expect(
            find.descendant(of: menu, matching: find.text(_smartTitle)),
            phase == 'after' ? findsOneWidget : findsNothing,
          );
          expect(
            find.descendant(of: menu, matching: find.text('צדקה')),
            findsOneWidget,
          );
          expect(resources.tabs.events, isEmpty);
          expect(tester.takeException(), isNull);
          await _capture(tester, boundary, destination, '$name-menu', evidence);
        } catch (error, stack) {
          primary = error;
          primaryStack = stack;
        } finally {
          try {
            await tester.pumpWidget(const SizedBox.shrink());
            UiSnack.hide();
            await tester.pump();
            await tester.runAsync(resources.close);
          } catch (error, stack) {
            primary ??= error;
            primaryStack ??= stack;
          } finally {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
            debugDisableShadows = previousShadows;
            debugDefaultTargetPlatformOverride = previousPlatform;
          }
        }
        if (primary != null) Error.throwWithStackTrace(primary, primaryStack!);
      });
    }
  }
}
