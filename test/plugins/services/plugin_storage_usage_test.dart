import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_storage_usage.dart';
import 'package:path/path.dart' as p;

class _Repository extends Fake implements PluginRegistryRepository {
  _Repository(this.plugins, this.kvBytes);

  final List<InstalledPlugin> plugins;
  final Map<String, int> kvBytes;
  var reads = 0;

  @override
  Future<List<InstalledPlugin>> getAllPlugins() async {
    reads++;
    return plugins;
  }

  @override
  Future<Map<String, int>> getKVBytesByPlugin() async => kvBytes;
}

InstalledPlugin _plugin(
  String id,
  String installPath, {
  String sourceType = 'packaged',
}) => InstalledPlugin(
  pluginId: id,
  name: id,
  version: '1.0.0',
  installPath: installPath,
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  sourceType: sourceType,
  devRootPath: installPath,
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': id,
    'name': id,
    'version': '1.0.0',
    'entrypoint': 'index.html',
    'permissions': const <String>[],
  }),
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('plugin_storage_usage_');
    AppPaths.debugOverrideDataRootPath(root.path);
  });

  tearDown(() {
    AppPaths.debugOverrideDataRootPath(null);
    root.deleteSync(recursive: true);
  });

  void write(String path, int bytes) => File(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(List.filled(bytes, 0));

  group('directoryBytes', () {
    test('מסכם תיקיות מקוננות; תיקייה חסרה היא 0', () {
      write(p.join(root.path, 'a', 'one.bin'), 100);
      write(p.join(root.path, 'a', 'b', 'c', 'two.bin'), 23);
      expect(directoryBytes(p.join(root.path, 'a')), 123);
      expect(directoryBytes(p.join(root.path, 'missing')), 0);
    });

    test(
      'קישור אינו נספר ואין מעבר דרכו',
      () {
        write(p.join(root.path, 'outside', 'big.bin'), 5000);
        write(p.join(root.path, 'a', 'one.bin'), 10);
        Link(
          p.join(root.path, 'a', 'link'),
        ).createSync(p.join(root.path, 'outside'));
        expect(directoryBytes(p.join(root.path, 'a')), 10);
      },
      // ב-Windows יצירת קישור דורשת הרשאת מנהל.
      skip: Platform.isWindows ? 'דורש הרשאת מנהל' : false,
    );
  });

  test('מחזיר לכל תוסף חבילה, נתונים ואחסון, בלי נתיבים', () async {
    final package = p.join(root.path, 'installed', 'org.a');
    final dev = p.join(root.path, 'dev');
    write(p.join(package, 'index.html'), 40);
    write(p.join(dev, 'node_modules', 'x.js'), 999);
    write(
      p.join(await AppPaths.getPluginDataPath('org.a'), 'files', 'x.bin'),
      7,
    );

    final result = await PluginStorageUsage().read(
      _Repository(
        [
          _plugin('org.a', package),
          _plugin('org.dev', dev, sourceType: 'development'),
        ],
        {'org.a': 12},
      ),
    );

    expect(result, {
      'plugins': [
        {
          'pluginId': 'org.a',
          'packageBytes': 40,
          'dataBytes': 7,
          'storageBytes': 12,
        },
        {
          'pluginId': 'org.dev',
          'packageBytes': null,
          'dataBytes': 0,
          'storageBytes': 0,
        },
      ],
    });
  });

  test('בקשות במקביל חולקות סריקה, ובקשה מאוחרת סורקת מחדש', () async {
    final repository = _Repository(const [], const {});
    final usage = PluginStorageUsage();
    await Future.wait([usage.read(repository), usage.read(repository)]);
    expect(repository.reads, 1);
    await usage.read(repository);
    expect(repository.reads, 2);
  });
}
