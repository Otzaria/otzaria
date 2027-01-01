import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_unsaved_changes_registry.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/plugins/utils/plugin_safe_mode.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tools/open_tool_tab.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// #7883 סעיף 2: ברגע הביצוע, מופע עם שינויים שלא נשמרו שלא הוצג באזהרה
/// עוצר את ההשבתה, את ההסרה ואת הניתוק.
class _TestPluginSystemBloc extends PluginSystemBloc {
  _TestPluginSystemBloc({required super.repository});

  final done = StreamController<PluginSystemEvent>.broadcast();

  @override
  void onDone(
    PluginSystemEvent event, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    super.onDone(event, error, stackTrace);
    done.add(event);
  }
}

const _id = 'test.unsaved.plugin';

InstalledPlugin _plugin() => InstalledPlugin(
  pluginId: _id,
  name: 'תוסף עריכה',
  version: '1.0.0',
  installPath: '/plugins/$_id',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': _id,
    'name': 'תוסף עריכה',
    'version': '1.0.0',
    'entrypoint': 'index.html',
  }),
  installedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PluginSystemDatabase.instance;
  final unsaved = PluginUnsavedChangesRegistry.instance;
  const seen = (pluginId: _id, instanceId: 'window-a');
  const later = (pluginId: _id, instanceId: 'window-b');
  late Directory tempDir;
  late PluginRegistryRepository repository;
  late _TestPluginSystemBloc bloc;

  setUp(() async {
    PluginSafeMode.resetForTesting();
    tempDir = await Directory.systemTemp.createTemp('plugin_unsaved_7883_');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    database.resetForTests();
    repository = PluginRegistryRepository(database: database);
    await repository.savePluginWithPermissions(_plugin(), const {});
    bloc = _TestPluginSystemBloc(repository: repository);
  });

  tearDown(() async {
    unsaved.removeInstance(seen);
    unsaved.removeInstance(later);
    await bloc.close();
    await bloc.done.close();
    PluginSafeMode.resetForTesting();
    await database.close();
    database.resetForTests();
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  Future<void> send(PluginSystemEvent event) async {
    final finished = bloc.done.stream.firstWhere((e) => identical(e, event));
    bloc.add(event);
    await finished;
  }

  Future<bool?> savedEnabled() async =>
      (await repository.getPlugin(_id))?.savedEnabled;

  test(
    '#10 #19 #20: השבתה נעצרת כשבחלון אחר נוסף שינוי שלא הוצג באזהרה',
    () async {
      unsaved.set(seen, hasChanges: true);
      unsaved.set(later, hasChanges: true, message: 'טיוטה חדשה');
      await send(DisablePluginRequested(_id, acceptedUnsaved: {seen}));
      expect(await savedEnabled(), isTrue);
    },
  );

  test('#16: השבתה נשמרת רק אחרי שכל מופע לא-שמור אושר', () async {
    unsaved.set(seen, hasChanges: true);
    unsaved.set(later, hasChanges: true);
    await send(DisablePluginRequested(_id, acceptedUnsaved: {seen, later}));
    expect(await savedEnabled(), isFalse);
  });

  test(
    '#15: אין מאגר אישורים — אישור שניתן קודם אינו חל על פעולה אחרת',
    () async {
      unsaved.set(seen, hasChanges: true);
      await send(DisablePluginRequested(_id, acceptedUnsaved: {seen}));
      expect(await savedEnabled(), isFalse);
      await send(EnablePluginRequested(_id));
      expect(await savedEnabled(), isTrue);
      // האישור חי רק באירוע שנשא אותו.
      await send(const DisablePluginRequested(_id));
      expect(await savedEnabled(), isTrue);
    },
  );

  test('בלי שינויים שלא נשמרו ההשבתה עובדת כמו קודם', () async {
    await send(const DisablePluginRequested(_id));
    expect(await savedEnabled(), isFalse);
  });

  test('#4: הסרה נעצרת כשנוסף שינוי שלא הוצג באזהרה', () async {
    unsaved.set(later, hasChanges: true);
    await send(UninstallPluginsRequested([_plugin()]));
    expect(await repository.getPlugin(_id), isNotNull);
  });

  test('#4: ניתוק תוסף פיתוח נעצר כשנוסף שינוי שלא הוצג באזהרה', () async {
    unsaved.set(later, hasChanges: true);
    await send(const DetachDevelopmentPluginRequested(_id));
    expect(await repository.getPlugin(_id), isNotNull);
  });

  test(
    '#9: השבתה שנשמרה סוגרת, ושחזור מגיבוי (מושבת, התקנה חדשה) אינו סוגר',
    () async {
      Future<PluginSystemLoaded> loaded() async =>
          PluginSystemLoaded([(await repository.getPlugin(_id))!]);
      final before = await loaded();
      await send(const DisablePluginRequested(_id));
      expect(newlyDisabledPluginIds(before, await loaded()), {_id});
      await send(EnablePluginRequested(_id));
      final enabled = await loaded();
      // כמו BackupService._restorePlugins: enabled=0 וזמן עדכון חדש.
      await database.insertOrUpdatePlugin(
        _plugin().copyWith(enabled: false, updatedAt: DateTime.utc(2027)),
      );
      expect(newlyDisabledPluginIds(enabled, await loaded()), isEmpty);
    },
  );

  test('מצב בטוח: ההשבתה רק שומרת את הבחירה', () async {
    PluginSafeMode.active.value = true;
    unsaved.set(later, hasChanges: true);
    await send(const DisablePluginRequested(_id));
    expect(await savedEnabled(), isFalse);
  });
}
