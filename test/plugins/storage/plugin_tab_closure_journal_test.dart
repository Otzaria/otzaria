import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// #7883 (close7883e): יומן הסגירות נכתב באותה טרנזקציה של ההחלטה עצמה. כשל
/// ברישום מבטל גם את ההחלטה, ולכן לא נשאר תוסף מושבת שהכרטיסיות שלו לא נסגרו.
InstalledPlugin _plugin(String id, {bool development = false}) {
  final manifest = PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': id,
    'name': 'name-$id',
    'version': '1.0.0',
    'entrypoint': 'index.html',
    'permissions': <String>[],
  });
  return InstalledPlugin(
    pluginId: id,
    name: manifest.name,
    version: manifest.version,
    installPath: '/plugins/$id',
    entrypointPath: manifest.entrypoint,
    enabled: true,
    pinned: true,
    manifest: manifest,
    installedAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    sourceType: development ? 'development' : 'packaged',
    devRootPath: development ? '/dev/$id' : null,
  );
}

void main() {
  late Directory tempDir;
  late String dbPath;
  final db = PluginSystemDatabase.instance;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('plugin_tab_closure_');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    db.resetForTests();
    dbPath = await AppPaths.resolvePluginsDbPath();
    await db.insertOrUpdatePlugin(_plugin('p1'));
    await db.insertOrUpdatePlugin(_plugin('p2'));
  });

  tearDown(() async {
    db.resetForTests();
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  /// כל רישום ביומן נכשל מעכשיו, כמו מסד שלא ניתן לכתוב בו באמצע.
  void failJournalInserts() {
    final raw = sqlite3.open(dbPath);
    try {
      raw.execute(
        'CREATE TRIGGER fail_closure BEFORE INSERT ON plugin_tab_closure '
        "BEGIN SELECT RAISE(ABORT, 'journal unavailable'); END",
      );
    } finally {
      raw.close();
    }
  }

  List<(String, String)> journal() => [
    for (final e in db.readTabClosuresSync()) (e.pluginId, e.kind.name),
  ];

  test('השבתה והפעלה נרשמות ביומן עם seq עולה', () async {
    expect(
      await db.updatePluginEnabled('p1', false, recordTabClosure: true),
      isTrue,
    );
    expect(
      await db.updatePluginEnabled('p1', true, recordTabClosure: true),
      isTrue,
    );
    expect(journal(), [('p1', 'disable'), ('p1', 'enable')]);
    final seqs = db.readTabClosuresSync().map((e) => e.seq).toList();
    expect(seqs.first, lessThan(seqs.last));
  });

  test('כשל ביומן מבטל את ההשבתה', () async {
    failJournalInserts();
    await expectLater(
      db.updatePluginEnabled('p1', false, recordTabClosure: true),
      throwsA(isA<SqliteException>()),
    );
    expect((await db.getInstalledPlugin('p1'))!.savedEnabled, isTrue);
    expect(journal(), isEmpty);
  });

  test('תוסף שאינו קיים: לא נרשם דבר', () async {
    expect(
      await db.updatePluginEnabled('missing', false, recordTabClosure: true),
      isFalse,
    );
    expect(journal(), isEmpty);
  });

  test('בלי בקשה לרישום (שחזור, מצב בטוח בלי החלטה) היומן לא משתנה', () async {
    await db.updatePluginEnabled('p1', false);
    expect(journal(), isEmpty);
  });

  test('הסרה מאושרת נרשמת באותה טרנזקציה; כשל ברישום משאיר את התוסף', () async {
    final approved = (await db.getInstalledPlugin('p1'))!;
    expect(await db.removePluginIfApproved(approved), isTrue);
    expect(journal(), [('p1', 'remove')]);

    failJournalInserts();
    final second = (await db.getInstalledPlugin('p2'))!;
    await expectLater(
      db.removePluginIfApproved(second),
      throwsA(isA<SqliteException>()),
    );
    expect(await db.getInstalledPlugin('p2'), isNotNull);
  });

  test('הסרה שכבר אינה מאושרת אינה נרשמת', () async {
    final approved = (await db.getInstalledPlugin('p1'))!;
    await db.updatePluginEnabled('p1', false);
    expect(await db.removePluginIfApproved(approved), isFalse);
    expect(journal(), isEmpty);
  });

  test('ניתוק תוסף פיתוח נרשם באותה טרנזקציה', () async {
    await db.insertOrUpdatePlugin(_plugin('dev', development: true));
    await db.deletePlugin('dev', recordTabClosure: true);
    expect(journal(), [('dev', 'remove')]);
    expect(await db.getInstalledPlugin('dev'), isNull);
  });

  test('היומן נחתך לרשומות האחרונות, וה-seq ממשיך לעלות', () async {
    for (var i = 0; i < PluginSystemDatabase.maxTabClosures + 3; i++) {
      await db.updatePluginEnabled('p1', i.isOdd, recordTabClosure: true);
    }
    final entries = db.readTabClosuresSync();
    expect(entries, hasLength(PluginSystemDatabase.maxTabClosures));
    expect(entries.last.seq, PluginSystemDatabase.maxTabClosures + 3);
  });
}
