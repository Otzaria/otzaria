import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

import '../../test_helpers/memory_cache_provider.dart';

InstalledPlugin _plugin(String id) => InstalledPlugin(
  pluginId: id,
  name: id,
  version: '1.0.0',
  installPath: '/plugins/$id',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: true,
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': id,
    'name': id,
    'version': '1.0.0',
    'entrypoint': 'index.html',
  }),
  installedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  final db = PluginSystemDatabase.instance;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('plugin_db_read_failure_');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    db.resetForTests();
    await db.insertOrUpdatePlugin(_plugin('a'));
    await db.insertOrUpdatePlugin(_plugin('b'));
  });

  tearDown(() async {
    await db.close();
    await ErrorLogFile.flushPending();
    db.resetForTests();
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  Future<File> dbFile() async => File(await AppPaths.resolvePluginsDbPath());

  /// פוגם בעמוד השורש של טבלת התוספים בלבד, כמו בדוח של #7338: הפתיחה
  /// מצליחה והשאילתה על plugin_installation נכשלת ב-malformed (11).
  /// מחזיר את התוכן המקורי לשחזור ("הכרטיס הוחזר").
  Future<List<int>> corruptPluginTable(File file) async {
    db.resetForTests();
    final raw = sqlite3.open(file.path);
    final int pageSize;
    final int rootPage;
    try {
      pageSize = raw.select('PRAGMA page_size').single.values.first! as int;
      rootPage =
          raw
                  .select(
                    "SELECT rootpage FROM sqlite_master "
                    "WHERE name = 'plugin_installation'",
                  )
                  .single
                  .values
                  .first!
              as int;
    } finally {
      raw.close();
    }
    final original = file.readAsBytesSync();
    final corrupt = List<int>.of(original)
      ..fillRange((rootPage - 1) * pageSize, rootPage * pageSize, 0x5A);
    file.writeAsBytesSync(corrupt, flush: true);
    return original;
  }

  File errorsFile() =>
      File(p.join(tempDir.path, 'logs', ErrorLogFile.fileName));

  Future<String> errorsText() async {
    await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));
    final file = errorsFile();
    return file.existsSync() ? file.readAsStringSync() : '';
  }

  test(
    'כשל קריאה זורק, נרשם ל-errors.txt פעם אחת לכל קוד, והקובץ נשאר במקומו',
    () async {
      final file = await dbFile();
      final original = await corruptPluginTable(file);

      await expectLater(
        db.getAllInstalledPlugins(),
        throwsA(isA<SqliteException>()),
      );
      await expectLater(
        db.getAllInstalledPlugins(),
        throwsA(isA<SqliteException>()),
      );

      final log = await errorsText();
      expect(
        RegExp('Plugin database read failed').allMatches(log),
        hasLength(1),
      );
      expect(
        log,
        contains('Database: ${p.relative(file.path, from: tempDir.path)}'),
      );
      expect(file.existsSync(), isTrue);
      expect(
        Directory(p.dirname(file.path))
            .listSync()
            .map((e) => p.basename(e.path))
            .where((name) => name.contains('corrupt')),
        isEmpty,
      );

      // הכונן חזר: הקריאה הבאה רואה שוב את התוספים, בלי הפעלה מחדש.
      file.writeAsBytesSync(original, flush: true);
      expect(await db.getAllInstalledPlugins(), hasLength(2));
    },
  );

  test(
    'אחרי כשל קריאה החיבור הראשי נזרק והניסיון הבא פותח חיבור חדש',
    () async {
      final file = await dbFile();
      final original = await corruptPluginTable(file);

      await expectLater(
        db.getAllInstalledPlugins(),
        throwsA(
          isA<SqliteException>().having((e) => e.resultCode, 'resultCode', 11),
        ),
      );
      // ב-Windows ידית לקובץ בכונן שנותק נשארת פסולה גם אחרי שהכונן חוזר.
      expect(db.openDatabase, isNull);

      file.writeAsBytesSync(original, flush: true);
      expect(await db.getAllInstalledPlugins(), hasLength(2));
      expect(db.openDatabase, isNotNull);
    },
  );

  test('ניסיון חוזר מחכה למסד המקורי גם כשהכונן נעלם', () async {
    final seed = await dbFile();
    await db.close();
    final volume = await Directory(p.join(tempDir.path, 'volume')).create();
    final path = p.join(volume.path, 'plugins_host.db');
    final database = await seed.rename(path);
    final contents = await database.readAsBytes();
    await Settings.setValue(SettingsRepository.keyDatabasesPath, volume.path);
    await database.writeAsString('not a database', flush: true);

    await expectLater(
      db.getAllInstalledPlugins(),
      throwsA(isA<SqliteException>()),
    );
    await database.delete();

    // תיקייה לא זמינה, ואחר כך תיקייה זמינה שהמסד טרם חזר אליה.
    await volume.delete();
    final obstruction = await File(volume.path).writeAsString('disconnected');
    await expectLater(
      db.getAllInstalledPlugins(),
      throwsA(isA<SqliteException>()),
    );
    expect(await seed.exists(), isFalse);
    await obstruction.delete();
    await volume.create();
    await expectLater(
      db.getAllInstalledPlugins(),
      throwsA(isA<SqliteException>()),
    );
    expect(await database.exists(), isFalse);

    await database.create();
    await expectLater(
      db.getAllInstalledPlugins(),
      throwsA(isA<SqliteException>()),
    );
    expect(await database.length(), 0);

    await database.writeAsBytes(contents, flush: true);
    expect(
      (await db.getAllInstalledPlugins()).map((plugin) => plugin.pluginId),
      unorderedEquals(['a', 'b']),
    );

    await db.lockForStorageMove('move');
    try {
      final moved = await volume.rename(p.join(tempDir.path, 'moved'));
      await Settings.setValue(SettingsRepository.keyDatabasesPath, moved.path);
    } finally {
      db.releaseStorageMove('move');
    }
    expect(await db.getAllInstalledPlugins(), hasLength(2));
    expect(await volume.exists(), isFalse);
  });
}
