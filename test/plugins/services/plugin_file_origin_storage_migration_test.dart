import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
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

  const shared = {'luach-taharah:v1': 'DATA', 'otzaria_store_x': '{"a":1}'};

  test('העותק נלקח פעם אחת, נשמר, וכל תוסף מקבל את כולו', () async {
    final first = migration(shared);
    final script = await first.restoreScriptFor('com.example.luach');
    expect(script, buildFileOriginRestoreScript(shared));
    expect(await first.restoreScriptFor('com.bookeditor.leaflets'), script);
    expect(captures, 1);

    final saved = File(
      p.join(dir.path, PluginFileOriginStorageMigration.snapshotFileName),
    );
    expect(jsonDecode(await saved.readAsString()), shared);

    // הפעלה הבאה: מהקובץ, בלי ללכוד שוב (אף דף אינו כותב עוד ל-file://).
    final next = migration({'other': 'x'});
    expect(await next.restoreScriptFor('com.example.luach'), script);
    expect(captures, 1);
  });

  test('אחרי סימון התוסף אינו מקבל שוב את העותק — גם בהפעלה הבאה', () async {
    final first = migration(shared);
    await first.markRestored('com.example.luach');
    expect(await first.restoreScriptFor('com.example.luach'), isNull);
    expect(await first.restoreScriptFor('com.bookeditor.leaflets'), isNotNull);

    final next = migration(shared);
    expect(await next.restoreScriptFor('com.example.luach'), isNull);
    expect(await next.restoreScriptFor('com.bookeditor.leaflets'), isNotNull);
  });

  test('כשל בלכידה אינו נשמר, וההפעלה הבאה מנסה שוב', () async {
    expect(await migration().restoreScriptFor('a'), isNull);
    expect(
      File(p.join(dir.path, PluginFileOriginStorageMigration.snapshotFileName))
          .existsSync(),
      isFalse,
    );
    expect(await migration(shared).restoreScriptFor('a'), isNotNull);
    expect(captures, 2);
  });

  test(
    'foreground and background wait together and retry failed restores',
    () async {
      final entrypoint = WebUri('otzaria-plugin-isolated://id-61/index.html');
      final firstAttempt = Completer<void>();
      final started = Completer<void>();
      var attempts = 0;
      final m = PluginFileOriginStorageMigration(
        directory: () async => dir.path,
        capture: (_) async {
          captures++;
          return shared;
        },
        restore: (uri, script) async {
          expect(uri, entrypoint);
          expect(script, contains('DATA'));
          if (++attempts == 1) {
            started.complete();
            await firstAttempt.future;
          }
        },
      );

      final foreground = m.ensureRestored('a', entrypoint);
      final background = m.ensureRestored('a', entrypoint);
      expect(background, same(foreground));
      final failed = expectLater(foreground, throwsStateError);
      await started.future;
      firstAttempt.completeError(StateError('Read failed'));
      await failed;
      await m.ensureRestored('a', entrypoint);
      await m.ensureRestored('a', entrypoint);
      expect(captures, 1);
      expect(attempts, 2);
    },
  );

  test('מאגר ריק — אין סקריפט', () async {
    expect(await migration(const {}).restoreScriptFor('a'), isNull);
  });

  test('הסקריפט אינו דורס ערך קיים ורץ רק ב-origin של התוסף', () {
    final script = buildFileOriginRestoreScript({'k': "it's \"q\"\n</script>"});
    expect(script, contains("location.protocol !== 'otzaria-plugin:'"));
    expect(script, contains('localStorage.getItem(key) === null'));
    expect(
      script,
      contains(jsonEncode(jsonEncode({'k': "it's \"q\"\n</script>"}))),
    );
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
    PluginFileOriginStorageMigration withIndexedDb(Map<String, String> local) =>
        PluginFileOriginStorageMigration(
          directory: () async => dir.path,
          capture: (directory) async {
            captures++;
            final idb = p.join(
              directory,
              PluginFileOriginStorageMigration.indexedDbDirName,
            );
            await Directory(p.join(idb, '0', '0')).create(recursive: true);
            await File(p.join(idb, '0', '0', '0.json'))
                .writeAsString('[[1,2]]');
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
      final script = await m.restoreScriptFor('a');
      expect(
        script,
        buildFileOriginRestoreScript(const {}, indexedDb: manifest),
      );
      expect(script, contains(jsonEncode(manifest)));
    });

    test('מקטע מוגש רק לתוסף שעדיין מקבל את העותק, ורק בנתיב תקין', () async {
      final m = withIndexedDb(shared);
      Future<String?> chunk(String id, String path) async {
        final bytes = await m.indexedDbChunkFor(id, path: path);
        return bytes == null ? null : utf8.decode(bytes);
      }

      expect(await chunk('a', '0/0/0.json'), '[[1,2]]');
      expect(await chunk('a', '0/0/1.json'), isNull);
      for (final bad in ['../local_storage.json', '0/0/../../x.json', '0/0']) {
        expect(await chunk('a', bad), isNull, reason: bad);
      }

      await m.markRestored('a');
      expect(await chunk('a', '0/0/0.json'), isNull);
      expect(await chunk('b', '0/0/0.json'), '[[1,2]]');
      expect(captures, 1);
    });

    test(
      'failed capture keeps the previous snapshot and can be retried',
      () async {
        final target = Directory(
          p.join(dir.path, PluginFileOriginStorageMigration.indexedDbDirName),
        );
        await target.create();
        final original = File(p.join(target.path, 'previous.json'));
        await original.writeAsString('original');

        var rejectRecord = true;
        Future<Object?> run(String script, Map<String, dynamic> args) async {
          if (args.isEmpty) return jsonEncode(manifest);
          if (rejectRecord && args['after'] != null) {
            throw StateError('Unsupported IndexedDB value');
          }
          return jsonEncode({
            'records': [
              [1, 'original note'],
            ],
            'last': 1,
            'done': !rejectRecord,
          });
        }

        final m = PluginFileOriginStorageMigration(
          directory: () async => dir.path,
          capture: (directory) async {
            await captureFileOriginIndexedDb(directory, run);
            return shared;
          },
          restore: (_, _) async {},
        );
        final entrypoint = WebUri('otzaria-plugin-isolated://id-61/index.html');
        await expectLater(
          m.ensureRestored('a', entrypoint),
          throwsA(isA<StateError>()),
        );
        expect(await original.readAsString(), 'original');
        expect(await Directory('${target.path}.tmp').exists(), isFalse);
        expect(
          await File(
            p.join(dir.path, PluginFileOriginStorageMigration.restoredFileName),
          ).exists(),
          isFalse,
        );
        rejectRecord = false;
        await m.ensureRestored('a', entrypoint);
        expect(await original.exists(), isFalse);
      },
    );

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
            [n, n == 3 ? 'x' * 256 : 'v$n'],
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
        jsonEncode([
          [3, 'x' * 256],
        ]),
      );
    });
  });
}
