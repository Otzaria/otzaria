import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_updates_cubit.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_group.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/plugins/view/plugin_settings_screen.dart';
import 'package:otzaria/settings/dialogs/safer_mode_password_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tools/tool_catalog_entry.dart';
import 'package:otzaria/tools/view/tools_launcher_panel.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../helpers/memory_settings_cache.dart';
import '../plugins/services/plugin_trust_token_test_support.dart';

/// קולט את הכתובות שנשלחו לדפדפן, במקום לפתוח אותן באמת.
class _RecordingUrlLauncher extends UrlLauncherPlatform
    with MockPlatformInterfaceMixin {
  final List<String> launched = [];

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return true;
  }

  @override
  LinkDelegate? get linkDelegate => null;
}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => true;

  @override
  bool verifyProtectedModePassword(String password) => password == '1234';
}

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
    on<PluginSystemEvent>((event, emit) {
      if (event is MovePluginToGroupRequested) event.completion?.complete();
    });
  }

  final List<PluginSystemEvent> recorded = [];

  @override
  void add(PluginSystemEvent event) {
    recorded.add(event);
    super.add(event);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TestTabsBloc() : super(TabsState.initial());

  @override
  void add(TabsEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

InstalledPlugin _plugin(String id, String name) => InstalledPlugin(
  pluginId: id,
  name: name,
  version: '1.0.0',
  installPath: '/plugins/$id',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  pinnedToNavRail: false,
  showInTools: true,
  manifest: PluginManifest(
    schemaVersion: 1,
    id: id,
    name: name,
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
    toolTabTitle: name,
    toolTabOrder: 900,
    defaultPinned: false,
    publishedDataTypes: const [],
  ),
  installedAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria-tools-safer-');
    await Settings.init(cacheProvider: MemorySettingsCache());
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    await PluginSystemDatabase.instance.close();
    // פתיחת ה-DB מחוץ ל-FakeAsync של testWidgets, שבו ה-IO הראשון נתקע.
    await PluginRegistryRepository().getPermission('warmup', 'warmup');
  });

  tearDown(() async {
    await PluginSystemDatabase.instance.close();
    AppPaths.debugOverrideDataRootPath(null);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<
    ({
      _RecordingSettingsBloc settingsBloc,
      _RecordingPluginSystemBloc pluginBloc,
      List<ToolCatalogEntry> opened,
    })
  >
  pumpPanel(
    WidgetTester tester, {
    List<PluginGroup> groups = const [],
    ToolsLauncherSection section = ToolsLauncherSection.extensions,
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settingsBloc = _RecordingSettingsBloc(
      SettingsState.initial().copyWith(protectedModeEnabled: true),
    );
    final pluginBloc = _RecordingPluginSystemBloc(
      PluginSystemLoaded(
        [
          _plugin('test.alpha', 'תוסף אלף'),
        ],
        groups: groups,
        groupsLoaded: true,
      ),
    );
    final tabsBloc = _TestTabsBloc();
    addTearDown(settingsBloc.close);
    addTearDown(pluginBloc.close);
    addTearDown(tabsBloc.close);

    final opened = <ToolCatalogEntry>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: RepositoryProvider<SettingsRepository>.value(
            value: _FakeSettingsRepository(),
            child: MultiBlocProvider(
              providers: [
                BlocProvider<SettingsBloc>.value(value: settingsBloc),
                BlocProvider<PluginSystemBloc>.value(value: pluginBloc),
                BlocProvider<TabsBloc>.value(value: tabsBloc),
                BlocProvider<PluginUpdatesCubit>(
                  create: (_) => allVerifiedUpdatesCubit(),
                ),
              ],
              child: Scaffold(
                body: SizedBox(
                  width: 480,
                  height: 760,
                  child: ToolsLauncherPanel(
                    section: section,
                    showDevTools: false,
                    onClose: () {},
                    onToolSelected: opened.add,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (
      settingsBloc: settingsBloc,
      pluginBloc: pluginBloc,
      opened: opened,
    );
  }

  Future<void> openTileMenu(WidgetTester tester, String tileLabel) async {
    final tile = find.ancestor(
      of: find.text(tileLabel).first,
      matching: find.byType(ToolTile),
    );
    await tester.ensureVisible(tile);
    final menuButton = find.descendant(
      of: tile,
      matching: find.byIcon(FluentIcons.more_vertical_24_regular),
    );
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
  }

  Future<void> confirmPassword(WidgetTester tester) async {
    final dialog = find.byType(SaferModePasswordDialog);
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(RtlTextField)),
      '1234',
    );
    await tester.tap(find.descendant(of: dialog, matching: find.text('אישור')));
    await tester.pumpAndSettle();
  }

  testWidgets('לחיצה רגילה על כלי או תוסף פותחת אותו בלי לבקש סיסמה', (
    tester,
  ) async {
    final harness = await pumpPanel(tester);

    // ראש הקובייה: תחתיתה עלולה להיות מתחת לסרגל הצף של ההתקנה.
    final tile = tester.getRect(
      find.ancestor(
        of: find.text('תוסף אלף').first,
        matching: find.byType(ToolTile),
      ),
    );
    await tester.tapAt(tile.topCenter + const Offset(0, 12));
    await tester.pumpAndSettle();

    expect(find.byType(SaferModePasswordDialog), findsNothing);
    expect(harness.opened.map((e) => e.toolId), ['test.alpha']);
  });

  testWidgets('ניהול הרשאות של תוסף דורש סיסמת סייפר ונפתח רק אחרי אימות', (
    tester,
  ) async {
    await pumpPanel(tester);

    // ביטול — לא נפתח מסך הגדרות התוסף
    await openTileMenu(tester, 'תוסף אלף');
    await tester.tap(find.text('ניהול הרשאות'));
    await tester.pumpAndSettle();

    expect(find.byType(SaferModePasswordDialog), findsOneWidget);
    await tester.tap(find.text('ביטול'));
    await tester.pumpAndSettle();
    expect(find.byType(PluginSettingsScreen), findsNothing);

    // סיסמה נכונה — נפתח מסך הגדרות התוסף
    await openTileMenu(tester, 'תוסף אלף');
    await tester.tap(find.text('ניהול הרשאות'));
    await tester.pumpAndSettle();

    await confirmPassword(tester);

    expect(find.byType(PluginSettingsScreen), findsOneWidget);
  });

  testWidgets('השבתת תוסף נחסמת בביטול ומופעלת אחרי סיסמה נכונה', (
    tester,
  ) async {
    final harness = await pumpPanel(tester);
    final initialEvents = List.of(harness.pluginBloc.recorded);

    await openTileMenu(tester, 'תוסף אלף');
    await tester.tap(find.text('השבת'));
    await tester.pumpAndSettle();

    expect(find.byType(SaferModePasswordDialog), findsOneWidget);
    await tester.tap(find.text('ביטול'));
    await tester.pumpAndSettle();
    expect(harness.pluginBloc.recorded, initialEvents);

    await openTileMenu(tester, 'תוסף אלף');
    await tester.tap(find.text('השבת'));
    await tester.pumpAndSettle();

    await confirmPassword(tester);

    expect(
      harness.pluginBloc.recorded.whereType<DisablePluginRequested>(),
      hasLength(1),
    );
  });

  testWidgets(
    'הסתרה מהממשק של כלי מובנה נחסמת בביטול ומופעלת אחרי סיסמה נכונה',
    (
      tester,
    ) async {
      final harness = await pumpPanel(
        tester,
        section: ToolsLauncherSection.tools,
      );

      await openTileMenu(tester, 'לוח שנה');
      await tester.tap(find.text('הסתר מהממשק'));
      await tester.pumpAndSettle();

      expect(find.byType(SaferModePasswordDialog), findsOneWidget);
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      expect(harness.settingsBloc.recorded, isEmpty);

      await openTileMenu(tester, 'לוח שנה');
      await tester.tap(find.text('הסתר מהממשק'));
      await tester.pumpAndSettle();

      await confirmPassword(tester);

      expect(
        harness.settingsBloc.recorded.whereType<UpdateHiddenBuiltInToolIds>(),
        hasLength(1),
      );
    },
  );

  testWidgets('הזזה של כלי מובנה בתפריט דורשת סיסמת סייפר', (tester) async {
    final harness = await pumpPanel(
      tester,
      section: ToolsLauncherSection.tools,
    );

    await openTileMenu(tester, 'לוח שנה');
    await tester.tap(find.text('הזזה'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('הזז קדימה'));
    await tester.pumpAndSettle();

    expect(find.byType(SaferModePasswordDialog), findsOneWidget);
    await tester.tap(find.text('ביטול'));
    await tester.pumpAndSettle();
    expect(
      harness.settingsBloc.recorded.whereType<UpdateBuiltInToolsOrder>(),
      isEmpty,
    );

    await openTileMenu(tester, 'לוח שנה');
    await tester.tap(find.text('הזזה'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('הזז קדימה'));
    await tester.pumpAndSettle();

    await confirmPassword(tester);

    expect(
      harness.settingsBloc.recorded.whereType<UpdateBuiltInToolsOrder>(),
      hasLength(1),
    );
  });

  testWidgets(
    'ביטול אימות לאחר גרירה החוצה משאיר את התיקייה פתוחה',
    variant: TargetPlatformVariant({TargetPlatform.windows}),
    (tester) async {
      final harness = await pumpPanel(
        tester,
        section: ToolsLauncherSection.tools,
        groups: [
          PluginGroup(
            id: 'helpers',
            name: 'עזרים',
            pluginIds: ['builtin.calendar'],
            section: PluginGroupSection.tools,
          ),
        ],
      );
      await tester.tap(find.text('עזרים'));
      await tester.pumpAndSettle();
      final navigation = find.byKey(kGroupLeaveDropTargetKey);

      Future<void> dragOut() async {
        final tile = find.ancestor(
          of: find.text('לוח שנה'),
          matching: find.byType(ToolTile),
        );
        final gesture = await tester.startGesture(
          tester.getCenter(tile),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(0, 20));
        await tester.pump();
        await gesture.moveTo(tester.getCenter(navigation));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
      }

      await dragOut();
      expect(find.byType(SaferModePasswordDialog), findsOneWidget);
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      final moves = harness.pluginBloc.recorded
          .whereType<MovePluginToGroupRequested>();
      expect(moves, isEmpty);
      expect(navigation, findsOneWidget);

      await dragOut();
      await confirmPassword(tester);
      expect(moves.single.pluginId, 'builtin.calendar');
      expect(moves.single.groupId, isNull);
      expect(navigation, findsNothing);
    },
  );

  testWidgets(
    'הקישור לחנות התוספים במצב סייפר דורש סיסמה ואינו פותח דפדפן בביטול',
    (tester) async {
      // #7990: במצב סייפר הקישור פתח את הדפדפן בלי שום בדיקה.
      final launcher = _RecordingUrlLauncher();
      final previousLauncher = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = launcher;
      addTearDown(() => UrlLauncherPlatform.instance = previousLauncher);
      await pumpPanel(tester);

      final storeLink = find.text('לחנות התוספים');
      await tester.ensureVisible(storeLink);
      await tester.pumpAndSettle();
      await tester.tap(storeLink);
      await tester.pumpAndSettle();

      expect(find.byType(SaferModePasswordDialog), findsOneWidget);
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      expect(launcher.launched, isEmpty);

      await tester.tap(storeLink);
      await tester.pumpAndSettle();
      await confirmPassword(tester);
      expect(launcher.launched, [kPluginStoreUrl]);
    },
  );
}
