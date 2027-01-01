import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_unsaved_changes_registry.dart';
import 'package:otzaria/plugins/utils/plugin_safe_mode.dart';
import 'package:otzaria/plugins/view/plugin_actions.dart';
import 'package:otzaria/plugins/view/plugin_settings_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tools/open_tool_tab.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// #7883: השבתה או הסרה של תוסף סוגרות את הכרטיסיות שלו בכל החלונות, אחרי
/// אזהרה אחת, וכל חלון סוגר רק אחרי שהפעולה נשמרה. מספרי הממצאים בשמות הבדיקות
/// הם הממצאים של Y-PLONI ב-#8073, #8616 ו-#8677 (prbody/plan7883-fix).

class _RecordingPluginSystemBloc
    extends Bloc<PluginSystemEvent, PluginSystemState>
    implements PluginSystemBloc {
  final recorded = <PluginSystemEvent>[];

  _RecordingPluginSystemBloc([PluginSystemState? initial])
    : super(initial ?? PluginSystemInitial()) {
    on<PluginSystemEvent>((event, _) => recorded.add(event));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isMethod) {
      final name = invocation.memberName.toString();
      if (name.contains('save') ||
          name.contains('remap') ||
          name.contains('flush')) {
        return Future<void>.value();
      }
      if (name.contains('loadTabs')) return <OpenedTab>[];
      if (name.contains('loadCurrentTabIndex')) return 0;
    }
    return null;
  }
}

const _id = 'test.plugin';

InstalledPlugin _plugin({bool enabled = true, String id = _id}) =>
    InstalledPlugin(
      pluginId: id,
      name: 'תוסף בדיקה',
      version: '1.0.0',
      installPath: '/tmp/$id',
      entrypointPath: 'index.html',
      enabled: enabled,
      pinned: false,
      installedAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      manifest: PluginManifest.fromJson({
        'schemaVersion': 1,
        'id': id,
        'name': 'תוסף בדיקה',
        'version': '1.0.0',
        'entrypoint': 'index.html',
      }),
    );

ToolTab _tab(String instanceId, {String id = _id}) =>
    ToolTab(toolId: id, title: 'כרטיסייה $instanceId', instanceId: instanceId);

TabsBloc _tabs(List<OpenedTab> tabs) {
  final bloc = TabsBloc(
    repository: _FakeTabsRepository(),
    disposeDelay: Duration.zero,
  );
  bloc.add(ReplaceAllTabs(tabs, 0));
  return bloc;
}

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });
  tearDown(PluginSafeMode.resetForTesting);

  group('סגירה לפי התוצאה', () {
    final enabled = PluginSystemLoaded([_plugin()]);
    final disabled = PluginSystemLoaded([_plugin(enabled: false)]);

    test('השבתה שנשמרה (מופעל -> מושבת) מסמנת את התוסף לסגירה', () {
      expect(newlyDisabledPluginIds(enabled, disabled), {_id});
    });

    test('#18: השבתה שנכשלה (הרשימה לא השתנתה) אינה סוגרת דבר', () {
      expect(newlyDisabledPluginIds(enabled, enabled), isEmpty);
    });

    test('#7: חלון שרואה רק את התמונה האחרונה (מופעל) אינו סוגר', () {
      expect(
        newlyDisabledPluginIds(enabled, PluginSystemLoaded([_plugin()])),
        isEmpty,
      );
    });

    test('#6 #9: טעינה ראשונה, עלייה ושחזור אינם סוגרים', () {
      expect(newlyDisabledPluginIds(null, disabled), isEmpty);
      expect(newlyDisabledPluginIds(PluginSystemInitial(), disabled), isEmpty);
      expect(newlyDisabledPluginIds(PluginSystemLoading(), disabled), isEmpty);
    });

    test('#9: שחזור מגיבוי בחלון פתוח (התקנה חדשה, מושבתת) אינו סוגר', () {
      // השחזור כותב את התוסף מחדש עם enabled=0 וזמן עדכון חדש, והחלון הפתוח
      // טוען את הרשימה מחדש (inventoryChanges) לפני ההפעלה מחדש של האפליקציה.
      final restored = PluginSystemLoaded([
        _plugin(enabled: false).copyWith(updatedAt: DateTime.utc(2027)),
      ]);
      expect(newlyDisabledPluginIds(enabled, restored), isEmpty);
    });

    test('מצב בטוח: הבחירה רק נשמרת והכרטיסיות נשארות', () {
      PluginSafeMode.active.value = true;
      expect(newlyDisabledPluginIds(enabled, disabled), isEmpty);
    });

    test('#3 #5 #11 #14 #17: נסגרות רק הכרטיסיות החיות של התוסף', () {
      final mine = _tab('a');
      final other = _tab('b', id: 'other.plugin');
      expect(pluginToolTabsOf([mine, other], {_id}), [mine]);
      expect(pluginToolTabsOf([mine, other], const {}), isEmpty);
    });

    testWidgets(
      '#1: סגירה אוטומטית אינה נרשמת בהיסטוריה, ו-Ctrl+Shift+T אינו נתקע',
      (tester) async {
        final tab = _tab('a');
        final tabsBloc = _tabs([tab]);
        addTearDown(tabsBloc.close);
        final plugins = _RecordingPluginSystemBloc();
        addTearDown(plugins.close);
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<PluginSystemBloc>.value(value: plugins),
              BlocProvider<TabsBloc>.value(value: tabsBloc),
            ],
            child: const SizedBox.expand(),
          ),
        );
        await tester.pump();
        expect(tabsBloc.state.tabs, [tab]);
        closeUninstalledPluginTabs(
          tester.element(find.byType(SizedBox)),
          disabled: const {_id},
        );
        await tester.pumpAndSettle();
        expect(tabsBloc.state.tabs, isEmpty);
        expect(tabsBloc.hasRecentlyClosedTabs, isFalse);
      },
    );
  });

  testWidgets(
    '#13: כרטיסייה של תוסף שנעלם מהרשימה נסגרת, גם היא בלי היסטוריה',
    (tester) async {
      final tab = _tab('a');
      final tabsBloc = _tabs([tab]);
      addTearDown(tabsBloc.close);
      final plugins = _RecordingPluginSystemBloc(const PluginSystemLoaded([]));
      addTearDown(plugins.close);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<PluginSystemBloc>.value(value: plugins),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
          ],
          child: const SizedBox.expand(),
        ),
      );
      await tester.pump();
      closeUninstalledPluginTabs(tester.element(find.byType(SizedBox)));
      await tester.pumpAndSettle();
      expect(tabsBloc.state.tabs, isEmpty);
      expect(tabsBloc.hasRecentlyClosedTabs, isFalse);
    },
  );

  group('אזהרה אחת לפני הפעולה', () {
    final registry = PluginUnsavedChangesRegistry.instance;
    const keyA = (pluginId: _id, instanceId: 'a');
    const keyB = (pluginId: _id, instanceId: 'b');
    tearDown(() {
      registry.removeInstance(keyA);
      registry.removeInstance(keyB);
    });

    Future<({_RecordingPluginSystemBloc plugins, TabsBloc first})> pump(
      WidgetTester tester, {
      required Future<void> Function(BuildContext context) action,
      List<OpenedTab> otherWindowTabs = const [],
    }) async {
      final plugins = _RecordingPluginSystemBloc();
      addTearDown(plugins.close);
      final first = _tabs([_tab('a')]);
      addTearDown(first.close);
      final second = _tabs(otherWindowTabs);
      addTearDown(second.close);
      final otherWindow = AppWindowKeys(id: const AppWindowId('other-7883'));
      AppWindowKeys.register(otherWindow);
      addTearDown(() => AppWindowKeys.unregister(otherWindow));
      await tester.pumpWidget(
        BlocProvider<PluginSystemBloc>.value(
          value: plugins,
          child: MaterialApp(
            locale: const Locale('he', 'IL'),
            supportedLocales: const [Locale('he', 'IL')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: Column(
                children: [
                  BlocProvider<TabsBloc>.value(
                    value: first,
                    child: Builder(
                      builder: (context) => TextButton(
                        onPressed: () => action(context),
                        child: const Text('הפעל פעולה'),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 10,
                    child: BlocProvider<TabsBloc>.value(
                      value: second,
                      child: Navigator(
                        key: otherWindow.navigator,
                        onGenerateRoute: (_) => MaterialPageRoute<void>(
                          builder: (_) => const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return (plugins: plugins, first: first);
    }

    testWidgets(
      '#2 #10 #12: האזהרה מונה כרטיסיות של חלון אחר ואת השינויים שלו, '
      'והאירוע נושא את מה שאושר',
      (tester) async {
        registry.set(keyB, hasChanges: true, message: 'הטיוטה תאבד');
        final pumped = await pump(
          tester,
          otherWindowTabs: [_tab('b')],
          action: (context) => togglePluginEnabled(context, _plugin()),
        );
        await tester.tap(find.text('הפעל פעולה'));
        await tester.pumpAndSettle();
        expect(find.textContaining('כרטיסייה a'), findsOneWidget);
        expect(find.textContaining('כרטיסייה b'), findsWidgets);
        expect(find.textContaining('הטיוטה תאבד'), findsOneWidget);
        expect(pumped.plugins.recorded, isEmpty);
        await tester.tap(find.text('המשך'));
        await tester.pumpAndSettle();
        final event = pumped.plugins.recorded.single as DisablePluginRequested;
        expect(event.acceptedUnsaved, {keyB});
        // #18: הכרטיסייה עוד לא נסגרה: היא נסגרת רק אחרי שההשבתה נשמרה.
        expect(pumped.first.state.tabs, hasLength(1));
      },
    );

    testWidgets('#15: ביטול האזהרה אינו שולח דבר ואינו סוגר דבר', (
      tester,
    ) async {
      registry.set(keyA, hasChanges: true);
      final pumped = await pump(
        tester,
        action: (context) => togglePluginEnabled(context, _plugin()),
      );
      await tester.tap(find.text('הפעל פעולה'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      expect(pumped.plugins.recorded, isEmpty);
      expect(pumped.first.state.tabs, hasLength(1));
      expect(registry.hasUnsavedChanges(keyA), isTrue);
    });

    testWidgets(
      '#4: מחיקה מציגה את הכרטיסיות באותו דיאלוג, ומעבירה את מה שאושר',
      (
        tester,
      ) async {
        registry.set(keyA, hasChanges: true, message: 'עריכה פתוחה');
        final pumped = await pump(
          tester,
          action: (context) => showDeletePluginsDialog(context, [_plugin()]),
        );
        await tester.tap(find.text('הפעל פעולה'));
        await tester.pumpAndSettle();
        expect(find.textContaining('כרטיסייה a'), findsWidgets);
        expect(find.textContaining('עריכה פתוחה'), findsOneWidget);
        await tester.tap(find.text('מחק'));
        await tester.pumpAndSettle();
        final event =
            pumped.plugins.recorded.single as UninstallPluginsRequested;
        expect(event.acceptedUnsaved, {keyA});
      },
    );

    testWidgets('#4: ניתוק תוסף פיתוח עם כרטיסייה פתוחה עובר דרך אותה אזהרה', (
      tester,
    ) async {
      final pumped = await pump(
        tester,
        action: (context) => showDeletePluginDialog(
          context,
          _plugin().copyWith(sourceType: 'development'),
        ),
      );
      await tester.tap(find.text('הפעל פעולה'));
      await tester.pumpAndSettle();
      expect(find.text('כרטיסיות פתוחות'), findsOneWidget);
      await tester.tap(find.text('המשך'));
      await tester.pumpAndSettle();
      expect(
        pumped.plugins.recorded.single,
        isA<DetachDevelopmentPluginRequested>(),
      );
    });

    testWidgets('בלי כרטיסיות ובלי שינויים אין דיאלוג', (tester) async {
      final plugins = _RecordingPluginSystemBloc();
      addTearDown(plugins.close);
      final empty = _tabs(const []);
      addTearDown(empty.close);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<PluginSystemBloc>.value(value: plugins),
            BlocProvider<TabsBloc>.value(value: empty),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => togglePluginEnabled(context, _plugin()),
                child: const Text('הפעל פעולה'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('הפעל פעולה'));
      await tester.pumpAndSettle();
      expect(plugins.recorded.single, isA<DisablePluginRequested>());
    });

    testWidgets('מצב בטוח: אין אזהרה, כי הכרטיסיות נשארות', (tester) async {
      PluginSafeMode.active.value = true;
      final pumped = await pump(
        tester,
        action: (context) => togglePluginEnabled(context, _plugin()),
      );
      await tester.tap(find.text('הפעל פעולה'));
      await tester.pumpAndSettle();
      expect(find.text('כרטיסיות פתוחות'), findsNothing);
      expect(pumped.plugins.recorded.single, isA<DisablePluginRequested>());
    });
  });
}
