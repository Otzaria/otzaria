import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_updates_cubit.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_group.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/built_in_tools_catalog.dart';
import 'package:otzaria/tools/tool_catalog_entry.dart';
import 'package:otzaria/tools/tool_sort_mode.dart';
import 'package:otzaria/tools/view/tool_tile_metrics.dart';
import 'package:otzaria/tools/view/tools_launcher_panel.dart';
import 'package:otzaria/widgets/layout/app_card.dart';
import 'package:otzaria/widgets/layout/context_overlay_panel.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/stub_settings_bloc.dart';
import '../plugins/services/plugin_trust_token_test_support.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _MockPluginSystemBloc
    extends MockBloc<PluginSystemEvent, PluginSystemState>
    implements PluginSystemBloc {}

class _MockTabsBloc extends MockBloc<TabsEvent, TabsState>
    implements TabsBloc {}

class _NotifyingSettingsCache extends MemorySettingsCache {
  final notifications = StreamController<String>.broadcast();

  @override
  Stream<String> get changes => notifications.stream;

  @override
  Future<void> setObject<T>(String key, T? value) async {
    await super.setObject(key, value);
    notifications.add(key);
  }
}

ToolCatalogEntry _entry(
  String toolId,
  String label, {
  IconData? icon,
  String? imageIcon,
}) => ToolCatalogEntry(
  toolId: toolId,
  label: label,
  order: 10,
  icon: icon ?? FluentIcons.calendar_24_regular,
  imageIcon: imageIcon,
);

ToolCatalogEntry _pluginEntry(
  String pluginId,
  String label, {
  String? name,
  String description = 'test',
  String sourceType = 'packaged',
  bool networkEnabled = false,
}) => ToolCatalogEntry(
  toolId: pluginId,
  label: label,
  order: 900,
  icon: FluentIcons.puzzle_piece_24_regular,
  plugin: InstalledPlugin(
    pluginId: pluginId,
    name: name ?? label,
    version: '1.0.0',
    installPath: '/plugins/$pluginId',
    entrypointPath: 'index.html',
    enabled: true,
    pinned: false,
    pinnedToNavRail: false,
    showInTools: true,
    networkAccessGranted: networkEnabled,
    sourceType: sourceType,
    devRootPath: sourceType == 'development' ? '/dev/$pluginId' : null,
    manifest: PluginManifest(
      schemaVersion: 1,
      id: pluginId,
      name: name ?? label,
      version: '1.0.0',
      description: description,
      author: 'tester',
      homepage: '',
      entrypoint: 'index.html',
      minAppVersion: '1.0.0',
      sdkVersion: '1.x',
      permissions: const [],
      networkEnabled: networkEnabled,
      networkAllowlist: const [],
      toolTabTitle: label,
      toolTabOrder: 900,
      defaultPinned: false,
      publishedDataTypes: const [],
    ),
    installedAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  ),
);

/// עוטף קובייה בודדת בקופסה מרובעת, כדי שהבדיקות ימדדו את אותן אילוצים
/// שהרשת נותנת (childAspectRatio: 1.0).
Widget _tileHost(ToolTile tile, {double size = 100, ThemeData? theme}) =>
    MaterialApp(
      theme: theme ?? ThemeData(colorSchemeSeed: Colors.blue),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Center(
            child: SizedBox(width: size, height: size, child: tile),
          ),
        ),
      ),
    );

/// רוחב התוכן בפאנל שבברירת מחדל: `ContextOverlayPanel` ברוחב 440, פחות
/// `contentPadding` של 16 מכל צד.
const double _kDefaultPanelContentWidth = 408;

Widget _launcherHost({
  required SettingsBloc settingsBloc,
  required PluginSystemBloc pluginSystemBloc,
  required TabsBloc tabsBloc,
  required ValueChanged<ToolCatalogEntry> onToolSelected,
  double width = 520,
  double height = 600,
  bool showDevTools = false,
  ToolsLauncherSection section = ToolsLauncherSection.tools,
  PluginUpdatesCubit? pluginUpdates,
  ThemeData? theme,
}) => MaterialApp(
  themeAnimationDuration: Duration.zero,
  theme: theme ?? ThemeData(colorSchemeSeed: Colors.blue),
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      body: SizedBox(
        width: width,
        height: height,
        child: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<PluginSystemBloc>.value(value: pluginSystemBloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            if (pluginUpdates != null)
              BlocProvider<PluginUpdatesCubit>.value(value: pluginUpdates)
            else
              BlocProvider<PluginUpdatesCubit>(
                create: (_) => allVerifiedUpdatesCubit(),
              ),
          ],
          child: ToolsLauncherPanel(
            onToolSelected: onToolSelected,
            onClose: () {},
            showDevTools: showDevTools,
            section: section,
          ),
        ),
      ),
    ),
  ),
);

/// מציאת כפתור ⋯ של קובייה לפי התווית שכתובה בה.
Finder _menuButtonOf(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(ToolTile)),
  matching: find.byIcon(FluentIcons.more_vertical_24_regular),
);

bool _isCardSelected(WidgetTester tester, String label) => tester
    .widget<ToolTile>(
      find.ancestor(of: find.text(label), matching: find.byType(ToolTile)),
    )
    .isHighlighted;

int _selectedCardCount(WidgetTester tester) => tester
    .widgetList<ToolTile>(find.byType(ToolTile))
    .where((tile) => tile.isHighlighted)
    .length;

/// מריץ גוף בדיקה כפלטפורמת שולחן עבודה. האיפוס חייב לקרות בתוך גוף הבדיקה,
/// כי flutter_test מוודא שמשתני ה-debug נוקו לפני שה-tearDown רץ.
Future<void> _asDesktop(Future<void> Function() body) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

/// האם פריט התפריט הפתוח פעיל (פעולת הזזה בקצה הקבוצה מעומעמת).
/// שורה בתת-תפריט היא MenuItemButton; שורת אב של תת-תפריט פעילה כשיש לה
/// SubmenuButton (שורה מושבתת בלי תת-תפריט היא PopupMenuItem מעומעם).
bool _menuItemEnabled(WidgetTester tester, String label) {
  final button = find.ancestor(
    of: find.text(label),
    matching: find.byType(MenuItemButton),
  );
  if (button.evaluate().isNotEmpty) {
    return tester.widget<MenuItemButton>(button.first).onPressed != null;
  }
  if (find
      .ancestor(of: find.text(label), matching: find.byType(SubmenuButton))
      .evaluate()
      .isNotEmpty) {
    return true;
  }
  return tester
      .widget<PopupMenuItem<VoidCallback>>(
        find.ancestor(
          of: find.text(label),
          matching: find.byType(PopupMenuItem<VoidCallback>),
        ),
      )
      .enabled;
}

void main() {
  setUp(() => Settings.init(cacheProvider: MemorySettingsCache()));

  testWidgets('פתיחת משגר הכלים בתוך overlay אינה זורקת ParentDataWidget', (
    tester,
  ) async {
    final key = GlobalKey<_ToolsLauncherOverlayHarnessState>();
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final pluginSystemBloc = _TestPluginSystemBloc(PluginSystemInitial());
    final tabsBloc = _TestTabsBloc(TabsState.initial());
    addTearDown(() async {
      await settingsBloc.close();
      await pluginSystemBloc.close();
      await tabsBloc.close();
    });

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<PluginSystemBloc>.value(value: pluginSystemBloc),
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<PluginUpdatesCubit>(
            create: (_) => allVerifiedUpdatesCubit(),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(body: _ToolsLauncherOverlayHarness(key: key)),
        ),
      ),
    );

    key.currentState!.open();
    await tester.pump();
    await tester.pump();

    expect(find.text('כלים ותוספים'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('שדה החיפוש בפאנל הכלים מקבל פוקוס גם כשהמסך כבר ממוקד', (
    tester,
  ) async {
    await _asDesktop(() async {
      final key = GlobalKey<_ToolsLauncherOverlayHarnessState>();
      final backgroundFocusNode = FocusNode();
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      final pluginSystemBloc = _TestPluginSystemBloc(PluginSystemInitial());
      final tabsBloc = _TestTabsBloc(TabsState.initial());
      addTearDown(() async {
        backgroundFocusNode.dispose();
        await settingsBloc.close();
        await pluginSystemBloc.close();
        await tabsBloc.close();
      });

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<PluginSystemBloc>.value(value: pluginSystemBloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<PluginUpdatesCubit>(
              create: (_) => allVerifiedUpdatesCubit(),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: _ToolsLauncherOverlayHarness(
                key: key,
                backgroundFocusNode: backgroundFocusNode,
              ),
            ),
          ),
        ),
      );

      backgroundFocusNode.requestFocus();
      await tester.pump();
      expect(backgroundFocusNode.hasFocus, isTrue);

      key.currentState!.open();
      await tester.pump();
      await tester.pump();
      await tester.pump();

      final searchField = tester.widget<TextField>(
        find.descendant(
          of: find.byType(ToolsLauncherPanel),
          matching: find.byType(TextField),
        ),
      );
      expect(searchField.focusNode!.hasFocus, isTrue);
      expect(backgroundFocusNode.hasFocus, isFalse);
    });
  });

  testWidgets(
    'במכשיר מגע פתיחת פאנל הכלים אינה ממקדת את שדה החיפוש (issue #6062)',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final key = GlobalKey<_ToolsLauncherOverlayHarnessState>();
        final backgroundFocusNode = FocusNode();
        final settingsBloc = StubSettingsBloc(SettingsState.initial());
        final pluginSystemBloc = _TestPluginSystemBloc(PluginSystemInitial());
        final tabsBloc = _TestTabsBloc(TabsState.initial());
        addTearDown(() async {
          backgroundFocusNode.dispose();
          await settingsBloc.close();
          await pluginSystemBloc.close();
          await tabsBloc.close();
        });

        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
              BlocProvider<PluginSystemBloc>.value(value: pluginSystemBloc),
              BlocProvider<TabsBloc>.value(value: tabsBloc),
              BlocProvider<PluginUpdatesCubit>(
                create: (_) => allVerifiedUpdatesCubit(),
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: _ToolsLauncherOverlayHarness(
                  key: key,
                  backgroundFocusNode: backgroundFocusNode,
                ),
              ),
            ),
          ),
        );

        backgroundFocusNode.requestFocus();
        await tester.pump();

        key.currentState!.open();
        await tester.pump();
        await tester.pump();
        await tester.pump();

        final searchField = tester.widget<TextField>(
          find.descendant(
            of: find.byType(ToolsLauncherPanel),
            matching: find.byType(TextField),
          ),
        );
        // פוקוס לשדה הטקסט הוא מה שפותח את המקלדת הווירטואלית.
        expect(searchField.focusNode!.hasFocus, isFalse);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('חצים ו-Enter פותחים את הקובייה המסומנת משדה החיפוש', (
    tester,
  ) async {
    await _asDesktop(() async {
      final settingsBloc = _MockSettingsBloc();
      final pluginSystemBloc = _MockPluginSystemBloc();
      final tabsBloc = _MockTabsBloc();
      ToolCatalogEntry? selected;

      whenListen(
        settingsBloc,
        const Stream<SettingsState>.empty(),
        initialState: SettingsState.initial(),
      );
      whenListen(
        pluginSystemBloc,
        const Stream<PluginSystemState>.empty(),
        initialState: PluginSystemInitial(),
      );
      whenListen(
        tabsBloc,
        const Stream<TabsState>.empty(),
        initialState: TabsState.initial(),
      );

      await tester.pumpWidget(
        _launcherHost(
          settingsBloc: settingsBloc,
          pluginSystemBloc: pluginSystemBloc,
          tabsBloc: tabsBloc,
          onToolSelected: (entry) => selected = entry,
        ),
      );
      await tester.pump();

      final searchField = tester.widget<TextField>(find.byType(TextField));
      expect(searchField.focusNode!.hasFocus, isTrue);

      await tester.enterText(find.byType(TextField), 'ה');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(selected?.toolId, 'builtin.notes');
    });
  });

  group('normalizeToolSearchText', () {
    test('מסיר ניקוד, גרשיים ומקפים', () {
      expect(normalizeToolSearchText('רָאשֵׁי תֵּיבוֹת'), 'ראשי תיבות');
      expect(normalizeToolSearchText('ארמי-עברי'), 'ארמיעברי');
      expect(normalizeToolSearchText('ר"ת'), 'רת');
    });

    test('מכווץ רווחים ומוריד רישיות', () {
      expect(normalizeToolSearchText('  Foo   BAR '), 'foo bar');
    });

    test('מסיר גרש עברי ומקפים ארוכים', () {
      expect(normalizeToolSearchText('צ׳ק—דש–שתיים'), 'צקדששתיים');
    });

    test('מחרוזת רווחים בלבד הופכת לריקה', () {
      expect(normalizeToolSearchText('    '), '');
    });

    test('ספרות ותווים לטיניים נשמרים', () {
      expect(normalizeToolSearchText('Gematria 42'), 'gematria 42');
    });
  });

  group('filterToolEntries', () {
    final entries = [
      _entry('builtin.calendar', 'לוח שנה'),
      _entry('builtin.gematria', 'גימטריה'),
      _entry('builtin.acronyms_dictionary', 'ראשי תיבות'),
    ];

    test('חיפוש ריק מחזיר הכל', () {
      expect(filterToolEntries(entries, '   ').length, 3);
    });

    test('התאמת תת-מחרוזת בתווית', () {
      expect(filterToolEntries(entries, 'גימ').map((e) => e.toolId), [
        'builtin.gematria',
      ]);
    });

    test('חיפוש עם ניקוד/מקף עדיין מתאים', () {
      expect(filterToolEntries(entries, 'לוּחַ').map((e) => e.toolId), [
        'builtin.calendar',
      ]);
    });

    test('ללא התאמה — רשימה ריקה', () {
      expect(filterToolEntries(entries, 'זזזז'), isEmpty);
    });

    // שם התוסף במניפסט יכול להיות שונה מכותרת הלשונית שלו.
    test('מתאים גם לפי שם התוסף ולא רק לפי התווית', () {
      final withPlugin = [_pluginEntry('com.example.x', 'מפה', name: 'Atlas')];
      expect(filterToolEntries(withPlugin, 'atlas').length, 1);
      expect(filterToolEntries(withPlugin, 'מפה').length, 1);
    });

    test('החיפוש אינו תלוי רישיות', () {
      final withPlugin = [_pluginEntry('com.example.x', 'Map', name: 'Atlas')];
      expect(filterToolEntries(withPlugin, 'MAP').length, 1);
    });

    test('שומר על סדר הרשומות המקורי', () {
      final result = filterToolEntries([
        _entry('a', 'אלף'),
        _entry('b', 'שני'),
        _entry('c', 'שלישי'),
      ], 'ש');
      expect(result.map((e) => e.toolId), ['b', 'c']);
    });

    test('רשימת מקור ריקה מחזירה ריק', () {
      expect(filterToolEntries(const [], 'משהו'), isEmpty);
    });
  });

  group('groupToolEntries', () {
    test('שומר את סדר הקטלוג ומחלק רק במעבר בין סוגי רשומות', () {
      final groups = groupToolEntries([
        _pluginEntry('com.example.leading', 'תוסף מקדים'),
        _entry('builtin.calendar', 'לוח שנה'),
        _entry('builtin.gematria', 'גימטריה'),
        _pluginEntry('com.example.x', 'תוסף'),
      ]);
      expect(groups.map((g) => g.label), [
        kPluginsGroupLabel,
        kBuiltInToolsGroupLabel,
        kPluginsGroupLabel,
      ]);
      expect(groups[1].entries.map((e) => e.toolId), [
        'builtin.calendar',
        'builtin.gematria',
      ]);
      expect(groups.first.entries.single.toolId, 'com.example.leading');
      expect(groups.last.entries.single.toolId, 'com.example.x');
    });

    test('מקטע ריק אינו מוחזר', () {
      expect(
        groupToolEntries([_entry('builtin.calendar', 'לוח שנה')]).single.label,
        kBuiltInToolsGroupLabel,
      );
      expect(
        groupToolEntries([_pluginEntry('com.example.x', 'תוסף')]).single.label,
        kPluginsGroupLabel,
      );
    });

    test('הסדר בתוך כל מקטע נשמר כפי שהתקבל', () {
      final groups = groupToolEntries([
        _pluginEntry('p.b', 'ב'),
        _entry('builtin.z', 'ז'),
        _entry('builtin.a', 'א'),
        _pluginEntry('p.a', 'א'),
      ]);
      expect(groups[1].entries.map((e) => e.toolId), [
        'builtin.z',
        'builtin.a',
      ]);
      expect(groups.first.entries.single.toolId, 'p.b');
      expect(groups.last.entries.single.toolId, 'p.a');
    });

    test('רשימה ריקה — אין קבוצות', () {
      expect(groupToolEntries(const []), isEmpty);
    });
  });

  // ניווט המקלדת ממופה לאינדקס ברשימה השטוחה, ולכן היא חייבת להיות בסדר
  // הרינדור — כולל תוסף שהמיון הקדים לכלים המובנים.
  group('orderedToolEntries', () {
    test('מחזיר את סדר הרינדור, כולל תוסף שמופיע לפני מובנים', () {
      final ordered = orderedToolEntries([
        _pluginEntry('com.example.first', 'תוסף מקדים'),
        _entry('builtin.calendar', 'לוח שנה'),
        _pluginEntry('com.example.x', 'תוסף'),
      ]);
      expect(ordered.map((e) => e.toolId), [
        'com.example.first',
        'builtin.calendar',
        'com.example.x',
      ]);
    });

    test('שומר על אורך הרשימה', () {
      final input = [
        _entry('a', 'א'),
        _pluginEntry('p', 'תוסף'),
        _entry('b', 'ב'),
      ];
      expect(orderedToolEntries(input).length, input.length);
    });

    test('רשימה ריקה', () {
      expect(orderedToolEntries(const []), isEmpty);
    });
  });

  group('צפיפות מצומצמת', () {
    ThemeData densityTheme({required bool compact}) => AppThemeData.light(
      AppThemeData.createColorScheme(
        AppSeedColors.defaultLight,
        Brightness.light,
      ),
      compactMenuMode: compact,
    );

    /// הקוביות בפאנל ברוחב ברירת המחדל (440) בחלון 1024×600: גודל הקובייה
    /// ומספר הקוביות שנראות במלואן.
    Future<({Size tile, int visible})> pumpGrid(
      WidgetTester tester, {
      required bool compact,
    }) async {
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      final pluginSystemBloc = _MockPluginSystemBloc();
      final tabsBloc = _MockTabsBloc();
      whenListen(
        pluginSystemBloc,
        const Stream<PluginSystemState>.empty(),
        initialState: PluginSystemInitial(),
      );
      whenListen(
        tabsBloc,
        const Stream<TabsState>.empty(),
        initialState: TabsState.initial(),
      );
      await tester.binding.setSurfaceSize(const Size(1024, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _launcherHost(
          settingsBloc: settingsBloc,
          pluginSystemBloc: pluginSystemBloc,
          tabsBloc: tabsBloc,
          onToolSelected: (_) {},
          width: 440,
          height: 600,
          theme: densityTheme(compact: compact),
        ),
      );
      await tester.pump();
      final viewport = tester.getRect(find.byType(CustomScrollView));
      final tiles = find.byType(ToolTile);
      final visible = tiles
          .evaluate()
          .map((e) => tester.getRect(find.byWidget(e.widget)))
          .where(
            (r) => r.top >= viewport.top - 0.5 && r.bottom <= viewport.bottom,
          )
          .length;
      return (tile: tester.getSize(tiles.first), visible: visible);
    }

    testWidgets('רגיל: ארבע קוביות בשורה, בגודל של היום', (tester) async {
      final grid = await pumpGrid(tester, compact: false);
      // (440 − 2×16 − 14 − 3×8) / 4.
      expect(grid.tile.width, closeTo(92.5, 0.01));
      expect(grid.tile.height, closeTo(92.5, 0.01));
    });

    testWidgets('מצומצם: חמש קוביות קטנות בשורה, ויותר קוביות נראות', (
      tester,
    ) async {
      final regular = await pumpGrid(tester, compact: false);
      final compact = await pumpGrid(tester, compact: true);
      // (440 − 2×8 − 14 − 4×4) / 5.
      expect(compact.tile.width, closeTo(78.8, 0.01));
      expect(compact.tile.width, lessThan(regular.tile.width));
      // בקטלוג הבדיקה כל הכלים נכנסים גם ברגיל; לא פחות קוביות נראות.
      expect(compact.visible, greaterThanOrEqualTo(regular.visible));
      expect(compact.tile.height, lessThan(regular.tile.height));
      debugPrint(
        'tool tiles visible 1024x600: regular ${regular.visible}, '
        'compact ${compact.visible}',
      );
      // האייקון קטן עם הקובייה.
      final icon = tester.widget<Icon>(
        find
            .descendant(
              of: find.byType(ToolTile).first,
              matching: find.byType(Icon),
            )
            .first,
      );
      expect(icon.size, ToolTile.maxIconSizeCompact);
    });

    testWidgets('החלפה בזמן שימוש: הסימון והחיפוש נשמרים, והחצים לפי מספר '
        'העמודות החדש', (tester) async {
      await _asDesktop(() async {
        final settingsBloc = StubSettingsBloc(SettingsState.initial());
        final pluginSystemBloc = _MockPluginSystemBloc();
        final tabsBloc = _MockTabsBloc();
        whenListen(
          pluginSystemBloc,
          const Stream<PluginSystemState>.empty(),
          initialState: PluginSystemInitial(),
        );
        whenListen(
          tabsBloc,
          const Stream<TabsState>.empty(),
          initialState: TabsState.initial(),
        );
        await tester.binding.setSurfaceSize(const Size(1024, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        Future<void> pump({required bool compact, double width = 440}) async {
          await tester.pumpWidget(
            _launcherHost(
              settingsBloc: settingsBloc,
              pluginSystemBloc: pluginSystemBloc,
              tabsBloc: tabsBloc,
              onToolSelected: (_) {},
              width: width,
              theme: densityTheme(compact: compact),
            ),
          );
          await tester.pumpAndSettle();
        }

        List<ToolTile> tiles() =>
            tester.widgetList<ToolTile>(find.byType(ToolTile)).toList();
        int highlighted() => tiles().indexWhere((t) => t.isHighlighted);
        Future<void> down() async {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
        }

        await pump(compact: false);
        final state = tester.state(find.byType(ToolsLauncherPanel));
        await down();
        expect(highlighted(), 0);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(highlighted(), 1);

        await pump(compact: true);
        expect(
          identical(tester.state(find.byType(ToolsLauncherPanel)), state),
          isTrue,
        );
        expect(highlighted(), 1);
        await down();
        expect(highlighted(), 6, reason: 'חמש עמודות במצומצם');

        await pump(compact: false);
        expect(highlighted(), 6);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(highlighted(), 2, reason: 'ארבע עמודות ברגיל');

        await pump(compact: true, width: 320);
        await down();
        // 320 − 16 − 14 = 290: שלוש עמודות של 76 לפחות.
        expect(highlighted(), 5);

        // שדה החיפוש: הטקסט והפוקוס.
        final field = find.byType(EditableText).first;
        await tester.enterText(field, 'לוח');
        await tester.pumpAndSettle();
        await pump(compact: false, width: 320);
        expect(tester.widget<EditableText>(field).controller.text, 'לוח');
        expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      });
    });

    for (final width in [240.0, 320.0, 440.0]) {
      for (final textScale in [1.0, 1.3, 2.0]) {
        testWidgets('מצומצם: רוחב $width וטקסט $textScale בלי גלישה', (
          tester,
        ) async {
          tester.platformDispatcher.textScaleFactorTestValue = textScale;
          addTearDown(
            tester.platformDispatcher.clearTextScaleFactorTestValue,
          );
          final settingsBloc = StubSettingsBloc(SettingsState.initial());
          final pluginSystemBloc = _MockPluginSystemBloc();
          final tabsBloc = _MockTabsBloc();
          whenListen(
            pluginSystemBloc,
            const Stream<PluginSystemState>.empty(),
            initialState: PluginSystemInitial(),
          );
          whenListen(
            tabsBloc,
            const Stream<TabsState>.empty(),
            initialState: TabsState.initial(),
          );
          await tester.pumpWidget(
            _launcherHost(
              settingsBloc: settingsBloc,
              pluginSystemBloc: pluginSystemBloc,
              tabsBloc: tabsBloc,
              onToolSelected: (_) {},
              width: width,
              theme: densityTheme(compact: true),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final tile = tester.getSize(find.byType(ToolTile).first);
          expect(tile.shortestSide, greaterThanOrEqualTo(48));
        });
      }
    }

    test('עמודות במצומצם: קוביות של 76, עד שש', () {
      expect(toolGridColumns(394), 4);
      expect(toolGridColumns(410, compact: true), 5);
      expect(
        toolGridColumns(kToolTileTargetWidthCompact * 20, compact: true),
        6,
      );
      expect(toolGridColumns(0, compact: true), 2);
    });
  });

  group('toolGridColumns', () {
    test('רוחב צר נעצר על מינימום 2 עמודות', () {
      expect(toolGridColumns(0), 2);
      expect(toolGridColumns(kToolTileTargetWidth), 2);
    });

    test('גדל עם הרוחב', () {
      expect(toolGridColumns(kToolTileTargetWidth * 3), 3);
      expect(toolGridColumns(kToolTileTargetWidth * 4), 4);
    });

    test('רוחב גדול נעצר על מקסימום 5 עמודות', () {
      expect(toolGridColumns(kToolTileTargetWidth * 20), 5);
    });

    test('רוחב חלקי מעגל כלפי מטה', () {
      expect(toolGridColumns(kToolTileTargetWidth * 3.9), 3);
    });
  });

  group('nextHighlightIndex', () {
    test('זז בתוך הטווח', () {
      expect(nextHighlightIndex(current: 0, delta: 1, total: 5), 1);
      expect(nextHighlightIndex(current: 3, delta: -2, total: 5), 1);
    });

    test('נעצר בקצה העליון ואינו גולש למחזוריות', () {
      expect(nextHighlightIndex(current: 4, delta: 1, total: 5), 4);
      expect(nextHighlightIndex(current: 4, delta: 3, total: 5), 4);
    });

    test('נעצר באפס', () {
      expect(nextHighlightIndex(current: 0, delta: -1, total: 5), 0);
      expect(nextHighlightIndex(current: 1, delta: -9, total: 5), 0);
    });

    test('רשימה ריקה מחזירה 0 ואינה זורקת', () {
      expect(nextHighlightIndex(current: 3, delta: 1, total: 0), 0);
    });

    test('פריט יחיד נשאר על 0', () {
      expect(nextHighlightIndex(current: 0, delta: 1, total: 1), 0);
    });

    // ממצב "אין סימון" כל חץ מסמן את הראשונה; בלי זה חץ למטה היה מדלג שורה
    // שלמה ומסמן את הקובייה החמישית.
    test('ממצב ללא סימון כל חץ מסמן את הקובייה הראשונה', () {
      expect(nextHighlightIndex(current: -1, delta: 1, total: 7), 0);
      expect(nextHighlightIndex(current: -1, delta: 5, total: 7), 0);
      expect(nextHighlightIndex(current: -1, delta: -5, total: 7), 0);
    });
  });

  group('nextVerticalHighlightIndex (#7635)', () {
    int move(int current, {required bool down, int columns = 3}) =>
        nextVerticalHighlightIndex(
          current: current,
          down: down,
          groupSizes: const [1, 7],
          columns: columns,
        );

    test('מהכלי היחיד חץ למטה יורד לתוסף הראשון, בכל מספר עמודות', () {
      for (final columns in [2, 3, 4, 5]) {
        expect(move(0, down: true, columns: columns), 1, reason: '$columns');
      }
    });

    test('בתוך קבוצה — אותה עמודה בשורה הבאה והקודמת', () {
      // תוספים: אינדקסים 1..7, בשורות [1,2,3] [4,5,6] [7].
      expect(move(2, down: true), 5);
      expect(move(5, down: false), 2);
    });

    test('שורה קצרה יותר — הקובייה האחרונה בה', () {
      expect(move(6, down: true), 7);
      expect(
        nextVerticalHighlightIndex(
          current: 2,
          down: true,
          groupSizes: const [3, 1],
          columns: 3,
        ),
        3,
      );
    });

    test('חץ למעלה מהשורה הראשונה עולה לשורה האחרונה של הקבוצה הקודמת', () {
      expect(move(1, down: false), 0);
      expect(move(3, down: false), 0);
      expect(
        nextVerticalHighlightIndex(
          current: 5,
          down: false,
          groupSizes: const [4, 3],
          columns: 3,
        ),
        3,
      );
    });

    test('בקצוות הרשת הסימון נשאר במקומו', () {
      expect(move(0, down: false), 0);
      expect(move(7, down: true), 7);
    });

    test('ממצב ללא סימון — הקובייה הראשונה; רשימה ריקה אינה זורקת', () {
      expect(move(-1, down: true), 0);
      expect(move(-1, down: false), 0);
      expect(
        nextVerticalHighlightIndex(
          current: 0,
          down: true,
          groupSizes: const [],
          columns: 3,
        ),
        0,
      );
    });
  });

  group('ToolTile', () {
    ToolTile buildTile({
      ToolCatalogEntry? entry,
      bool isOpen = false,
      bool isHighlighted = false,
      VoidCallback? onTap,
      List<ToolTileAction> actions = const [],
      int movePulse = 0,
    }) => ToolTile(
      entry: entry ?? _entry('builtin.calendar', 'לוח שנה'),
      isOpen: isOpen,
      isHighlighted: isHighlighted,
      onTap: onTap ?? () {},
      actions: actions,
      movePulse: movePulse,
    );

    testWidgets('כלי מובנה בלי מסגרת, כמו תוסף', (tester) async {
      await tester.pumpWidget(_tileHost(buildTile()));
      expect(find.byType(AppCard), findsNothing);

      final material = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(ToolTile),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(material.color, Colors.transparent);
      expect(material.shape, AppTokens.roundedShape);
    });

    // סדר גודל של סמל תוכנה: בקובייה רגילה האייקון מגיע לגודלו המרבי.
    testWidgets('האייקון מגיע לגודל המרבי בקובייה רגילה', (tester) async {
      await tester.pumpWidget(_tileHost(buildTile()));

      final icon = tester.widget<Icon>(
        find.byIcon(FluentIcons.calendar_24_regular),
      );
      expect(
        icon.size,
        ToolTileMetrics.iconSizeFor(100 - AppTokens.spaceXS * 2),
      );
      expect(icon.size, ToolTileMetrics.maxIconSize);
    });

    // בפאנל מצומצם האייקון מתכווץ, אחרת שתי שורות התווית נחתכות.
    testWidgets('קובייה קטנה מקבלת אייקון קטן ללא חריגת פריסה', (tester) async {
      await tester.pumpWidget(_tileHost(buildTile(), size: 70));
      expect(tester.takeException(), isNull);

      final icon = tester.widget<Icon>(
        find.byIcon(FluentIcons.calendar_24_regular),
      );
      expect(icon.size, lessThan(ToolTileMetrics.maxIconSize));
      expect(icon.size, greaterThanOrEqualTo(ToolTileMetrics.minIconSize));
    });

    testWidgets('האייקון והטקסט ממורכזים אופקית בקובייה', (tester) async {
      await tester.pumpWidget(_tileHost(buildTile()));

      final tileCenter = tester.getCenter(find.byType(ToolTile));
      final iconCenter = tester.getCenter(
        find.byIcon(FluentIcons.calendar_24_regular),
      );
      final textCenter = tester.getCenter(find.text('לוח שנה'));

      expect(iconCenter.dx, moreOrLessEquals(tileCenter.dx, epsilon: 0.5));
      expect(textCenter.dx, moreOrLessEquals(tileCenter.dx, epsilon: 0.5));
    });

    // גוש האייקון+טקסט ממורכז אנכית כיחידה אחת — לא כל רכיב לחוד.
    testWidgets('גוש התוכן ממורכז אנכית', (tester) async {
      await tester.pumpWidget(_tileHost(buildTile()));

      final tileCenter = tester.getCenter(find.byType(ToolTile));
      final iconBoxRect = tester.getRect(
        find.byIcon(FluentIcons.calendar_24_regular),
      );
      final textRect = tester.getRect(find.text('לוח שנה'));

      final blockCenter = (iconBoxRect.top + textRect.bottom) / 2;
      expect(iconBoxRect.top, lessThan(tileCenter.dy));
      expect(textRect.bottom, greaterThan(tileCenter.dy));
      expect(blockCenter, moreOrLessEquals(tileCenter.dy, epsilon: 1));
    });

    testWidgets('תווית ארוכה אינה גולשת מהקובייה', (tester) async {
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            entry: _entry('builtin.x', 'כותרת ארוכה מאוד של כלי עם הרבה מילים'),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('imageIcon מוצג כ-ImageIcon במקום Icon', (tester) async {
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            entry: _entry(
              'builtin.shamor_zachor',
              'שמור וזכור',
              imageIcon: 'assets/logos/otzar.ico',
            ),
          ),
        ),
      );
      expect(find.byType(ImageIcon), findsOneWidget);
      final imageIcon = tester.widget<ImageIcon>(find.byType(ImageIcon));
      expect(
        imageIcon.size,
        ToolTileMetrics.iconSizeFor(100 - AppTokens.spaceXS * 2),
      );
    });

    testWidgets('לחיצה מפעילה את onTap', (tester) async {
      var taps = 0;
      await tester.pumpWidget(_tileHost(buildTile(onTap: () => taps++)));
      await tester.tap(find.byType(ToolTile));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('תוסף ללא מסגרת נגיש במקלדת ובכל שטח האריח', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            entry: _pluginEntry('com.example.x', 'תוסף'),
            onTap: () => taps++,
          ),
        ),
      );
      final tile = find.byType(ToolTile);
      final bounds = tester.getRect(tile);
      expect(find.byType(AppCard), findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(bounds.center);
      await tester.pumpAndSettle();
      expect(tester.getRect(tile), bounds);
      await mouse.removePointer();
      await tester.pumpAndSettle();

      await tester.tapAt(bounds.bottomLeft + const Offset(8, -8));
      await tester.pumpAndSettle();
      expect(taps, 1);

      final focus = Focus.of(tester.element(find.text('תוסף')));
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(taps, 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(taps, 3);
      expect(tester.takeException(), isNull);
    });

    testWidgets('סימן "פתוח" מוצג רק כשהכלי פתוח', (tester) async {
      await tester.pumpWidget(_tileHost(buildTile()));
      expect(find.byIcon(FluentIcons.checkmark_circle_16_filled), findsNothing);

      await tester.pumpWidget(_tileHost(buildTile(isOpen: true)));
      expect(
        find.byIcon(FluentIcons.checkmark_circle_16_filled),
        findsOneWidget,
      );
    });

    testWidgets('תג DEV מוצג רק לתוסף בפיתוח', (tester) async {
      await tester.pumpWidget(
        _tileHost(buildTile(entry: _pluginEntry('com.example.x', 'תוסף'))),
      );
      expect(find.text('DEV'), findsNothing);

      await tester.pumpWidget(
        _tileHost(
          buildTile(
            entry: _pluginEntry(
              'com.example.dev',
              'תוסף פיתוח',
              sourceType: 'development',
            ),
          ),
        ),
      );
      expect(find.text('DEV'), findsOneWidget);
    });

    testWidgets('תוסף localhost נחשב גם הוא לפיתוח', (tester) async {
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            entry: _pluginEntry(
              'com.example.local',
              'תוסף מקומי',
              sourceType: 'localhost_dev',
            ),
          ),
        ),
      );
      expect(find.text('DEV'), findsOneWidget);
    });

    testWidgets('כלי מובנה או תוסף ללא תיאור אינם מקבלים tooltip נוסף', (
      tester,
    ) async {
      await tester.pumpWidget(_tileHost(buildTile()));
      expect(find.byType(Tooltip), findsNothing);

      await tester.pumpWidget(
        _tileHost(
          buildTile(
            entry: _pluginEntry('com.example.x', 'מפה', description: '  '),
          ),
        ),
      );
      expect(find.byType(Tooltip), findsNothing);
    });

    testWidgets('תיאור תוסף מופיע רק לאחר ריחוף מתמשך ונעלם ביציאה', (
      tester,
    ) async {
      const description = 'מציג מפה של מקומות המוזכרים בספרים';
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            entry: _pluginEntry('map', 'מפה', description: '  $description  '),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(ToolTile)));
      await tester.pump(AppTokens.hoverPreviewDelay ~/ 2);
      expect(find.text(description), findsNothing);
      await mouse.moveTo(Offset.zero);
      await tester.pump(AppTokens.hoverPreviewDelay);
      expect(find.text(description), findsNothing);

      await mouse.moveTo(tester.getCenter(find.byType(ToolTile)));
      await tester.pump(AppTokens.hoverPreviewDelay);
      await tester.pumpAndSettle();
      expect(find.text(description), findsOneWidget);

      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(find.text(description), findsNothing);
    });

    testWidgets('תיאור ארוך יורש את מגבלת הרוחב והכיווניות של הממשק', (
      tester,
    ) async {
      final description = List.filled(
        20,
        'תיאור ארוך של יכולות התוסף',
      ).join(' ');
      final theme = AppThemeData.light(
        AppThemeData.createColorScheme(Colors.blue, Brightness.light),
        compactMenuMode: false,
      );
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            entry: _pluginEntry('long', 'תוסף', description: description),
          ),
          theme: theme,
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(ToolTile)));
      await tester.pump(AppTokens.hoverPreviewDelay);
      await tester.pumpAndSettle();

      final text = find.text(description);
      expect(text, findsOneWidget);
      expect(
        tester.getSize(text).width,
        lessThanOrEqualTo(theme.tooltipTheme.constraints!.maxWidth),
      );
      expect(Directionality.of(tester.element(text)), TextDirection.rtl);
      expect(tester.takeException(), isNull);
    });

    testWidgets('תיאור מרחף משאיר את פתיחת הכלי ותפריט הפעולות זמינים', (
      tester,
    ) async {
      var opened = 0;
      var actionInvoked = false;
      const description = 'תיאור הכלי';
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            entry: _pluginEntry('map', 'מפה', description: description),
            onTap: () => opened++,
            actions: [
              ToolTileAction(
                icon: FluentIcons.eye_off_24_regular,
                label: 'הסתר מהממשק',
                onTap: () => actionInvoked = true,
              ),
            ],
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('מפה')));
      await tester.pump(AppTokens.hoverPreviewDelay);
      await tester.pumpAndSettle();
      expect(find.text(description), findsOneWidget);
      await tester.tap(find.text('מפה'));
      await tester.pumpAndSettle();
      expect(opened, 1);

      await mouse.moveTo(Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('מפה')));
      await tester.pump(AppTokens.hoverPreviewDelay);
      await tester.pumpAndSettle();
      await tester.tap(_menuButtonOf('מפה'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('הסתר מהממשק'));
      await tester.pumpAndSettle();
      expect(actionInvoked, isTrue);
    });

    testWidgets('לחיצה ארוכה במגע אינה נלכדת להצגת התיאור', (tester) async {
      const description = 'תיאור הכלי';
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            entry: _pluginEntry('map', 'מפה', description: description),
          ),
        ),
      );
      final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
      expect(tooltip.triggerMode, TooltipTriggerMode.manual);
      expect(tooltip.ignorePointer, isTrue);
      await tester.longPress(find.byType(ToolTile));
      await tester.pumpAndSettle();
      expect(find.text(description), findsNothing);
    });

    // הטולטיפ היחיד שנשאר בקובייה הוא של כפתור הפעולות, כמו בספרייה.
    testWidgets('הטולטיפ היחיד הוא של כפתור הפעולות', (tester) async {
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            actions: [
              ToolTileAction(
                icon: FluentIcons.eye_off_24_regular,
                label: 'הסתר מהממשק',
                onTap: () {},
              ),
            ],
          ),
        ),
      );
      expect(
        tester.widget<Tooltip>(find.byType(Tooltip)).message,
        'אפשרויות נוספות',
      );
    });

    testWidgets('סימון מקלדת מסמן את הכרטיס כנבחר', (tester) async {
      Material surface() => tester.widget<Material>(
        find
            .descendant(
              of: find.byType(ToolTile),
              matching: find.byType(Material),
            )
            .first,
      );
      await tester.pumpWidget(_tileHost(buildTile()));
      expect(surface().color, Colors.transparent);

      await tester.pumpWidget(_tileHost(buildTile(isHighlighted: true)));
      final context = tester.element(find.byType(ToolTile));
      expect(
        surface().color,
        AppSurfaces.selectedRow(Theme.of(context).colorScheme),
      );
    });

    testWidgets('בלי פעולות אין כפתור ⋯', (tester) async {
      await tester.pumpWidget(_tileHost(buildTile()));
      expect(
        find.byIcon(FluentIcons.more_vertical_24_regular),
        findsNothing,
      );
    });

    testWidgets('כפתור ⋯ מוצג כשיש פעולות ופותח אותן', (tester) async {
      var hidden = 0;
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            actions: [
              ToolTileAction(
                icon: FluentIcons.eye_off_24_regular,
                label: 'הסתר מהממשק',
                onTap: () => hidden++,
              ),
            ],
          ),
          size: 140,
        ),
      );

      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();
      expect(find.text('הסתר מהממשק'), findsOneWidget);

      await tester.tap(find.text('הסתר מהממשק'));
      await tester.pumpAndSettle();
      expect(hidden, 1);
    });

    // לחיצה על ⋯ אינה אמורה לפתוח את הכלי.
    testWidgets('לחיצה על ⋯ אינה מפעילה את onTap של הקובייה', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            onTap: () => taps++,
            actions: [
              ToolTileAction(
                icon: FluentIcons.eye_off_24_regular,
                label: 'הסתר מהממשק',
                onTap: () {},
              ),
            ],
          ),
          size: 140,
        ),
      );

      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();
      expect(taps, 0);
    });

    testWidgets('פעולה בלי onTap מוצגת מעומעמת ואינה נבחרת', (tester) async {
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            actions: const [
              ToolTileAction(
                icon: FluentIcons.arrow_left_24_regular,
                label: 'הזז אחורה',
                onTap: null,
              ),
            ],
          ),
          size: 140,
        ),
      );

      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();
      final item = tester.widget<PopupMenuItem<VoidCallback>>(
        find.ancestor(
          of: find.text('הזז אחורה'),
          matching: find.byType(PopupMenuItem<VoidCallback>),
        ),
      );
      expect(item.enabled, isFalse);
    });

    // מקום הכפתור נבחר כך שלא יתנגש בסימן "פתוח" שבפינה הנגדית.
    testWidgets('כפתור ⋯ יושב בפינה השמאלית-עליונה של הקובייה', (tester) async {
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            isOpen: true,
            actions: [
              ToolTileAction(
                icon: FluentIcons.eye_off_24_regular,
                label: 'הסתר מהממשק',
                onTap: () {},
              ),
            ],
          ),
          size: 140,
        ),
      );

      final tile = tester.getRect(find.byType(ToolTile));
      final button = tester.getRect(
        find.byIcon(FluentIcons.more_vertical_24_regular),
      );
      final openMark = tester.getRect(
        find.byIcon(FluentIcons.checkmark_circle_16_filled),
      );
      expect(button.center.dx, lessThan(tile.center.dx));
      expect(button.center.dy, lessThan(tile.center.dy));
      expect(
        button.center.dx,
        lessThan(openMark.center.dx),
        reason: 'סימן "פתוח" יושב בפינה הנגדית ואינו מתנגש בכפתור',
      );
      // האייקון קטן משטח הלחיצה — הכפתור נשאר נוח ללחיצה גם כשהנקודות זעירות.
      expect(button.width, lessThan(ToolTile.menuButtonSize));
      expect(
        tester
            .widget<Icon>(find.byIcon(FluentIcons.more_vertical_24_regular))
            .size,
        ToolTile.menuIconSize,
      );
    });

    testWidgets('פעולה עם תת-פעולות נפתחת כתת-תפריט', (tester) async {
      var moved = 0;
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            actions: [
              ToolTileAction(
                icon: FluentIcons.re_order_dots_vertical_24_regular,
                label: 'הזזה',
                onTap: null,
                children: [
                  ToolTileAction(
                    icon: FluentIcons.arrow_left_24_regular,
                    label: 'הזז אחורה',
                    onTap: () => moved++,
                  ),
                ],
              ),
            ],
          ),
          size: 140,
        ),
      );

      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();
      expect(find.text('הזזה'), findsOneWidget);
      expect(find.text('הזז אחורה'), findsNothing);

      await tester.tap(find.text('הזזה'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('הזז אחורה'));
      await tester.pumpAndSettle();
      expect(moved, 1);
    });

    testWidgets('תת-תפריט שכל פעולותיו מושבתות אינו נפתח', (tester) async {
      await tester.pumpWidget(
        _tileHost(
          buildTile(
            actions: const [
              ToolTileAction(
                icon: FluentIcons.re_order_dots_vertical_24_regular,
                label: 'הזזה',
                onTap: null,
                children: [
                  ToolTileAction(
                    icon: FluentIcons.arrow_left_24_regular,
                    label: 'הזז אחורה',
                    onTap: null,
                  ),
                ],
              ),
            ],
          ),
          size: 140,
        ),
      );

      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();
      expect(_menuItemEnabled(tester, 'הזזה'), isFalse);

      // שורת תת-תפריט מושבתת עדיין נפתחת בלחיצה על ה-InkWell הפנימי שלה, ולכן
      // היא מרונדרת כשורה רגילה מעומעמת — בלי תת-פעולות בכלל.
      await tester.tap(find.text('הזזה'));
      await tester.pumpAndSettle();
      expect(find.text('הזז אחורה'), findsNothing);
    });

    testWidgets('פעימת הזזה אינה זורקת ומתייצבת', (tester) async {
      await tester.pumpWidget(_tileHost(buildTile()));
      await tester.pumpWidget(_tileHost(buildTile(movePulse: 1)));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('לוח שנה'), findsOneWidget);
    });
    // #6409: כפתור ⋮ מוצג רק כשהעכבר מעל הקובייה (או כשהיא מסומנת במקלדת,
    // או כשהתפריט שלה פתוח). בלי עכבר — מגע — הכפתור מוצג תמיד.
    group('כפתור הפעולות בריחוף (issue #6409)', () {
      final actionTile = buildTile(
        actions: [
          ToolTileAction(
            icon: FluentIcons.eye_off_24_regular,
            label: 'הסתר מהממשק',
            onTap: () {},
          ),
        ],
      );

      double menuOpacity(WidgetTester tester) => tester
          .widgetList<AnimatedOpacity>(
            find.ancestor(
              of: find.byIcon(FluentIcons.more_vertical_24_regular),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .fold(1.0, (value, w) => value * w.opacity);

      Future<TestGesture> connectMouse(WidgetTester tester) async {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await tester.pumpAndSettle();
        return mouse;
      }

      testWidgets('עם עכבר: מוסתר, מופיע בריחוף ונעלם ביציאה', (tester) async {
        await tester.pumpWidget(_tileHost(actionTile));
        final mouse = await connectMouse(tester);
        expect(menuOpacity(tester), 0);

        await mouse.moveTo(tester.getCenter(find.byType(ToolTile)));
        await tester.pumpAndSettle();
        expect(menuOpacity(tester), 1);

        await mouse.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        expect(menuOpacity(tester), 0);
      });

      testWidgets('בלי עכבר (מגע) הכפתור מוצג תמיד', (tester) async {
        await tester.pumpWidget(_tileHost(actionTile));
        await tester.pumpAndSettle();
        expect(menuOpacity(tester), 1);
      });

      testWidgets('קובייה מסומנת במקלדת מציגה את הכפתור גם בלי ריחוף', (
        tester,
      ) async {
        await tester.pumpWidget(
          _tileHost(
            buildTile(
              isHighlighted: true,
              actions: [
                ToolTileAction(
                  icon: FluentIcons.eye_off_24_regular,
                  label: 'הסתר מהממשק',
                  onTap: () {},
                ),
              ],
            ),
          ),
        );
        await connectMouse(tester);
        expect(menuOpacity(tester), 1);
      });

      testWidgets('הכפתור נשאר גלוי כשהתפריט פתוח, והבחירה עובדת', (
        tester,
      ) async {
        var hidden = 0;
        await tester.pumpWidget(
          _tileHost(
            buildTile(
              actions: [
                ToolTileAction(
                  icon: FluentIcons.eye_off_24_regular,
                  label: 'הסתר מהממשק',
                  onTap: () => hidden++,
                ),
              ],
            ),
          ),
        );
        final mouse = await connectMouse(tester);
        final button = find.byIcon(FluentIcons.more_vertical_24_regular);
        await mouse.moveTo(tester.getCenter(button));
        await tester.pumpAndSettle();
        await mouse.down(tester.getCenter(button));
        await mouse.up();
        await tester.pumpAndSettle();

        final item = find.text('הסתר מהממשק');
        expect(item, findsOneWidget);
        await mouse.moveTo(tester.getCenter(item));
        await tester.pumpAndSettle();
        expect(menuOpacity(tester), 1, reason: 'הכפתור לא נעלם מתחת לתפריט');

        await mouse.down(tester.getCenter(item));
        await mouse.up();
        await tester.pumpAndSettle();
        expect(hidden, 1);
      });
    });
  });

  group('פאנל הכלים — סימון, גלילה, פעולות וסידור', () {
    late _RecordingSettingsBloc settingsBloc;
    late _RecordingPluginSystemBloc pluginSystemBloc;
    late _TestTabsBloc tabsBloc;
    late List<ToolCatalogEntry> selected;

    /// שני תוספים פעילים, כדי שתהיה גם קבוצת "תוספים" עם שכן להזזה.
    List<InstalledPlugin> plugins() => [
      _pluginEntry('com.example.a', 'תוסף א').plugin!,
      _pluginEntry('com.example.b', 'תוסף ב').plugin!,
    ];

    Future<void> pumpPanel(
      WidgetTester tester, {
      SettingsState? settings,
      PluginSystemState? pluginState,
      double width = 520,
      double height = 600,
      bool showDevTools = false,
      SettingsLanguage language = SettingsLanguage.hebrew,
      ToolsLauncherSection section = ToolsLauncherSection.tools,
      PluginUpdatesCubit? pluginUpdates,
    }) async {
      settingsBloc = _RecordingSettingsBloc(
        settings ?? SettingsState.initial(),
      );
      pluginSystemBloc = _RecordingPluginSystemBloc(
        pluginState ?? PluginSystemLoaded(plugins()),
      );
      tabsBloc = _TestTabsBloc(TabsState.initial());
      selected = [];
      addTearDown(() async {
        await settingsBloc.close();
        await pluginSystemBloc.close();
        await tabsBloc.close();
      });

      await tester.pumpWidget(
        SettingsTextScope(
          language: language,
          child: _launcherHost(
            settingsBloc: settingsBloc,
            pluginSystemBloc: pluginSystemBloc,
            tabsBloc: tabsBloc,
            onToolSelected: selected.add,
            width: width,
            height: height,
            showDevTools: showDevTools,
            section: section,
            pluginUpdates: pluginUpdates,
          ),
        ),
      );
      await tester.pump();
    }

    group('כלים והרחבות', () {
      const notice =
          'הרחבות אלה אינן חלק מאוצריא: הן פותחו בידי מפתחים עצמאיים, והאחריות עליהן מוטלת על מפתחיהן. התקנת הרחבות רבות עלולה לפגוע בנוחות השימוש — התקינו רק את מה שאתם צריכים.';
      const verifiedLabel =
          'התוסף פותח על ידי מפתחים עצמאיים ללא קשר לאוצריא, אבל עבר בדיקה ואישור על ידי צוות אוצריא.';
      const aiLabel = 'תוכן תורני שנכתב בבינה מלאכותית ולא אומת';

      Future<PluginUpdatesCubit> trusted(
        Map<String, PluginStoreTrust> marks,
      ) async {
        final cubit = PluginUpdatesCubit(
          trustStore: await trustStoreWithMarks(marks),
        );
        addTearDown(cubit.close);
        return cubit;
      }

      Future<void> pumpSection(
        WidgetTester tester,
        ToolsLauncherSection section, {
        Map<String, PluginStoreTrust> marks = const {
          'com.example.a': PluginStoreTrust(isVerified: true),
          'com.example.b': PluginStoreTrust(aiTorahContent: true),
        },
        PluginSystemState? pluginState,
        SettingsState? settings,
      }) async {
        final updates = await trusted(marks);
        await pumpPanel(
          tester,
          section: section,
          pluginUpdates: updates,
          pluginState: pluginState,
          settings: settings,
          height: 900,
        );
        await tester.pump();
      }

      testWidgets('כלים: מובנים ותוסף מאומת בנקודה ירוקה, בלי הבהרה', (
        tester,
      ) async {
        await pumpSection(tester, ToolsLauncherSection.tools);
        expect(find.text(kBuiltInToolsGroupLabel), findsOneWidget);
        expect(find.text(kPluginsGroupLabel), findsOneWidget);
        expect(find.text('תוסף א'), findsOneWidget);
        expect(find.text('תוסף ב'), findsNothing);
        expect(find.byTooltip(verifiedLabel), findsOneWidget);
        expect(find.text(notice), findsNothing);
        expect(
          find.text('התוספים אינם מפותחים ע"י אוצריא, ואין לפנות אליהם בנושא'),
          findsNothing,
        );
      });

      testWidgets('הרחבות: רק תוספים שלא אומתו, עם ההבהרה למעלה', (
        tester,
      ) async {
        await pumpSection(tester, ToolsLauncherSection.extensions);
        expect(find.text('הרחבות'), findsWidgets);
        expect(find.text(notice), findsOneWidget);
        expect(find.text('תוסף ב'), findsOneWidget);
        expect(find.byTooltip(aiLabel), findsOneWidget);
        expect(find.text('תוסף א'), findsNothing);
        expect(find.text(kBuiltInToolsGroupLabel), findsNothing);
        for (final tool in kBuiltInToolsCatalog) {
          expect(find.text(tool.label), findsNothing, reason: tool.toolId);
        }
        // ההבהרה בראש התוכן הנגלל: מתחת לחיפוש ומעל הקוביות.
        expect(
          tester.getTopLeft(find.text(notice)).dy,
          lessThan(tester.getTopLeft(find.text('תוסף ב')).dy),
        );
      });

      testWidgets('הרחבות ריקות: מצב ריק וקישור לחנות', (tester) async {
        await pumpSection(
          tester,
          ToolsLauncherSection.extensions,
          marks: const {
            'com.example.a': PluginStoreTrust(isVerified: true),
            'com.example.b': PluginStoreTrust(isVerified: true),
          },
        );
        expect(find.text('לא הותקנו הרחבות'), findsOneWidget);
        expect(find.text('לחנות התוספים'), findsOneWidget);
        expect(find.text(notice), findsOneWidget);
      });

      testWidgets('חיפוש בהרחבות אינו מחזיר כלים מובנים או תוסף מאומת', (
        tester,
      ) async {
        await pumpSection(tester, ToolsLauncherSection.extensions);
        await tester.enterText(find.byType(TextField).first, 'תוסף');
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('תוסף ב'), findsOneWidget);
        expect(find.text('תוסף א'), findsNothing);
      });

      testWidgets(
        'תיקייה של מאומתים בכלים; תיקייה מעורבת בהרחבות עם כל חבריה',
        (
          tester,
        ) async {
          final verifiedOnly = PluginGroup(
            id: 'g-verified',
            name: 'מאומתים',
            pluginIds: const ['com.example.a'],
          );
          final mixed = PluginGroup(
            id: 'g-mixed',
            name: 'מעורבת',
            pluginIds: const ['com.example.a', 'com.example.b'],
          );
          for (final (group, inTools) in [
            (verifiedOnly, true),
            (mixed, false),
          ]) {
            final state = PluginSystemLoaded(
              plugins(),
              groups: [group],
              groupsLoaded: true,
            );
            await pumpSection(
              tester,
              ToolsLauncherSection.tools,
              pluginState: state,
            );
            expect(
              find.text(group.name),
              inTools ? findsOneWidget : findsNothing,
            );
            await pumpSection(
              tester,
              ToolsLauncherSection.extensions,
              pluginState: state,
            );
            expect(
              find.text(group.name),
              inTools ? findsNothing : findsOneWidget,
            );
          }
        },
      );
    });

    Future<void> openMenu(WidgetTester tester, String label) async {
      await tester.tap(_menuButtonOf(label));
      await tester.pumpAndSettle();
    }

    Future<void> tapMenuItem(WidgetTester tester, String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    /// פותח את תפריט הקובייה ואת תת-תפריט "הזזה" שבתוכו.
    Future<void> openMoveSubmenu(WidgetTester tester, String label) async {
      await openMenu(tester, label);
      await tester.tap(find.text('הזזה'));
      await tester.pumpAndSettle();
    }

    Future<void> selectSort(WidgetTester tester, String label) async {
      await tester.tap(find.byTooltip('סדר הכלים'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    List<String> displayedIds(WidgetTester tester) => tester
        .widgetList<ToolTile>(find.byType(ToolTile))
        .map((tile) => tile.entry.toolId)
        .toList();

    SettingsState pluginsOnlySettings() => SettingsState.initial().copyWith(
      hiddenBuiltInToolIds: kBuiltInToolsCatalog
          .map((tool) => tool.toolId)
          .toSet(),
    );

    testWidgets('מיון באנגלית משתמש בשמות הכלים כפי שהם מוצגים', (
      tester,
    ) async {
      await saveToolSortMode(ToolSortMode.alphabetical);
      await pumpPanel(
        tester,
        language: SettingsLanguage.english,
        pluginState: PluginSystemLoaded(const []),
      );

      expect(
        displayedIds(tester).take(2),
        ['builtin.acronyms_dictionary', 'builtin.aramaic_dictionary'],
      );
      expect(find.text('Acronyms'), findsOneWidget);
    });

    testWidgets('שינוי מצב מחלון אחר מבטל הזזה שהמתינה לסוף הפריים', (
      tester,
    ) async {
      final cache = _NotifyingSettingsCache();
      addTearDown(cache.notifications.close);
      await Settings.init(cacheProvider: cache);
      await pumpPanel(tester, settings: pluginsOnlySettings());
      final tile = tester.widgetList<ToolTile>(find.byType(ToolTile)).first;
      final moveLater = tile.actions.first.children!.firstWhere(
        (action) => action.label == 'הזז קדימה',
      );

      moveLater.onTap!();
      await saveToolSortMode(ToolSortMode.alphabetical);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AppPopupMenuButton<ToolSortMode>>(
              find.byType(AppPopupMenuButton<ToolSortMode>),
            )
            .initialValue,
        ToolSortMode.alphabetical,
      );
      expect(
        pluginSystemBloc.recorded.whereType<ReorderPluginsRequested>(),
        isEmpty,
      );
    });

    testWidgets('מיון א–ב שומר סדר אישי גם אחרי סגירה ופתיחה מחדש', (
      tester,
    ) async {
      final customSettings = SettingsState.initial().copyWith(
        builtInToolsOrder: ['builtin.biographies', 'builtin.calendar'],
      );
      final customPlugins = PluginSystemLoaded([
        _pluginEntry('last', 'תוסף ת').plugin!,
        _pluginEntry('first', 'תוסף א').plugin!,
      ]);
      await pumpPanel(
        tester,
        settings: customSettings,
        pluginState: customPlugins,
      );
      final personal = displayedIds(tester);

      await selectSort(tester, 'א–ב');
      expect(displayedIds(tester).where((id) => !id.startsWith('builtin.')), [
        'first',
        'last',
      ]);
      expect(
        settingsBloc.recorded.whereType<UpdateBuiltInToolsOrder>(),
        isEmpty,
      );
      expect(
        pluginSystemBloc.recorded.whereType<ReorderPluginsRequested>(),
        isEmpty,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await pumpPanel(
        tester,
        settings: customSettings,
        pluginState: customPlugins,
      );
      expect(
        tester
            .widget<AppPopupMenuButton<ToolSortMode>>(
              find.byType(AppPopupMenuButton<ToolSortMode>),
            )
            .initialValue,
        ToolSortMode.alphabetical,
      );
      expect(displayedIds(tester).where((id) => !id.startsWith('builtin.')), [
        'first',
        'last',
      ]);
      await selectSort(tester, 'סדר אישי');
      expect(displayedIds(tester), personal);
      expect(
        settingsBloc.recorded.whereType<UpdateBuiltInToolsOrder>(),
        isEmpty,
      );
      expect(
        pluginSystemBloc.recorded.whereType<ReorderPluginsRequested>(),
        isEmpty,
      );
    });

    testWidgets('חיפוש ו-Enter מפעילים את התוצאה הראשונה לפי המיון הנבחר', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(
          tester,
          settings: pluginsOnlySettings(),
          pluginState: PluginSystemLoaded([
            _pluginEntry('last', 'תוסף ת').plugin!,
            _pluginEntry('first', 'תוסף א').plugin!,
          ]),
        );
        await selectSort(tester, 'א–ב');
        await tester.enterText(find.byType(TextField), 'תוסף');
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        expect(selected.single.toolId, 'first');

        await selectSort(tester, 'סדר אישי');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        expect(selected.last.toolId, 'last');
      });
    });

    testWidgets('מיון א–ב מתעדכן לאחר התקנה והסרה בלי לשכתב את הסדר', (
      tester,
    ) async {
      final last = _pluginEntry('last', 'תשרי').plugin!;
      final first = _pluginEntry('first', 'אב').plugin!;
      final middle = _pluginEntry('middle', 'סיון').plugin!;
      await pumpPanel(
        tester,
        settings: pluginsOnlySettings(),
        pluginState: PluginSystemLoaded([last, first]),
      );
      await selectSort(tester, 'א–ב');
      pluginSystemBloc.pushState(PluginSystemLoaded([last, first, middle]));
      await tester.pumpAndSettle();
      expect(displayedIds(tester), ['first', 'middle', 'last']);

      pluginSystemBloc.pushState(PluginSystemLoaded([last, middle]));
      await tester.pumpAndSettle();
      expect(displayedIds(tester), ['middle', 'last']);
      await selectSort(tester, 'סדר אישי');
      expect(displayedIds(tester), ['last', 'middle']);
      expect(
        pluginSystemBloc.recorded.whereType<ReorderPluginsRequested>(),
        isEmpty,
      );
    });

    testWidgets('במיון א–ב גרירה והזזה מושבתות וחוזרות בסדר אישי', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(tester, settings: pluginsOnlySettings());
        await selectSort(tester, 'א–ב');
        await openMenu(tester, 'תוסף א');
        expect(_menuItemEnabled(tester, 'הזזה'), isFalse);
        expect(_menuItemEnabled(tester, 'ניהול הרשאות'), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        final gesture = await tester.startGesture(
          tester.getCenter(find.text('תוסף א')),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveTo(tester.getCenter(find.text('תוסף ב')));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          pluginSystemBloc.recorded.whereType<ReorderPluginsRequested>(),
          isEmpty,
        );
        expect(selected, isEmpty);

        await selectSort(tester, 'סדר אישי');
        await openMoveSubmenu(tester, 'תוסף א');
        expect(_menuItemEnabled(tester, 'הזז קדימה'), isTrue);
      });
    });

    testWidgets('מיון א–ב מכבד תיקיות וסדר אישי בתוך תיקייה', (tester) async {
      final folder = PluginGroup(
        id: 'folder',
        name: 'קבוצה',
        pluginIds: ['last', 'first'],
      );
      await pumpPanel(
        tester,
        settings: pluginsOnlySettings(),
        pluginState: PluginSystemLoaded(
          [
            _pluginEntry('last', 'תשרי').plugin!,
            _pluginEntry('outside', 'בית').plugin!,
            _pluginEntry('first', 'אב').plugin!,
          ],
          groups: [folder],
          groupsLoaded: true,
        ),
      );
      await selectSort(tester, 'א–ב');
      expect(displayedIds(tester), ['outside', 'plugin-group:folder']);
      await tester.tap(find.text('קבוצה'));
      await tester.pumpAndSettle();
      expect(displayedIds(tester), ['first', 'last']);

      await selectSort(tester, 'סדר אישי');
      expect(displayedIds(tester), ['last', 'first']);
      await tester.tap(find.byTooltip('חזרה לכל הכלים'));
      await tester.pumpAndSettle();
      expect(displayedIds(tester), ['plugin-group:folder', 'outside']);
      expect(folder.pluginIds, ['last', 'first']);
      expect(
        pluginSystemBloc.recorded.whereType<ReorderPluginsRequested>(),
        isEmpty,
      );
    });

    // ── מצבי ביניים של רישום התוספים ───────────────────────────────────────

    testWidgets('דיאלוג התקנה אינו מעלים את התוספים מהפאנל (issue #1225)', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        expect(find.text('תוסף א'), findsOneWidget);
        expect(find.text('תוסף ב'), findsOneWidget);

        pluginSystemBloc.pushState(
          const PluginSystemOverwriteRequired(
            archivePath: '/tmp/a.otzplugin',
            pluginName: 'תוסף א',
            version: '1.0.0',
          ),
        );
        await tester.pump();
        expect(find.text('תוסף א'), findsOneWidget);
        expect(find.text('תוסף ב'), findsOneWidget);

        pluginSystemBloc.pushState(PluginSystemLoading());
        await tester.pump();
        expect(find.text('תוסף א'), findsOneWidget);

        pluginSystemBloc.pushState(PluginSystemLoaded([plugins().first]));
        await tester.pump();
        expect(find.text('תוסף א'), findsOneWidget);
        expect(find.text('תוסף ב'), findsNothing);
      });
    });

    // ── סימון מקלדת ─────────────────────────────────────────────────────────

    testWidgets('בפתיחה אין קובייה מסומנת — לוח שנה לא נראה נבחר', (
      tester,
    ) async {
      await pumpPanel(tester);
      expect(_selectedCardCount(tester), 0);
      expect(_isCardSelected(tester, 'לוח שנה'), isFalse);
    });

    testWidgets('החץ הראשון מסמן את הקובייה הראשונה', (tester) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();

        expect(_selectedCardCount(tester), 1);
        expect(_isCardSelected(tester, 'לוח שנה'), isTrue);
      });
    });

    testWidgets('חיפוש מסמן את התוצאה הראשונה', (tester) async {
      await pumpPanel(tester);
      await tester.enterText(find.byType(TextField), 'גימ');
      await tester.pump();

      expect(_selectedCardCount(tester), 1);
      expect(_isCardSelected(tester, 'גימטריה'), isTrue);
    });

    testWidgets('ניקוי החיפוש מחזיר למצב ללא סימון', (tester) async {
      await pumpPanel(tester);
      await tester.enterText(find.byType(TextField), 'גימ');
      await tester.pump();
      await tester.enterText(find.byType(TextField), '');
      await tester.pump();

      expect(_selectedCardCount(tester), 0);
    });

    testWidgets('Enter בלי סימון פותח את הכלי הראשון', (tester) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();

        expect(selected.single.toolId, 'builtin.calendar');
      });
    });

    // ── פס הגלילה ───────────────────────────────────────────────────────────

    testWidgets('הרשת שומרת מרווח בימין לפס הגלילה ומתחת לסרגל הצף', (
      tester,
    ) async {
      await pumpPanel(tester);
      final padding = tester.widget<SliverPadding>(
        find.byType(SliverPadding).last,
      );
      expect(
        padding.padding,
        EdgeInsets.only(
          right: kToolGridScrollbarGutter,
          // הסרגל הצף: כפתור בגובה שדה, ריפוד סביבו ומרווח תחתון.
          bottom:
              AppInputTokens.height(false) +
              AppTokens.spaceSM +
              AppTokens.spaceMD,
        ),
      );
    });

    // ברוחב הפאנל שבברירת מחדל נכנסות ארבע קוביות בשורה, הקובייה נשארת
    // ריבוע, והאייקון נכנס בה בשלמותו יחד עם שתי שורות התווית.
    testWidgets('ברוחב הפאנל שבברירת מחדל — 4 קוביות בשורה', (tester) async {
      await pumpPanel(tester, width: _kDefaultPanelContentWidth);
      expect(tester.takeException(), isNull);

      for (final grid in tester.widgetList<SliverGrid>(
        find.byType(SliverGrid),
      )) {
        final delegate =
            grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
        expect(delegate.crossAxisCount, 4);
        expect(delegate.childAspectRatio, 1.0);
      }

      final tileSize = tester.getSize(find.byType(ToolTile).first);
      expect(tileSize.width, moreOrLessEquals(tileSize.height, epsilon: 0.01));
      final tileHeight = tileSize.height;
      final icon = tester.widget<Icon>(
        find.descendant(
          of: find.byType(ToolTile).first,
          matching: find.byIcon(OtzariaIcons.calendar_24_regular),
        ),
      );
      expect(icon.size, ToolTileMetrics.maxIconSize);
      expect(
        ToolTileMetrics.maxIconSize +
            AppTokens.spaceXS +
            ToolTileMetrics.labelBlockHeight,
        lessThan(tileHeight - AppTokens.spaceXS * 2),
      );
    });

    testWidgets('רשת ארוכה בונה רק קוביות באזור הנראה', (tester) async {
      const pluginCount = 120;
      await pumpPanel(
        tester,
        pluginState: PluginSystemLoaded([
          for (var i = 0; i < pluginCount; i++)
            _pluginEntry('com.example.p$i', 'תוסף מספר $i').plugin!,
        ]),
      );

      expect(find.byType(ToolTile).evaluate().length, greaterThan(0));
      expect(
        find.byType(ToolTile).evaluate().length,
        lessThan(kBuiltInToolsCatalog.length + pluginCount),
      );
    });

    testWidgets('פס הגלילה מוצמד לימין בשולחן העבודה', (tester) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        final scrollbars = tester.widgetList<Scrollbar>(
          find.byType(Scrollbar),
        );
        expect(scrollbars, isNotEmpty);
        expect(
          scrollbars.every(
            (bar) => bar.scrollbarOrientation == ScrollbarOrientation.right,
          ),
          isTrue,
        );
      });
    });

    // ── תוכן תפריט ⋯ ────────────────────────────────────────────────────────

    testWidgets('לכל קובייה יש כפתור ⋯', (tester) async {
      await pumpPanel(tester);
      expect(
        find.byIcon(FluentIcons.more_vertical_24_regular),
        findsNWidgets(kBuiltInToolsCatalog.length + 2),
      );
    });

    testWidgets('תפריט כלי מובנה: הזזה, הצמדה והסתרה בלבד', (tester) async {
      await pumpPanel(tester);
      await openMenu(tester, 'גימטריה');

      expect(find.text('הזזה'), findsOneWidget);
      expect(find.text('הצמד לסרגל הניווט'), findsOneWidget);
      expect(find.text('הסתר מהממשק'), findsOneWidget);
      expect(find.text('ניהול הרשאות'), findsNothing);
      expect(find.text('מחק תוסף'), findsNothing);
      expect(find.text('השבת'), findsNothing);
      // פעולות ההזזה עצמן חבויות בתת-תפריט ואינן מציפות את התפריט הראשי.
      expect(find.text('הזז אחורה'), findsNothing);
      expect(find.text('הזז לסוף'), findsNothing);
    });

    testWidgets('תת-תפריט "הזזה" מכיל את ארבע פעולות ההזזה', (tester) async {
      await pumpPanel(tester);
      await openMoveSubmenu(tester, 'גימטריה');

      expect(find.text('הזז אחורה'), findsOneWidget);
      expect(find.text('הזז קדימה'), findsOneWidget);
      expect(find.text('הזז לתחילה'), findsOneWidget);
      expect(find.text('הזז לסוף'), findsOneWidget);
    });

    testWidgets('תפריט תוסף כולל את כל הפעולות שהיו לפני השינוי', (
      tester,
    ) async {
      await pumpPanel(tester);
      await openMenu(tester, 'תוסף א');

      expect(find.text('ניהול הרשאות'), findsOneWidget);
      expect(find.text('הצמד לסרגל הניווט'), findsOneWidget);
      expect(find.text('הסתר מהממשק'), findsOneWidget);
      expect(find.text('השבת'), findsOneWidget);
      expect(find.text('איפוס נתוני התוסף'), findsOneWidget);
      expect(find.text('מחק תוסף'), findsOneWidget);
      expect(find.text('הזזה'), findsOneWidget);
    });

    testWidgets('תוסף שהוצמד לסרגל מציג "הסר מסרגל הניווט"', (tester) async {
      final pinned = _pluginEntry(
        'com.example.pinned',
        'תוסף נעוץ',
      ).plugin!.copyWith(pinnedToNavRail: true);
      await pumpPanel(tester, pluginState: PluginSystemLoaded([pinned]));
      await openMenu(tester, 'תוסף נעוץ');

      expect(find.text('הסר מסרגל הניווט'), findsOneWidget);
      expect(find.text('הצמד לסרגל הניווט'), findsNothing);
    });

    testWidgets('כלי מובנה שהוצמד לסרגל מציג "הסר מסרגל הניווט"', (
      tester,
    ) async {
      await pumpPanel(
        tester,
        settings: SettingsState.initial().copyWith(
          builtInToolsPinnedToNavRail: const {'builtin.gematria'},
        ),
      );
      await openMenu(tester, 'גימטריה');

      expect(find.text('הסר מסרגל הניווט'), findsOneWidget);
    });

    // בראש הקבוצה אין "אחורה"/"לתחילה", ובסופה אין "קדימה" — הלחיצה על פריט
    // מושבת אינה משנה סדר.
    for (final (tool, item, name) in const [
      ('לוח שנה', 'הזז אחורה', 'בראש הקבוצה "הזז אחורה" אינו עושה דבר'),
      ('ביוגרפיות', 'הזז קדימה', 'בסוף הקבוצה "הזז קדימה" אינו עושה דבר'),
      ('לוח שנה', 'הזז לתחילה', 'בראש הקבוצה "הזז לתחילה" אינו משנה סדר'),
    ]) {
      testWidgets(name, (tester) async {
        await pumpPanel(tester);
        await openMoveSubmenu(tester, tool);
        await tapMenuItem(tester, item);

        expect(
          settingsBloc.recorded.whereType<UpdateBuiltInToolsOrder>(),
          isEmpty,
        );
      });
    }

    // ── פעולות בפועל ────────────────────────────────────────────────────────

    testWidgets('"הזז קדימה" על כלי מובנה שומר סדר חדש', (tester) async {
      await pumpPanel(tester);
      await openMoveSubmenu(tester, 'לוח שנה');
      await tapMenuItem(tester, 'הזז קדימה');

      final event = settingsBloc.recorded.whereType<UpdateBuiltInToolsOrder>();
      expect(event, hasLength(1));
      expect(event.single.builtInToolsOrder.take(2), [
        'builtin.shamor_zachor',
        'builtin.calendar',
      ]);
      expect(
        event.single.builtInToolsOrder.length,
        kBuiltInToolsCatalog.length,
        reason: 'הסדר שנשמר חייב להכיל את כל הכלים, אחרת ייווצרו מזהים חסרים',
      );
    });

    testWidgets('"הזז אחורה" על כלי מובנה מקדים אותו לשכנו', (tester) async {
      await pumpPanel(tester);
      await openMoveSubmenu(tester, 'הערות אישיות');
      await tapMenuItem(tester, 'הזז אחורה');

      final order = settingsBloc.recorded
          .whereType<UpdateBuiltInToolsOrder>()
          .single
          .builtInToolsOrder;
      expect(order.take(3), [
        'builtin.calendar',
        'builtin.notes',
        'builtin.shamor_zachor',
      ]);
    });

    // הזזה צעד-צעד לא מעשית למרחק גדול; "לתחילה"/"לסוף" קופצות בפעולה אחת.
    testWidgets('"הזז לתחילה" מקדם את הכלי לראש הקבוצה בפעולה אחת', (
      tester,
    ) async {
      await pumpPanel(tester);
      await openMoveSubmenu(tester, 'ראשי תיבות');
      await tapMenuItem(tester, 'הזז לתחילה');

      final order = settingsBloc.recorded
          .whereType<UpdateBuiltInToolsOrder>()
          .single
          .builtInToolsOrder;
      expect(order.first, 'builtin.acronyms_dictionary');
      expect(order.length, kBuiltInToolsCatalog.length);
    });

    testWidgets('"הזז לסוף" מעביר את הכלי לסוף הקבוצה בפעולה אחת', (
      tester,
    ) async {
      await pumpPanel(tester);
      await openMoveSubmenu(tester, 'לוח שנה');
      await tapMenuItem(tester, 'הזז לסוף');

      final order = settingsBloc.recorded
          .whereType<UpdateBuiltInToolsOrder>()
          .single
          .builtInToolsOrder;
      expect(order.last, 'builtin.calendar');
      expect(order.length, kBuiltInToolsCatalog.length);
    });

    testWidgets('"הזז לסוף" על תוסף נשאר בתוך קבוצת התוספים', (tester) async {
      await pumpPanel(tester);
      await openMoveSubmenu(tester, 'תוסף א');
      await tapMenuItem(tester, 'הזז לסוף');

      final event = pluginSystemBloc.recorded
          .whereType<ReorderPluginsRequested>()
          .single;
      expect(event.orderedPluginIds, ['com.example.b', 'com.example.a']);
      expect(
        settingsBloc.recorded.whereType<UpdateBuiltInToolsOrder>(),
        isEmpty,
        reason: 'הזזת תוסף אינה נוגעת בסדר הכלים המובנים',
      );
    });

    testWidgets('"הסתר מהממשק" על כלי מובנה מוסיף אותו למוסתרים', (
      tester,
    ) async {
      await pumpPanel(tester);
      await openMenu(tester, 'גימטריה');
      await tapMenuItem(tester, 'הסתר מהממשק');

      final event = settingsBloc.recorded
          .whereType<UpdateHiddenBuiltInToolIds>()
          .single;
      expect(event.hiddenBuiltInToolIds, contains('builtin.gematria'));
    });

    testWidgets('"הצמד לסרגל הניווט" על כלי מובנה מעדכן את ההגדרה', (
      tester,
    ) async {
      await pumpPanel(tester);
      await openMenu(tester, 'גימטריה');
      await tapMenuItem(tester, 'הצמד לסרגל הניווט');

      final event = settingsBloc.recorded
          .whereType<UpdateBuiltInToolsPinnedToNavRail>()
          .single;
      expect(event.builtInToolsPinnedToNavRail, {'builtin.gematria'});
    });

    testWidgets('"הזז קדימה" על תוסף משגר סידור תוספים', (tester) async {
      await pumpPanel(tester);
      await openMoveSubmenu(tester, 'תוסף א');
      await tapMenuItem(tester, 'הזז קדימה');

      final event = pluginSystemBloc.recorded
          .whereType<ReorderPluginsRequested>()
          .single;
      expect(event.orderedPluginIds, ['com.example.b', 'com.example.a']);
    });

    testWidgets('הסתרת תוסף משגרת SetPluginShowInToolsRequested', (
      tester,
    ) async {
      await pumpPanel(tester);
      await openMenu(tester, 'תוסף א');
      await tapMenuItem(tester, 'הסתר מהממשק');

      final event = pluginSystemBloc.recorded
          .whereType<SetPluginShowInToolsRequested>()
          .single;
      expect(event.pluginId, 'com.example.a');
      expect(event.showInTools, isFalse);
    });

    // ── גרירה לסידור ────────────────────────────────────────────────────────

    /// לחיצה, גרירה ועזיבה. [beforeTarget] קובע לאיזה חצי של קוביית היעד
    /// מגיעים — בכיוון RTL החצי הימני מציב לפניה והשמאלי אחריה.
    Future<TestGesture> dragTileTo(
      WidgetTester tester,
      String from,
      String to, {
      required bool beforeTarget,
      bool release = true,
    }) async {
      // עכבר ולא מגע: בשולחן העבודה הגרירה מוגבלת למצביע מדויק, כדי שהחלקה
      // במגע תמשיך לגלול את הרשת.
      final gesture = await tester.startGesture(
        tester.getCenter(find.text(from)),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 50));
      final target = tester.getRect(
        find.ancestor(of: find.text(to), matching: find.byType(ToolTile)),
      );
      final dx = beforeTarget ? target.width / 4 : -target.width / 4;
      await gesture.moveTo(target.center + Offset(dx, 0));
      await tester.pump();
      if (release) {
        await gesture.up();
        await tester.pumpAndSettle();
      }
      return gesture;
    }

    testWidgets('גרירה לחצי הימני של היעד מציבה לפניו', (tester) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        await dragTileTo(tester, 'ראשי תיבות', 'גימטריה', beforeTarget: true);

        final order = settingsBloc.recorded
            .whereType<UpdateBuiltInToolsOrder>()
            .single
            .builtInToolsOrder;
        expect(
          order.indexOf('builtin.acronyms_dictionary'),
          order.indexOf('builtin.gematria') - 1,
        );
      });
    });

    testWidgets('גרירה לחצי השמאלי של היעד מציבה אחריו', (tester) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        await dragTileTo(tester, 'לוח שנה', 'גימטריה', beforeTarget: false);

        final order = settingsBloc.recorded
            .whereType<UpdateBuiltInToolsOrder>()
            .single
            .builtInToolsOrder;
        expect(
          order.indexOf('builtin.calendar'),
          order.indexOf('builtin.gematria') + 1,
        );
        expect(order.first, 'builtin.shamor_zachor');
      });
    });

    // קו ההוספה הוא החיווי שהמשתמש רואה — היכן הקובייה תיפול.
    testWidgets('בגרירה מוצג קו הוספה אחד בצד שאליו תיפול הקובייה', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        final gesture = await dragTileTo(
          tester,
          'לוח שנה',
          'גימטריה',
          beforeTarget: true,
          release: false,
        );

        expect(find.byKey(kToolDropIndicatorKey), findsOneWidget);
        final line = tester.getRect(find.byKey(kToolDropIndicatorKey));
        final target = tester.getRect(
          find.ancestor(
            of: find.text('גימטריה'),
            matching: find.byType(ToolTile),
          ),
        );
        expect(
          line.center.dx,
          greaterThan(target.center.dx),
          reason: 'ב-RTL "לפני" הוא הקצה הימני של קובייית היעד',
        );

        await gesture.up();
        await tester.pumpAndSettle();
      });
    });

    testWidgets('בלי גרירה אין קו הוספה', (tester) async {
      await pumpPanel(tester);
      expect(find.byKey(kToolDropIndicatorKey), findsNothing);
    });

    testWidgets('גרירה למרחק גדול מגיעה למקום בפעולה אחת', (tester) async {
      await _asDesktop(() async {
        await tester.binding.setSurfaceSize(const Size(800, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await pumpPanel(tester);
        await dragTileTo(
          tester,
          'לוח שנה',
          'ביוגרפיות',
          beforeTarget: false,
        );

        final order = settingsBloc.recorded
            .whereType<UpdateBuiltInToolsOrder>()
            .single
            .builtInToolsOrder;
        expect(order.last, 'builtin.calendar');
      });
    });

    testWidgets('גרירת תוסף על תוסף מסדרת את התוספים', (tester) async {
      await _asDesktop(() async {
        await tester.binding.setSurfaceSize(const Size(800, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await pumpPanel(tester, height: 900);
        await dragTileTo(tester, 'תוסף א', 'תוסף ב', beforeTarget: false);

        expect(
          pluginSystemBloc.recorded
              .whereType<ReorderPluginsRequested>()
              .single
              .orderedPluginIds,
          ['com.example.b', 'com.example.a'],
        );
      });
    });

    testWidgets('גרירת כלי מובנה על תוסף אינה מסדרת דבר', (tester) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        await dragTileTo(tester, 'לוח שנה', 'תוסף א', beforeTarget: true);

        expect(
          settingsBloc.recorded.whereType<UpdateBuiltInToolsOrder>(),
          isEmpty,
        );
        expect(
          pluginSystemBloc.recorded.whereType<ReorderPluginsRequested>(),
          isEmpty,
        );
        expect(find.byKey(kToolDropIndicatorKey), findsNothing);
      });
    });

    // ── issue #929: שחרור בשטח הריק וגלילת קצה ──────────────────────────────

    ScrollPosition gridPosition(WidgetTester tester) => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;

    // ── issue #6939: חצים גוללים את הרשת אל הקובייה המסומנת ─────────────────

    testWidgets('חץ למטה גולל את הרשת כך שהקובייה המסומנת נראית (#6939)', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(
          tester,
          pluginState: PluginSystemLoaded([
            for (var i = 0; i < 20; i++)
              _pluginEntry('com.example.p$i', 'תוסף מספר $i').plugin!,
          ]),
        );
        final position = gridPosition(tester);
        expect(position.pixels, 0);
        expect(position.maxScrollExtent, greaterThan(0));

        for (var i = 0; i < 12; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
        }

        expect(position.pixels, greaterThan(0));
        final highlighted = find.byWidgetPredicate(
          (widget) => widget is ToolTile && widget.isHighlighted,
        );
        expect(highlighted, findsOneWidget);
        final grid = tester.getRect(find.byType(CustomScrollView));
        final tile = tester.getRect(highlighted);
        // הסרגל הצף שבתחתית הרשת אינו מסתיר את הקובייה המסומנת.
        final toolbarTop = tester.getRect(find.byTooltip('התקן תוסף חדש')).top;
        expect(tile.top, greaterThanOrEqualTo(grid.top));
        expect(tile.bottom, lessThan(toolbarTop));

        // וחזרה למעלה: הקובייה הראשונה חוזרת אל התצוגה.
        final scrolledDown = position.pixels;
        for (var i = 0; i < 12; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pumpAndSettle();
        }
        expect(position.pixels, lessThan(scrolledDown));
        final first = tester.getRect(highlighted);
        expect(first.top, greaterThanOrEqualTo(grid.top));
        expect(first.bottom, lessThanOrEqualTo(grid.bottom));
      });
    });

    // ── issue #7635: חץ למטה מהכלים יורד לתוסף שמתחתיו ─────────────────────

    testWidgets(
      'חצים למעלה ולמטה עוברים בין הכלים לתוספים באותה עמודה (#7635)',
      (
        tester,
      ) async {
        await _asDesktop(() async {
          final keptTool = kBuiltInToolsCatalog.first.toolId;
          await pumpPanel(
            tester,
            settings: SettingsState.initial().copyWith(
              hiddenBuiltInToolIds: kBuiltInToolsCatalog
                  .map((tool) => tool.toolId)
                  .where((id) => id != keptTool)
                  .toSet(),
            ),
            pluginState: PluginSystemLoaded([
              for (var i = 0; i < 6; i++)
                _pluginEntry('com.example.p$i', 'תוסף מספר $i').plugin!,
            ]),
          );
          final highlighted = find.byWidgetPredicate(
            (widget) => widget is ToolTile && widget.isHighlighted,
          );
          String highlightedId() =>
              tester.widget<ToolTile>(highlighted).entry.toolId;
          Future<void> press(LogicalKeyboardKey key) async {
            await tester.sendKeyEvent(key);
            await tester.pumpAndSettle();
          }

          await press(LogicalKeyboardKey.arrowDown);
          expect(highlightedId(), keptTool);
          final toolRect = tester.getRect(highlighted);

          await press(LogicalKeyboardKey.arrowDown);
          expect(highlightedId(), 'com.example.p0');
          final pluginRect = tester.getRect(highlighted);
          expect(pluginRect.center.dx, moreOrLessEquals(toolRect.center.dx));
          expect(pluginRect.top, greaterThan(toolRect.bottom));

          await press(LogicalKeyboardKey.arrowUp);
          expect(highlightedId(), keptTool);
        });
      },
    );

    testWidgets('גלילה בעכבר אל קובייה מסומנת אינה מקפיצה את הרשת (#6939)', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(
          tester,
          pluginState: PluginSystemLoaded([
            for (var i = 0; i < 60; i++)
              _pluginEntry('com.example.p$i', 'תוסף מספר $i').plugin!,
          ]),
        );
        final position = gridPosition(tester);
        for (var i = 0; i < 25; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
        }
        final highlighted = find.byWidgetPredicate(
          (widget) => widget is ToolTile && widget.isHighlighted,
        );
        final down = position.pixels;
        expect(down, greaterThan(0));

        // גלילה למעלה עד שהקובייה המסומנת יוצאת מהרשת ואינה בנויה עוד.
        position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(highlighted, findsNothing);

        // גלילה חזרה למטה בצעדים קטנים: הקובייה נבנית מחדש לפני שהיא נראית,
        // והרשת נשארת בדיוק במקום שאליו נגללה.
        for (var y = 0.0; y < down; y += 20) {
          position.jumpTo(y);
          await tester.pumpAndSettle();
          expect(position.pixels, moreOrLessEquals(y), reason: 'y=$y');
        }
      });
    });

    testWidgets('חץ חושף את הסימון אחרי גלילה ידנית הרחק מהקובייה (#6939)', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(
          tester,
          pluginState: PluginSystemLoaded([
            for (var i = 0; i < 60; i++)
              _pluginEntry('com.example.p$i', 'תוסף מספר $i').plugin!,
          ]),
        );
        final position = gridPosition(tester);
        final highlighted = find.byWidgetPredicate(
          (widget) => widget is ToolTile && widget.isHighlighted,
        );
        for (var i = 0; i < 25; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
        }
        final previous = tester.widget<ToolTile>(highlighted).entry;
        expect(previous.isPlugin, isTrue);

        position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(highlighted, findsNothing);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();

        expect(highlighted, findsOneWidget);
        expect(
          tester.widget<ToolTile>(highlighted).entry.toolId,
          previous.toolId,
        );

        position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(highlighted, findsNothing);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();

        expect(highlighted, findsOneWidget);
        expect(
          tester.widget<ToolTile>(highlighted).entry.toolId,
          isNot(previous.toolId),
        );
        final tile = tester.getRect(highlighted);
        expect(
          tile.top,
          greaterThanOrEqualTo(
            tester.getTopLeft(find.byType(CustomScrollView)).dy,
          ),
        );
        expect(
          tile.bottom,
          lessThan(
            tester.getTopLeft(find.byTooltip('התקן תוסף חדש')).dy,
          ),
        );
      });
    });

    testWidgets('סינון אחרי גלילה חושף את התוצאה הראשונה (#6939)', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(
          tester,
          pluginState: PluginSystemLoaded([
            for (var i = 0; i < 60; i++)
              _pluginEntry('com.example.p$i', 'תוסף מספר $i').plugin!,
          ]),
        );
        final position = gridPosition(tester);
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'תוסף מספר');
        await tester.pumpAndSettle();

        final highlighted = find.byWidgetPredicate(
          (widget) => widget is ToolTile && widget.isHighlighted,
        );
        expect(highlighted, findsOneWidget);
        expect(
          tester.getTopLeft(highlighted).dy,
          greaterThanOrEqualTo(
            tester.getTopLeft(find.byType(CustomScrollView)).dy,
          ),
        );
      });
    });

    /// גורר קובייה אל השטח הריק שמתחת לרשת, בלי לשחרר.
    Future<TestGesture> dragTileToEmptySpace(
      WidgetTester tester,
      String from,
    ) async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.text(from)),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 50));
      final grid = tester.getRect(find.byType(CustomScrollView));
      await gesture.moveTo(Offset(grid.center.dx, grid.bottom - 8));
      await tester.pump();
      return gesture;
    }

    testWidgets('שחרור בשטח הריק שמתחת לרשת מעביר תוסף לסוף קבוצתו', (
      tester,
    ) async {
      await _asDesktop(() async {
        await tester.binding.setSurfaceSize(const Size(800, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await pumpPanel(tester, height: 900);
        final gesture = await dragTileToEmptySpace(tester, 'תוסף א');

        // קו ההוספה מוצג בקצה ה-end של הקובייה האחרונה בקבוצה — ב-RTL
        // הצד השמאלי, כלומר "אחריה".
        expect(find.byKey(kToolDropIndicatorKey), findsOneWidget);
        final line = tester.getRect(find.byKey(kToolDropIndicatorKey));
        final lastTile = tester.getRect(
          find.ancestor(
            of: find.text('תוסף ב'),
            matching: find.byType(ToolTile),
          ),
        );
        expect(line.center.dx, lessThan(lastTile.center.dx));

        await gesture.up();
        await tester.pumpAndSettle();

        expect(
          pluginSystemBloc.recorded
              .whereType<ReorderPluginsRequested>()
              .single
              .orderedPluginIds,
          ['com.example.b', 'com.example.a'],
        );
      });
    });

    testWidgets('שחרור בשטח הריק עם כלי מובנה מעביר אותו לסוף הכלים', (
      tester,
    ) async {
      await _asDesktop(() async {
        await tester.binding.setSurfaceSize(const Size(800, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await pumpPanel(tester, height: 900);
        final gesture = await dragTileToEmptySpace(tester, 'לוח שנה');
        await gesture.up();
        await tester.pumpAndSettle();

        final order = settingsBloc.recorded
            .whereType<UpdateBuiltInToolsOrder>()
            .single
            .builtInToolsOrder;
        expect(order.last, 'builtin.calendar');
        expect(
          pluginSystemBloc.recorded.whereType<ReorderPluginsRequested>(),
          isEmpty,
        );
      });
    });

    testWidgets('שחרור בשטח הריק כשהמקור כבר אחרון אינו משנה דבר', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        final gesture = await dragTileToEmptySpace(tester, 'תוסף ב');

        expect(find.byKey(kToolDropIndicatorKey), findsNothing);

        await gesture.up();
        await tester.pumpAndSettle();

        expect(
          pluginSystemBloc.recorded.whereType<ReorderPluginsRequested>(),
          isEmpty,
        );
      });
    });

    testWidgets('גרירה אל הקצה התחתון גוללת את הרשת אוטומטית', (tester) async {
      await _asDesktop(() async {
        await pumpPanel(
          tester,
          pluginState: PluginSystemLoaded([
            for (var i = 0; i < 20; i++)
              _pluginEntry('com.example.p$i', 'תוסף מספר $i').plugin!,
          ]),
        );
        final position = gridPosition(tester);
        expect(position.pixels, 0);

        final gesture = await tester.startGesture(
          tester.getCenter(find.text('גימטריה')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 50));
        final grid = tester.getRect(find.byType(CustomScrollView));
        // בקצה ההפוך מהסרגל הצף: הוא מכסה חלק מהרוחב ובולע את המצביע.
        await gesture.moveTo(Offset(grid.left + 40, grid.bottom - 10));
        await tester.pump();
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }

        expect(position.pixels, greaterThan(0));

        await gesture.up();
        await tester.pumpAndSettle();
      });
    });

    testWidgets('גרירה אל הקצה העליון גוללת את הרשת חזרה למעלה', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(
          tester,
          pluginState: PluginSystemLoaded([
            for (var i = 0; i < 20; i++)
              _pluginEntry('com.example.p$i', 'תוסף מספר $i').plugin!,
          ]),
        );
        final position = gridPosition(tester);
        position.jumpTo(200);
        await tester.pump();

        final grid = tester.getRect(find.byType(CustomScrollView));
        final tiles = find.byType(ToolTile);
        final index = List.generate(tiles.evaluate().length, (i) => i)
            .firstWhere(
              (i) {
                final dy = tester.getRect(tiles.at(i)).center.dy;
                return dy > grid.top + 80 && dy < grid.bottom - 80;
              },
            );
        final gesture = await tester.startGesture(
          tester.getCenter(tiles.at(index)),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 50));
        await gesture.moveTo(Offset(grid.center.dx, grid.top + 10));
        await tester.pump();
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }

        expect(position.pixels, lessThan(200));

        await gesture.up();
        await tester.pumpAndSettle();
      });
    });

    // הבאג: Draggable רגיל תופס את המחווה כבר בפיקסל אחד בעכבר, ואז לחיצה
    // שהיד רעדה בה לא הגיעה ללחצן — הכלי לא נפתח.
    testWidgets('לחיצה עם רעידת עכבר קטנה עדיין פותחת את הכלי', (tester) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('לוח שנה')),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(2, 1));
        await gesture.up();
        await tester.pumpAndSettle();

        expect(selected.single.toolId, 'builtin.calendar');
      });
    });

    testWidgets('לחיצה עם רעידת עכבר קטנה עדיין פותחת את תפריט ⋯', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        final gesture = await tester.startGesture(
          tester.getCenter(_menuButtonOf('לוח שנה')),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(2, 1));
        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.text('הסתר מהממשק'), findsOneWidget);
      });
    });

    // במגע בשולחן העבודה (מסך מגע ב-Windows) הגלילה חשובה יותר מהגרירה, ולכן
    // הסידור שם נעשה דרך תפריט ⋯.
    testWidgets('החלקה במגע בשולחן העבודה אינה מסדרת ואינה פותחת כלי', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('לוח שנה')),
        );
        await gesture.moveTo(tester.getCenter(find.text('גימטריה')));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        expect(
          settingsBloc.recorded.whereType<UpdateBuiltInToolsOrder>(),
          isEmpty,
        );
      });
    });

    testWidgets('אחרי פעולה בתפריט המקלדת חוזרת לפאנל', (tester) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        await openMenu(tester, 'גימטריה');
        await tapMenuItem(tester, 'הצמד לסרגל הניווט');

        // Escape מטופל ב-onKeyEvent של שדה החיפוש; אם הפוקוס נשאר על מסלול
        // התפריט שנסגר — הוא לא יגיע לפאנל.
        final searchField = tester.widget<TextField>(find.byType(TextField));
        expect(searchField.focusNode!.hasFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        expect(_selectedCardCount(tester), 1);
      });
    });

    testWidgets('סימון שיצא מהטווח מתאפס כשהרשימה מתקצרת', (tester) async {
      await pumpPanel(tester);
      for (var i = 0; i < kBuiltInToolsCatalog.length + 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      }
      await tester.pump();
      expect(_selectedCardCount(tester), 1);

      await pumpPanel(
        tester,
        pluginState: PluginSystemLoaded(const []),
        settings: SettingsState.initial().copyWith(
          hiddenBuiltInToolIds: const {'builtin.acronyms_dictionary'},
        ),
      );
      expect(_selectedCardCount(tester), 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('גרירה אינה פותחת את הכלי', (tester) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        await dragTileTo(tester, 'לוח שנה', 'גימטריה', beforeTarget: false);
        expect(selected, isEmpty);
      });
    });

    // בחיפוש הקוביות מסוננות, ולכן "השכן" על המסך אינו השכן האמיתי בסדר.
    testWidgets('בחיפוש פעיל הסידור מושבת', (tester) async {
      await pumpPanel(tester);
      await tester.enterText(find.byType(TextField), 'ו');
      await tester.pump();

      expect(find.byType(Draggable<ToolCatalogEntry>), findsNothing);
      expect(find.byType(LongPressDraggable<ToolCatalogEntry>), findsNothing);

      await openMenu(tester, 'לוח שנה');
      expect(_menuItemEnabled(tester, 'הזזה'), isFalse);
    });

    // שאילתה של פיסוק בלבד מתנרמלת לריקה ואינה מסננת דבר, ולכן אין סיבה
    // להשבית את הסידור או לסמן קובייה.
    testWidgets('שאילתת פיסוק בלבד אינה מצב חיפוש', (tester) async {
      await pumpPanel(tester);
      await tester.enterText(find.byType(TextField), '״');
      await tester.pump();

      expect(_selectedCardCount(tester), 0);
      expect(
        find.byType(ToolTile),
        findsNWidgets(kBuiltInToolsCatalog.length + 2),
      );
      await openMenu(tester, 'לוח שנה');
      expect(_menuItemEnabled(tester, 'הזזה'), isTrue);
    });

    testWidgets('חץ למטה ראשון מסמן את הקובייה הראשונה, לא את השורה הבאה', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();

        expect(_selectedCardCount(tester), 1);
        expect(_isCardSelected(tester, 'לוח שנה'), isTrue);
      });
    });

    testWidgets('הפאנל מצייר את הסדר השמור', (tester) async {
      await pumpPanel(
        tester,
        settings: SettingsState.initial().copyWith(
          builtInToolsOrder: const [
            'builtin.acronyms_dictionary',
            'builtin.calendar',
          ],
        ),
      );

      final labels = tester
          .widgetList<ToolTile>(find.byType(ToolTile))
          .map((tile) => tile.entry.label)
          .toList();
      expect(labels.first, 'ראשי תיבות');
      expect(labels[1], 'לוח שנה');
    });

    testWidgets('תוסף שהוסתר מהממשק לא מופיע בכלים גם כשהוא מוצמד', (
      tester,
    ) async {
      final hiddenPinned = _pluginEntry(
        'com.example.hidden',
        'תוסף נסתר',
      ).plugin!.copyWith(showInTools: false, pinnedToNavRail: true);
      await pumpPanel(
        tester,
        pluginState: PluginSystemLoaded([hiddenPinned]),
      );

      expect(find.text('תוסף נסתר'), findsNothing);
    });

    // ההזזה השנייה מגיעה לפני שה-bloc התיישר; בלי בסיס ממתין היא הייתה
    // מחושבת מהסדר הישן ומוחקת את הראשונה.
    testWidgets('שתי הזזות רצופות נערמות ואינן מבטלות זו את זו', (
      tester,
    ) async {
      await _asDesktop(() async {
        await pumpPanel(tester);
        await dragTileTo(tester, 'לוח שנה', 'גימטריה', beforeTarget: false);
        await dragTileTo(tester, 'שמור וזכור', 'גימטריה', beforeTarget: false);

        final orders = settingsBloc.recorded
            .whereType<UpdateBuiltInToolsOrder>()
            .map((event) => event.builtInToolsOrder)
            .toList();
        expect(orders, hasLength(2));
        expect(
          orders.last.indexOf('builtin.calendar'),
          greaterThan(orders.last.indexOf('builtin.gematria')),
          reason: 'ההזזה הראשונה חייבת לשרוד בסדר שהשנייה שולחת',
        );
        expect(
          orders.last.indexOf('builtin.shamor_zachor'),
          greaterThan(orders.last.indexOf('builtin.gematria')),
        );
      });
    });

    testWidgets('סידור מחדש אינו זורק וממשיך להציג את כל הכלים', (
      tester,
    ) async {
      await pumpPanel(tester);
      await openMoveSubmenu(tester, 'לוח שנה');
      await tapMenuItem(tester, 'הזז קדימה');

      expect(tester.takeException(), isNull);
      expect(
        find.byType(ToolTile),
        findsNWidgets(kBuiltInToolsCatalog.length + 2),
      );
    });

    group('כפתור ההתקנה והמצב הריק של החיפוש', () {
      const installLabel = 'התקן תוסף חדש';

      testWidgets('ההתקנה היא כפתור אייקון מלא עם שם נגיש', (tester) async {
        await pumpPanel(tester);

        final tooltip = find.byTooltip(installLabel);
        final button = find.ancestor(
          of: tooltip,
          matching: find.byType(IconButton),
        );
        expect(tooltip, findsOneWidget);
        expect(button, findsOneWidget);
        expect(find.text(installLabel), findsNothing);
        expect(
          find.descendant(
            of: button,
            matching: find.byIcon(FluentIcons.add_24_regular),
          ),
          findsOneWidget,
        );
        expect(
          tester.getSemantics(tooltip),
          isSemantics(
            tooltip: installLabel,
            isButton: true,
            hasTapAction: true,
          ),
        );
        final context = tester.element(button);
        final surface = tester.widget<Material>(
          find.descendant(of: button, matching: find.byType(Material)),
        );
        expect(surface.color, Theme.of(context).colorScheme.primary);
        expect(surface.shape, AppTokens.roundedShape);
      });

      testWidgets('כלי הפיתוח הם כפתורי אייקון עם tooltip', (tester) async {
        await pumpPanel(tester, showDevTools: true);
        final installButton = find.byTooltip(installLabel);
        expect(installButton, findsOneWidget);
        for (final tip in ['טען תיקיית תוסף', 'טען תוסף מ-localhost']) {
          final button = find.byTooltip(tip);
          expect(button, findsOneWidget);
          expect(
            find.ancestor(of: button, matching: find.byType(IconButton)),
            findsOneWidget,
          );
          expect(tester.getSize(button), tester.getSize(installButton));
        }
      });

      testWidgets('בלי מצב פיתוח אין כפתורי כלי פיתוח', (tester) async {
        await pumpPanel(tester);
        expect(find.byTooltip('טען תיקיית תוסף'), findsNothing);
        expect(find.byTooltip('טען תוסף מ-localhost'), findsNothing);
      });

      testWidgets('חיפוש בלי תוצאות: אייקון "לא נמצא", לא ספרייה (#5093)', (
        tester,
      ) async {
        await pumpPanel(tester);
        await tester.enterText(find.byType(TextField).first, 'xyzxyz');
        await tester.pumpAndSettle();
        expect(find.text('לא נמצאו כלים התואמים לחיפוש'), findsOneWidget);
        expect(
          find.byIcon(OtzariaIcons.search_not_found_24_regular),
          findsOneWidget,
        );
        expect(
          find.byIcon(OtzariaIcons.search_in_library_24_regular),
          findsNothing,
        );
      });
    });

    group('שולי התוספים', () {
      const disclaimer =
          'התוספים אינם מפותחים ע"י אוצריא, ואין לפנות אליהם בנושא';
      const storeLink = 'לחנות התוספים';

      Future<void> scrollToEnd(WidgetTester tester) async {
        await tester.drag(
          find.byType(CustomScrollView),
          const Offset(0, -2000),
        );
        await tester.pumpAndSettle();
      }

      testWidgets('בלי תוספים — קישור לחנות בלי ההבהרה', (tester) async {
        await pumpPanel(tester, pluginState: PluginSystemLoaded(const []));
        await scrollToEnd(tester);
        expect(find.text(disclaimer), findsNothing);
        expect(find.text(storeLink), findsOneWidget);
      });

      testWidgets('קישור החנות נשאר גם כשכל הכלים מוסתרים', (tester) async {
        await pumpPanel(
          tester,
          settings: SettingsState.initial().copyWith(
            hiddenBuiltInToolIds: {
              for (final tool in kBuiltInToolsCatalog) tool.toolId,
            },
          ),
          pluginState: PluginSystemLoaded(const []),
        );

        expect(find.text(storeLink), findsOneWidget);
      });

      testWidgets('עם תוספים — קישור לחנות בלי ההבהרה הישנה', (tester) async {
        await pumpPanel(tester);
        await scrollToEnd(tester);
        // ההבהרה עברה לראש מסך ההרחבות; בכלים נשארים רק תוספים מאומתים.
        expect(find.text(disclaimer), findsNothing);
        expect(find.text(storeLink), findsOneWidget);
        expect(find.textContaining('מוסתרים במצב מנותק'), findsNothing);
      });

      testWidgets('מצב מנותק — שורת ספירת התוספים המוסתרים מעל קישור החנות', (
        tester,
      ) async {
        await pumpPanel(
          tester,
          settings: SettingsState.initial().copyWith(isOfflineMode: true),
          pluginState: PluginSystemLoaded([
            _pluginEntry('com.example.a', 'תוסף א').plugin!,
            _pluginEntry(
              'com.example.net1',
              'רשת א',
              networkEnabled: true,
            ).plugin!,
            _pluginEntry(
              'com.example.net2',
              'רשת ב',
              networkEnabled: true,
            ).plugin!,
          ]),
        );
        await scrollToEnd(tester);
        expect(find.text('רשת א'), findsNothing);
        final counter = find.text('2 תוספים הדורשים רשת מוסתרים במצב מנותק');
        expect(counter, findsOneWidget);
        expect(
          tester.getTopLeft(counter).dy,
          lessThan(tester.getTopLeft(find.text(storeLink)).dy),
        );
      });

      testWidgets('מצב מנותק וכל התוספים מוסתרים — עדיין מוצגת הספירה', (
        tester,
      ) async {
        await pumpPanel(
          tester,
          settings: SettingsState.initial().copyWith(isOfflineMode: true),
          pluginState: PluginSystemLoaded([
            _pluginEntry(
              'com.example.net1',
              'רשת א',
              networkEnabled: true,
            ).plugin!,
          ]),
        );
        await scrollToEnd(tester);
        expect(
          find.text('1 תוספים הדורשים רשת מוסתרים במצב מנותק'),
          findsOneWidget,
        );
        expect(find.text(storeLink), findsOneWidget);
      });

      testWidgets('מצב מקוון — תוסף רשת מוצג ואין ספירה', (tester) async {
        await pumpPanel(
          tester,
          pluginState: PluginSystemLoaded([
            _pluginEntry(
              'com.example.net1',
              'רשת א',
              networkEnabled: true,
            ).plugin!,
          ]),
        );
        await scrollToEnd(tester);
        expect(find.text('רשת א'), findsOneWidget);
        expect(find.textContaining('מוסתרים במצב מנותק'), findsNothing);
      });
    });
  });

  group('canReorderBetween', () {
    final builtInA = _entry('builtin.calendar', 'לוח שנה');
    final builtInB = _entry('builtin.gematria', 'גימטריה');
    final pluginA = _pluginEntry('com.example.a', 'תוסף א');
    final pluginB = _pluginEntry('com.example.b', 'תוסף ב');

    test('שני כלים מובנים — מותר', () {
      expect(canReorderBetween(builtInA, builtInB), isTrue);
    });

    test('שני תוספים באותה קבוצה — מותר', () {
      expect(canReorderBetween(pluginA, pluginB), isTrue);
    });

    test('כלי מובנה ותוסף — אסור', () {
      expect(canReorderBetween(builtInA, pluginA), isFalse);
      expect(canReorderBetween(pluginA, builtInA), isFalse);
    });

    test('אותה רשומה — אסור', () {
      expect(canReorderBetween(builtInA, builtInA), isFalse);
    });
  });
}

class _ToolsLauncherOverlayHarness extends StatefulWidget {
  const _ToolsLauncherOverlayHarness({super.key, this.backgroundFocusNode});

  /// שדה רקע שממוקד לפני פתיחת הפאנל — מדמה מסך קריאה שמחזיק את הפוקוס.
  final FocusNode? backgroundFocusNode;

  @override
  State<_ToolsLauncherOverlayHarness> createState() =>
      _ToolsLauncherOverlayHarnessState();
}

class _ToolsLauncherOverlayHarnessState
    extends State<_ToolsLauncherOverlayHarness> {
  bool _isOpen = false;

  void open() => setState(() => _isOpen = true);

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        SizedBox.expand(
          child: widget.backgroundFocusNode == null
              ? null
              : TextField(focusNode: widget.backgroundFocusNode),
        ),
        ContextOverlayPanel(
          isOpen: _isOpen,
          onClose: () => setState(() => _isOpen = false),
          alignment: AlignmentDirectional.centerStart,
          deferChildBuildOnOpen: true,
          child: ToolsLauncherPanel(
            showDevTools: false,
            onClose: () => setState(() => _isOpen = false),
            onToolSelected: (_) {},
          ),
        ),
      ],
    );
  }
}

/// בלוק הגדרות שמתעד את האירועים שנשלחו אליו, בלי לשמור לדיסק.
class _RecordingSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _RecordingSettingsBloc(super.initialState) {
    on<SettingsEvent>((event, emit) {});
  }

  final List<SettingsEvent> recorded = [];

  @override
  void add(SettingsEvent event) {
    recorded.add(event);
    super.add(event);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingPluginSystemBloc
    extends Bloc<PluginSystemEvent, PluginSystemState>
    implements PluginSystemBloc {
  _RecordingPluginSystemBloc(super.initialState) {
    on<PluginSystemEvent>((event, emit) {});
  }

  final List<PluginSystemEvent> recorded = [];

  void pushState(PluginSystemState state) => emit(state);

  @override
  void add(PluginSystemEvent event) {
    recorded.add(event);
    super.add(event);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestPluginSystemBloc extends Bloc<PluginSystemEvent, PluginSystemState>
    implements PluginSystemBloc {
  _TestPluginSystemBloc(super.initialState) {
    on<PluginSystemEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TestTabsBloc(super.initialState);

  @override
  void add(TabsEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
