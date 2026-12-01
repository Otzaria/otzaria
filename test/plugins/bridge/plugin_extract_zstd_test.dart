import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_handler.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_fs_service.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _History extends Mock implements HistoryBloc {}

class _Tabs extends Mock implements TabsBloc {}

class _Navigation extends Mock implements NavigationBloc {}

class _Calendar extends Mock implements CalendarCubit {}

class _Workspace extends Mock implements WorkspaceBloc {}

class _Search extends Mock implements SearchRepository {}

class _Notes extends Mock implements PersonalNotesRepository {}

class _BookOpen extends Mock implements BookOpenCoordinator {}

class _Database extends Mock implements PluginSystemDatabase {}

class _Registry extends PluginRegistryRepository {
  _Registry() : super(database: _Database());
  bool granted = true;
  Completer<void>? checkingPermission;
  Completer<void>? resumePermission;
  final values = <String, String>{};

  @override
  Future<bool?> getPermission(String pluginId, String permission) async {
    checkingPermission?.complete();
    await resumePermission?.future;
    return granted;
  }

  @override
  Future<String?> getKV(String pluginId, String namespace, String key) async =>
      values['$namespace/$key'];

  @override
  Future<void> setKV(
    String pluginId,
    String namespace,
    String key,
    String valueJson,
  ) async {
    values['$namespace/$key'] = valueJson;
  }
}

class _RecordingFs extends PluginFsService {
  int calls = 0;
  Map<String, dynamic>? received;
  Completer<void>? entered;
  Completer<void>? resume;

  @override
  Future<Map<String, dynamic>> extractZstd(
    String srcPath,
    String destPath, {
    String? expectedSha256,
    bool deleteSource = false,
    bool overwrite = false,
    int? maxOutputBytes,
    void Function()? checkAccess,
    Future<void> Function(String path)? checkPath,
    Future<bool> Function(String path)? canDeleteSourceFrom,
  }) async {
    calls++;
    received = {
      'srcPath': srcPath,
      'destPath': destPath,
      'expectedSha256': expectedSha256,
      'deleteSource': deleteSource,
      'overwrite': overwrite,
      'maxOutputBytes': maxOutputBytes,
    };
    entered?.complete();
    await resume?.future;
    checkAccess?.call();
    await checkPath?.call(srcPath);
    await checkPath?.call(destPath);
    checkAccess?.call();
    return {
      'path': destPath,
      'size': 7,
      'sha256': 'a' * 64,
      'sourceDeleted': false,
    };
  }
}

InstalledPlugin _plugin({
  List<String> permissions = const ['fs.folder_access'],
}) => InstalledPlugin(
  pluginId: 'test.zstd',
  sourceType: 'packaged',
  name: 'Zstd test',
  version: '1.0.0',
  installPath: '/',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: true,
  manifest: PluginManifest(
    schemaVersion: 1,
    id: 'test.zstd',
    name: 'Zstd test',
    version: '1.0.0',
    description: '',
    author: '',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '0.9.99',
    sdkVersion: '1.x',
    permissions: permissions,
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: 'Zstd',
    toolTabOrder: 1,
    defaultPinned: true,
    publishedDataTypes: const [],
  ),
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  late Directory directory;
  late _Registry registry;
  late _RecordingFs fs;
  late PluginBridgeAdapter adapter;
  late InstalledPlugin plugin;

  PluginBridgeAdapter createAdapter(PluginFsService service) =>
      PluginBridgeAdapter(
        plugin,
        dependencies: PluginBridgeDependencies(
          historyBloc: _History(),
          tabsBloc: _Tabs(),
          navigationBloc: _Navigation(),
          calendarCubit: _Calendar(),
          workspaceBloc: _Workspace(),
          searchRepository: _Search(),
          personalNotesRepository: _Notes(),
          bookOpenCoordinator: _BookOpen(),
          themePayloadBuilder: () => <String, dynamic>{},
          showConfirmDialog: ({required title, required content}) async => true,
          showWarningDialog: ({
            required title,
            required content,
            required subtitle,
          }) async => true,
          pickFolder: ({title}) async => directory.path,
        ),
        pluginRepository: registry,
        fsService: service,
      );

  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('plugin-zstd-bridge-');
    directory = Directory(await directory.resolveSymbolicLinks());
    registry = _Registry();
    fs = _RecordingFs();
    plugin = _plugin();
    adapter = createAdapter(fs);
  });
  tearDown(() async {
    adapter.dispose();
    await directory.delete(recursive: true);
  });

  Map<String, dynamic> arguments() => {
    'srcPath': p.join(directory.path, 'database.zst'),
    'destPath': p.join(directory.path, 'database.db'),
  };

  test('extractZstd דורש הרשאת fs.folder_access', () {
    final handler = PluginBridgeHandler(
      plugin,
      adapter: adapter,
      registry: registry,
    );
    expect(
      handler.requiredPermissionForTesting('fs', 'extractZstd'),
      'fs.folder_access',
    );
    expect(PluginBridgeHandler.hasOwnTimeout('fs.extractZstd'), isTrue);
  });

  test('תיקייה מאושרת מעבירה את בקשת החילוץ ומחזירה מטא־נתוני פלט', () async {
    await adapter.execute('ui', 'pickFolder', {});
    final args = arguments();
    final result = await adapter.execute('fs', 'extractZstd', args);
    expect(result, {
      'path': args['destPath'],
      'size': 7,
      'sha256': 'a' * 64,
      'sourceDeleted': false,
    });
    expect(fs.calls, 1);
    expect(fs.received?['srcPath'], args['srcPath']);
    expect(fs.received?['overwrite'], isFalse);
    expect(fs.received?['deleteSource'], isFalse);
  });

  test('כל אפשרויות החילוץ עוברות לשירות בלי הרשאת רשת', () async {
    await adapter.execute('ui', 'pickFolder', {});
    final args = {
      ...arguments(),
      'expectedSha256': 'A' * 64,
      'maxOutputBytes': 1024,
      'deleteSource': true,
      'overwrite': true,
    };
    final handler = PluginBridgeHandler(
      plugin,
      adapter: adapter,
      registry: registry,
    );
    final response = await handler.handleRpcForTesting([
      {'method': 'fs.extractZstd', 'payload': args},
    ]) as Map;
    expect(response['success'], isTrue);
    expect(response['data']['path'], args['destPath']);
    expect(fs.received, args);
    expect(plugin.manifest.networkEnabled, isFalse);
  });

  Matcher code(String value) =>
      throwsA(predicate((Object? e) => e.toString().contains(value)));

  test('הרשאה לבדה אינה מאשרת נתיבים ללא בחירת תיקייה', () async {
    await expectLater(
      adapter.execute('fs', 'extractZstd', arguments()),
      code('error.forbidden'),
    );
    expect(fs.calls, 0);
  });

  for (final key in ['srcPath', 'destPath']) {
    test('$key מחוץ לתיקייה או בשורשה נדחה לפני הפענוח', () async {
      await adapter.execute('ui', 'pickFolder', {});
      for (final path in [
        p.join(directory.parent.path, 'outside.db'),
        directory.path,
      ]) {
        await expectLater(
          adapter.execute('fs', 'extractZstd', {...arguments(), key: path}),
          code('error.forbidden'),
        );
      }
      expect(fs.calls, 0);
    });
  }

  test('חילוץ שומר קישור שנמצא מחוץ לתיקייה המאושרת', () async {
    final outside = await directory.parent.createTemp('plugin-zstd-outside-');
    addTearDown(() => outside.delete(recursive: true));
    final args = arguments();
    final source = await File(args['srcPath'] as String)
        .writeAsString('archive');
    final alias = await Link(p.join(outside.path, 'source.zst'))
        .create(source.path);
    adapter.dispose();
    adapter = createAdapter(
      PluginFsService(
        zstdExtractor:
            (source, output, {required maxOutputBytes, isCancelled}) async {
              await File(output).writeAsString('output');
              return FileExtractionResult(bytesWritten: 6, sha256: 'a' * 64);
            },
      ),
    );
    await adapter.execute('ui', 'pickFolder', {});
    final result = await adapter.execute('fs', 'extractZstd', {
      ...args,
      'srcPath': alias.path,
      'deleteSource': true,
    }) as Map;
    expect(result['sourceDeleted'], isFalse);
    expect(await alias.exists(), isTrue);
    expect(await source.readAsString(), 'archive');
    expect(await File(args['destPath'] as String).readAsString(), 'output');
  }, skip: Platform.isWindows);

  test('פרמטרים לא תקינים נדחים לפני קריאת השירות', () async {
    await adapter.execute('ui', 'pickFolder', {});
    final invalid = <Map<String, dynamic>>[
      {'srcPath': 1},
      {'destPath': ''},
      {'srcPath': 'bad\x00path'},
      if (Platform.isWindows) ...[
        {'srcPath': 'C:drive-relative.zst'},
        {'destPath': p.join(directory.path, 'database.db:stream')},
      ],
      {'expectedSha256': 42},
      {'expectedSha256': 'bad'},
      {'overwrite': 'true'},
      {'deleteSource': 1},
      {'maxOutputBytes': 1.5},
      {'maxOutputBytes': 0},
      {'maxOutputBytes': -1},
      {'maxOutputBytes': PluginFsService.maxZstdOutputBytes + 1},
    ];
    for (final args in invalid) {
      await expectLater(
        adapter.execute('fs', 'extractZstd', {...arguments(), ...args}),
        code('error.invalid_params'),
      );
    }
    expect(fs.calls, 0);
  });

  for (final missingManifest in [false, true]) {
    test('הגשר אוכף הרשאה: חסרה במניפסט=$missingManifest', () async {
      await adapter.execute('ui', 'pickFolder', {});
      if (!missingManifest) registry.granted = false;
      final handler = PluginBridgeHandler(
        missingManifest ? _plugin(permissions: const []) : plugin,
        adapter: adapter,
        registry: registry,
      );
      final result = await handler.handleRpcForTesting([
        {'method': 'fs.extractZstd', 'payload': arguments()},
      ]) as Map;
      expect(result['success'], isFalse);
      expect(result['error']['code'], 'permission_denied');
      expect(fs.calls, 0);
    });
  }

  test('בקשת חילוץ ממתינה להרשאה רק בדור שממנו הגיעה', () async {
    await adapter.execute('ui', 'pickFolder', {});
    registry.checkingPermission = Completer<void>();
    registry.resumePermission = Completer<void>();
    final handler = PluginBridgeHandler(
      plugin,
      adapter: adapter,
      registry: registry,
    );
    final pending = handler.handleRpcForTesting([
      {'method': 'fs.extractZstd', 'payload': arguments()},
    ]);
    await registry.checkingPermission!.future;
    adapter.releaseRuntime();
    registry.resumePermission!.complete();
    final response = await pending as Map;
    expect(response['success'], isFalse);
    expect(response['error']['code'], 'error.unavailable');
    expect(fs.calls, 0);
  });

  for (final action in ['reload', 'dispose', 'revoke']) {
    test('$action מבטל בקשת חילוץ פעילה בדור הישן', () async {
      await adapter.execute('ui', 'pickFolder', {});
      fs.entered = Completer<void>();
      fs.resume = Completer<void>();
      final pending = adapter.execute('fs', 'extractZstd', arguments());
      final failed = expectLater(pending, code('error.unavailable'));
      await fs.entered!.future;
      switch (action) {
        case 'reload':
          adapter.releaseRuntime();
        case 'dispose':
          adapter.dispose();
        case 'revoke':
          PluginRegistryRepository.revokePendingFileAccess(plugin.pluginId);
      }
      fs.resume!.complete();
      await failed;
      expect(fs.calls, 1);
    });
  }
}
