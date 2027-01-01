import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_registry.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_service.dart';
import 'package:otzaria/plugins/services/plugin_page_launcher.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/plugins/utils/plugin_safe_mode.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _TestPluginSystemBloc extends PluginSystemBloc {
  _TestPluginSystemBloc({required super.repository});

  Completer<void>? nextLoad;

  @override
  void onDone(
    PluginSystemEvent event, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    super.onDone(event, error, stackTrace);
    if (event is LoadPlugins) {
      nextLoad?.complete();
      nextLoad = null;
    }
  }
}

InstalledPlugin _plugin(String id) => InstalledPlugin(
  pluginId: id,
  name: id,
  version: '1.0.0',
  installPath: '/plugins/$id',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': id,
    'name': id,
    'version': '1.0.0',
    'entrypoint': 'index.html',
    'permissions': ['navigation.write'],
  }),
  installedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const owner = 'test.new-tab.owner';
  const other = 'test.new-tab.other';
  final database = PluginSystemDatabase.instance;
  final registry = PluginNewTabPageRegistry.instance;
  final launcher = PluginPageLauncher.instance;
  late Directory tempDir;
  late PluginRegistryRepository repository;
  late List<String> opened;
  late void Function(String)? previousNavigator;

  setUp(() async {
    PluginSafeMode.resetForTesting();
    PluginNewTabPageService.instance.resetQueueForTesting();
    tempDir = await Directory.systemTemp.createTemp('plugin_new_tab_load_');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    database.resetForTests();
    repository = PluginRegistryRepository(database: database);
    for (final id in [other, owner]) {
      await repository.savePluginWithPermissions(_plugin(id), {
        'navigation.write': true,
      });
    }
    expect(
      await repository.grantNewTabPage(
        owner,
        allowPreviouslyDenied: true,
        expectedOwner: null,
        onGranted: () {},
      ),
      isTrue,
    );
    await database.close();
    expect(registry.hasActiveRegistration, isFalse);
    opened = [];
    previousNavigator = launcher.navigator;
    launcher.navigator = opened.add;
  });

  tearDown(() async {
    launcher.navigator = previousNavigator;
    for (final id in [owner, other]) {
      launcher.markPageClosed(id);
      registry.remove(id);
    }
    PluginSafeMode.resetForTesting();
    await database.close();
    database.resetForTests();
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  Future<void> send(
    _TestPluginSystemBloc bloc,
    PluginSystemEvent event,
  ) async {
    final loaded = Completer<void>();
    bloc.nextLoad = loaded;
    bloc.add(event);
    await loaded.future;
    expect(bloc.state, isA<PluginSystemLoaded>());
  }

  blocTest<_TestPluginSystemBloc, PluginSystemState>(
    'טעינה ראשונה משחזרת בעלות שמורה ופותחת את התוסף הנכון בלי רישום חוזר',
    build: () => _TestPluginSystemBloc(repository: repository),
    act: (bloc) => send(bloc, LoadPlugins()),
    expect: () => [isA<PluginSystemLoading>(), isA<PluginSystemLoaded>()],
    verify: (_) async {
      expect(registry.hasActiveRegistration, isTrue);
      expect(registry.activePluginId, owner);
      expect(opened, isEmpty);
      await registry.open();
      expect(opened, [owner]);
    },
  );

  blocTest<_TestPluginSystemBloc, PluginSystemState>(
    'רענון מאמץ בעלות שהוחלפה במסד',
    build: () => _TestPluginSystemBloc(repository: repository),
    act: (bloc) async {
      await send(bloc, LoadPlugins());
      expect(registry.activePluginId, owner);
      expect(
        await repository.grantNewTabPage(
          other,
          allowPreviouslyDenied: true,
          expectedOwner: owner,
          onGranted: () {},
        ),
        isTrue,
      );
      await send(bloc, LoadPlugins());
    },
    verify: (_) async {
      expect(registry.activePluginId, other);
      await registry.open();
      expect(opened, [other]);
    },
  );

  blocTest<_TestPluginSystemBloc, PluginSystemState>(
    'השבתה מסירה את הפלוס והפעלה מחדש משחזרת את הבעלות השמורה',
    build: () => _TestPluginSystemBloc(repository: repository),
    act: (bloc) async {
      await send(bloc, LoadPlugins());
      expect(registry.activePluginId, owner);
      await send(bloc, const DisablePluginRequested(owner));
      expect(registry.hasActiveRegistration, isFalse);
      await registry.open();
      expect(opened, isEmpty);
      expect(
        await repository.getPermission(owner, pluginNewTabPagePermission),
        isTrue,
      );
      await send(bloc, const EnablePluginRequested(owner));
    },
    verify: (_) => expect(registry.activePluginId, owner),
  );

  for (final permission in ['navigation.write', pluginNewTabPagePermission]) {
    blocTest<_TestPluginSystemBloc, PluginSystemState>(
      'שלילת $permission מסירה בעלות ואינה משוחזרת ברענון',
      build: () => _TestPluginSystemBloc(repository: repository),
      act: (bloc) async {
        await send(bloc, LoadPlugins());
        expect(registry.activePluginId, owner);
        await send(
          bloc,
          SetPluginPermissionRequested(
            pluginId: owner,
            permission: permission,
            granted: false,
          ),
        );
        await send(bloc, LoadPlugins());
      },
      verify: (_) async {
        expect(registry.hasActiveRegistration, isFalse);
        expect(await repository.getNewTabPageOwner(), isNull);
        await registry.open();
        expect(opened, isEmpty);
      },
    );
  }

  blocTest<_TestPluginSystemBloc, PluginSystemState>(
    'החלטת מצב בטוח מעכבת שחזור בעלות ומשאירה את ההרשאות השמורות',
    build: () => _TestPluginSystemBloc(repository: repository),
    act: (bloc) async {
      final decision = Completer<void>();
      PluginSafeMode.ready = decision.future;
      final loading = bloc.stream.firstWhere((s) => s is PluginSystemLoading);
      final loaded = send(bloc, LoadPlugins());
      try {
        await loading;
        expect(bloc.state, isA<PluginSystemLoading>());
        expect(registry.hasActiveRegistration, isFalse);
        PluginSafeMode.active.value = true;
      } finally {
        decision.complete();
        await loaded;
      }
      expect(bloc.state, isA<PluginSystemLoaded>());
      expect(registry.hasActiveRegistration, isFalse);
      expect((await database.getInstalledPlugin(owner))!.enabled, isTrue);
      expect(
        await repository.getPermission(owner, pluginNewTabPagePermission),
        isTrue,
      );
      PluginSafeMode.resetForTesting();
      await send(bloc, LoadPlugins());
    },
    verify: (_) => expect(registry.activePluginId, owner),
  );

  blocTest<_TestPluginSystemBloc, PluginSystemState>(
    'הסרה והצמדה בחלון אחר מעדכנות גם את הרשימה של החלון הזה',
    build: () => _TestPluginSystemBloc(repository: repository),
    act: (bloc) async {
      await send(bloc, LoadPlugins());
      final otherWindow = PluginRegistryRepository(database: database);

      var reloaded = bloc.nextLoad = Completer<void>();
      await otherWindow.deletePlugin((await otherWindow.getPlugin(other))!);
      await reloaded.future;
      expect(
        [
          for (final p in (bloc.state as PluginSystemLoaded).plugins)
            p.pluginId,
        ],
        [owner],
      );

      reloaded = bloc.nextLoad = Completer<void>();
      await otherWindow.updateNavRailPinState(owner, true);
      await reloaded.future;
      expect(
        (bloc.state as PluginSystemLoaded).plugins.single.pinnedToNavRail,
        isTrue,
      );
    },
  );
}
