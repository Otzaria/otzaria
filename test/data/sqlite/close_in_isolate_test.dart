import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:path/path.dart' as p;

void _failBeforeClose(Database db) {
  db.execute('INSERT INTO t VALUES (2)');
  throw StateError('beforeClose failed');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late String path;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('close_in_isolate_');
    path = p.join(tempDir.path, 'library.db');
    sqlite3.open(path)
      ..execute('CREATE TABLE t (x INTEGER); INSERT INTO t VALUES (1);')
      ..close();
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('closeInIsolate סוגר את החיבור ומשחרר את הקובץ', () async {
    final db = sqlite3.open(path, mode: OpenMode.readOnly);
    expect(db.select('SELECT x FROM t').single['x'], 1);

    await db.closeInIsolate();

    expect(() => db.select('SELECT 1'), throwsA(anything));
    // ב-Windows קובץ עם חיבור פתוח אינו נמחק.
    File(path).deleteSync();
  });

  test('כשל בהקמת עובד סגירה משאיר את החיבור בבעלות הקורא', () async {
    final db = sqlite3.open(path);
    final port = ReceivePort();
    addTearDown(db.close);
    addTearDown(port.close);

    await expectLater(
      db.closeInIsolate(beforeClose: (_) => port.close()),
      throwsArgumentError,
    );
    expect(db.select('SELECT x FROM t').single['x'], 1);
    await db.closeInIsolate();
    File(path).deleteSync();
  });

  test('closeInIsolate משחרר את החיבור גם כשפעולת ההכנה נכשלת', () async {
    final db = sqlite3.open(path);
    await expectLater(
      db.closeInIsolate(beforeClose: _failBeforeClose),
      throwsStateError,
    );

    expect(() => db.select('SELECT 1'), throwsStateError);
    final reopened = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      final rows = reopened.select('SELECT x FROM t ORDER BY x');
      expect(rows.map((row) => row['x']), [1, 2]);
    } finally {
      reopened.close();
    }
    File(path).deleteSync();
  });

  test('closeInBackground של מסד לקריאה בלבד משחרר את הקובץ', () async {
    final database = MyDatabase.untrusted(path);
    expect((await database.database).select('SELECT x FROM t'), hasLength(1));

    final closing = database.closeInBackground();
    expect(database.isOpen, isFalse);
    await closing;

    File(path).deleteSync();
  });
}
