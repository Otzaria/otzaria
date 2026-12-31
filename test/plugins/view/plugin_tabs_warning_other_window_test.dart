import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/external_tab_drag.dart';
import 'package:otzaria/core/windowing/multiview/in_process_tab_drop.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_unsaved_changes_registry.dart';
import 'package:otzaria/plugins/view/plugin_actions.dart';
import 'package:otzaria/plugins/view/plugin_settings_screen.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/utils/confirm_close_tabs.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/workspace.dart';

class _RecordingPluginSystemBloc
    extends Bloc<PluginSystemEvent, PluginSystemState>
    implements PluginSystemBloc {
  final recorded = <PluginSystemEvent>[];

  _RecordingPluginSystemBloc() : super(PluginSystemInitial()) {
    on<PluginSystemEvent>((event, _) => recorded.add(event));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TabsBloc(List<OpenedTab> tabs)
    : super(TabsState(tabs: tabs, currentTabIndex: 0, updateCounter: 0));

  @override
  void add(TabsEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _pluginId = 'test.plugin';
const _warning =
    'שים לב: נמצאו כרטיסיות פתוחות של התוסף "תוסף בדיקה". הן ייסגרו.';

InstalledPlugin _plugin({String id = _pluginId, String version = '1.0.0'}) =>
    InstalledPlugin(
      pluginId: id,
      name: 'תוסף בדיקה',
      version: version,
      installPath: '/tmp/$id',
      entrypointPath: 'index.html',
      enabled: true,
      pinned: false,
      installedAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      manifest: PluginManifest.fromJson({
        'schemaVersion': 1,
        'id': id,
        'name': 'תוסף בדיקה',
        'version': version,
        'entrypoint': 'index.html',
      }),
    );

ToolTab _pluginTab([String id = _pluginId]) =>
    ToolTab(toolId: id, title: 'תוסף בדיקה');

/// שולחנות שהקריאה שלהם נכשלת (סקירת 25.12, סעיף 2).
class _UnreadableWorkspaces extends Cubit<WorkspaceState>
    implements WorkspaceBloc {
  _UnreadableWorkspaces() : super(WorkspaceState.initial());

  @override
  Future<List<Workspace>> savedWorkspaces() async =>
      throw const FileSystemException('database is locked');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<_RecordingPluginSystemBloc> _pumpAction(
  WidgetTester tester,
  void Function(BuildContext) action, {
  List<OpenedTab> tabs = const [],
  WorkspaceBloc? workspaces,
}) async {
  final bloc = _RecordingPluginSystemBloc();
  addTearDown(bloc.close);
  final tabsBloc = _TabsBloc(tabs);
  addTearDown(tabsBloc.close);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('he', 'IL'),
      supportedLocales: const [Locale('he', 'IL')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: MultiBlocProvider(
        providers: [
          BlocProvider<PluginSystemBloc>.value(value: bloc),
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          if (workspaces != null)
            BlocProvider<WorkspaceBloc>.value(value: workspaces),
        ],
        child: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => action(context),
              child: const Text('הפעל פעולה'),
            ),
          ),
        ),
      ),
    ),
  );
  return bloc;
}

/// כרטיסייה בחלון אחר — המאזין שם סוגר אותה, ולכן שואלים גם עליה.
void _openInOtherWindow(List<OpenedTab> tabs) {
  const other = AppWindowId('window-other-7883');
  final target = InProcessTabDropTarget(
    dragState: ExternalTabDragState(),
    devicePixelRatio: () => 1,
    receive: (_, _) => false,
    openTabs: () => tabs,
  );
  InProcessTabDrops.current.register(other, target);
  addTearDown(() => InProcessTabDrops.current.unregister(other, target));
}

/// #7883 סבב 2 (פערים 2 ו-4 בסקירת PR #8073).
void main() {
  testWidgets('השבתה כשהכרטיסייה פתוחה רק בחלון אחר — שואלים לפני', (
    tester,
  ) async {
    _openInOtherWindow([_pluginTab()]);
    final bloc = await _pumpAction(
      tester,
      (context) => togglePluginEnabled(context, _plugin()),
    );

    await tester.tap(find.text('הפעל פעולה'));
    await tester.pumpAndSettle();

    expect(find.text(_warning), findsOneWidget);
    expect(bloc.recorded, isEmpty);
    await tester.tap(find.text('ביטול'));
    await tester.pumpAndSettle();
    expect(bloc.recorded, isEmpty);
  });

  testWidgets('סקירת 25.12, סעיף 1: לכרטיסייה בחלון אחר יש שינויים שלא '
      'נשמרו — האזהרה אומרת זאת, עם ההודעה שהתוסף מסר', (tester) async {
    final tab = _pluginTab();
    final key = (pluginId: _pluginId, instanceId: tab.instanceId);
    PluginUnsavedChangesRegistry.instance.set(
      key,
      hasChanges: true,
      message: 'הטיוטה עוד לא נשלחה',
    );
    addTearDown(
      () => PluginUnsavedChangesRegistry.instance.removeInstance(key),
    );
    _openInOtherWindow([tab]);
    final bloc = await _pumpAction(
      tester,
      (context) => togglePluginEnabled(context, _plugin()),
    );

    await tester.tap(find.text('הפעל פעולה'));
    await tester.pumpAndSettle();

    expect(find.textContaining(_warning), findsOneWidget);
    expect(
      find.textContaining('ב"תוסף בדיקה" יש שינויים שלא נשמרו.'),
      findsOneWidget,
    );
    expect(find.textContaining('הטיוטה עוד לא נשלחה'), findsOneWidget);
    expect(find.textContaining(unsavedChangesDialogSubtitle), findsOneWidget);
    await tester.tap(find.text('ביטול'));
    await tester.pumpAndSettle();
    expect(bloc.recorded, isEmpty);
  });

  testWidgets('סקירת 25.12, סעיף 2: השולחנות השמורים לא נקראו — שואלים בכל '
      'זאת, ולא ממשיכים כאילו אין כרטיסיות', (tester) async {
    final workspaces = _UnreadableWorkspaces();
    addTearDown(workspaces.close);
    final bloc = await _pumpAction(
      tester,
      (context) => togglePluginEnabled(context, _plugin()),
      workspaces: workspaces,
    );

    await tester.tap(find.text('הפעל פעולה'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'לא ניתן לקרוא את שולחנות העבודה השמורים. אם יש בהם כרטיסיות של '
        'התוסף, הן ייסגרו.',
      ),
      findsOneWidget,
    );
    expect(bloc.recorded, isEmpty);
    await tester.tap(find.text('השבת'));
    await tester.pumpAndSettle();
    expect(bloc.recorded.single, isA<DisablePluginRequested>());
  });

  testWidgets('מחיקה כשהכרטיסייה פתוחה רק בחלון אחר — האזהרה בדיאלוג', (
    tester,
  ) async {
    _openInOtherWindow([_pluginTab()]);
    await _pumpAction(
      tester,
      (context) => showDeletePluginDialog(context, _plugin()),
    );

    await tester.tap(find.text('הפעל פעולה'));
    await tester.pumpAndSettle();

    expect(find.textContaining(_warning), findsOneWidget);
  });

  testWidgets('מחיקה: עריכה שהתחילה בחלון אחר בזמן הדיאלוג — אין מחיקה, '
      'ונשאלים שוב איתה', (tester) async {
    final tab = _pluginTab();
    final key = (pluginId: tab.toolId, instanceId: tab.instanceId);
    final registry = PluginUnsavedChangesRegistry.instance;
    addTearDown(() => registry.removeInstance(key));
    _openInOtherWindow([tab]);
    final bloc = await _pumpAction(
      tester,
      (context) => showDeletePluginDialog(context, _plugin()),
    );

    await tester.tap(find.text('הפעל פעולה'));
    await tester.pumpAndSettle();
    expect(find.textContaining('טיוטה מחלון אחר'), findsNothing);

    registry.set(key, hasChanges: true, message: 'טיוטה מחלון אחר');
    await tester.tap(find.text('מחק'));
    await tester.pumpAndSettle();
    expect(bloc.recorded, isEmpty);
    expect(find.textContaining('טיוטה מחלון אחר'), findsOneWidget);

    await tester.tap(find.text('מחק'));
    await tester.pumpAndSettle();
    expect(bloc.recorded.single, isA<UninstallPluginsRequested>());
  });

  group('הסרת התוסף הישן ששמו זהה אחרי התקנה', () {
    const installed = PluginSystemDuplicateNameDetected(
      installedPluginId: 'new.plugin',
      pluginName: 'תוסף בדיקה',
      installedVersion: '2.0.0',
      duplicates: [],
    );
    final duplicate = PluginSystemDuplicateNameDetected(
      installedPluginId: installed.installedPluginId,
      pluginName: installed.pluginName,
      installedVersion: installed.installedVersion,
      duplicates: [_plugin()],
    );

    for (final hasTabs in [true, false]) {
      testWidgets(
        hasTabs
            ? 'לישן כרטיסייה פתוחה — הדיאלוג אומר שהיא תיסגר'
            : 'לישן אין כרטיסיות — הדיאלוג בלי האזהרה',
        (tester) async {
          final bloc = await _pumpAction(
            tester,
            (context) => showRemoveDuplicatePluginsDialog(context, duplicate),
            tabs: hasTabs ? [_pluginTab()] : const [],
          );

          await tester.tap(find.text('הפעל פעולה'));
          await tester.pumpAndSettle();

          expect(find.text('נמצא תוסף ישן באותו שם'), findsOneWidget);
          expect(
            find.textContaining(_warning),
            hasTabs ? findsOneWidget : findsNothing,
          );

          await tester.tap(find.text('השאר'));
          await tester.pumpAndSettle();
          // ביטול לא מסיר דבר: רק מרענן את הרשימה, כמו קודם.
          expect(bloc.recorded.single, isA<LoadPlugins>());
        },
      );
    }

    testWidgets('עריכה שהתחילה בחלון אחר בזמן הדיאלוג — אין הסרה, ונשאלים '
        'שוב איתה', (tester) async {
      final tab = _pluginTab();
      final key = (pluginId: tab.toolId, instanceId: tab.instanceId);
      final registry = PluginUnsavedChangesRegistry.instance;
      addTearDown(() => registry.removeInstance(key));
      _openInOtherWindow([tab]);
      final bloc = await _pumpAction(
        tester,
        (context) => showRemoveDuplicatePluginsDialog(context, duplicate),
      );

      await tester.tap(find.text('הפעל פעולה'));
      await tester.pumpAndSettle();
      expect(find.textContaining('טיוטה מחלון אחר'), findsNothing);

      registry.set(key, hasChanges: true, message: 'טיוטה מחלון אחר');
      await tester.tap(find.text('הסר את הישן'));
      await tester.pumpAndSettle();
      expect(bloc.recorded, isEmpty);
      expect(find.textContaining('טיוטה מחלון אחר'), findsOneWidget);

      await tester.tap(find.text('הסר את הישן'));
      await tester.pumpAndSettle();
      expect(bloc.recorded.single, isA<UninstallPluginsRequested>());
    });

    testWidgets('אישור מסיר את הישן', (tester) async {
      final bloc = await _pumpAction(
        tester,
        (context) => showRemoveDuplicatePluginsDialog(context, duplicate),
        tabs: [_pluginTab()],
      );

      await tester.tap(find.text('הפעל פעולה'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('הסר את הישן'));
      await tester.pumpAndSettle();

      expect(
        (bloc.recorded.single as UninstallPluginsRequested)
            .plugins
            .single
            .pluginId,
        _pluginId,
      );
    });
  });
}
