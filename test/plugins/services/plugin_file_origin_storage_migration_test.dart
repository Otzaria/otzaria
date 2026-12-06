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
      contains('window.${PluginFileOriginStorageMigration.doneFlag} = true'),
    );
  });
}
