import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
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

class _WorkspaceBloc extends Cubit<WorkspaceState> implements WorkspaceBloc {
  _WorkspaceBloc(super.initialState);

  @override
  Future<List<Workspace>> savedWorkspaces() async => state.workspaces;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _pluginId = 'test.plugin';
const _disableWarning =
    'שים לב: נמצאו כרטיסיות פתוחות של התוסף "תוסף בדיקה". הן ייסגרו.';
const _deleteWarning = _disableWarning;

InstalledPlugin _plugin({bool enabled = true}) => InstalledPlugin(
  pluginId: _pluginId,
  name: 'תוסף בדיקה',
  version: '1.0.0',
  installPath: '/tmp/test.plugin',
  entrypointPath: 'index.html',
  enabled: enabled,
  pinned: false,
  installedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': _pluginId,
    'name': 'תוסף בדיקה',
    'version': '1.0.0',
    'entrypoint': 'index.html',
  }),
);

ToolTab _pluginTab({bool pinned = false}) =>
    ToolTab(toolId: _pluginId, title: 'תוסף בדיקה', isPinned: pinned);

Future<void> _pumpAction(
  WidgetTester tester,
  PluginSystemBloc bloc,
  void Function(BuildContext) action, {
  List<OpenedTab> tabs = const [],
  WorkspaceState? workspaces,
}) async {
  final tabsBloc = _TabsBloc(tabs);
  addTearDown(tabsBloc.close);
  final workspaceBloc = workspaces == null ? null : _WorkspaceBloc(workspaces);
  if (workspaceBloc != null) addTearDown(workspaceBloc.close);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('he', 'IL'),
      supportedLocales: const [Locale('he', 'IL')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: MultiBlocProvider(
        providers: [
          BlocProvider<PluginSystemBloc>.value(value: bloc),
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          if (workspaceBloc != null)
            BlocProvider<WorkspaceBloc>.value(value: workspaceBloc),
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
}

/// #7883 / PR #8073: השבתת תוסף או הסרתו סוגרות את הכרטיסיות שלו. Y-PLONI
/// ביקש אזהרה לפני כן — רק כשיש כרטיסיות פתוחות.
void main() {
  final openTabCases = <String, List<OpenedTab>>{
    'כרטיסיה רגילה': [_pluginTab()],
    'כרטיסיה מוצמדת': [_pluginTab(pinned: true)],
    'חלונית בטאב מפוצל': [
      CombinedTab(
        rightTab: ToolTab(toolId: 'other.plugin', title: 'אחר'),
        leftTab: _pluginTab(),
      ),
    ],
  };

  for (final MapEntry(key: name, value: tabs) in openTabCases.entries) {
    for (final confirmed in [true, false]) {
      testWidgets(
        'השבתה עם $name פתוחה — ${confirmed ? 'אישור משבית' : 'ביטול לא משנה כלום'}',
        (tester) async {
          final bloc = _RecordingPluginSystemBloc();
          addTearDown(bloc.close);
          await _pumpAction(
            tester,
            bloc,
            (context) => togglePluginEnabled(context, _plugin()),
            tabs: tabs,
          );

          await tester.tap(find.text('הפעל פעולה'));
          await tester.pumpAndSettle();

          expect(find.text('להשבית את התוסף?'), findsOneWidget);
          expect(find.text(_disableWarning), findsOneWidget);
          expect(bloc.recorded, isEmpty);

          await tester.tap(find.text(confirmed ? 'השבת' : 'ביטול'));
          await tester.pumpAndSettle();

          if (confirmed) {
            expect(
              (bloc.recorded.single as DisablePluginRequested).pluginId,
              _pluginId,
            );
          } else {
            expect(bloc.recorded, isEmpty);
          }
        },
      );
    }
  }

  testWidgets('השבתה בלי כרטיסיות פתוחות — בלי דיאלוג', (tester) async {
    final bloc = _RecordingPluginSystemBloc();
    addTearDown(bloc.close);
    await _pumpAction(
      tester,
      bloc,
      (context) => togglePluginEnabled(context, _plugin()),
      tabs: [ToolTab(toolId: 'other.plugin', title: 'אחר')],
    );

    await tester.tap(find.text('הפעל פעולה'));
    await tester.pumpAndSettle();

    expect(find.text('להשבית את התוסף?'), findsNothing);
    expect(bloc.recorded.single, isA<DisablePluginRequested>());
  });

  testWidgets('הפעלה של תוסף מושבת — בלי דיאלוג גם כשיש לו כרטיסיה', (
    tester,
  ) async {
    final bloc = _RecordingPluginSystemBloc();
    addTearDown(bloc.close);
    await _pumpAction(
      tester,
      bloc,
      (context) => togglePluginEnabled(context, _plugin(enabled: false)),
      tabs: [_pluginTab()],
    );

    await tester.tap(find.text('הפעל פעולה'));
    await tester.pumpAndSettle();

    expect(find.text('להשבית את התוסף?'), findsNothing);
    expect(bloc.recorded.single, isA<EnablePluginRequested>());
  });

  testWidgets('כרטיסיה בסביבת עבודה אחרת — גם היא תיסגר, ולכן שואלים', (
    tester,
  ) async {
    final bloc = _RecordingPluginSystemBloc();
    addTearDown(bloc.close);
    final active = Workspace(id: 'active', name: 'פעיל', tabs: const []);
    final other = Workspace(id: 'other', name: 'אחר', tabs: [_pluginTab()]);
    await _pumpAction(
      tester,
      bloc,
      (context) => togglePluginEnabled(context, _plugin()),
      workspaces: WorkspaceState(
        workspaces: [active, other],
        activeWorkspaceId: 'active',
      ),
    );

    await tester.tap(find.text('הפעל פעולה'));
    await tester.pumpAndSettle();

    expect(find.text(_disableWarning), findsOneWidget);
  });

  testWidgets(
    'כרטיסייה ששמורה רק בסביבת העבודה הפעילה (מקובעת) — גם היא תימחק, ולכן '
    'שואלים; ביטול לא משבית',
    (tester) async {
      // השמירה של שולחן מקובע אינה מתעדכנת מהכרטיסיות החיות, וההשבתה מוחקת
      // ממנה את הכרטיסייה (#7883 סבב 3, סעיף 1).
      final bloc = _RecordingPluginSystemBloc();
      addTearDown(bloc.close);
      final active = Workspace(
        id: 'active',
        name: 'פעיל',
        tabs: [_pluginTab()],
        isPinned: true,
      );
      await _pumpAction(
        tester,
        bloc,
        (context) => togglePluginEnabled(context, _plugin()),
        tabs: [ToolTab(toolId: 'builtin.calendar', title: 'לוח שנה')],
        workspaces: WorkspaceState(
          workspaces: [active],
          activeWorkspaceId: 'active',
        ),
      );

      await tester.tap(find.text('הפעל פעולה'));
      await tester.pumpAndSettle();

      expect(find.text(_disableWarning), findsOneWidget);
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      expect(bloc.recorded, isEmpty);
    },
  );

  // סגירת #8446, סעיף 1: עריכה שהתחילה בזמן שהדיאלוג פתוח (בחלון אחר) לא
  // הוצגה למשתמש. אין השבתה בלי אזהרה חדשה שכוללת אותה.
  testWidgets('עריכה שהתחילה בזמן שהדיאלוג פתוח: אין השבתה, ונשאלים שוב', (
    tester,
  ) async {
    final bloc = _RecordingPluginSystemBloc();
    addTearDown(bloc.close);
    final tab = _pluginTab();
    final key = (pluginId: tab.toolId, instanceId: tab.instanceId);
    final registry = PluginUnsavedChangesRegistry.instance;
    addTearDown(() => registry.removeInstance(key));
    await _pumpAction(
      tester,
      bloc,
      (context) => togglePluginEnabled(context, _plugin()),
      tabs: [tab],
    );

    await tester.tap(find.text('הפעל פעולה'));
    await tester.pumpAndSettle();
    expect(find.textContaining('טיוטה חדשה'), findsNothing);

    registry.set(key, hasChanges: true, message: 'טיוטה חדשה');
    await tester.tap(find.text('השבת'));
    await tester.pumpAndSettle();
    expect(bloc.recorded, isEmpty);
    expect(find.textContaining('טיוטה חדשה'), findsOneWidget);

    await tester.tap(find.text('השבת'));
    await tester.pumpAndSettle();
    expect(bloc.recorded.single, isA<DisablePluginRequested>());
  });

  for (final hasTabs in [true, false]) {
    testWidgets(
      hasTabs
          ? 'מחיקה עם כרטיסיה פתוחה — האזהרה נוספת לדיאלוג המחיקה הקיים'
          : 'מחיקה בלי כרטיסיות — דיאלוג המחיקה בלי האזהרה',
      (tester) async {
        final bloc = _RecordingPluginSystemBloc();
        addTearDown(bloc.close);
        await _pumpAction(
          tester,
          bloc,
          (context) => showDeletePluginDialog(context, _plugin()),
          tabs: hasTabs ? [_pluginTab(pinned: true)] : const [],
        );

        await tester.tap(find.text('הפעל פעולה'));
        await tester.pumpAndSettle();

        // דיאלוג אחד בלבד: דיאלוג המחיקה.
        expect(find.text('למחוק את התוסף?'), findsOneWidget);
        expect(find.text('להשבית את התוסף?'), findsNothing);
        expect(
          find.textContaining(_deleteWarning),
          hasTabs ? findsOneWidget : findsNothing,
        );

        await tester.tap(find.text('ביטול'));
        await tester.pumpAndSettle();
        expect(bloc.recorded, isEmpty);
      },
    );
  }

  // #7883 סבב 2 (פער 4): הסרת תוסף פיתוח יחיד הייתה משגרת את הניתוק מיד, בלי
  // הזדמנות לבטל, גם כשיש לו כרטיסיות פתוחות שייסגרו.
  for (final confirmed in [true, false]) {
    testWidgets(
      'הסרת תוסף פיתוח עם כרטיסיה פתוחה — '
      '${confirmed ? 'אישור מנתק' : 'ביטול לא משנה כלום'}',
      (tester) async {
        final bloc = _RecordingPluginSystemBloc();
        addTearDown(bloc.close);
        await _pumpAction(
          tester,
          bloc,
          (context) => showDeletePluginDialog(context, _devPlugin()),
          tabs: [_pluginTab(pinned: true)],
        );

        await tester.tap(find.text('הפעל פעולה'));
        await tester.pumpAndSettle();

        expect(find.text('להסיר את התוסף?'), findsOneWidget);
        expect(find.text(_disableWarning), findsOneWidget);
        expect(bloc.recorded, isEmpty);

        await tester.tap(find.text(confirmed ? 'הסר' : 'ביטול'));
        await tester.pumpAndSettle();

        if (confirmed) {
          expect(
            (bloc.recorded.single as DetachDevelopmentPluginRequested).pluginId,
            _pluginId,
          );
        } else {
          expect(bloc.recorded, isEmpty);
        }
      },
    );
  }

  testWidgets('הסרת תוסף פיתוח בלי כרטיסיות — בלי דיאלוג, כמו קודם', (
    tester,
  ) async {
    final bloc = _RecordingPluginSystemBloc();
    addTearDown(bloc.close);
    await _pumpAction(
      tester,
      bloc,
      (context) => showDeletePluginDialog(context, _devPlugin()),
    );

    await tester.tap(find.text('הפעל פעולה'));
    await tester.pumpAndSettle();

    expect(find.text('להסיר את התוסף?'), findsNothing);
    expect(bloc.recorded.single, isA<DetachDevelopmentPluginRequested>());
  });
}

InstalledPlugin _devPlugin() => _plugin().copyWith(
  sourceType: 'development',
  devRootPath: '/dev/test.plugin',
);
