import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/core/windowing/window_manager_app_window_controller.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/custom_title_bar.dart';
import 'package:otzaria/navigation/view/reading_tab_strip.dart';
import 'package:otzaria/navigation/view/reading_tabs_layout.dart';
import 'package:otzaria/navigation/view/tab_context_menu.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/work_status/work_status_cubit.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/golden_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadGoldenFonts();
    for (final family in ['Roboto', 'Rubik']) {
      await (FontLoader(
        family,
      )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
    }
  });

  setUp(() async => Settings.init(cacheProvider: MemorySettingsCache()));

  for (final width in [1200.0, 360.0]) {
    testWidgets('bottom removes the upper tab strip at width $width (#2858)', (
      tester,
    ) async {
      await _pumpTitleBar(tester, placement: 'bottom', size: Size(width, 800));
      expect(find.byType(ReadingTabStrip), findsNothing);
      expect(find.text('ספר בדיקה'), findsNothing);
      expect(find.byTooltip('הגדרות תצוגת הספרים'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('phone bottom does not leave a second chrome row above (#2858)', (
    tester,
  ) async {
    await _pumpTitleBar(
      tester,
      placement: 'bottom',
      size: const Size(360, 800),
      mobile: true,
    );
    expect(find.byType(ReadingTabStrip), findsNothing);
    expect(tester.getSize(find.byType(CustomTitleBar)).height, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final screen in [Screen.reading, Screen.search]) {
    testWidgets(
      'phone empty $screen keeps its header actions in bottom mode (#2858)',
      (tester) async {
        await _pumpTitleBar(
          tester,
          placement: 'bottom',
          size: const Size(360, 800),
          mobile: true,
          noTabs: true,
          screen: screen,
        );
        expect(
          tester.getSize(find.byType(CustomTitleBar)).height,
          greaterThan(0),
        );
        final more = find.byTooltip('עוד פעולות').hitTestable();
        expect(more, findsOneWidget);
        await tester.tap(more);
        await tester.pumpAndSettle();
        expect(find.text('היסטוריה').hitTestable(), findsOneWidget);
        expect(find.text('סימניות').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'phone closing the last tab in $screen restores header actions (#2858)',
      (tester) async {
        final fixture = await _pumpTitleBar(
          tester,
          placement: 'bottom',
          size: const Size(360, 800),
          mobile: true,
          screen: screen,
        );
        expect(tester.getSize(find.byType(CustomTitleBar)).height, 0);
        fixture.tabs.clearTabs();
        await tester.pumpAndSettle();
        expect(fixture.tabs.state.hasOpenTabs, isFalse);
        expect(
          tester.getSize(find.byType(CustomTitleBar)).height,
          greaterThan(0),
        );
        expect(find.byTooltip('עוד פעולות').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets('a short window keeps tabs in its caption (#2858)', (
    tester,
  ) async {
    await _pumpTitleBar(
      tester,
      placement: 'bottom',
      size: const Size(1000, 400),
    );
    expect(find.byType(ReadingTabStrip), findsOneWidget);
    expect(find.text('ספר בדיקה'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'phone restores bottom tabs after a short window without remounting the reader (#2858)',
    (tester) async {
      await _pumpTitleBar(
        tester,
        placement: 'bottom',
        size: const Size(360, 800),
        mobile: true,
        completeLayout: true,
      );
      final original = tester.state<_ReaderProbeState>(
        find.byType(_ReaderProbe),
      );
      original.scroll.jumpTo(430);
      original.text.selection = const TextSelection(
        baseOffset: 2,
        extentOffset: 9,
      );
      for (final height in [400.0, 800.0]) {
        tester.view.physicalSize = Size(360, height);
        await tester.pumpAndSettle();
        final strip = find.byType(ReadingTabStrip);
        expect(strip, findsOneWidget);
        final reader = tester.getRect(find.byType(_ReaderProbe));
        final header = find.byType(CustomTitleBar).first;
        if (height < 480) {
          expect(tester.getSize(header).height, greaterThan(0));
          expect(tester.getRect(strip).bottom, lessThanOrEqualTo(reader.top));
        } else {
          expect(tester.getSize(header).height, 0);
          expect(
            tester.getRect(strip).top,
            greaterThanOrEqualTo(reader.bottom),
          );
        }
        final current = tester.state<_ReaderProbeState>(
          find.byType(_ReaderProbe),
        );
        expect(current, same(original));
        expect(current.scroll.offset, 430);
        expect(
          current.text.selection,
          const TextSelection(baseOffset: 2, extentOffset: 9),
        );
        expect(current.disposed, isFalse);
        expect(tester.takeException(), isNull);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('the default top placement is preserved (#2858)', (tester) async {
    await _pumpTitleBar(tester, placement: 'top', size: const Size(1200, 800));
    expect(find.byType(ReadingTabStrip), findsOneWidget);
    expect(find.text('ספר בדיקה'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final mobile in [false, true]) {
    testWidgets(
      'the bottom strip is below the reader, mobile=$mobile (#2858)',
      (
        tester,
      ) async {
        await _pumpTitleBar(
          tester,
          placement: 'bottom',
          size: const Size(360, 800),
          mobile: mobile,
          completeLayout: true,
        );
        final strip = find.byType(ReadingTabStrip);
        expect(strip, findsOneWidget);
        expect(
          tester.getRect(strip).top,
          greaterThanOrEqualTo(
            tester.getRect(find.byType(_ReaderProbe)).bottom,
          ),
        );
        expect(tester.getRect(strip).bottom, lessThanOrEqualTo(800));
        expect(find.text('ספר בדיקה').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(
        mobile ? TargetPlatform.android : TargetPlatform.windows,
      ),
    );
  }

  testWidgets(
    'top, side and bottom preserve reader state, scroll and selection (#2858)',
    (
      tester,
    ) async {
      final fixture = await _pumpTitleBar(
        tester,
        placement: 'top',
        size: const Size(1200, 800),
        completeLayout: true,
      );
      final original = tester.state<_ReaderProbeState>(
        find.byType(_ReaderProbe),
      );
      original.scroll.jumpTo(430);
      original.text.selection = const TextSelection(
        baseOffset: 2,
        extentOffset: 9,
      );
      await tester.pump();
      for (final placement in ['side', 'bottom', 'top', 'bottom', 'side']) {
        fixture.settings.setPlacement(placement);
        await tester.pumpAndSettle();
        final current = tester.state<_ReaderProbeState>(
          find.byType(_ReaderProbe),
        );
        expect(identical(current, original), isTrue, reason: placement);
        expect(current.scroll.offset, 430, reason: placement);
        expect(
          current.text.selection,
          const TextSelection(baseOffset: 2, extentOffset: 9),
          reason: placement,
        );
        expect(current.disposed, isFalse);
        expect(tester.takeException(), isNull);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'bottom tabs still select, pin and close through the existing actions (#2858)',
    (
      tester,
    ) async {
      final fixture = await _pumpTitleBar(
        tester,
        placement: 'bottom',
        size: const Size(1200, 800),
        completeLayout: true,
        twoTabs: true,
      );
      await tester.tap(find.text('ספר נוסף'));
      await tester.pump();
      expect(fixture.tabs.state.currentTabIndex, 1);
      final context = tester.element(find.text('ספר נוסף'));
      final tab = fixture.tabs.state.tabs[1];
      final menu = buildTabContextMenuEntries(
        context,
        tab,
        fixture.tabs.state,
        onCloseTab: (_) {},
        onCloseSelectedTabs: () {},
      );
      menu.singleWhere((entry) => entry.label == 'הצמד כרטיסייה').onTap!();
      expect(
        fixture.tabs.events.whereType<TogglePinTab>().single.tab,
        same(tab),
      );
      final pointer = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await pointer.down(tester.getCenter(find.text('ספר נוסף')));
      await pointer.up();
      await tester.pump();
      expect(fixture.tabs.events.whereType<RemoveTab>().single.tab, same(tab));
      expect(
        fixture.history.events.whereType<AddHistory>().single.tab,
        same(tab),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'each placement offers both other positions in the shared tab menu (#2858)',
    (
      tester,
    ) async {
      final fixture = await _pumpTitleBar(
        tester,
        placement: 'top',
        size: const Size(1200, 800),
        completeLayout: true,
      );
      const labels = {
        'top': 'הצג כרטיסיות למעלה',
        'side': 'הצג כרטיסיות בצד',
        'bottom': 'הצג כרטיסיות למטה',
      };
      for (final placement in labels.keys) {
        fixture.settings.setPlacement(placement);
        await tester.pumpAndSettle();
        final menu = buildTabContextMenuEntries(
          tester.element(find.byType(_ReaderProbe)),
          fixture.tabs.state.tabs.first,
          fixture.tabs.state,
          onCloseTab: (_) {},
          onCloseSelectedTabs: () {},
        );
        expect(
          menu.where((entry) => entry.label == labels[placement]),
          isEmpty,
        );
        for (final target in labels.keys.where((value) => value != placement)) {
          menu.singleWhere((entry) => entry.label == labels[target]).onTap!();
          expect(
            fixture.settings.events.last,
            isA<UpdateReadingTabsPlacement>().having(
              (event) => event.placement,
              'placement',
              target,
            ),
          );
        }
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  test(
    'bottom placement persists in the existing preference and reloads (#2858)',
    () async {
      final repository = SettingsRepository();
      final bloc = SettingsBloc(
        repository: repository,
        ensureFontLoaded: (_) async {},
      );
      final updated = bloc.stream.firstWhere(
        (state) => state.readingTabsOnBottom,
      );
      bloc.add(
        const UpdateReadingTabsPlacement(
          SettingsRepository.readingTabsPlacementBottom,
        ),
      );
      await updated;
      await bloc.close();
      final restored = SettingsBloc(
        repository: repository,
        initialSettings: repository.readSettings(),
        ensureFontLoaded: (_) async {},
      );
      expect(restored.state.readingTabsOnBottom, isTrue);
      expect(restored.state.readingTabsOnSide, isFalse);
      expect(
        Settings.getValue<String>(SettingsRepository.keyReadingTabsPlacement),
        'bottom',
      );
      await restored.close();
    },
  );
  testWidgets(
    'bottom close tooltip follows changed shortcuts without a parent rebuild (#2858)',
    (
      tester,
    ) async {
      final fixture = await _pumpTitleBar(
        tester,
        placement: 'bottom',
        size: const Size(1200, 800),
        onlyBottomBar: true,
      );
      String tooltip(String shortcut) =>
          'סגור כרטיסייה (${ShortcutHelper.formatShortcutForDisplay(shortcut)})';
      expect(find.byTooltip(tooltip('ctrl+w')), findsOneWidget);
      await tester.runAsync(() async {
        final updated = fixture.settings.stream.firstWhere(
          (state) => state.shortcuts['key-shortcut-close-tab'] == 'alt+x',
        );
        await Settings.setValue('key-shortcut-close-tab', 'alt+x');
        fixture.settings.setShortcut('key-shortcut-close-tab', 'alt+x');
        await updated;
      });
      expect(Settings.getValue<String>('key-shortcut-close-tab'), 'alt+x');
      expect(
        fixture.settings.state.shortcuts['key-shortcut-close-tab'],
        'alt+x',
      );
      await tester.pump();
      await tester.pump();
      expect(find.byTooltip(tooltip('alt+x')), findsOneWidget);
      expect(find.byTooltip(tooltip('ctrl+w')), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final scenario in [
    (
      name: 'desktop-light',
      width: 1200.0,
      mobile: false,
      brightness: Brightness.light,
      seed: AppSeedColors.defaultLight,
    ),
    (
      name: 'mobile-dark',
      width: 360.0,
      mobile: true,
      brightness: Brightness.dark,
      seed: AppSeedColors.defaultDark,
    ),
    (
      name: 'mobile-white',
      width: 360.0,
      mobile: true,
      brightness: Brightness.light,
      seed: AppSeedColors.white,
    ),
  ]) {
    testWidgets(
      'visual bottom tabs ${scenario.name} (#2858)',
      (tester) async {
        final fixture = await _pumpTitleBar(
          tester,
          placement: 'bottom',
          size: Size(scenario.width, 800),
          mobile: scenario.mobile,
          completeLayout: true,
          twoTabs: true,
          visualPreview: true,
          textScale: 1.3,
          brightness: scenario.brightness,
          seed: scenario.seed,
        );
        final strip = find.byType(ReadingTabStrip);
        expect(strip, findsOneWidget);
        final before = Platform.environment['OTZARIA_2858_PHASE'] == 'before';
        final reader = tester.getRect(find.byType(_ReaderPreview));
        if (before) {
          expect(tester.getRect(strip).bottom, lessThanOrEqualTo(reader.top));
        } else {
          expect(
            tester.getRect(strip).top,
            greaterThanOrEqualTo(reader.bottom),
          );
        }
        final otherTitle = find.text('ספר נוסף');
        expect(otherTitle.hitTestable(), findsOneWidget);
        await tester.tap(otherTitle);
        await tester.pump();
        expect(fixture.tabs.state.currentTabIndex, 1);
        await tester.tap(find.text('ספר בדיקה'));
        await tester.pump();
        expect(fixture.tabs.state.currentTabIndex, 0);
        expect(tester.takeException(), isNull);
        await _captureTabs(tester, 'tabs-${scenario.name}');
      },
      variant: TargetPlatformVariant.only(
        scenario.mobile ? TargetPlatform.android : TargetPlatform.windows,
      ),
    );
  }
}

Future<_TitleFixture> _pumpTitleBar(
  WidgetTester tester, {
  required String placement,
  required Size size,
  bool mobile = false,
  bool completeLayout = false,
  bool twoTabs = false,
  bool noTabs = false,
  Screen screen = Screen.reading,
  bool onlyBottomBar = false,
  bool visualPreview = false,
  double textScale = 1,
  Brightness brightness = Brightness.light,
  Color seed = AppSeedColors.defaultLight,
}) async {
  DeviceChrome.debugMobileOverride = mobile;
  addTearDown(() => DeviceChrome.debugMobileOverride = null);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final tab = PdfBookTab(
    book: PdfBook(title: 'ספר בדיקה', path: 'book.pdf'),
    pageNumber: 1,
  );
  final other = twoTabs
      ? PdfBookTab(
          book: PdfBook(title: 'ספר נוסף', path: 'other.pdf'),
          pageNumber: 1,
        )
      : null;
  final tabs = _TabsBloc(
    noTabs
        ? TabsState.initial()
        : TabsState(tabs: [tab, ?other], currentTabIndex: 0),
  );
  final navigation = _NavigationBloc(screen);
  final settings = _SettingsBloc(
    SettingsState.initial().copyWith(readingTabsPlacement: placement),
  );
  final history = _HistoryBloc();
  final workspace = _WorkspaceBloc();
  addTearDown(() async {
    tab.dispose();
    other?.dispose();
    await tester.runAsync(() async {
      await tabs.close();
      await navigation.close();
      await settings.close();
      await history.close();
      await workspace.close();
    });
  });
  await tester.pumpWidget(
    AppWindowScope(
      controller: const WindowManagerAppWindowController(),
      geometry: const WindowManagerAppWindowController(),
      child: MultiBlocProvider(
        providers: [
          BlocProvider<WorkStatusCubit>(create: (_) => WorkStatusCubit()),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<NavigationBloc>.value(value: navigation),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<HistoryBloc>.value(value: history),
          BlocProvider<WorkspaceBloc>.value(value: workspace),
          BlocProvider<WindowFullscreenCubit>(
            create: (_) => WindowFullscreenCubit(
              initial: false,
              persist: (_) async {},
            ),
          ),
        ],
        child: RepaintBoundary(
          key: const ValueKey('tabs-2858-capture'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppThemeData.light(
              AppThemeData.createColorScheme(
                seed,
                brightness,
              ),
              compactMenuMode: size.width < 600 || size.height < 480,
              variant: AppThemeVariant.ofSeed(seed),
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: Scaffold(
              body: Directionality(
                textDirection: TextDirection.rtl,
                child: onlyBottomBar
                    ? Align(
                        alignment: Alignment.bottomCenter,
                        child: CustomTitleBar.readingTabs(
                          onReadingSettingsPressed: () {},
                        ),
                      )
                    : completeLayout
                    ? BlocBuilder<SettingsBloc, SettingsState>(
                        builder: (context, state) => Column(
                          children: [
                            CustomTitleBar(onReadingSettingsPressed: () {}),
                            Expanded(
                              child: ReadingTabsLayout(
                                showSideTabs:
                                    state.readingTabsOnSide &&
                                    WindowClass.usesSideNavigationOf(context),
                                bottomBar:
                                    _fixtureBottomEnabled(
                                      context,
                                      enabled: state.readingTabsOnBottom,
                                    )
                                    ? CustomTitleBar.readingTabs(
                                        onReadingSettingsPressed: () {},
                                      )
                                    : null,
                                child: visualPreview
                                    ? const _ReaderPreview()
                                    : const _ReaderProbe(
                                        key: ValueKey('reader'),
                                      ),
                              ),
                            ),
                          ],
                        ),
                      )
                    : Align(
                        alignment: Alignment.topCenter,
                        child: CustomTitleBar(onReadingSettingsPressed: () {}),
                      ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return _TitleFixture(tabs, settings, history);
}

bool _fixtureBottomEnabled(BuildContext context, {required bool enabled}) =>
    useBottomReadingTabs(context, enabled: enabled);

Future<void> _captureTabs(WidgetTester tester, String name) async {
  final output = Platform.environment['OTZARIA_2858_CAPTURE_DIR'];
  if (output == null || output.isEmpty) return;
  await tester.pump(const Duration(milliseconds: 250));
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('tabs-2858-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$output/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

class _ReaderPreview extends StatelessWidget {
  const _ReaderPreview();
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: AppSurfaces.readerBackground(context),
    child: Column(
      children: [
        AppTopBar(
          center: Text(
            'ספר בדיקה, פרק א',
            style: AppTopBar.titleStyle(context),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text('פרק א', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 16),
              Text(
                'הכרטיסיות מאפשרות לעבור בין הספרים הפתוחים ולחזור למקום הקריאה.',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 20),
              Text(
                'מיקום הקריאה והטקסט המסומן נשמרים גם כאשר משנים את מיקום הכרטיסיות.',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _TabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TabsBloc(super.initialState);

  final events = <TabsEvent>[];

  void clearTabs() => emit(TabsState.initial());

  @override
  void add(TabsEvent event) {
    events.add(event);
    if (event is SetCurrentTab) {
      emit(state.copyWith(currentTabIndex: event.index));
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TitleFixture {
  _TitleFixture(this.tabs, this.settings, this.history);
  final _TabsBloc tabs;
  final _SettingsBloc settings;
  final _HistoryBloc history;
}

class _SettingsBloc extends Cubit<SettingsState> implements SettingsBloc {
  _SettingsBloc(super.initialState);
  final events = <SettingsEvent>[];
  void setPlacement(String placement) =>
      emit(state.copyWith(readingTabsPlacement: placement));
  void setShortcut(String key, String value) =>
      emit(state.copyWith(shortcuts: {...state.shortcuts, key: value}));
  @override
  void add(SettingsEvent event) => events.add(event);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HistoryBloc extends Cubit<HistoryState> implements HistoryBloc {
  _HistoryBloc() : super(HistoryInitial());
  final events = <HistoryEvent>[];
  @override
  void add(HistoryEvent event) => events.add(event);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _WorkspaceBloc extends Cubit<WorkspaceState> implements WorkspaceBloc {
  _WorkspaceBloc() : super(WorkspaceState.initial());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// No GlobalKey: remounting the reader must lose its State and fail the test.
class _ReaderProbe extends StatefulWidget {
  const _ReaderProbe({super.key});
  @override
  State<_ReaderProbe> createState() => _ReaderProbeState();
}

class _ReaderProbeState extends State<_ReaderProbe> {
  final scroll = ScrollController();
  final text = TextEditingController(text: 'מיקום הקריאה והטקסט המסומן');
  bool disposed = false;
  @override
  void dispose() {
    disposed = true;
    scroll.dispose();
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      TextField(controller: text),
      Expanded(
        child: ListView.builder(
          controller: scroll,
          itemExtent: 48,
          itemCount: 100,
          itemBuilder: (_, index) => Text('שורת קריאה $index'),
        ),
      ),
    ],
  );
}

class _NavigationBloc extends Cubit<NavigationState> implements NavigationBloc {
  _NavigationBloc(Screen screen)
    : super(NavigationState(currentScreen: screen));

  @override
  void add(NavigationEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
