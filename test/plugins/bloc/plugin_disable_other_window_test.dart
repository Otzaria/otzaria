import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_installation_lock.dart';
import 'package:otzaria/plugins/services/plugin_installer_service.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_service.dart';
import 'package:otzaria/plugins/services/plugin_tab_closures.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/plugins/utils/plugin_safe_mode.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tools/open_tool_tab.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../tools/calendar/support/calendar_alerts_fakes.dart'
    show FakeAlertsClient;

const _pluginId = 'test.other-window';
const _calendar = 'builtin.calendar';

InstalledPlugin _plugin(String installPath) => InstalledPlugin(
  pluginId: _pluginId,
  name: 'תוסף',
  version: '1.0.0',
  installPath: installPath,
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': _pluginId,
    'name': 'תוסף',
    'version': '1.0.0',
    'entrypoint': 'index.html',
    'contributes': {
      'toolTab': {'title': 'תוסף'},
    },
  }),
  installedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

/// המאגר של חלון ב׳: סופר קריאות של רשימת התוספים, ויכול לעכב אותן.
class _WindowBRepository extends PluginRegistryRepository {
  _WindowBRepository({required super.database});

  int reads = 0;
  Completer<void>? gate;

  @override
  Future<List<InstalledPlugin>> getAllPlugins() async {
    reads++;
    await gate?.future;
    return super.getAllPlugins();
  }
}

/// הסרה שמחקה את רשומת התוסף ונכשלה אחר כך בניקוי (סקירת 25.12, סעיף 4).
class _FailingCleanupInstaller extends PluginInstallerService {
  _FailingCleanupInstaller({
    required super.repository,
    required super.alertsClient,
    this.onCleanup,
  });
  final Future<void> Function()? onCleanup;

  @override
  Future<void> finishRemoval(PluginRemoval removal) async {
    await onCleanup?.call();
    throw PluginRemovalUnfinished(const FileSystemException('cleanup failed'));
  }
}

class _TabsRepository extends TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => const [];

  @override
  int loadCurrentTabIndex() => 0;

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}
}

/// #7883 סבב 3: לכל חלון `PluginSystemBloc` ומאגר משלו. השבתה או הסרה בחלון
/// א׳ מגיעה לחלון ב׳ כרשומה מפורשת ביומן שמזהה את התוסף
/// (`PluginTabClosures`), ולא דרך טעינה מחדש של הרשימה —
/// כך רצף מהיר של השבתה והפעלה לא מאבד את הסגירה, ושינוי קבוצות לא טוען את
/// כל התוספים בחלונות האחרים.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PluginSystemDatabase.instance;
  late Directory tempDir;
  PluginSystemBloc? windowA;
  _WindowBRepository? repositoryB;
  PluginSystemBloc? windowB;
  late PluginTabClosures closures;
  late UserStateDatabase userState;
  late UserStateListStore store;

  setUp(() async {
    PluginSafeMode.resetForTesting();
    PluginNewTabPageService.instance.resetQueueForTesting();
    tempDir = await Directory.systemTemp.createTemp('plugin_other_window_');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    database.resetForTests();
    userState = UserStateDatabase.openAt('${tempDir.path}/state.db');
    UserStateDatabase.debugWriteInline = true;
    store = UserStateListStore(database: userState);
    closures = PluginTabClosures();
    await closures.ensureLoaded();
  });

  tearDown(() async {
    if (repositoryB?.gate?.isCompleted == false) repositoryB!.gate!.complete();
    await windowA?.close();
    await windowB?.close();
    windowA = windowB = repositoryB = null;
    PluginSafeMode.resetForTesting();
    await database.close();
    database.resetForTests();
    closures.dispose();
    store.dispose();
    userState.close();
    UserStateDatabase.debugWriteInline = false;
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  /// שני החלונות, כל אחד עם בלוק ומאגר משלו על אותו מסד.
  Future<void> openWindows({
    bool failingCleanupInA = false,
    Future<void> Function()? onCleanup,
    FakeAlertsClient? alerts,
  }) async {
    // בלי לקוח מזויף ההסרה מפעילה את בעל ההתראות האמיתי, ותיאום הלוח שלו
    // קורא את מסד התוספים גם אחרי tearDown.
    alerts ??= FakeAlertsClient();
    await PluginRegistryRepository(
      database: database,
    ).savePluginWithPermissions(_plugin('${tempDir.path}/installed'), const {});
    final repositoryA = PluginRegistryRepository(database: database);
    windowA = PluginSystemBloc(
      repository: repositoryA,
      installerService: failingCleanupInA
          ? _FailingCleanupInstaller(
              repository: repositoryA,
              alertsClient: alerts,
              onCleanup: onCleanup,
            )
          : null,
      tabClosures: closures,
      alertsClient: alerts,
    );
    repositoryB = _WindowBRepository(database: database);
    windowB = PluginSystemBloc(
      repository: repositoryB!,
      tabClosures: closures,
      alertsClient: FakeAlertsClient(),
    );
    for (final bloc in [windowA!, windowB!]) {
      bloc.add(LoadPlugins());
      await bloc.stream
          .firstWhere((s) => s is PluginSystemLoaded)
          .timeout(const Duration(seconds: 10));
    }
  }

  Future<PluginSystemState> stateOf(
    PluginSystemBloc bloc, {
    required bool enabled,
  }) => bloc.stream
      .firstWhere(
        (s) =>
            s is PluginSystemLoaded &&
            s.plugins.any(
              (p) => p.pluginId == _pluginId && p.savedEnabled == enabled,
            ),
      )
      .timeout(const Duration(seconds: 10));

  /// חלון ב׳ עם כרטיסיית התוסף (שפתוחה רק בו), שמאזין לאירוע כמו
  /// `MainWindowScreen`. מחזיר את הכרטיסיות של חלון ב׳ אחרי [act].
  Future<List<String>> windowBTabsAfter(
    Future<void> Function() act, {
    bool failingCleanupInA = false,
  }) async {
    await openWindows(failingCleanupInA: failingCleanupInA);
    final tabs = TabsBloc(repository: _TabsRepository());
    addTearDown(tabs.close);
    tabs.add(
      ReplaceAllTabs([
        ToolTab(toolId: _calendar, title: 'לוח שנה'),
        ToolTab(toolId: _pluginId, title: 'תוסף', isPinned: true),
      ], 0),
    );
    await tabs.stream.firstWhere((s) => s.tabs.length == 2);
    final watcher = PluginTabClosureWatcher(
      tabs: tabs,
      plugins: windowB!,
      closures: closures,
    )..start();
    addTearDown(watcher.dispose);
    await act();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return [
      for (final tab in tabs.state.tabs)
        if (tab is ToolTab) tab.toolId,
    ];
  }

  test('השבתה בחלון א׳ סוגרת את הכרטיסייה שפתוחה רק בחלון ב׳', () async {
    final tabs = await windowBTabsAfter(() async {
      windowA!.add(const DisablePluginRequested(_pluginId));
      await stateOf(windowA!, enabled: false);
    });

    expect(tabs, [_calendar]);
  });

  test('הסרה בחלון א׳ סוגרת את הכרטיסייה שפתוחה רק בחלון ב׳', () async {
    final tabs = await windowBTabsAfter(() async {
      final approved = (await windowA!.repository.getPlugin(_pluginId))!;
      windowA!.add(UninstallPluginsRequested([approved]));
      await windowA!.stream
          .firstWhere(
            (s) =>
                s is PluginSystemLoaded &&
                !s.plugins.any((p) => p.pluginId == _pluginId),
          )
          .timeout(const Duration(seconds: 10));
    });

    expect(tabs, [_calendar]);
  });

  test('השבתה והפעלה מהירה בחלון א׳ בזמן שהקריאה בחלון ב׳ מעוכבת: '
      'הכרטיסייה בחלון ב׳ נסגרה (סעיף 3)', () async {
    final tabs = await windowBTabsAfter(() async {
      repositoryB!.gate = Completer<void>();
      windowB!.add(LoadPlugins());
      windowA!.add(const DisablePluginRequested(_pluginId));
      await stateOf(windowA!, enabled: false);
      windowA!.add(const EnablePluginRequested(_pluginId));
      await stateOf(windowA!, enabled: true);
      repositoryB!.gate!.complete();
      await stateOf(windowB!, enabled: true);
    });

    expect(tabs, [_calendar]);
  });

  test('סקירת 25.12, סעיף 4: הסרה שמחקה את הרשומה ונכשלה בניקוי עדיין '
      'סוגרת את הכרטיסייה בחלון ב׳ ומרעננת את הרשימה בשני החלונות', () async {
    final tabs = await windowBTabsAfter(() async {
      final approved = (await windowA!.repository.getPlugin(_pluginId))!;
      windowA!.add(UninstallPluginsRequested([approved]));
      await windowB!.stream
          .firstWhere(
            (s) =>
                s is PluginSystemLoaded &&
                !s.plugins.any((p) => p.pluginId == _pluginId),
          )
          .timeout(const Duration(seconds: 10));
    }, failingCleanupInA: true);

    final origin = windowA!.state as PluginSystemLoaded;
    expect(origin.plugins.map((p) => p.pluginId), isNot(contains(_pluginId)));
    expect(tabs, [_calendar]);
  });

  test('מחיקה מותנית כותבת את היומן לפני ניקוי ושחרור נעילת ההתקנה', () async {
    final cleanupStarted = Completer<void>();
    final releaseCleanup = Completer<void>();
    addTearDown(() {
      if (!releaseCleanup.isCompleted) releaseCleanup.complete();
    });
    await openWindows(
      failingCleanupInA: true,
      onCleanup: () async {
        if (!cleanupStarted.isCompleted) cleanupStarted.complete();
        await releaseCleanup.future;
      },
    );
    final approved = (await windowA!.repository.getPlugin(_pluginId))!;
    windowA!.add(UninstallPluginsRequested([approved]));
    await cleanupStarted.future;
    final queued = PluginInstallationLock.run(_pluginId, () async {});
    var released = false;
    unawaited(queued.then((_) => released = true));
    try {
      expect(await repositoryB!.getPlugin(_pluginId), isNull);
      final records = await closures.readStoredEntries();
      expect(records.map((entry) => (entry.pluginId, entry.kind)), [
        (_pluginId, PluginTabClosureKind.remove),
      ]);
      expect(closures.originOf(records.single.seq), same(windowA!.repository));
      expect(released, isFalse);
    } finally {
      releaseCleanup.complete();
      await queued;
    }
  });

  test(
    'הסרה שאושרה להתקנה קודמת משאירה את ההתקנה החדשה בלי רשומת סגירה',
    () async {
      final settled = Completer<void>();
      final alerts = FakeAlertsClient()
        ..onSend = (op) {
          if (op == 'pluginEventsChanged') settled.complete();
        };
      await openWindows(alerts: alerts);
      final approved = (await windowA!.repository.getPlugin(_pluginId))!;
      final replacement = approved.copyWith(
        updatedAt: approved.updatedAt.add(const Duration(minutes: 1)),
      );
      await repositoryB!.savePlugin(replacement);
      windowA!.add(UninstallPluginsRequested([approved]));
      await settled.future;
      expect(await closures.readStoredEntries(), isEmpty);
      expect(
        (await repositoryB!.getPlugin(_pluginId))!
            .isSameInstallation(replacement),
        isTrue,
      );
    },
  );

  test('רשימת תוספים שקדמה להסרה פסולה לפתיחה עד לרענון ההתקנה', () async {
    await openWindows();
    final approved = (windowB!.state as PluginSystemLoaded).plugins.single;
    repositoryB!.gate = Completer<void>();
    final recorded = Completer<void>();
    void onRecord() {
      if (!recorded.isCompleted) recorded.complete();
    }

    closures.addListener(onRecord);
    try {
      windowA!.add(UninstallPluginsRequested([approved]));
      await recorded.future.timeout(const Duration(seconds: 10));
    } finally {
      closures.removeListener(onRecord);
    }
    expect((windowB!.state as PluginSystemLoaded).plugins, [approved]);
    expect(
      windowB!.closureSincePluginListRead(_pluginId),
      PluginTabClosureKind.remove,
    );

    final removed = windowB!.stream.firstWhere(
      (state) => state is PluginSystemLoaded && state.plugins.isEmpty,
    );
    repositoryB!.gate!.complete();
    windowB!.add(LoadPlugins());
    await removed.timeout(const Duration(seconds: 10));
    final replacement = approved.copyWith(
      updatedAt: approved.updatedAt.add(const Duration(minutes: 1)),
    );
    final refreshed = windowB!.stream.firstWhere(
      (state) =>
          state is PluginSystemLoaded &&
          state.plugins.any((p) => p.isSameInstallation(replacement)),
    );
    await PluginInstallationLock.run(
      _pluginId,
      () => repositoryB!.savePlugin(replacement),
    );
    windowB!.add(LoadPlugins());
    await refreshed.timeout(const Duration(seconds: 10));
    expect(windowB!.closureSincePluginListRead(_pluginId), isNull);
  });

  for (final openOrFocus in [false, true]) {
    test(
      'פתיחה מושהית שנשלחה לפני סגירה לא חוזרת (מיקוד: $openOrFocus)',
      () async {
        final opening = Completer<void>();
        final resume = Completer<void>();
        final existingTab = ToolTab(toolId: _pluginId, title: 'קיים');
        final pendingTab = ToolTab(
          toolId: _pluginId,
          title: 'בהמתנה',
          allowMultipleInstances: true,
        );
        final tabs = TabsBloc(
          repository: _TabsRepository(),
          withCompanion: (tab) async {
            if (identical(tab, pendingTab)) {
              opening.complete();
              await resume.future;
            }
            return tab;
          },
          disposeDelay: Duration.zero,
        );
        addTearDown(tabs.close);
        tabs.add(ReplaceAllTabs([existingTab], 0));
        await tabs.stream.firstWhere((state) => state.tabs.isNotEmpty);
        tabs.add(openOrFocus ? OpenOrFocusTab(pendingTab) : AddTab(pendingTab));
        await opening.future;
        final closed = tabs.stream.firstWhere((state) => state.tabs.isEmpty);
        tabs.add(const PrunePluginTabs({_pluginId}, seq: 1));
        try {
          await closed;
          expect(tabs.pendingToolInstanceCount(_pluginId), 0);
        } finally {
          resume.complete();
        }
        await tabs.pendingTabOpens;
        expect(tabs.state.tabs, isEmpty);

        final freshTab = ToolTab(toolId: _pluginId, title: 'פתיחה חדשה');
        tabs.add(AddTab(freshTab));
        await tabs.pendingTabOpens;
        expect(tabs.state.tabs, [freshTab]);
      },
    );
  }

  test('סקירת 25.12, סעיף 3: חלון ב׳ כבר טען את ההשבתה — הפעלה מחדש בחלון '
      'א׳ מרעננת גם אותו', () async {
    await openWindows();
    final tabs = TabsBloc(repository: _TabsRepository());
    addTearDown(tabs.close);
    final watcher = PluginTabClosureWatcher(
      tabs: tabs,
      plugins: windowB!,
      closures: closures,
    )..start();
    addTearDown(watcher.dispose);

    final disabledInB = stateOf(windowB!, enabled: false);
    windowA!.add(const DisablePluginRequested(_pluginId));
    await disabledInB;
    final enabledInB = stateOf(windowB!, enabled: true);
    windowA!.add(const EnablePluginRequested(_pluginId));

    await enabledInB;
  });

  test(
    'יצירת קבוצה בחלון א׳ אינה טוענת את התוספים בחלון ב׳ (סעיף 4)',
    () async {
      await openWindows();
      final readsBefore = repositoryB!.reads;
      final done = Completer<void>();
      windowA!.add(
        CreatePluginGroupRequested(
          name: 'קבוצה',
          pluginIds: const [_pluginId],
          completion: done,
        ),
      );
      await done.future.timeout(const Duration(seconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(repositoryB!.reads, readsBefore);
    },
  );

  for (final remove in [false, true]) {
    test(
      'חלון ב׳ מרענן את הרשימה פעם אחת אחרי סגירה (הסרה: $remove)',
      () async {
        await openWindows();
        final tabs = TabsBloc(repository: _TabsRepository());
        addTearDown(tabs.close);
        final watcher = PluginTabClosureWatcher(
          tabs: tabs,
          plugins: windowB!,
          closures: closures,
        )..start();
        addTearDown(watcher.dispose);
        final readsBefore = repositoryB!.reads;

        final refreshed = windowB!.stream.firstWhere(
          (state) =>
              state is PluginSystemLoaded &&
              (remove
                  ? state.plugins.isEmpty
                  : !state.plugins.single.savedEnabled),
        );
        final approved = (windowA!.state as PluginSystemLoaded).plugins.single;
        windowA!.add(
          remove
              ? UninstallPluginsRequested([approved])
              : const DisablePluginRequested(_pluginId),
        );
        await refreshed.timeout(const Duration(seconds: 10));
        await Future<void>.delayed(const Duration(milliseconds: 500));

        expect(repositoryB!.reads, readsBefore + 1);
      },
    );
  }
}
