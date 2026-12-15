import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// מסד התוספים נפגם כשכונן הנתונים נעלם מתחת לתוכנה (#7338): הקריאה נכשלה
/// ב-SqliteException(11) והמשתמש ראה 0 תוספים.
void main() {
  late Directory tempDir;
  final db = PluginSystemDatabase.instance;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('plugin_db_corrupt_');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    db.resetForTests();
  });

  tearDown(() async {
    db.resetForTests();
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  /// תיקיית גרסה פעילה כמו ש-finalizeInstall יוצר: installed/<id>/.release-*.
  Future<String> release(
    String id, {
    String version = '1.0.0',
    bool withEntrypoint = true,
    bool withManifest = true,
  }) async {
    final installed = await AppPaths.getInstalledPluginsPath();
    final dir = Directory(p.join(installed, id, '.release-$version'));
    await dir.create(recursive: true);
    if (withManifest) {
      await File(p.join(dir.path, 'manifest.json')).writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'id': id,
          'name': 'name-$id',
          'version': version,
          'entrypoint': 'index.html',
          'permissions': [pluginNetworkAccessPermission],
        }),
      );
    }
    if (withEntrypoint) {
      await File(p.join(dir.path, 'index.html')).writeAsString('<html>');
    }
    return dir.path;
  }

  Future<void> install(String id, {bool hiddenFromTools = false}) async {
    final path = await release(id);
    final manifest = PluginManifest.fromJson(
      jsonDecode(await File(p.join(path, 'manifest.json')).readAsString())
          as Map<String, dynamic>,
    );
    await db.insertOrUpdatePlugin(
      InstalledPlugin(
        pluginId: id,
        name: manifest.name,
        version: manifest.version,
        installPath: path,
        entrypointPath: manifest.entrypoint,
        enabled: true,
        pinned: true,
        showInTools: !hiddenFromTools,
        manifest: manifest,
        installedAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        windowsStorageOrigin: PluginWindowsStorageOrigin.isolated,
      ),
    );
    await db.setPermission(id, pluginNetworkAccessPermission, true);
  }

  /// סוגר את המסד (כמו יציאה מהתוכנה) ומחזיר את נתיבו.
  Future<String> closeDb() async {
    await db.getAllInstalledPlugins();
    db.resetForTests();
    return AppPaths.resolvePluginsDbPath();
  }

  Future<List<String>> corruptCopies() async => [
    for (final entity in Directory(
      p.dirname(await AppPaths.resolvePluginsDbPath()),
    ).listSync())
      if (RegExp(r'\.corrupt-\d+$').hasMatch(entity.path))
        p.basename(entity.path),
  ];

  String errorsTxt() {
    final file = File(p.join(tempDir.path, 'logs', 'errors.txt'));
    return file.existsSync() ? file.readAsStringSync() : '';
  }

  test('דפי טבלה פגומים (SQLITE_CORRUPT, כמו בדוח) — התוספים משוחזרים מהדיסק '
      'והקובץ הפגום נשמר בצד', () async {
    await install('alpha');
    await install('beta', hiddenFromTools: true);
    final dbPath = await closeDb();
    final raw = sqlite3.open(dbPath);
    final pageSize = raw.select('PRAGMA page_size').single.values.single as int;
    final roots = [
      for (final row in raw.select(
        "SELECT rootpage FROM sqlite_master WHERE name IN "
        "('plugin_installation', 'plugin_permission_grant')",
      ))
        row['rootpage'] as int,
    ];
    raw.close();
    // הפתיחה והסכמה תקינות; רק דפי הטבלאות שהשאילתה קוראת נדרסים.
    final bytes = File(dbPath).readAsBytesSync();
    for (final root in roots) {
      bytes.fillRange((root - 1) * pageSize, root * pageSize, 0xA5);
    }
    File(dbPath).writeAsBytesSync(bytes);

    final plugins = await db.getAllInstalledPlugins();

    expect(plugins.map((p) => p.pluginId).toList()..sort(), ['alpha', 'beta']);
    final alpha = plugins.singleWhere((p) => p.pluginId == 'alpha');
    expect(alpha.enabled, isTrue);
    expect(alpha.version, '1.0.0');
    expect(File(p.join(alpha.installPath, 'index.html')).existsSync(), isTrue);
    // ההרשאות אינן מומצאות: המשתמש מאשר אותן מחדש.
    expect(alpha.networkAccessGranted, isFalse);
    expect(
      await db.getPermission('alpha', pluginNetworkAccessPermission),
      null,
    );
    expect(await corruptCopies(), hasLength(1));
    expect(errorsTxt(), contains('מסד התוספים'));
    expect(errorsTxt(), contains('11'));
  });

  test(
    'רק טבלת ההרשאות פגומה — ההסתרה ומקור האחסון נשמרים, ההרשאות לא',
    () async {
      await install('alpha');
      await install('beta', hiddenFromTools: true);
      final dbPath = await closeDb();
      final raw = sqlite3.open(dbPath);
      final pageSize =
          raw.select('PRAGMA page_size').single.values.single as int;
      final root =
          raw
                  .select(
                    "SELECT rootpage FROM sqlite_master "
                    "WHERE name = 'plugin_permission_grant'",
                  )
                  .single['rootpage']
              as int;
      raw.close();
      final bytes = File(dbPath).readAsBytesSync()
        ..fillRange((root - 1) * pageSize, root * pageSize, 0xA5);
      File(dbPath).writeAsBytesSync(bytes);

      final plugins = await db.getAllInstalledPlugins();

      final beta = plugins.singleWhere((p) => p.pluginId == 'beta');
      expect(beta.showInTools, isFalse);
      expect(beta.windowsStorageOrigin, PluginWindowsStorageOrigin.isolated);
      expect(beta.installedAt, DateTime.utc(2026));
      expect(beta.networkAccessGranted, isFalse);
    },
  );

  test('כותרת שאינה מסד (SQLITE_NOTADB) — נפתח מסד חדש עם התוספים', () async {
    await install('alpha');
    final dbPath = await closeDb();
    File(dbPath).writeAsStringSync('x' * 8192);

    final plugins = await db.getAllInstalledPlugins();

    expect(plugins.map((p) => p.pluginId), ['alpha']);
    expect(await corruptCopies(), hasLength(1));
  });

  test('קובץ קטוע — התוספים משוחזרים', () async {
    await install('alpha');
    await install('beta');
    final dbPath = await closeDb();
    final file = File(dbPath);
    final raf = file.openSync(mode: FileMode.append)..truncateSync(4096);
    raf.closeSync();

    final plugins = await db.getAllInstalledPlugins();

    expect(plugins.map((p) => p.pluginId).toList()..sort(), ['alpha', 'beta']);
  });

  test('תיקיית גרסה חלקית מדולגת ונרשמת, בלי קריסה', () async {
    await install('alpha');
    await release('broken', withEntrypoint: false);
    await release('nomanifest', withManifest: false);
    final dbPath = await closeDb();
    File(dbPath).writeAsStringSync('x' * 8192);

    final plugins = await db.getAllInstalledPlugins();

    expect(plugins.map((p) => p.pluginId), ['alpha']);
    final log = errorsTxt();
    expect(log, contains('broken'));
    expect(log, contains('nomanifest'));
    final recovery = db.takeCorruptionRecovery();
    expect(recovery?.recovered, ['alpha']);
    expect(recovery?.skipped.keys, containsAll(['broken', 'nomanifest']));
    expect(db.takeCorruptionRecovery(), isNull);
  });

  test('הפעלה שנייה אחרי השחזור נקייה', () async {
    await install('alpha');
    final dbPath = await closeDb();
    File(dbPath).writeAsStringSync('x' * 8192);
    await db.getAllInstalledPlugins();
    db.takeCorruptionRecovery();
    await closeDb();

    final plugins = await db.getAllInstalledPlugins();

    expect(plugins.map((p) => p.pluginId), ['alpha']);
    expect(await corruptCopies(), hasLength(1));
    expect(db.takeCorruptionRecovery(), isNull);
  });

  test('קריאה פגומה כשהקובץ תקין (כרטיס שחזר) אינה נחשבת פגם בקובץ', () async {
    await install('alpha');
    final dbPath = await closeDb();
    expect(PluginSystemDatabase.isCorruptOnDisk(dbPath), isFalse);

    File(dbPath).writeAsStringSync('x' * 8192);
    expect(PluginSystemDatabase.isCorruptOnDisk(dbPath), isTrue);
  });

  test('אף תוסף אינו קריא מהכונן — המסד לא מוחלף ברשימה ריקה', () async {
    await install('alpha');
    final dbPath = await closeDb();
    final installed = await AppPaths.getInstalledPluginsPath();
    await Directory(p.join(installed, 'alpha')).delete(recursive: true);
    await release('alpha', withEntrypoint: false);
    File(dbPath).writeAsStringSync('x' * 8192);

    await expectLater(db.getAllInstalledPlugins(), throwsA(anything));

    expect(File(dbPath).readAsStringSync(), 'x' * 8192);
    expect(await corruptCopies(), isEmpty);
    expect(errorsTxt(), contains('Rebuild failed'));
  });
}
