import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/services/plugin_file_origin_storage_migration.dart';
import 'package:path/path.dart' as p;

/// issue #6809: במעבר מ-`file://` ל-origin נפרד לכל תוסף, כל תוסף מקבל פעם
/// אחת עותק של המאגר המשותף, והמאגר המקורי אינו נמחק.
void main() {
  late Directory dir;
  late int captures;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('file_origin_migration_');
    captures = 0;
  });
  tearDown(() => dir.delete(recursive: true));

  PluginFileOriginStorageMigration migration([Map<String, String>? captured]) =>
      PluginFileOriginStorageMigration(
        directory: () async => dir.path,
        capture: (_) async {
          captures++;
          return captured;
        },
      );

  final old = DateTime(2020);
  const shared = {'luach-taharah:v1': 'DATA', 'otzaria_store_x': '{"a":1}'};

  test('העותק נלקח פעם אחת, נשמר, וכל תוסף מקבל את כולו', () async {
    final first = migration(shared);
    final script = await first.restoreScriptFor(
      'com.example.luach',
      installedAt: old,
    );
    expect(script, buildFileOriginRestoreScript(shared));
    expect(
      await first.restoreScriptFor('com.bookeditor.leaflets', installedAt: old),
      script,
    );
    expect(captures, 1);

    final saved = File(
      p.join(dir.path, PluginFileOriginStorageMigration.snapshotFileName),
    );
    expect(jsonDecode(await saved.readAsString()), shared);

    // הפעלה הבאה: מהקובץ, בלי ללכוד שוב (אף דף אינו כותב עוד ל-file://).
    final next = migration({'other': 'x'});
    expect(
      await next.restoreScriptFor('com.example.luach', installedAt: old),
      script,
    );
    expect(captures, 1);
  });

  test('אחרי סימון התוסף אינו מקבל שוב את העותק — גם בהפעלה הבאה', () async {
    final first = migration(shared);
    await first.markRestored('com.example.luach');
    expect(
      await first.restoreScriptFor('com.example.luach', installedAt: old),
      isNull,
    );
    expect(
      await first.restoreScriptFor('com.bookeditor.leaflets', installedAt: old),
      isNotNull,
    );

    final next = migration(shared);
    expect(
      await next.restoreScriptFor('com.example.luach', installedAt: old),
      isNull,
    );
    expect(
      await next.restoreScriptFor('com.bookeditor.leaflets', installedAt: old),
      isNotNull,
    );
  });

  test('כשל בלכידה אינו נשמר, וההפעלה הבאה מנסה שוב', () async {
    expect(await migration().restoreScriptFor('a', installedAt: old), isNull);
    expect(
      File(
        p.join(dir.path, PluginFileOriginStorageMigration.snapshotFileName),
      ).existsSync(),
      isFalse,
    );
    expect(
      await migration(shared).restoreScriptFor('a', installedAt: old),
      isNotNull,
    );
    expect(captures, 2);
  });

  test('תוסף שהותקן אחרי הלכידה אינו מקבל את העותק', () async {
    final m = migration(shared);
    expect(await m.restoreScriptFor('a', installedAt: old), isNotNull);
    final later = DateTime.now().add(const Duration(seconds: 1));
    expect(await m.restoreScriptFor('new', installedAt: later), isNull);
    expect(
      await migration().restoreScriptFor('new', installedAt: later),
      isNull,
    );
  });

  test('מאגר ריק — אין סקריפט', () async {
    expect(
      await migration(const {}).restoreScriptFor('a', installedAt: old),
      isNull,
    );
  });

  test('הסקריפט אינו דורס ערך קיים ורץ רק ב-origin של התוסף', () {
    final script = buildFileOriginRestoreScript({'k': "it's \"q\"\n</script>"});
    expect(script, contains("location.protocol !== 'otzaria-plugin:'"));
    expect(script, contains('localStorage.getItem(key) === null'));
    expect(script, contains(jsonEncode({'k': "it's \"q\"\n</script>"})));
    expect(
      script,
      contains('window.${PluginFileOriginStorageMigration.donePromise} ='),
    );
  });

  group('IndexedDB', () {
    const manifest = [
      {
        'name': 'leaflets',
        'version': 3,
        'stores': [
          {
            'name': 'projects',
            'keyPath': 'id',
            'autoIncrement': true,
            'indexes': <Object?>[],
            'chunks': 1,
          },
        ],
      },
    ];

    /// לכידה שכותבת עותק IndexedDB כמו captureFileOriginStorage.
    PluginFileOriginStorageMigration withIndexedDb(
      Map<String, String> local,
    ) => PluginFileOriginStorageMigration(
      directory: () async => dir.path,
      capture: (directory) async {
        captures++;
        final idb = p.join(
          directory,
          PluginFileOriginStorageMigration.indexedDbDirName,
        );
        await Directory(p.join(idb, '0', '0')).create(recursive: true);
        await File(p.join(idb, '0', '0', '0.json')).writeAsString('[[1,2]]');
        await File(
          p.join(
            idb,
            PluginFileOriginStorageMigration.indexedDbManifestFileName,
          ),
        ).writeAsString(jsonEncode(manifest));
        return local;
      },
    );

    test('המניפסט נכנס לסקריפט, גם כש-localStorage ריק', () async {
      final m = withIndexedDb(const {});
      final script = await m.restoreScriptFor('a', installedAt: old);
      expect(
        script,
        buildFileOriginRestoreScript(const {}, indexedDb: manifest),
      );
      expect(script, contains(jsonEncode(manifest)));
    });

    test('מקטע מוגש רק לתוסף שעדיין מקבל את העותק, ורק בנתיב תקין', () async {
      final m = withIndexedDb(shared);
      Future<String?> chunk(String id, String path, [DateTime? at]) async {
        final bytes = await m.indexedDbChunkFor(
          id,
          installedAt: at ?? old,
          path: path,
        );
        return bytes == null ? null : utf8.decode(bytes);
      }

      expect(await chunk('a', '0/0/0.json'), '[[1,2]]');
      expect(await chunk('a', '0/0/1.json'), isNull);
      for (final bad in ['../local_storage.json', '0/0/../../x.json', '0/0']) {
        expect(await chunk('a', bad), isNull, reason: bad);
      }
      final later = DateTime.now().add(const Duration(seconds: 1));
      expect(await chunk('new', '0/0/0.json', later), isNull);

      await m.markRestored('a');
      expect(await chunk('a', '0/0/0.json'), isNull);
      expect(await chunk('b', '0/0/0.json'), '[[1,2]]');
      expect(captures, 1);
    });

    test('הלכידה מושכת מקטעים עד done ומחליפה עותק קודם', () async {
      final target = Directory(
        p.join(dir.path, PluginFileOriginStorageMigration.indexedDbDirName),
      );
      await Directory(p.join(target.path, 'stale')).create(recursive: true);
      final afters = <Object?>[];
      await captureFileOriginIndexedDb(dir.path, (body, args) async {
        if (args.isEmpty) {
          return jsonEncode([
            {
              'name': 'db',
              'version': 2,
              'stores': [
                {'name': 's', 'keyPath': null, 'autoIncrement': false},
                {'name': 'empty', 'keyPath': null, 'autoIncrement': false},
              ],
            },
          ]);
        }
        expect(args['name'], 'db');
        expect(args['maxChars'], 10);
        if (args['store'] == 'empty') {
          return jsonEncode({'records': [], 'last': null, 'done': true});
        }
        afters.add(args['after']);
        final n = afters.length;
        return jsonEncode({
          'records': [
            [n, 'v$n'],
          ],
          'last': n,
          'done': n == 3,
        });
      }, chunkChars: 10);

      expect(afters, [null, '1', '2']);
      expect(
        target.listSync().map((e) => p.basename(e.path)),
        isNot(contains('stale')),
      );
      final written = jsonDecode(
        File(
          p.join(
            target.path,
            PluginFileOriginStorageMigration.indexedDbManifestFileName,
          ),
        ).readAsStringSync(),
      );
      expect(written[0]['stores'][0]['chunks'], 3);
      expect(written[0]['stores'][1]['chunks'], 0);
      expect(
        File(p.join(target.path, '0', '0', '2.json')).readAsStringSync(),
        '[[3,"v3"]]',
      );
    });
  });
}
