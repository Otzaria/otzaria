import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/core/user_state/window_session_store.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/migration/database/sqlite3_utils.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late String path;
  UserStateDatabase? db;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('otzaria_user_state_corrupt_');
    path = '${tmp.path}${Platform.pathSeparator}user_state.db';
  });

  tearDown(() {
    db?.close();
    db = null;
    tmp.deleteSync(recursive: true);
  });

  List<String> asideFiles() => tmp
      .listSync()
      .map((entry) => p.basename(entry.path))
      .where((name) => name.startsWith('user_state.db.corrupt-'))
      .where((name) => !name.endsWith('-wal') && !name.endsWith('-shm'))
      .toList();

  group('isCorruptionError', () {
    test('מזהה CORRUPT ו-NOTADB, גם כטקסט שחצה isolate', () {
      expect(
        UserStateDatabase.isCorruptionError(
          'SqliteException(11): database disk image is malformed',
        ),
        isTrue,
      );
      expect(
        UserStateDatabase.isCorruptionError(
          'SqliteException(26): file is not a database',
        ),
        isTrue,
      );
      // SQLITE_CORRUPT_VTAB: קוד מורחב של CORRUPT.
      expect(
        UserStateDatabase.isCorruptionError('SqliteException(267)'),
        isTrue,
      );
    });

    test('שגיאת קלט/פלט אינה פגם: הכונן עשוי לחזור', () {
      expect(
        UserStateDatabase.isCorruptionError(
          'SqliteException(1802): disk I/O error',
        ),
        isFalse,
      );
      expect(UserStateDatabase.isCorruptionError(StateError('x')), isFalse);
    });

    test('שגיאת פענוח שמכילה טקסט של SQLite נשארת שגיאת פענוח', () {
      expect(
        UserStateDatabase.isCorruptionError(
          const FormatException('Unexpected character', 'SqliteException(11)'),
        ),
        isFalse,
      );
    });

    test('מזהה שגיאת SQLite שהגיעה כ-RemoteError מ-isolate', () {
      return expectLater(
        Isolate.run(_uncaughtSqliteCorruption),
        throwsA(
          isA<RemoteError>().having(
            UserStateDatabase.isCorruptionError,
            'isCorruptionError',
            isTrue,
          ),
        ),
      );
    });
  });

  test('קובץ שאינו מסד מועבר הצידה ונפתח מסד חדש', () async {
    File(path).writeAsBytesSync(List.filled(8192, 0x42));

    db = UserStateDatabase.openAt(path);
    final store = WindowSessionStore(database: db);
    await store.save(1, tabsJson: '[]', currentIndex: 0);

    expect((await store.load(1))!.currentIndex, 0);
    expect(asideFiles(), hasLength(1));
  });

  test('פתיחה אחרי שחזור שנקטע מחזירה גם טרנזקציה שנשארה ב-WAL', () async {
    final seed = UserStateDatabase.openAt(path);
    await seed.database;
    seed.close();

    final raw = openWritableDatabase(path, 'test');
    raw.config.setIntConfig(1006, 1); // SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE
    raw.execute(
      'INSERT INTO window_sessions '
      '(slot, tabs_json, current_index, updated_at) VALUES (1, ?, 3, 0)',
      ['[{"a":1}]'],
    );
    raw.close();

    final staging = Directory('$path.corrupt-pending')..createSync();
    File('${staging.path}/replacement.db').writeAsStringSync('partial');
    final original = '${staging.path}/original.db';
    File(path).renameSync(original);
    File('$path-wal').renameSync('$original-wal');

    db = UserStateDatabase.openAt(path);
    final session = await WindowSessionStore(database: db).load(1);
    expect(session?.tabsJson, '[{"a":1}]');
    expect(session?.currentIndex, 3);
    expect(staging.existsSync(), isFalse);
  });

  test('קובץ שהופיע בזמן החלפה משאיר את שני המסדים ואת ההעתק', () async {
    final seed = UserStateDatabase.openAt(path);
    await WindowSessionStore(
      database: seed,
    ).save(1, tabsJson: '[]', currentIndex: 3);
    seed.close();

    final staging = Directory('$path.corrupt-pending')..createSync();
    final original = File(path).renameSync(p.join(staging.path, 'original.db'));
    final replacement = original.copySync(
      p.join(staging.path, 'replacement.db'),
    );
    final unexpected = File(path)..writeAsStringSync('another process');

    db = UserStateDatabase.openAt(path);
    await expectLater(db!.database, throwsA(isA<FileSystemException>()));
    expect(original.existsSync(), isTrue);
    expect(replacement.existsSync(), isTrue);
    expect(unexpected.readAsStringSync(), 'another process');
  });

  test('טבלה פגומה: הכתיבה מצליחה, ושאר הטבלאות מועתקות', () async {
    final seed = UserStateDatabase.openAt(path);
    await WindowSessionStore(
      database: seed,
    ).save(1, tabsJson: '[{"a":1}]', currentIndex: 2);
    await UserStateListStore(database: seed).write('history', 'items', [
      for (var i = 0; i < 200; i++) 'item $i ${'x' * 100}',
    ]);
    seed.close();
    _corruptRootPage(path, 'lists');

    db = UserStateDatabase.openAt(path);
    final lists = UserStateListStore(database: db);
    await lists.write('bookmarks', 'items', ['new']);

    expect(await lists.read('bookmarks', 'items'), ['new']);
    final session = await WindowSessionStore(database: db).load(1);
    expect(session!.tabsJson, '[{"a":1}]');
    expect(session.currentIndex, 2);
    expect(asideFiles(), isNotEmpty);
  });

  test('כשל כתיבה למסד החלופי משאיר את המקור במקומו', () async {
    final seed = UserStateDatabase.openAt(path);
    await UserStateListStore(database: seed)
        .write('history', 'items', ['saved']);
    (await seed.database).execute(
      'ALTER TABLE lists ADD COLUMN unknown_to_this_version TEXT',
    );
    seed.close();
    _corruptRootPage(path, 'window_sessions');

    db = UserStateDatabase.openAt(path);
    await expectLater(
      WindowSessionStore(database: db).save(1, tabsJson: '[]', currentIndex: 0),
      throwsA(isA<SqliteException>()),
    );
    expect(await UserStateListStore(database: db).read('history', 'items'), [
      'saved',
    ]);
    expect(asideFiles(), isEmpty);
  });

  test('שחזור ממתין לקריאה שפתוחה ב-isolate לפני העברת הקובץ', () async {
    final seed = UserStateDatabase.openAt(path);
    await PendingReportStore(database: seed).add('test', {'n': 1});
    seed.close();
    _corruptRootPage(path, 'lists');

    db = UserStateDatabase.openAt(path);
    await db!.database;
    final opened = ReceivePort();
    final read = db!.runOnReadConnection(_slowRead(opened.sendPort));
    await opened.first;
    final write = UserStateListStore(database: db).write('bookmarks', 'items', [
      'x',
    ]);
    final waiting = Stopwatch()..start();
    while (db!.openDatabase != null &&
        waiting.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(db!.openDatabase, isNull);

    // פתיחת קריאה בזמן שחזור מחזירה רק אחרי החלפת הקובץ.
    final previousInline = UserStateDatabase.debugWriteInline;
    UserStateDatabase.debugWriteInline = true;
    try {
      final duringRecovery = db!.runOnReadConnection((_) => asideFiles());
      await write;
      expect(await duringRecovery, isNotEmpty);
    } finally {
      UserStateDatabase.debugWriteInline = previousInline;
    }
    expect(await read, 1);
    expect(asideFiles(), isNotEmpty);
  });

  test('מחיקה ועדכון בתור על אינדקס פגום רצים שוב על המסד המשוחזר', () async {
    final seed = PendingReportStore(database: UserStateDatabase.openAt(path));
    final deleted = await seed.add('test', {'n': 1});
    final updated = await seed.add('test', {'n': 2});
    await seed.add('test', {'n': 3});
    seed.database.close();
    _corruptRootPage(path, 'pending_reports_kind');

    db = UserStateDatabase.openAt(path);
    final store = PendingReportStore(database: db);
    await store.deleteIds([deleted]);
    await store.updatePayload(updated, {'n': 20});

    final rows = await store.listByKind('test');
    expect(rows.map((r) => r.payload['n']), [20, 3]);
    expect(asideFiles(), isNotEmpty);
  });

  test('שחזור שומר את מזהי הדיווחים שכבר הוקצו', () async {
    final seed = UserStateDatabase.openAt(path);
    final reports = PendingReportStore(database: seed);
    final previousId = await reports.add('test', {});
    await reports.deleteIds([previousId]);
    seed.close();
    _corruptRootPage(path, 'lists');

    db = UserStateDatabase.openAt(path);
    await UserStateListStore(database: db).write('history', 'items', ['new']);
    final nextId = await PendingReportStore(database: db).add('test', {});
    expect(nextId, greaterThan(previousId));
  });

  test('פגם שני באותו נתיב זורק את שגיאת SQLite ולא מנסה שוב', () async {
    File(path).writeAsBytesSync(List.filled(8192, 0x42));
    db = UserStateDatabase.openAt(path);
    await WindowSessionStore(database: db)
        .save(1, tabsJson: '[]', currentIndex: 0);
    db!.close();
    File(path).writeAsBytesSync(List.filled(8192, 0x42));

    await expectLater(
      WindowSessionStore(database: db).save(1, tabsJson: '[]', currentIndex: 0),
      throwsA(isA<SqliteException>()),
    );
    expect(asideFiles(), hasLength(1));
  });

  test('נתיב אחר באותה הפעלה משוחזר בנפרד', () async {
    File(path).writeAsBytesSync(List.filled(8192, 0x42));
    db = UserStateDatabase.openAt(path);
    await WindowSessionStore(database: db)
        .save(1, tabsJson: '[]', currentIndex: 0);

    final other = '${tmp.path}${Platform.pathSeparator}other.db';
    File(other).writeAsBytesSync(List.filled(8192, 0x42));
    db!.overridePath(other);
    final store = WindowSessionStore(database: db);
    await store.save(1, tabsJson: '[]', currentIndex: 4);

    expect((await store.load(1))!.currentIndex, 4);

    db!.overridePath(path);
    File(path).writeAsBytesSync(List.filled(8192, 0x42));
    await expectLater(
      store.save(1, tabsJson: '[]', currentIndex: 0),
      throwsA(isA<SqliteException>()),
    );
    expect(asideFiles(), hasLength(1));
  });

  test('mutate על טבלה פגומה רץ שוב על המסד החדש', () async {
    final seed = UserStateDatabase.openAt(path);
    await UserStateListStore(database: seed).write('history', 'items', ['a']);
    seed.close();
    _corruptRootPage(path, 'lists');

    db = UserStateDatabase.openAt(path);
    final lists = UserStateListStore(database: db);
    await lists.mutate('history', 'items', (items) => [...items, 'b']);

    expect(await lists.read('history', 'items'), ['b']);
    expect(asideFiles(), hasLength(1));
  });
}

Future<void> _uncaughtSqliteCorruption() {
  scheduleMicrotask(() {
    throw SqliteException(
      extendedResultCode: SqlError.SQLITE_CORRUPT,
      message: 'database disk image is malformed',
    );
  });
  return Completer<void>().future;
}

/// ממלא את עמוד השורש של [table] בזבל, כך שכל גישה אליו זורקת CORRUPT.
void _corruptRootPage(String path, String table) {
  final raw = openWritableDatabase(path, 'test');
  final int pageSize;
  final int rootPage;
  try {
    raw.execute('PRAGMA journal_mode=DELETE');
    pageSize = firstIntValue(raw.select('PRAGMA page_size'))!;
    rootPage =
        raw.select('SELECT rootpage FROM sqlite_master WHERE name = ?', [
              table,
            ]).single['rootpage']
            as int;
  } finally {
    raw.close();
  }
  final bytes = File(path).readAsBytesSync();
  bytes.fillRange(pageSize * (rootPage - 1), pageSize * rootPage, 0xFF);
  File(path).writeAsBytesSync(bytes);
  expect(() {
    final check = sqlite3.open(path);
    try {
      check.select('SELECT * FROM $table');
    } finally {
      check.close();
    }
  }, throwsA(isA<SqliteException>()));
}

/// מחזיק את הקובץ פתוח בחיבור הקריאה עד אחרי שהשחזור כבר התחיל.
int Function(Database) _slowRead(SendPort opened) => (db) {
  final count = firstIntValue(
    db.select('SELECT COUNT(*) FROM pending_reports'),
  );
  opened.send(null);
  sleep(const Duration(milliseconds: 500));
  return count!;
};
