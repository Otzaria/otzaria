import 'dart:async';
import 'dart:math';

import 'package:otzaria/shortcuts/shortcut_preferences.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/search/settings_search_field.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/search/settings_search_registry.dart';
import 'package:otzaria/settings/search/settings_search_results_view.dart';
import 'package:otzaria/settings/shortcuts/shortcut_row_tile.dart';
import 'package:otzaria/settings/shortcuts/shortcut_search_entries.dart';
import 'package:otzaria/settings/shortcuts/shortcut_search_results.dart';
import 'package:otzaria/settings/tabs/shortcuts_settings_tab.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_change.dart';
import 'package:otzaria/shortcuts/shortcut_undo_history.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/shortcuts/stored_shortcut.dart';
import 'package:otzaria/shortcuts/view/shortcut_label.dart';
import 'package:otzaria/shortcuts/view/shortcut_recorder.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/bloc/tour_state.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/widgets/navigation/sidebar_nav_item.dart';

import '../helpers/stored_shortcuts.dart';
import '../test_helpers/memory_cache_provider.dart';

class _TrackingCache extends MemoryCacheProvider {
  final writes = <String>[];

  @override
  Future<void> setObject<T>(String key, T? value) {
    writes.add(key);
    return super.setObject<T>(key, value);
  }

  @override
  Future<void> remove(String key) {
    writes.add(key);
    return super.remove(key);
  }
}

class _WindowController extends Fake implements AppWindowController {}

class _WindowGeometry extends Fake implements AppWindowGeometry {}

class _NavigationBloc extends Cubit<NavigationState> implements NavigationBloc {
  _NavigationBloc()
    : super(const NavigationState(currentScreen: Screen.settings));

  void go(Screen screen) => emit(state.copyWith(currentScreen: screen));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PluginBloc extends Cubit<PluginSystemState> implements PluginSystemBloc {
  _PluginBloc() : super(const PluginSystemLoaded([]));

  void load(List<InstalledPlugin> plugins) => emit(PluginSystemLoaded(plugins));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TourCubit extends Cubit<TourState> implements TourCubit {
  _TourCubit() : super(const TourState.inactive());

  @override
  Future<void> recordInteraction(TourInteraction interaction) async {
    interactions.add(interaction.type);
  }

  final interactions = <TourInteractionType>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;
}

InstalledPlugin _plugin(String id) => InstalledPlugin(
  pluginId: id,
  name: id,
  version: '1.0.0',
  installPath: '/plugins/$id',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  showInTools: true,
  networkAccessGranted: false,
  manifest: PluginManifest(
    schemaVersion: 1,
    id: id,
    name: id,
    version: '1.0.0',
    description: 'test',
    author: 'tester',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '1.0.0',
    sdkVersion: '1.x',
    permissions: const [],
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: id,
    toolTabOrder: 900,
    defaultPinned: false,
    publishedDataTypes: const [],
    toolTabIconName: 'apps',
  ),
  installedAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

/// מזהי התוצאות שהחיפוש מציע עבור [query].
Future<List<String>> _offeredIds(WidgetTester tester, String query) async {
  await tester.enterText(
    find.descendant(
      of: find.byType(SettingsSearchField),
      matching: find.byType(EditableText),
    ),
    query,
  );
  await tester.pumpAndSettle();
  return [
    for (final entry
        in tester
            .widget<SettingsSearchResultsView>(
              find.byType(SettingsSearchResultsView),
            )
            .results)
      entry.id,
  ];
}

SettingsSearchEntry _entry(String key) => ShortcutSearchEntries.all.singleWhere(
  (entry) => entry.expandSection == key,
);

Finder _recorders() => find.byType(ShortcutRecorder, skipOffstage: false);

Finder _row(String key) => find.byWidgetPredicate(
  (widget) => widget is ShortcutRowTile && widget.row.id == key,
);

Future<void> _finishNavigation(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

/// הניווט פתח את הנושא וגלל אל השורה, בלי לפתוח הקלטה מעצמו.
void _expectRowShown(WidgetTester tester, String key, {String? reason}) {
  expect(_recorders(), findsNothing);
  expect(
    _row(key),
    findsOneWidget,
    reason: reason ?? 'השורה צריכה להיות גלויה',
  );
  final row = tester.getRect(_row(key));
  expect(
    row.top >= 0 && row.bottom <= 900,
    isTrue,
    reason: 'השורה צריכה להיות כולה על המסך: $row',
  );
}

/// מקליד בלשונית "מראה" ולוחץ על התוצאה של [key].
Future<void> _clickSearchResult(WidgetTester tester, String key) async {
  final entry = _entry(key);
  await tester.enterText(
    find.descendant(
      of: find.byType(SettingsSearchField),
      matching: find.byType(EditableText),
    ),
    ShortcutValidator.shortcutNames[key]!,
  );
  await tester.pumpAndSettle();
  final result = find.byWidgetPredicate(
    (widget) => widget is SettingsSearchResultTile && widget.entry == entry,
  );
  await tester.scrollUntilVisible(
    result,
    200,
    scrollable: find.descendant(
      of: find.byType(SettingsSearchResultsView),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.tap(result);
  await tester.pump();
}

/// סופר את ההבזקים של השורה [key].
int Function() _countFlashes(String key) {
  final flash = SettingsSearchRegistry.instance.flashNotifierFor(
    ShortcutRowTile.anchorId(key),
  );
  var count = 0;
  void record() {
    if (flash.value) count++;
  }

  flash.addListener(record);
  addTearDown(() => flash.removeListener(record));
  return () => count;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _TrackingCache cache;
  late RecordingSettingsBloc settings;
  late _NavigationBloc navigation;
  late _PluginBloc plugins;
  late _TourCubit tour;
  late SettingsScreenController controller;

  setUp(() async {
    ShortcutHelper.isMacForTesting = false;
    cache = _TrackingCache();
    await Settings.init(cacheProvider: cache);
    DynamicShortcutRegistry.instance.loadFromJson('[]');
    ShortcutValidator.registerPluginShortcutKeys(const {});
    ShortcutValidator.registerPluginShortcuts(const {});
    SettingsSearchRegistry.instance.consumePendingRequest();
    navigation = _NavigationBloc();
    plugins = _PluginBloc();
    tour = _TourCubit();
    controller = SettingsScreenController();
  });

  tearDown(() async {
    ShortcutHelper.isMacForTesting = null;
    SettingsSearchRegistry.instance.consumePendingRequest();
    controller.dispose();
    await navigation.close();
    await plugins.close();
    await tour.close();
  });

  /// [windows] = מסך הגדרות בכל אחד מהחלונות האלה, זה לצד זה.
  Future<void> mount(
    WidgetTester tester, {
    List<AppWindowKeys> windows = const [],
  }) async {
    // בתוך הבדיקה, כדי שהאירועים ירוצו באזור הזמן המדומה.
    settings = RecordingSettingsBloc(languageCode: 'he');
    addTearDown(() => unawaited(settings.close()));
    await tester.binding.setSurfaceSize(
      Size(1400.0 * max(windows.length, 1), 900),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: RepositoryProvider<SettingsRepository>.value(
          value: _SettingsRepository(),
          child: MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<NavigationBloc>.value(value: navigation),
              BlocProvider<PluginSystemBloc>.value(value: plugins),
              BlocProvider<TourCubit>.value(value: tour),
            ],
            child: BlocBuilder<NavigationBloc, NavigationState>(
              builder: (context, state) => Offstage(
                offstage: state.currentScreen != Screen.settings,
                child: windows.isEmpty
                    ? MySettingsScreen(controller: controller)
                    : Row(
                        children: [
                          for (final keys in windows)
                            Expanded(
                              child: AppWindowScope(
                                key: ValueKey(keys.id),
                                controller: _WindowController(),
                                geometry: _WindowGeometry(),
                                keys: keys,
                                child: const MySettingsScreen(),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('פתיחה מפורשת של הקיצורים מחליפה תוצאות חיפוש', (tester) async {
    await mount(tester);
    await tester.tap(find.byType(SettingsSearchField));
    await tester.enterText(find.byType(EditableText), 'גופן');
    await tester.pump();
    expect(find.byType(SettingsSearchResultsView), findsOneWidget);

    controller.openTab(SettingsTab.shortcuts);
    await tester.pump();

    expect(find.byType(SettingsSearchResultsView), findsNothing);
    expect(find.byType(ShortcutsSettingsTab), findsOneWidget);
    expect(
      tour.interactions,
      contains(TourInteractionType.shortcutsSettingsOpened),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  const advancedSearch = ShortcutValidator.openAdvancedSearchKey;

  /// שולח בקשה ועוצר באמצע הגלילה אל השורה, אחרי שהנושא נפתח.
  Future<void> startScroll(WidgetTester tester) async {
    SettingsSearchRegistry.instance.navigateToEntry(
      _entry('key-shortcut-open-tool-gematria'),
    );
    await tester.pump();
    final scrollable = find.descendant(
      of: find.byType(ShortcutsSettingsTab),
      matching: find.byType(Scrollable),
    );
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (scrollable.evaluate().isEmpty) continue;
      final position = tester.state<ScrollableState>(scrollable).position;
      if (position.isScrollingNotifier.value && position.pixels > 0) return;
    }
    fail('הבדיקה צריכה לתפוס את הבקשה בזמן גלילה פעילה');
  }

  const cases = [
    ShortcutValidator.openShortcutsListKey,
    ShortcutValidator.openAdvancedSearchKey,
    'key-shortcut-open-tool-calendar',
    ShortcutValidator.copyBookLinkKey,
    ShortcutValidator.printKey,
    ShortcutValidator.zoomInKey,
    ShortcutValidator.zoomResetKey,
    ShortcutValidator.tikkunNextPageKey,
  ];
  for (final key in cases) {
    for (final cleared in [false, true]) {
      testWidgets(
        'תוצאת חיפוש פותחת את הנושא, גוללת אל השורה ומבזיקה: $key'
        '${cleared ? ' (בלי קיצור)' : ''}',
        (tester) async {
          if (cleared) await Settings.setValue<String>(key, '');
          await mount(tester);
          cache.writes.clear();
          final flashes = _countFlashes(key);
          await _clickSearchResult(tester, key);
          await _finishNavigation(tester);
          _expectRowShown(tester, key);
          expect(flashes(), 1);
          expect(settings.dispatched, isEmpty);
          expect(cache.writes, isEmpty);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }
  }

  testWidgets('תוצאות האיפוס והקיצורים הדינמיים פותחות את הקטע שלהן', (
    tester,
  ) async {
    await Settings.setValue<String>(ShortcutValidator.printKey, 'ctrl+j');
    await mount(tester);
    SettingsSearchRegistry.instance.navigateToEntry(_entry('changed'));
    await tester.pump();
    await _finishNavigation(tester);
    expect(find.text('איפוס כל הקיצורים'), findsOneWidget);

    SettingsSearchRegistry.instance.navigateToEntry(_entry('dynamic'));
    await tester.pump();
    await _finishNavigation(tester);
    expect(find.text('איפוס כל הקיצורים'), findsNothing);
    expect(find.text('הוסף קיצור דינמי'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('בקשה שנשלחה לפני בניית המסך מגיעה אל השורה', (tester) async {
    SettingsSearchRegistry.instance.navigateToEntry(_entry(advancedSearch));
    await mount(tester);
    cache.writes.clear();
    await _finishNavigation(tester);
    _expectRowShown(tester, advancedSearch);
    expect(settings.dispatched, isEmpty);
    expect(cache.writes, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('קיצור שהוגדר אחרי הבקשה מוצג בשורה עם הערך העדכני', (
    tester,
  ) async {
    await mount(tester);
    SettingsSearchRegistry.instance.navigateToEntry(_entry(advancedSearch));
    await ShortcutUndoHistory.save(
      settings,
      () => ShortcutChange.assign(advancedSearch, 'ctrl+alt+q'),
    );
    await tester.pump();
    await _finishNavigation(tester);
    _expectRowShown(tester, advancedSearch);
    expect(
      find.descendant(
        of: _row(advancedSearch),
        matching: find.text(shortcutLabel('ctrl+alt+q')),
      ),
      findsOneWidget,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final leaveSettings in [true, false]) {
    testWidgets(
      leaveSettings
          ? 'יציאה מההגדרות בזמן הגלילה מבטלת את ההבזק'
          : 'הישארות בהגדרות משלימה את ההבזק',
      (tester) async {
        await mount(tester);
        final flashes = _countFlashes('key-shortcut-open-tool-gematria');
        await startScroll(tester);
        expect(flashes(), 0);
        final tabState = tester.state(find.byType(ShortcutsSettingsTab));
        if (leaveSettings) {
          navigation.go(Screen.reading);
          await tester.pump();
        }
        expect(
          tester.state(find.byType(ShortcutsSettingsTab, skipOffstage: false)),
          same(tabState),
        );
        await _finishNavigation(tester);
        expect(flashes(), leaveSettings ? 0 : 1);
        expect(_recorders(), findsNothing);
        expect(settings.dispatched, isEmpty);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets('הקלטה אחרי ניווט מהחיפוש כותבת רק את הפעולה שנבחרה', (
    tester,
  ) async {
    await mount(tester);
    await _clickSearchResult(tester, advancedSearch);
    await _finishNavigation(tester);
    cache.writes.clear();
    await tester.tap(_row(advancedSearch));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ShortcutRecorder>(_recorders()).actionName,
      ShortcutValidator.shortcutNames[advancedSearch],
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyQ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyQ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(_recorders(), findsNothing);
    expect(settings.savedValues, [
      {advancedSearch: StoredShortcut.value(advancedSearch, 'ctrl+alt+q')},
    ]);
    expect(cache.writes, [ShortcutPreferences.storageKey]);
    expect(ShortcutPreferences.value(advancedSearch), 'ctrl+alt+q');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('בשני חלונות: התוצאה נפתחת רק בחלון שבו חיפשו', (tester) async {
    final windows = [
      for (final id in ['a', 'b']) AppWindowKeys(id: AppWindowId(id)),
    ];
    await mount(tester, windows: windows);
    Finder inWindow(AppWindowKeys keys, Finder finder) =>
        find.descendant(of: find.byKey(ValueKey(keys.id)), matching: finder);

    for (final searched in windows) {
      final other = windows.singleWhere((keys) => keys != searched);
      final key = searched == windows.first
          ? advancedSearch
          : ShortcutValidator.zoomInKey;
      await tester.enterText(
        inWindow(
          searched,
          find.descendant(
            of: find.byType(SettingsSearchField),
            matching: find.byType(EditableText),
          ),
        ),
        ShortcutValidator.shortcutNames[key]!,
      );
      await tester.pumpAndSettle();
      final result = find.byWidgetPredicate(
        (widget) =>
            widget is SettingsSearchResultTile && widget.entry == _entry(key),
      );
      await tester.ensureVisible(inWindow(searched, result));
      await tester.tap(inWindow(searched, result));
      await tester.pump();
      await _finishNavigation(tester);
      expect(inWindow(searched, _row(key)), findsOneWidget, reason: key);
      expect(inWindow(other, _row(key)), findsNothing, reason: key);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('מסך שהוסר בזמן ההמתנה אינו עושה דבר', (tester) async {
    await mount(tester);
    SettingsSearchRegistry.instance.navigateToEntry(_entry(advancedSearch));
    await tester.pump();
    cache.writes.clear();
    await tester.pumpWidget(const SizedBox.shrink());
    await _finishNavigation(tester);
    expect(tester.takeException(), isNull);
    expect(cache.writes, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final duringScroll in [false, true]) {
    testWidgets(
      'בקשה חדשה ${duringScroll ? 'בזמן הגלילה' : 'לפני הגלילה'} '
      'מבטלת את הקודמת',
      (tester) async {
        await mount(tester);
        const first = 'key-shortcut-open-tool-gematria';
        const second = ShortcutValidator.zoomInKey;
        final firstFlashes = _countFlashes(first);
        final secondFlashes = _countFlashes(second);
        if (duringScroll) {
          await startScroll(tester);
        } else {
          SettingsSearchRegistry.instance.navigateToEntry(_entry(first));
          await tester.pump();
        }
        SettingsSearchRegistry.instance.navigateToEntry(_entry(second));
        await tester.pump();
        await _finishNavigation(tester);
        _expectRowShown(
          tester,
          second,
          reason: 'רק הבקשה האחרונה רשאית לפתוח נושא',
        );
        expect(_row(first), findsNothing);
        expect(firstFlashes(), 0);
        expect(secondFlashes(), 1);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets('יציאה וחזרה בזמן גלילה אינן מחיות בקשה ישנה', (tester) async {
    await mount(tester);
    final flashes = _countFlashes('key-shortcut-open-tool-gematria');
    await startScroll(tester);
    final tabState = tester.state(find.byType(ShortcutsSettingsTab));
    navigation.go(Screen.reading);
    await tester.pump();
    navigation.go(Screen.settings);
    await tester.pump();
    expect(tester.state(find.byType(ShortcutsSettingsTab)), same(tabState));
    await _finishNavigation(tester);
    expect(flashes(), 0, reason: 'חזרה להגדרות אינה מתירה לבקשה שבוטלה להבזיק');

    SettingsSearchRegistry.instance.navigateToEntry(
      _entry(ShortcutValidator.copyBookLinkKey),
    );
    await tester.pump();
    await _finishNavigation(tester);
    _expectRowShown(tester, ShortcutValidator.copyBookLinkKey);
    expect(settings.dispatched, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('שאילתה חדשה ובחירת לשונית מבטלות ניווט שממתין', (tester) async {
    await mount(tester);
    final flashes = _countFlashes(advancedSearch);
    SettingsSearchRegistry.instance.navigateToEntry(_entry(advancedSearch));
    await tester.pump();
    await tester.enterText(
      find.descendant(
        of: find.byType(SettingsSearchField),
        matching: find.byType(EditableText),
      ),
      'גופן',
    );
    await _finishNavigation(tester);
    expect(flashes(), 0);

    await tester.tap(find.widgetWithText(SidebarNavItem, 'מראה'));
    await tester.pump();
    SettingsSearchRegistry.instance.navigateToEntry(_entry(advancedSearch));
    await tester.pump();
    controller.openTab(SettingsTab.design);
    await tester.pump();
    await _finishNavigation(tester);
    expect(flashes(), 0);
    expect(settings.dispatched, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  group('חיפוש כשלשונית הקיצורים פתוחה', () {
    Future<void> search(WidgetTester tester, String query) async {
      await tester.enterText(
        find.descendant(
          of: find.byType(SettingsSearchField),
          matching: find.byType(EditableText),
        ),
        query,
      );
      await tester.pumpAndSettle();
    }

    Future<void> openShortcuts(WidgetTester tester) async {
      await mount(tester);
      controller.openTab(SettingsTab.shortcuts);
      await tester.pumpAndSettle();
    }

    testWidgets('התוצאות הן השורות עצמן, ומשנים אותן במקום', (tester) async {
      await openShortcuts(tester);
      await search(tester, 'חיפוש מתקדם');
      expect(find.byType(ShortcutSearchResults), findsOneWidget);
      expect(_row(advancedSearch), findsOneWidget);

      await tester.tap(_row(advancedSearch));
      await tester.pumpAndSettle();
      expect(_recorders(), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(settings.savedValues, [
        {advancedSearch: StoredShortcut.value(advancedSearch, 'ctrl+j')},
      ]);
      expect(find.byType(ShortcutSearchResults), findsOneWidget);
      expect(
        find.descendant(
          of: _row(advancedSearch),
          matching: find.text(shortcutLabel('ctrl+j')),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    String fieldText(WidgetTester tester) => tester
        .widget<EditableText>(
          find.descendant(
            of: find.byType(SettingsSearchField),
            matching: find.byType(EditableText),
          ),
        )
        .controller
        .text;

    Future<void> focusField(WidgetTester tester) async {
      await tester.tap(find.byType(SettingsSearchField));
      await tester.pump();
    }

    Future<void> press(
      WidgetTester tester,
      LogicalKeyboardKey key, [
      List<LogicalKeyboardKey> modifiers = const [],
    ]) async {
      for (final modifier in modifiers) {
        await tester.sendKeyDownEvent(modifier);
      }
      await tester.sendKeyEvent(key);
      for (final modifier in modifiers.reversed) {
        await tester.sendKeyUpEvent(modifier);
      }
      await tester.pumpAndSettle();
    }

    testWidgets('צירוף שמוקש בשדה החיפוש מראה מה הוא עושה ואינו פועל', (
      tester,
    ) async {
      final reached = <LogicalKeyboardKey>[];
      KeyEventResult late(KeyEvent event) {
        if (event is KeyDownEvent) reached.add(event.logicalKey);
        return KeyEventResult.ignored;
      }

      FocusManager.instance.addLateKeyEventHandler(late);
      addTearDown(() => FocusManager.instance.removeLateKeyEventHandler(late));
      await openShortcuts(tester);
      await focusField(tester);
      await press(tester, LogicalKeyboardKey.keyB, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expect(_row(ShortcutValidator.addBookmarkKey), findsOneWidget);
      expect(reached, isNot(contains(LogicalKeyboardKey.keyB)));

      await press(tester, LogicalKeyboardKey.f3);
      expect(_row(ShortcutValidator.findNextKey), findsOneWidget);
      expect(reached, isNot(contains(LogicalKeyboardKey.f3)));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('צירופי עריכה, Tab ו-Alt+F4 נשארים של השדה ושל המערכת', (
      tester,
    ) async {
      await openShortcuts(tester);
      await search(tester, 'ספר');
      for (final (key, modifier) in [
        (LogicalKeyboardKey.keyA, LogicalKeyboardKey.controlLeft),
        (LogicalKeyboardKey.keyC, LogicalKeyboardKey.controlLeft),
        (LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.controlLeft),
        (LogicalKeyboardKey.home, LogicalKeyboardKey.controlLeft),
        (LogicalKeyboardKey.f4, LogicalKeyboardKey.altLeft),
      ]) {
        await press(tester, key, [modifier]);
        expect(fieldText(tester), 'ספר', reason: key.keyLabel);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('כפתור הניקוי שבשדה עובד מהמקלדת', (tester) async {
      await openShortcuts(tester);
      for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
        await focusField(tester);
        await search(tester, 'ספר');
        await press(tester, LogicalKeyboardKey.tab);
        expect(
          FocusManager.instance.primaryFocus!.context!
              .findAncestorWidgetOfExactType<EditableText>(),
          isNull,
          reason: 'הפוקוס צריך להיות על הכפתור',
        );
        await press(tester, key);
        expect(fieldText(tester), isEmpty, reason: key.keyLabel);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('Ctrl+Shift+A מחפש, ו-Ctrl+Shift+Z נשאר של השדה', (
      tester,
    ) async {
      await openShortcuts(tester);
      await focusField(tester);
      const modifiers = [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.shiftLeft,
      ];
      await press(tester, LogicalKeyboardKey.keyZ, modifiers);
      expect(fieldText(tester), isEmpty);
      await press(tester, LogicalKeyboardKey.keyA, modifiers);
      expect(_row('key-shortcut-search-tabs'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('בלשונית אחרת הקשה בשדה החיפוש אינה נתפסת', (tester) async {
      await mount(tester);
      await focusField(tester);
      await press(tester, LogicalKeyboardKey.keyB, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expect(fieldText(tester), isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('שורה ששונתה נשארת בתוצאות עם הפוקוס עד שהשאילתה משתנה', (
      tester,
    ) async {
      await openShortcuts(tester);
      await search(tester, 'ctrl b');
      await tester.tap(_row(ShortcutValidator.addBookmarkKey));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.keyJ, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expect(_row(ShortcutValidator.addBookmarkKey), findsOneWidget);
      expect(
        tester
            .widget<ListTile>(
              find.descendant(
                of: _row(ShortcutValidator.addBookmarkKey),
                matching: find.byType(ListTile),
              ),
            )
            .focusNode!
            .hasFocus,
        isTrue,
      );
      await search(tester, 'ctrl  b');
      expect(_row(ShortcutValidator.addBookmarkKey), findsNothing);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('Ctrl+Z במסך צר, אחרי שהשורה שבפוקוס נמחקה', (tester) async {
      const dynamicShortcut = DynamicShortcut(
        id: 'd',
        key: 'ctrl+j',
        kind: DynamicShortcutKind.setTextDisplay,
        change: DynamicDisplayChange(nikud: DynamicMarkChange.hide),
      );
      ShortcutUndoHistory.clear();
      DynamicShortcutRegistry.instance.replaceAll(const [dynamicShortcut]);
      await mount(tester);
      await tester.binding.setSurfaceSize(const Size(420, 900));
      controller.openTab(SettingsTab.shortcuts);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('קיצורים דינמיים'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('קיצורים דינמיים'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('מחק'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('מחק'));
      await tester.pumpAndSettle();
      expect(DynamicShortcutRegistry.instance.shortcuts, isEmpty);

      // במסך אחר המקש אינו שייך להגדרות.
      navigation.go(Screen.reading);
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.keyZ, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expect(DynamicShortcutRegistry.instance.shortcuts, isEmpty);

      navigation.go(Screen.settings);
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.keyZ, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expect(DynamicShortcutRegistry.instance.shortcuts, [dynamicShortcut]);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('Ctrl+Z פועל גם אחרי ש-Esc סגר את החיפוש', (tester) async {
      ShortcutUndoHistory.clear();
      await openShortcuts(tester);
      await search(tester, 'חיפוש מתקדם');
      await tester.tap(_row(advancedSearch));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.keyJ, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expect(ShortcutPreferences.value(advancedSearch), 'ctrl+j');

      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(ShortcutSearchResults), findsNothing);
      await press(tester, LogicalKeyboardKey.keyZ, [
        LogicalKeyboardKey.controlLeft,
      ]);
      expect(ShortcutPreferences.read().containsKey(advancedSearch), isFalse);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('צירוף שאינו פנוי באמת אינו מוצג כפנוי', (tester) async {
      await openShortcuts(tester);
      for (final query in ['ctrl c', 'alt f4', 'ctrl space', 'ctrl shift i']) {
        await search(tester, query);
        expect(find.textContaining('פנוי'), findsNothing, reason: query);
      }
      await search(tester, 'ctrl c');
      expect(find.textContaining('העתקה'), findsOneWidget);
      await search(tester, 'ctrl numpad0');
      expect(_row(ShortcutValidator.zoomResetKey), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets(
      'Ctrl+Z מבטל את השינוי האחרון גם אחרי שההודעה נעלמה, ולא בשדה',
      (
        tester,
      ) async {
        ShortcutUndoHistory.clear();
        await openShortcuts(tester);
        await search(tester, 'חיפוש מתקדם');
        await tester.tap(_row(advancedSearch));
        await tester.pumpAndSettle();
        await press(tester, LogicalKeyboardKey.keyJ, [
          LogicalKeyboardKey.controlLeft,
        ]);
        await tester.pump(const Duration(seconds: 8));
        await tester.pumpAndSettle();
        settings
          ..dispatched.clear()
          ..saved.clear();

        await focusField(tester);
        await press(tester, LogicalKeyboardKey.keyZ, [
          LogicalKeyboardKey.controlLeft,
        ]);
        expect(settings.dispatched, isEmpty);

        await tester.enterText(find.byType(EditableText), '');
        controller.openTab(SettingsTab.shortcuts);
        await tester.pumpAndSettle();
        await press(tester, LogicalKeyboardKey.keyZ, [
          LogicalKeyboardKey.controlLeft,
        ]);
        expect(settings.savedValues, [
          {advancedSearch: StoredShortcut.unset},
        ]);
        settings.dispatched.clear();
        await press(tester, LogicalKeyboardKey.keyZ, [
          LogicalKeyboardKey.controlLeft,
        ]);
        expect(settings.dispatched, isEmpty);
        await tester.pump(const Duration(seconds: 8));
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets('שאר ההגדרות מופיעות מתחת, בלי לחזור על פעולה', (
      tester,
    ) async {
      await openShortcuts(tester);
      await search(tester, 'מסך מלא');
      expect(_row('fixed:fullscreen'), findsOneWidget);
      expect(find.text('בשאר ההגדרות'), findsOneWidget);
      final others = tester
          .widgetList<SettingsSearchResultTile>(
            find.byType(SettingsSearchResultTile),
          )
          .map((tile) => tile.entry)
          .toList();
      expect(others, isNotEmpty);
      expect(others.where(ShortcutSearchEntries.isRow), isEmpty);
      expect(
        tester.getTopLeft(find.text('בשאר ההגדרות')).dy,
        greaterThan(tester.getBottomLeft(_row('fixed:fullscreen')).dy),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('לחיצה על תוצאה מלשונית אחרת עוברת אליה', (tester) async {
      await openShortcuts(tester);
      await search(tester, 'הסתרת סרגל הכלים במסך מלא');
      await tester.tap(find.byType(SettingsSearchResultTile).first);
      await tester.pump();
      await _finishNavigation(tester);
      expect(find.byType(ShortcutsSettingsTab), findsNothing);
      expect(find.byType(ShortcutSearchResults), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('צירוף פנוי נאמר במפורש', (tester) async {
      await openShortcuts(tester);
      await search(tester, 'ctrl q');
      expect(find.textContaining('פנוי'), findsOneWidget);
      await search(tester, 'שלוםעולם');
      expect(find.text('לא נמצאו הגדרות תואמות'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('מלשונית אחרת התוצאות הן הרשימה הרגילה', (tester) async {
      await mount(tester);
      await search(tester, 'חיפוש מתקדם');
      expect(find.byType(SettingsSearchResultsView), findsOneWidget);
      expect(find.byType(ShortcutSearchResults), findsNothing);
      expect(_row(advancedSearch), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  testWidgets(
    'תוצאה שהכרטיס שלה לא מוצג אינה מוצעת (issue #7153)',
    (tester) async {
      await mount(tester);

      // הכרטיס קיים רק ב-Android; הבדיקה רצה על מחשב.
      expect(
        await _offeredIds(tester, 'מיקום אחסון הספרייה'),
        isNot(contains('library.android_storage')),
      );
      // תיקיות מותאמות אישית — כרטיס של מחשב, ולכן מוצע.
      expect(
        await _offeredIds(tester, 'תיקיות מותאמות אישית'),
        contains('library.custom_folders'),
      );
      // נתוני החיפוש החכם — הפלטפורמה של הבדיקה נתמכת, ולכן מוצע.
      expect(
        await _offeredIds(tester, 'רישיון'),
        contains('system.semanticData.status'),
      );

      // כרטיס התוספים מוצג רק כשיש תוספים מותקנים.
      expect(
        await _offeredIds(tester, 'ניהול תוספים'),
        isNot(contains('tools.management.plugins')),
      );
      plugins.load([_plugin('demo')]);
      await tester.pump();
      expect(
        await _offeredIds(tester, 'תוספים'),
        contains('tools.management.plugins'),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
