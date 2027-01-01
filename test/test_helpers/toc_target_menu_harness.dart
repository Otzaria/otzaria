import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/core/windowing/window_opener.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/navigation_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:path/path.dart' as p;

import '../helpers/memory_settings_cache.dart';
import '../helpers/inline_worker_mutation.dart';

class _TabsRepository extends TabsRepository {
  _TabsRepository() : super(window: WindowTabsSession());

  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => [];

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}

  @override
  Future<void> saveCurrentTabIndex(List<OpenedTab> tabs, int index) async {}

  @override
  Future<void> flushPendingWrites() async {}
}

class _HistoryRepository extends HistoryRepository
    with InlineWorkerMutation<Bookmark> {
  _HistoryRepository(this.items);

  final List<Bookmark> items;

  @override
  Future<List<Bookmark>> load() async => items;

  @override
  Future<List<Bookmark>> mutate(
    List<Bookmark> Function(List<Bookmark> current) apply,
  ) async => apply(items);
}

class _NavigationRepository implements NavigationRepository {
  @override
  Future<bool> checkLibraryIsEmpty() async => false;

  @override
  Future<void> refreshLibrary() async {}
}

class RecordingTocWindowOpener implements WindowOpener {
  bool allowed = true;
  bool succeeds = true;
  int failures = 0;
  int checks = 0;
  OpenedTab? supplied;
  Map<String, dynamic>? payload;

  @override
  Future<bool> canOpenAnotherWindow() async {
    checks++;
    return allowed;
  }

  @override
  Future<bool> openWindow({
    OpenedTab? tab,
    List<OpenedTab> tabs = const [],
    ({int x, int y})? origin,
    ({int left, int top, int width, int height})? bounds,
    bool inheritPlacement = true,
  }) async {
    supplied = tab;
    payload = tab!.toTransferJson();
    return succeeds;
  }

  @override
  Future<void> reportOpenWindowFailure() async {
    failures++;
  }

  @override
  Future<bool> openEmptyWindow() async => false;

  @override
  Future<bool> restoreLastClosedWindow() async => false;

  @override
  Future<({int count, int max})?> windowCount() async => (count: 1, max: 4);
}

class TocTargetMenuHarness {
  TocTargetMenuHarness._({
    required this.book,
    required this.source,
    required this.sourceTab,
    required this.existing,
    required this.tabs,
    required this.history,
    required this.navigation,
    required this.windows,
  });

  final Book book;
  final OpenedTab source;
  final OpenedTab sourceTab;
  final OpenedTab existing;
  final TabsBloc tabs;
  final HistoryBloc history;
  final NavigationBloc navigation;
  final RecordingTocWindowOpener windows;

  static Future<TocTargetMenuHarness> create(
    WidgetTester tester, {
    required Book book,
    required int target,
    bool splitSource = false,
    Future<OpenedTab> Function(OpenedTab)? withCompanion,
  }) async {
    final profile = AppPaths.debugProfileDataRootPath;
    expect(
      profile,
      isNotNull,
      reason: 'Run with test/flutter_test_config.dart',
    );
    expect(p.basename(profile!), startsWith('otzaria_test_data_'));
    expect(p.equals(await AppPaths.getDataRootPath(), profile), isTrue);
    await Settings.init(cacheProvider: MemorySettingsCache());
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      p.join(profile, 'fixture-library'),
    );
    final repository = _TabsRepository();
    final source = OpenedTab.fromBook(book, 7)..historySlot = 'source';
    final sourceTab = splitSource
        ? CombinedTab(
            rightTab: source,
            leftTab: TextBookTab(book: TextBook(title: 'ספר נלווה'), index: 0),
          )
        : source;
    final existing = OpenedTab.fromBook(book, target)..historySlot = 'existing';
    final tabs = TabsBloc(
      repository: repository,
      session: repository.window,
      disposeDelay: Duration.zero,
      withCompanion: withCompanion ?? (tab) async => tab,
    );
    tabs.add(ReplaceAllTabs([sourceTab, existing], 0));
    final history = HistoryBloc(
      _HistoryRepository([
        Bookmark(
          book: book,
          index: 12,
          ref: 'מיקום שמור אחר',
          historySlot: 'source',
          commentatorsToShow: ['מפרש שמור'],
        ),
      ]),
    );
    final navigation = NavigationBloc(
      repository: _NavigationRepository(),
      tabsRepository: repository,
    );
    final windows = RecordingTocWindowOpener();
    final previousWindows = WindowOpener.debugOverride;
    final previousSupported = RunnerWindowChannel.debugSupportedOverride;
    WindowOpener.debugOverride = windows;
    RunnerWindowChannel.debugSupportedOverride = true;
    await tester.pump();
    expect(tabs.state.tabs, [sourceTab, existing]);
    expect(history.state.history.single.index, 12);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tabs.close();
      await history.close();
      await navigation.close();
      WindowOpener.debugOverride = previousWindows;
      RunnerWindowChannel.debugSupportedOverride = previousSupported;
    });
    return TocTargetMenuHarness._(
      book: book,
      source: source,
      sourceTab: sourceTab,
      existing: existing,
      tabs: tabs,
      history: history,
      navigation: navigation,
      windows: windows,
    );
  }

  Widget wrap(
    Widget child, {
    ThemeData? theme,
    double textScale = 1,
    Key? captureKey,
    bool fullWidth = false,
  }) => RepaintBoundary(
    key: captureKey,
    child: MultiBlocProvider(
      providers: [
        BlocProvider<TabsBloc>.value(value: tabs),
        BlocProvider<HistoryBloc>.value(value: history),
        BlocProvider<NavigationBloc>.value(value: navigation),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme:
            theme ??
            AppThemeData.light(
              AppThemeData.createColorScheme(
                AppSeedColors.defaultLight,
                Brightness.light,
              ),
              compactMenuMode: false,
            ),
        locale: const Locale('he'),
        supportedLocales: const [Locale('he')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SizedBox(
              width: fullWidth ? double.infinity : 400,
              height: 700,
              child: child,
            ),
          ),
        ),
      ),
    ),
  );

  void expectOriginalPreserved() {
    expect(tabs.state.currentTab, same(source));
    expect(indexOf(source), 7);
    expect(source.historySlot, 'source');
    expect(existing.historySlot, 'existing');
    expect(history.state.history.single.index, 12);
  }

  void expectNewTabAt(int index) {
    expect(tabs.state.tabs, hasLength(3));
    expect(tabs.state.tabs[0], same(source));
    expect(tabs.state.tabs[2], same(existing));
    final opened = tabs.state.tabs[1];
    expect(opened, isNot(same(existing)));
    expect(indexOf(opened), index);
    expect(opened.historySlot, isNot(anyOf('source', 'existing')));
    expectOriginalPreserved();
  }

  static int indexOf(OpenedTab tab) => switch (tab) {
    TextBookTab text => text.index,
    PdfBookTab pdf => pdf.pageNumber,
    _ => throw StateError('Unexpected reading tab: ${tab.runtimeType}'),
  };
}

Future<void> openTocTargetMenu(WidgetTester tester, Finder row) async {
  final mouse = await tester.startGesture(
    tester.getCenter(row),
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await mouse.up();
  await tester.pumpAndSettle();
  expect(find.text('פתח בכרטיסייה חדשה'), findsOneWidget);
}

Future<void> chooseTocTargetAction(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}
