import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_drag_to_move_area.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/core/windowing/window_manager_app_window_controller.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/custom_title_bar.dart';
import 'package:otzaria/navigation/view/reading_tab_strip.dart';
import 'package:otzaria/navigation/view/tab_search_menu.dart';
import 'package:otzaria/navigation/view/widgets/desktop_top_navigation.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/work_status/work_status_cubit.dart';

import '../helpers/memory_settings_cache.dart';

class _Tabs extends Cubit<TabsState> implements TabsBloc {
  _Tabs(super.initialState);

  @override
  void add(TabsEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Navigation extends Cubit<NavigationState> implements NavigationBloc {
  _Navigation() : super(const NavigationState(currentScreen: Screen.reading));

  @override
  void add(NavigationEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Settings extends Cubit<SettingsState> implements SettingsBloc {
  _Settings(super.initialState);

  @override
  void add(SettingsEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TextBook extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TextBook(TextBook book)
    : super(
        TextBookLoaded(
          book: book,
          showLeftPane: false,
          content: const ['שורה א'],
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
          removePunctuation: false,
          visibleIndices: const [0],
          selectedIndex: 0,
          searchText: '',
        ),
      ) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Window extends Fake implements AppWindowController {
  final changes = ChangeNotifier();
  final calls = <String>[];

  @override
  Listenable get stateChanges => changes;

  @override
  Future<bool> isMaximized() async => false;

  @override
  Future<bool> isFullScreen() async => false;

  @override
  Future<void> startDragging() async => calls.add('drag');

  @override
  Future<void> maximize() async => calls.add('maximize');

  @override
  Future<void> unmaximize() async => calls.add('unmaximize');

  @override
  Future<void> minimize() async => calls.add('minimize');

  @override
  Future<void> close() async => calls.add('close');
}

class _Host {
  final window = _Window();
  final opened = <String>[];
  var readingSettingsOpened = 0;
}

Future<_Host> _mount(
  WidgetTester tester, {
  required double width,
  required bool sideTabs,
  String appearance = 'light',
  bool hasTabs = true,
}) async {
  final host = _Host();
  final previous = DeviceChrome.debugMobileOverride;
  DeviceChrome.debugMobileOverride = false;
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => DeviceChrome.debugMobileOverride = previous);
  final book = TextBook(title: 'ספר לדוגמה');
  final reader = _TextBook(book);
  final tab = TextBookTab(book: book, index: 0, blocOverride: reader);
  final tabs = _Tabs(TabsState(tabs: hasTabs ? [tab] : [], currentTabIndex: 0));
  final navigation = _Navigation();
  final settings = _Settings(
    SettingsState.initial().copyWith(
      readingTabsPlacement: sideTabs
          ? SettingsRepository.readingTabsPlacementSide
          : SettingsRepository.readingTabsPlacementTop,
      desktopNavigationOnTop: true,
    ),
  );
  addTearDown(() async {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    } finally {
      try {
        tab.dispose();
        await Future.wait([
          reader.close(),
          tabs.close(),
          navigation.close(),
          settings.close(),
        ]);
      } finally {
        host.window.changes.dispose();
      }
    }
  });
  final seed = appearance == 'white'
      ? AppSeedColors.white
      : AppSeedColors.defaultLight;
  final brightness = appearance == 'dark' ? Brightness.dark : Brightness.light;
  await tester.pumpWidget(
    AppWindowScope(
      controller: host.window,
      geometry: const WindowManagerAppWindowController(),
      child: MultiBlocProvider(
        providers: [
          BlocProvider<WorkStatusCubit>(create: (_) => WorkStatusCubit()),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<NavigationBloc>.value(value: navigation),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<WindowFullscreenCubit>(
            create: (_) => WindowFullscreenCubit(
              initial: false,
              persist: (_) async {},
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppThemeData.light(
            AppThemeData.createColorScheme(seed, brightness),
            compactMenuMode: false,
            variant: AppThemeVariant.ofSeed(seed),
          ),
          builder: (context, child) => SettingsTextScope(
            language: SettingsLanguage.hebrew,
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
            ),
          ),
          home: Scaffold(
            body: CustomTitleBar(
              topNavigation: DesktopTopNavigation(
                items: [
                  for (final label in [
                    'ספרייה',
                    'איתור',
                    'עיון',
                    'חיפוש',
                    'כלים',
                    'כלי מוצמד',
                    'הגדרות',
                  ])
                    DesktopNavigationItem(
                      id: label,
                      label: label,
                      tooltip: 'ניווט: $label',
                      icon: FluentIcons.library_24_regular,
                      selected: label == 'עיון',
                      onPressed: () => host.opened.add(label),
                    ),
                ],
              ),
              onReadingSettingsPressed: () => host.readingSettingsOpened++,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return host;
}

Finder _button(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is AppIconButton && widget.tooltip == tooltip,
);

void main() {
  setUp(() => Settings.init(cacheProvider: MemorySettingsCache()));

  for (final appearance in ['light', 'dark', 'white']) {
    for (final sideTabs in [false, true]) {
      for (final width in [360.0, 1600.0]) {
        testWidgets(
          'title navigation fits reading chrome: $appearance/$sideTabs/$width',
          (tester) async {
            final host = await _mount(
              tester,
              width: width,
              sideTabs: sideTabs,
              appearance: appearance,
            );
            expect(find.byType(DesktopTopNavigation), findsOneWidget);
            expect(
              find.byType(ReadingTabStrip),
              width == 360 || !sideTabs ? findsOneWidget : findsNothing,
            );
            expect(
              find.byType(TabSearchButton),
              width == 360 || !sideTabs ? findsOneWidget : findsNothing,
            );
            final settings = _button('הגדרות תצוגת הספרים');
            expect(settings, findsOneWidget);
            for (final element in find.byType(AppIconButton).evaluate()) {
              final rect = tester.getRect(find.byWidget(element.widget));
              expect(rect.left, greaterThanOrEqualTo(-0.01));
              expect(rect.right, lessThanOrEqualTo(width + 0.01));
            }
            if (width == 360) {
              expect(_button('יעדי ניווט נוספים'), findsOneWidget);
              expect(
                tester.getRect(settings).top,
                greaterThan(
                  tester.getRect(find.byType(DesktopTopNavigation)).top,
                ),
              );
            }
            await tester.tap(settings);
            // The caption's double-tap recognizer resolves the single tap.
            await tester.pump(
              kDoubleTapTimeout + const Duration(milliseconds: 50),
            );
            expect(host.readingSettingsOpened, 1);
            expect(host.window.calls, isEmpty);
            expect(tester.takeException(), isNull);
          },
          variant: TargetPlatformVariant.only(TargetPlatform.windows),
        );
      }
    }
  }

  testWidgets('narrow empty reading keeps navigation and reading settings', (
    tester,
  ) async {
    await _mount(tester, width: 360, sideTabs: false, hasTabs: false);
    expect(find.byType(ReadingTabStrip), findsNothing);
    expect(find.byType(TabSearchButton), findsNothing);
    expect(_button('הגדרות תצוגת הספרים'), findsOneWidget);
    expect(_button('יעדי ניווט נוספים'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final width in [360.0, 1600.0]) {
    testWidgets(
      'navigation buttons do not start window dragging: $width',
      (tester) async {
        final host = await _mount(tester, width: width, sideTabs: true);
        final button = width == 360
            ? _button('יעדי ניווט נוספים')
            : _button('ניווט: ספרייה');
        expect(button, findsOneWidget);
        expect(
          find.ancestor(of: button, matching: find.byType(AppDragToMoveArea)),
          findsNothing,
        );
        await tester.drag(button, const Offset(40, 0));
        await tester.pumpAndSettle();
        expect(host.window.calls, isEmpty);

        final settingsRect = tester.getRect(_button('הגדרות תצוגת הספרים'));
        final regions = find.byType(AppDragToMoveArea).evaluate().where((
          element,
        ) {
          final widget = element.widget as AppDragToMoveArea;
          if (widget.child is! SizedBox) return false;
          final rect = tester.getRect(find.byWidget(widget));
          return rect.width > 24 && !settingsRect.contains(rect.center);
        }).toList();
        expect(regions, isNotEmpty);
        await tester.dragFrom(
          tester.getCenter(find.byWidget(regions.last.widget)),
          const Offset(30, 0),
        );
        await tester.pumpAndSettle();
        expect(host.window.calls, ['drag']);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}
