import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:fake_async/fake_async.dart';
import 'package:otzaria/bookmarks/utils/bookmark_from_tab.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/app_runtime_reset.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/data_providers/book_text_reader.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/migration/database/book_read.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/db_capabilities.dart';
import 'package:otzaria/migration/database/journal_mode.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/database/untrusted_database.dart';
import 'package:otzaria/migration/models/book.dart' as db_models;
import 'package:otzaria/migration/models/category.dart' as db_models;
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../test_helpers/memory_cache_provider.dart';

part 'db_read_worker_fallback_cases.dart';
part 'db_read_worker_lifecycle_cases.dart';
part 'db_read_worker_provider_cases.dart';
part 'db_read_worker_query_cases.dart';

void _failWorkerStartup() => throw StateError('worker startup failure');

void Function() _observeWorkerExit(SendPort onExit, void Function()? setUp) =>
    () {
      Isolate.current.addOnExitListener(onExit);
      setUp?.call();
    };

Future<int> Function() _pausedFallback(SendPort checkpoint) => () async {
  final release = ReceivePort();
  try {
    checkpoint.send(release.sendPort);
    await release.first;
    return 1;
  } finally {
    release.close();
  }
};

Future<String> Function() _pausedDbFallback(
  String dbPath,
  SendPort checkpoint,
) =>
    () => Isolate.run(() async {
      final db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
      final release = ReceivePort();
      try {
        db.select('SELECT content FROM line LIMIT 1');
        checkpoint.send(release.sendPort);
        await release.first;
        return db.select('SELECT content FROM line LIMIT 1').first['content']
            as String;
      } finally {
        db.close();
        release.close();
      }
    });

late Directory tempDir;

Future<String> seedDb(String name, {int bigBookLines = 0}) async {
  final dbPath = path.join(tempDir.path, '$name.db');
  final database = MyDatabase.withPath(dbPath);
  await SeforimRepository(database).ensureInitialized();
  final db = await database.database;
  db.execute("INSERT INTO category (id, title, level) VALUES (7, 'תנך', 0)");
  db.execute("INSERT INTO source (id, name) VALUES (1, 'אוצריא')");
  db.execute(
    'INSERT INTO book (id, categoryId, sourceId, title, orderIndex, '
    "totalLines) VALUES (1, 7, 1, 'בראשית', 1, 5), "
    "(2, 7, 1, 'מפרש', 2, 3), (3, 7, 1, 'ספר גדול', 3, $bigBookLines)",
  );
  for (var i = 0; i < 5; i++) {
    db.execute(
      'INSERT INTO line (id, bookId, lineIndex, content, heRef) '
      'VALUES (?, 1, ?, ?, ?)',
      [100 + i, i, 'שורה $i', 'בראשית א, ${i + 1}'],
    );
  }
  for (var i = 0; i < 3; i++) {
    db.execute(
      'INSERT INTO line (id, bookId, lineIndex, content, heRef) '
      'VALUES (?, 2, ?, ?, ?)',
      [200 + i, i, 'פירוש $i', 'מפרש א, ${i + 1}'],
    );
  }
  if (bigBookLines > 0) {
    db.execute(
      'INSERT INTO line (id, bookId, lineIndex, content) '
      'WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM n '
      'WHERE i < ?) SELECT 1000 + i, 3, i, printf(\'%0200d\', i) FROM n',
      [bigBookLines - 1],
    );
  }
  db.execute(
    "INSERT INTO tocText (id, text) VALUES (1, 'בראשית'), (2, 'פרק א')",
  );
  db.execute(
    'INSERT INTO tocEntry (id, bookId, parentId, textId, level, lineIndex) '
    'VALUES (1, 1, NULL, 1, 0, 0), (2, 1, 1, 2, 1, 1)',
  );
  db.execute('INSERT INTO line_toc (lineId, tocEntryId) VALUES (103, 2)');
  db.execute(
    'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, '
    'targetBookId, connectionTypeId) VALUES (1, 102, 200, 2, 5)',
  );
  database.close();
  // כמו ב-SqliteDataProvider: מסד WAL בלי -shm גורם לשני קוראי RO מקבילים
  // להתנגש ב-recovery (SQLITE_BUSY_RECOVERY).
  await normalizeJournalModeForReadOnly(dbPath);
  return dbPath;
}

void addCommentaryLink(String dbPath) {
  final db = sqlite3.sqlite3.open(dbPath);
  try {
    db.execute(
      "INSERT INTO connection_type (name) SELECT 'COMMENTARY' WHERE NOT "
      "EXISTS (SELECT 1 FROM connection_type WHERE name = 'COMMENTARY')",
    );
    db.execute(
      'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, '
      'targetBookId, connectionTypeId) SELECT 1, 101, 201, 2, id '
      "FROM connection_type WHERE name = 'COMMENTARY'",
    );
  } finally {
    db.close();
  }
}

Future<T> onDirectConnection<T>(
  String dbPath,
  Future<T> Function(SeforimRepository repo) body,
) async {
  final database = MyDatabase.withPath(dbPath, readOnly: true);
  try {
    return await body(SeforimRepository(database));
  } finally {
    database.close();
  }
}

Map<String, Object?> linkArgs(
  String dbPath,
  String title,
  int index2, [
  int? index2End,
]) => {
  'dbPath': dbPath,
  'title': title,
  'categoryId': 7,
  'index2': index2,
  'index2End': index2End,
};

Map<String, Object?> textRangeArgs(String dbPath, String title) => {
  'dbPath': dbPath,
  'title': title,
  'categoryId': 7,
  'fileType': 'txt',
  'startLine': 1,
  'endLine': 3,
  'versionTitle': null,
};

Future<({Future<Object?> result, SendPort release})> pausedBookRead(
  String dbPath,
) async {
  final checkpoint = ReceivePort();
  addTearDown(checkpoint.close);
  DbReadWorker.bookReadCheckpointPort = checkpoint.sendPort;
  final result = DbReadWorker.request('bookTextBytes', {
    'dbPath': dbPath,
    'bookId': 3,
    'title': 'ספר גדול',
  }).then<Object?>((value) => value, onError: (Object error) => error);
  return (result: result, release: await checkpoint.first as SendPort);
}

Future<
  ({
    Future<void> firstRecovery,
    StreamIterator<dynamic> checkpoints,
    SendPort releaseRecovery,
    int sentAfterRecovery,
  })
>
holdSentLifecycleRecovery(String dbPath) async {
  const timeout = Duration(seconds: 10);
  final port = ReceivePort();
  final checkpoints = StreamIterator<dynamic>(port);
  addTearDown(port.close);
  addTearDown(checkpoints.cancel);
  DbReadWorker.lifecycleRecoveryCheckpointPort = port.sendPort;

  final held = await pausedBookRead(dbPath).timeout(timeout);
  final start = DbReadWorker.sentMessageCount;
  late final Future<void> firstRecovery;
  try {
    for (var i = 0; i < 4; i++) {
      DbReadWorker.allowReopen();
    }
    firstRecovery = DbReadWorker.resumeAfterExternalWrite();
    expect(DbReadWorker.sentMessageCount, start + 4);
  } finally {
    held.release.send(null);
  }
  expect(await held.result.timeout(timeout), isA<TransferableBookContent>());
  expect(await checkpoints.moveNext().timeout(timeout), isTrue);
  expect(DbReadWorker.sentMessageCount, start + 5);
  return (
    firstRecovery: firstRecovery,
    checkpoints: checkpoints,
    releaseRecovery: checkpoints.current as SendPort,
    sentAfterRecovery: start + 5,
  );
}

Future<int> expectAtMostTwoFallbacks(int count) async {
  var running = 0;
  var maxRunning = 0;
  final gates = <Completer<void>>[];
  final reads = [
    for (var i = 0; i < count; i++)
      DbReadWorker.trackFallbackRead(() async {
        running++;
        maxRunning = running > maxRunning ? running : maxRunning;
        final gate = Completer<void>();
        gates.add(gate);
        await gate.future;
        running--;
        return i;
      }),
  ];
  for (var released = 0; released < count; released++) {
    await pumpEventQueue();
    expect(gates.length, released + (count - released).clamp(0, 2));
    gates[released].complete();
  }
  expect(await Future.wait(reads), List.generate(count, (i) => i));
  return maxRunning;
}

Map<String, Object?> slowTextArgs(String dbPath) => {
  ...textRangeArgs(dbPath, 'ספר גדול'),
  'startLine': 0,
  'endLine': 199999,
};

/// ה-worker הקבוע חייב להחזיר בדיוק את מה שהמסלול הישיר מחזיר, לאגד בקשות
/// של אותו סבב, לשחרר את הקובץ בהשהיה ובסגירה, וליפול למסלול הישיר כשנתקע.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria_db_read_worker');
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  tearDown(() async {
    DbReadWorker.stallTimeout = const Duration(seconds: 10);
    DbReadWorker.admissionTimeout = const Duration(seconds: 10);
    DbReadWorker.maxPendingWorkerReads = 64;
    DbReadWorker.maxPendingRequestBytes = 512 * 1024;
    await DbReadWorker.resumeAfterExternalWrite();
    DbReadWorker.disposeForTesting();
    try {
      await tempDir.delete(recursive: true);
    } on FileSystemException {
      // אחרי kill שחרור ה-handle ב-Windows אינו מיידי; ה-temp אינו הנבדק.
    }
  });

  _queryTests();

  _lifecycleTests();

  _fallbackTests();

  _providerThroughWorkerTests();
}
