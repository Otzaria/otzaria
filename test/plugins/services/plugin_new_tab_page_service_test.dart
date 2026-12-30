import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_registry.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_service.dart';
import 'package:otzaria/plugins/services/plugin_page_launcher.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/services/plugin_tab_closures.dart';
import 'package:otzaria/plugins/services/plugin_webview_runtime.dart';
import 'package:otzaria/plugins/view/plugin_new_tab_page_choice.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tools/open_tool_tab.dart';

InstalledPlugin _plugin(String id, {bool multi = false}) => InstalledPlugin(
  pluginId: id,
  name: id == 'a' ? 'ראשון' : 'שני',
  version: '1.0.0',
  installPath: '/plugins/$id',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  installedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': id,
    'name': id,
    'version': '1.0.0',
    'entrypoint': 'index.html',
    'permissions': ['navigation.write'],
    'contributes': {
      'toolTab': {'allowMultipleInstances': multi},
    },
  }),
);

class _Repository extends Fake implements PluginRegistryRepository {
  final plugins = {'a': _plugin('a'), 'b': _plugin('b')};
  final grants = <String, Map<String, bool>>{
    'a': {'navigation.write': true},
    'b': {'navigation.write': true},
  };
  Future<void>? beforeGrant;
  var grantStarted = Completer<void>();
  final storage = <(String, String, String), String>{};

  @override
  Future<String?> getKV(String id, String namespace, String key) async =>
      storage[(id, namespace, key)];

  @override
  Future<bool> getIsEnabled(String id) async => plugins[id]?.enabled == true;

  @override
  Future<InstalledPlugin?> getPlugin(String id) async => plugins[id];
  @override
  Future<bool?> getPermission(String id, String permission) async =>
      grants[id]?[permission];
  @override
  Future<void> setPermission(String id, String permission, bool granted) async {
    grants[id]![permission] = granted;
  }

  @override
  Future<void> clearNewTabPageRegistration(String id) async {
    if (grants[id]?[pluginNewTabPagePermission] == true) {
      grants[id]!.remove(pluginNewTabPagePermission);
    }
  }

  @override
  Future<String?> getNewTabPageOwner() async {
    for (final id in plugins.keys) {
      if (plugins[id]!.enabled &&
          grants[id]?['navigation.write'] == true &&
          grants[id]?[pluginNewTabPagePermission] == true) {
        return id;
      }
    }
    return null;
  }

  @override
  Future<bool> grantNewTabPage(
    String id, {
    required bool allowPreviouslyDenied,
    required String? expectedOwner,
    required void Function() onGranted,
    bool? newTab,
  }) async {
    if (!grantStarted.isCompleted) grantStarted.complete();
    await beforeGrant;
    if (await getNewTabPageOwner() != expectedOwner ||
        plugins[id]?.enabled != true ||
        grants[id]?['navigation.write'] != true ||
        (!allowPreviouslyDenied &&
            grants[id]?[pluginNewTabPagePermission] == false)) {
      return false;
    }
    for (final values in grants.values) {
      if (values.containsKey(pluginNewTabPagePermission)) {
        values[pluginNewTabPagePermission] = false;
      }
    }
    grants[id]![pluginNewTabPagePermission] = true;
    if (newTab != null) {
      storage[(id, pluginNewTabPagePermission, pluginNewTabPagePreferenceKey)] =
          newTab.toString();
    }
    onGranted();
    return true;
  }
}

class _SettingsBloc extends Fake implements SettingsBloc {
  @override
  final state = SettingsState.initial();
}

class _NavigationBloc extends Fake implements NavigationBloc {
  @override
  void add(NavigationEvent event) {}
}

class _PluginSystemBloc extends Fake implements PluginSystemBloc {
  _PluginSystemBloc(InstalledPlugin plugin)
    : state = PluginSystemLoaded([plugin]);

  @override
  final PluginSystemState state;

  @override
  PluginTabClosureKind? closureSincePluginListRead(String pluginId) => null;
}

class _RecordingController extends Fake implements InAppWebViewController {
  final scripts = <String>[];
  final firstCall = Completer<void>();

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    scripts.add(source);
    if (!firstCall.isCompleted) firstCall.complete();
  }
}

void main() {
  final registry = PluginNewTabPageRegistry.instance;
  late _Repository repo;
  late PluginNewTabPageService service;
  late List<String> conflicts;

  setUp(() async {
    repo = _Repository();
    service = PluginNewTabPageService();
    conflicts = [];
    await Future<void>.value();
  });
  tearDown(() {
    registry.remove('a');
    registry.remove('b');
    UiSnack.hide();
  });
  Future<bool> request(String id) =>
      service.request(id, repo, onConflict: conflicts.add);

  group('פתיחה מהפלוס', () {
    final launcher = PluginPageLauncher.instance;
    late AppWindowKeys keys;
    late PluginNewTabPageRegistry local;
    final opened = <String>[];
    var hasTab = true;
    var refuse = false;

    String? adjacent(String id) => fail('unexpected adjacent tab');

    setUp(() {
      repo.plugins['a'] = _plugin('a', multi: true);
      local = PluginNewTabPageRegistry.forTesting(repo);
      keys = AppWindowKeys();
      opened.clear();
      hasTab = true;
      refuse = false;
      launcher.register(keys, opened.add);
      launcher.registerInstanceOpener(
        keys,
        adjacent,
        hasOpenTab: (_) => hasTab,
        endOpener: (id) {
          opened.add('end:$id');
          return refuse ? null : 'new-${opened.length}';
        },
      );
    });

    tearDown(() {
      launcher.unregisterInstanceOpener(keys, adjacent);
      launcher.unregister(keys, opened.add);
      launcher.forgetWindow(42);
      local.dispose();
    });

    Future<void> press() => local.open(windowKeys: keys, viewId: 42);

    Future<void> register(bool newTab) async {
      expect(
        await service.request(
          'a',
          repo,
          newTab: newTab,
          onConflict: conflicts.add,
        ),
        isTrue,
      );
      await PluginNewTabPageService(registry: local).syncOwner(repo);
    }

    test('כל לחיצה פותחת ישירות בסוף החלון גם אחרי שחזור הבעלות', () async {
      await register(true);
      await press();
      await press();
      expect(opened, ['end:a', 'end:a']);
      expect(launcher.hasPendingFor('a', instanceId: 'new-1'), isTrue);
      expect(launcher.hasPendingFor('a', instanceId: 'new-2'), isTrue);
      expect(launcher.hasPendingFor('a', instanceId: 'old'), isFalse);
    });

    test('בדחייה לא חוזרים למופע הקיים ולא משאירים אירוע ממתין', () async {
      await register(true);
      refuse = true;
      await press();
      expect(opened, ['end:a']);
      expect(launcher.hasPendingFor('a'), isFalse);
    });

    testWidgets('לחיצות לפני פתיחת הראשית שומרות סדר, יעד ומכסת מופעים', (
      tester,
    ) async {
      late final Completer<void> firstStarted;
      late final Completer<void> cloneStarted;
      late final Completer<void> allowFirst;
      late final Completer<void> allowClone;
      final clone = CombinedTab(
        rightTab: ToolTab(toolId: 'builtin.notes', title: 'הערות'),
        leftTab: ToolTab(
          toolId: 'a',
          title: 'תוסף מפוצל',
          allowMultipleInstances: true,
        ),
      );
      final session = WindowTabsSession(slot: () => null);
      late TabsBloc tabs;
      await tester.runAsync(() async {
        firstStarted = Completer<void>();
        cloneStarted = Completer<void>();
        allowFirst = Completer<void>();
        allowClone = Completer<void>();
        tabs = TabsBloc(
          repository: TabsRepository(window: session),
          session: session,
          disposeDelay: Duration.zero,
          withCompanion: (tab) async {
            if (tab is ToolTab &&
                tab.toolId == 'a' &&
                !tab.allowMultipleInstances) {
              firstStarted.complete();
              await allowFirst.future;
            }
            if (identical(tab, clone)) {
              cloneStarted.complete();
              await allowClone.future;
            }
            return tab;
          },
        );
      });
      addTearDown(tabs.close);
      late BuildContext context;
      await tester.pumpWidget(
        MultiRepositoryProvider(
          providers: [
            RepositoryProvider<TabsBloc>.value(value: tabs),
            RepositoryProvider<SettingsBloc>.value(value: _SettingsBloc()),
            RepositoryProvider<NavigationBloc>.value(value: _NavigationBloc()),
            RepositoryProvider<PluginSystemBloc>.value(
              value: _PluginSystemBloc(repo.plugins['a']!),
            ),
          ],
          child: Builder(
            builder: (ctx) {
              context = ctx;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.runAsync(() async {
        await register(true);
        final right = ToolTab(toolId: 'builtin.calendar', title: 'יומן');
        final left = ToolTab(toolId: 'builtin.gematria', title: 'גימטריה');
        expect(tabs.receiveTransferredTab(right), isTrue);
        expect(tabs.receiveTransferredTab(left), isTrue);
        final focusedRight = tabs.stream.firstWhere(
          (state) => identical(state.currentTab, right),
        );
        tabs.add(const SetCurrentTab(0));
        await focusedRight.timeout(const Duration(seconds: 2));
        final attempts = <String?>[];
        void openPrimary(String id) => openToolTabById(context, id);
        launcher.register(keys, openPrimary);
        launcher.registerInstanceOpener(
          keys,
          adjacent,
          hasOpenTab: tabs.hasOpenOrPendingToolTab,
          endOpener: (id) {
            final result = openPluginToolInstanceById(
              context,
              id,
              insertAdjacent: false,
            );
            attempts.add(result);
            return result;
          },
        );
        try {
          await press();
          await firstStarted.future.timeout(const Duration(seconds: 2));
          tabs.add(AddTab(clone));
          await cloneStarted.future.timeout(const Duration(seconds: 2));
          for (var i = 0; i < kMaxPluginToolInstances; i++) {
            await press();
          }
        } finally {
          allowFirst.complete();
          allowClone.complete();
          await tabs.close();
          launcher.unregister(keys, openPrimary);
        }

        expect(attempts, hasLength(kMaxPluginToolInstances));
        expect(attempts.skip(kMaxPluginToolInstances - 2), [null, null]);
        expect(tabs.state.tabs.take(2), [right, left]);
        expect(
          openToolInstanceCount(tabs.state.tabs, 'a'),
          kMaxPluginToolInstances,
        );
        expect(tabs.state.tabs, contains(same(clone)));
        final created = tabs.state.tabs.skip(2).whereType<ToolTab>().toList();
        expect(created, hasLength(kMaxPluginToolInstances - 1));
        expect(created.first.allowMultipleInstances, isFalse);
        expect(
          created.skip(1).map((tab) => tab.instanceId),
          attempts.nonNulls,
        );
        expect(tabs.state.currentTab, same(created.last));

        final dispatcher = PluginRuntimeDispatcher.instance;
        dispatcher.repositoryForTesting = repo;
        final controllers = {
          for (final tab in created) tab.instanceId: _RecordingController(),
        };
        try {
          for (final tab in created) {
            dispatcher.registerController(
              'a',
              controllers[tab.instanceId]!,
              instanceId: tab.instanceId,
            );
            launcher.markPageReady(
              'a',
              instanceId: tab.instanceId,
              viewId: 42,
              isPrimary: !tab.allowMultipleInstances,
            );
          }
          await Future.wait(controllers.values.map((c) => c.firstCall.future))
              .timeout(const Duration(seconds: 2));
          for (final controller in controllers.values) {
            expect(controller.scripts.single, contains('plugin.page_opened'));
            expect(controller.scripts.single, contains('"newTabCreated":true'));
          }
          expect(launcher.hasPendingFor('a'), isFalse);
        } finally {
          for (final id in controllers.keys) {
            dispatcher.unregisterController('a', instanceId: id);
          }
          dispatcher.repositoryForTesting = PluginRegistryRepository();
        }
      });
    });

    test('ללא כרטיסייה נפתח מופע ראשי אחד וכיבוי משאיר אותו כיעד', () async {
      await register(true);
      hasTab = false;
      await press();
      expect(opened, ['a']);
      hasTab = true;
      await register(false);
      await press();
      expect(opened, ['a', 'a']);
    });

    test('רישום ישן ומניפסט של מופע יחיד שומרים על פתיחה רגילה', () async {
      await request('a');
      await PluginNewTabPageService(registry: local).syncOwner(repo);
      await press();
      await register(true);
      repo.plugins['a'] = _plugin('a');
      await press();
      expect(opened, ['a', 'a']);
    });
  });

  test('הבעלים הראשון נשמר ורישום חוזר אינו משנה את הממשק', () async {
    var notifications = 0;
    void listener() => notifications++;
    registry.addListener(listener);
    addTearDown(() => registry.removeListener(listener));
    expect(await request('a'), isTrue);
    expect(await request('a'), isTrue);
    expect(repo.grants['a']![pluginNewTabPagePermission], isTrue);
    expect(notifications, 1);
  });
  test('מתחרה מקבל false ואזהרה פעם אחת; ניווט שלו נשאר מאושר', () async {
    await request('a');
    expect(await request('b'), isFalse);
    expect(await request('b'), isFalse);
    expect(conflicts, ['a']);
    expect(repo.grants['b']!['navigation.write'], isTrue);
    expect(repo.grants['b']![pluginNewTabPagePermission], isFalse);
    registry.remove('a');
    expect(registry.hasActiveRegistration, isFalse);
  });
  test(
    'בחירת המשתמש מחליפה בעלות ולא מאפשרת לבעלים הקודם להשתלט שוב',
    () async {
      await request('a');
      await request('b');
      expect(await service.grant('b', repo, expectedOwner: 'a'), isTrue);
      expect(registry.activePluginId, 'b');
      expect(repo.grants['a']![pluginNewTabPagePermission], isFalse);
      expect(repo.grants['a']!['navigation.write'], isTrue);
      expect(await request('a'), isFalse);
    },
  );
  test('בעלות שמורה מגנה על הבחירה גם לפני רישום מחדש אחרי restart', () async {
    await request('a');
    registry.remove('a');
    expect(await request('b'), isFalse);
    expect(conflicts, ['a']);
    expect(await request('a'), isTrue);
    expect(registry.activePluginId, 'a');
  });
  test('שחרור מפורש מאפשר בקשה חדשה בלי להעמיד מתחרה בתור', () async {
    await request('a');
    await service.release('a', repo);
    expect(registry.hasActiveRegistration, isFalse);
    expect(await request('b'), isTrue);
  });
  test('שחרור אינו עוקף חסימה מפורשת של המשתמש', () async {
    await request('a');
    await request('b');
    await service.release('b', repo);
    expect(await request('b'), isFalse);
    expect(repo.grants['b']![pluginNewTabPagePermission], isFalse);
    expect(conflicts, ['a']);
  });
  test('אי אפשר להעניק כפתור לתוסף שלא ביקש אותו', () async {
    expect(await service.grant('b', repo, expectedOwner: 'a'), isFalse);
    expect(registry.hasActiveRegistration, isFalse);
  });
  for (final revoke in [
    'navigation.write',
    pluginNewTabPagePermission,
    'disable',
  ]) {
    test('שלילת $revoke בזמן הענקה אינה משאירה בעלות מאוחרת', () async {
      final gate = Completer<void>();
      repo.beforeGrant = gate.future;
      final pending = request('a');
      await repo.grantStarted.future;
      if (revoke == 'disable') {
        repo.plugins['a'] = repo.plugins['a']!.copyWith(enabled: false);
      } else {
        repo.grants['a']![revoke] = false;
      }
      registry.remove('a');
      gate.complete();
      expect(await pending, isFalse);
      expect(registry.hasActiveRegistration, isFalse);
    });
  }
  test('שחרור שמגיע בזמן רישום רץ אחריו ומשאיר כפתור פנוי', () async {
    final gate = Completer<void>();
    repo.beforeGrant = gate.future;
    final pending = request('a');
    await repo.grantStarted.future;
    final released = service.release('a', repo);
    gate.complete();
    expect(await pending, isTrue);
    await released;
    expect(registry.hasActiveRegistration, isFalse);
    expect(await request('b'), isTrue);
  });

  Future<void> pumpApp(WidgetTester tester) {
    PluginNewTabPageService.instance.resetQueueForTesting();
    service = PluginNewTabPageService();
    return tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: SizedBox()),
        ),
      ),
    );
  }

  testWidgets('התנגשות מציגה הודעה ובחירה נפתחת רק בלחיצת משתמש', (
    tester,
  ) async {
    await pumpApp(tester);
    await request('a');
    await request('b');
    await notifyPluginNewTabPageConflict(repo.plugins['b']!, 'a', repo);
    await tester.pumpAndSettle();
    expect(find.textContaining('שכבר ניתן'), findsOneWidget);
    expect(find.text('בחירת תוסף לכפתור לשונית חדשה (+)'), findsNothing);
    await tester.tap(find.text('בחר תוסף'));
    await tester.pumpAndSettle();
    expect(find.text('בחירת תוסף לכפתור לשונית חדשה (+)'), findsOneWidget);
    await tester.tap(find.text('הענק לשני'));
    await tester.pumpAndSettle();
    expect(registry.activePluginId, 'b');
    expect(repo.grants['a']![pluginNewTabPagePermission], isFalse);
    expect(repo.grants['a']!['navigation.write'], isTrue);
  });
  testWidgets('בחירה פועלת גם כשהבעלות רק שמורה לפני רישום אחרי restart', (
    tester,
  ) async {
    await pumpApp(tester);
    await request('a');
    await request('b');
    registry.remove('a');
    final dialog = choosePluginNewTabPage(
      navigatorKey.currentContext!,
      repo.plugins['b']!,
      repo,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('הענק לשני'));
    await tester.pumpAndSettle();
    expect(await dialog, isTrue);
    expect(registry.activePluginId, 'b');
  });

  testWidgets('הסכמה ישנה לא מחליפה בעלים שהשתנה בזמן הדיאלוג', (tester) async {
    await pumpApp(tester);
    await request('a');
    await request('b');
    final dialog = choosePluginNewTabPage(
      navigatorKey.currentContext!,
      repo.plugins['b']!,
      repo,
    );
    await tester.pumpAndSettle();
    repo.plugins['c'] = _plugin('c');
    repo.grants['c'] = {
      'navigation.write': true,
      pluginNewTabPagePermission: false,
    };
    expect(await service.grant('c', repo, expectedOwner: 'a'), isTrue);
    await tester.tap(find.text('הענק לשני'));
    await tester.pumpAndSettle();
    expect(await dialog, isFalse);
    expect(registry.activePluginId, 'c');
    registry.remove('c');
  });

  test('בחירה שנכנסה לתור אינה מחליפה בעלים אחר שנבחר לפני הכתיבה', () async {
    await request('a');
    await request('b');
    final gate = Completer<void>();
    repo.beforeGrant = gate.future;
    repo.grantStarted = Completer<void>();
    final pending = service.grant('b', repo, expectedOwner: 'a');
    await repo.grantStarted.future;
    repo.plugins['c'] = _plugin('c');
    repo.grants['c'] = {
      'navigation.write': true,
      pluginNewTabPagePermission: true,
    };
    repo.grants['a']![pluginNewTabPagePermission] = false;
    registry.selectOwner('c');
    gate.complete();
    expect(await pending, isFalse);
    expect(registry.activePluginId, 'c');
    registry.remove('c');
  });

  testWidgets('ביטול הבחירה משאיר את ההרשאה והבעלות הקודמות', (tester) async {
    await pumpApp(tester);
    await request('a');
    await request('b');
    final dialog = choosePluginNewTabPage(
      navigatorKey.currentContext!,
      repo.plugins['b']!,
      repo,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('השאר אצל ראשון'));
    await tester.pumpAndSettle();
    expect(await dialog, isFalse);
    expect(registry.activePluginId, 'a');
    expect(repo.grants['b']![pluginNewTabPagePermission], isFalse);
  });
}
