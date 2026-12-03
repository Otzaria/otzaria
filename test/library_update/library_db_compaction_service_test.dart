import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/library_update/services/library_access_gate.dart';
import 'package:otzaria/library_update/services/library_db_compaction_service.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync(
      'library_db_compaction_service_test_',
    );
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  String createTestDb(
    String name, {
    int totalRows = 3000,
    int deleteRows = 0,
    int dbVersion = 42,
  }) {
    final dbPath = p.join(tempDir.path, name);
    final db = sqlite3.sqlite3.open(dbPath);
    try {
      db.execute('CREATE TABLE schema_meta (key TEXT PRIMARY KEY, value TEXT)');
      db.execute(
        "INSERT INTO schema_meta VALUES ('db_version', ?), ('db_schema_version', '4')",
        [dbVersion.toString()],
      );
      db.execute('CREATE TABLE line (id INTEGER PRIMARY KEY, text TEXT)');
      final payload = 'אבגדהוזחטיכלמנסעפצקרשת ' * 40;
      db.execute('BEGIN');
      final insert = db.prepare('INSERT INTO line (id, text) VALUES (?, ?)');
      try {
        for (var i = 1; i <= totalRows; i++) {
          insert.execute([i, '$i:$payload']);
        }
      } finally {
        insert.dispose();
      }
      db.execute('COMMIT');

      if (deleteRows > 0) {
        db.execute('DELETE FROM line WHERE id <= ?', [deleteRows]);
      }
    } finally {
      db.close();
    }
    return dbPath;
  }

  LibraryAccessGate fakeGate({
    List<String>? events,
    Future<void> Function()? onSuspend,
  }) {
    return LibraryAccessGate(
      selfAccess: LibraryAccessRoutine(
        suspend: () async {
          events?.add('suspend');
          if (onSuspend != null) await onSuspend();
        },
        resume: (dbReplaced) async {
          events?.add('resume:$dbReplaced');
        },
      ),
      renameProbe: false,
      logError: (_, _, _) {},
    );
  }

  Future<DiskSpaceInfo> plentyOfSpace(String _) async =>
      const DiskSpaceInfo(volumeId: 'test', freeBytes: 1024 * 1024 * 1024);

  test('מדלג כשאין מספיק פרגמנטציה', () async {
    final dbPath = createTestDb('clean.db', totalRows: 2500, deleteRows: 0);
    final events = <String>[];
    var diskChecked = false;
    var enqueueCalled = false;

    final service = LibraryDbCompactionService(
      accessGate: fakeGate(events: events),
      diskSpaceProvider: (path) async {
        diskChecked = true;
        return plentyOfSpace(path);
      },
      enqueueDbOperation: <T>(action) {
        enqueueCalled = true;
        return action();
      },
      minFreeBytes: 256 * 1024,
    );

    final compacted = await service.compactIfNeeded(dbPath);
    expect(compacted, isFalse);
    expect(diskChecked, isFalse);
    expect(enqueueCalled, isFalse);
    expect(events, isEmpty);
  });

  test('מדלג כשחסר מקום פנוי בדיסק בלי ליצור קובץ זמני', () async {
    final dbPath = createTestDb(
      'low_space.db',
      totalRows: 3000,
      deleteRows: 2000,
    );
    final events = <String>[];
    var enqueueCalled = false;

    final service = LibraryDbCompactionService(
      accessGate: fakeGate(events: events),
      diskSpaceProvider: (_) async =>
          const DiskSpaceInfo(volumeId: 'test', freeBytes: 1024),
      enqueueDbOperation: <T>(action) {
        enqueueCalled = true;
        return action();
      },
      minFreeBytes: 256 * 1024,
    );

    final compacted = await service.compactIfNeeded(dbPath);
    expect(compacted, isFalse);
    expect(enqueueCalled, isFalse);
    expect(events, isEmpty);
    expect(File('$dbPath.compact.tmp').existsSync(), isFalse);
  });

  test(
    'מכווץ בהצלחה, משמר נתונים ו-dbVersion, מנקה קבצים זמניים ומפעיל gate רק להחלפה',
    () async {
      final dbPath = createTestDb(
        'fragmented.db',
        totalRows: 3000,
        deleteRows: 2000,
        dbVersion: 77,
      );
      final sizeBefore = File(dbPath).lengthSync();
      final events = <String>[];
      var enqueueCalls = 0;

      final service = LibraryDbCompactionService(
        accessGate: fakeGate(events: events),
        diskSpaceProvider: plentyOfSpace,
        enqueueDbOperation: <T>(action) {
          enqueueCalls++;
          // בזמן ההחלפה הקובץ הזמני כבר נוצר, לפני ה-rename.
          expect(File('$dbPath.compact.tmp').existsSync(), isTrue);
          return action();
        },
        minFreeBytes: 256 * 1024,
      );

      final compacted = await service.compactIfNeeded(dbPath);
      expect(compacted, isTrue);

      final sizeAfter = File(dbPath).lengthSync();
      expect(sizeAfter, lessThan(sizeBefore));
      expect(enqueueCalls, 1);
      expect(events, ['suspend', 'resume:true']);

      expect(File('$dbPath.compact.tmp').existsSync(), isFalse);
      expect(File('$dbPath.compact.tmp-wal').existsSync(), isFalse);
      expect(File('$dbPath.compact.tmp-shm').existsSync(), isFalse);

      expect(const LocalDbVersionReader().read(dbPath).dbVersion, 77);
      final db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
      try {
        final count =
            db.select('SELECT COUNT(*) AS c FROM line').first['c'] as int;
        expect(count, 1000);
      } finally {
        db.close();
      }
    },
  );

  test(
    'עמיד בכשל של accessGate: משאיר מקור שלם, מוחק זמני ומחזיר false',
    () async {
      final dbPath = createTestDb(
        'gate_fail.db',
        totalRows: 3000,
        deleteRows: 2000,
        dbVersion: 55,
      );
      final sizeBefore = File(dbPath).lengthSync();
      final events = <String>[];

      final service = LibraryDbCompactionService(
        accessGate: fakeGate(
          events: events,
          onSuspend: () => throw const LibrarySuspendFailed('busy'),
        ),
        diskSpaceProvider: plentyOfSpace,
        enqueueDbOperation: <T>(action) => action(),
        minFreeBytes: 256 * 1024,
      );

      final compacted = await service.compactIfNeeded(dbPath);
      expect(compacted, isFalse);
      expect(File(dbPath).existsSync(), isTrue);
      expect(File(dbPath).lengthSync(), sizeBefore);
      expect(File('$dbPath.compact.tmp').existsSync(), isFalse);
      expect(const LocalDbVersionReader().read(dbPath).dbVersion, 55);
    },
  );

  test(
    'force: true מכווץ גם כשהפרגמנטציה מתחת לסף ברירת המחדל (10% / 128MB)',
    () async {
      // ~3000 שורות יוצרות ~3MB; מחיקה של 1500 שורות מפנה ~1.5MB (< 128MB של ברירת המחדל).
      final dbPath = createTestDb(
        'force_compact.db',
        totalRows: 3000,
        deleteRows: 1500,
      );
      final sizeBefore = File(dbPath).lengthSync();

      final service = LibraryDbCompactionService(
        accessGate: fakeGate(),
        diskSpaceProvider: plentyOfSpace,
        enqueueDbOperation: <T>(action) => action(),
      );

      expect(await service.compactIfNeeded(dbPath), isFalse);
      expect(await service.compactIfNeeded(dbPath, force: true), isTrue);
      expect(File(dbPath).lengthSync(), lessThan(sizeBefore));
    },
  );

  test(
    'rollback כש-renameFile נכשל בהעברת tempPath ל-dbPath: משחזר מקור ומנקה זמני',
    () async {
      final dbPath = createTestDb(
        'rollback.db',
        totalRows: 3000,
        deleteRows: 2000,
        dbVersion: 88,
      );
      final sizeBefore = File(dbPath).lengthSync();
      final events = <String>[];

      final service = LibraryDbCompactionService(
        accessGate: fakeGate(events: events),
        diskSpaceProvider: plentyOfSpace,
        enqueueDbOperation: <T>(action) => action(),
        renameFile: (from, to) {
          if (from == '$dbPath.compact.tmp' && to == dbPath) {
            throw const FileSystemException('simulated swap failure');
          }
          File(from).renameSync(to);
        },
        minFreeBytes: 256 * 1024,
      );

      final compacted = await service.compactIfNeeded(dbPath);
      expect(compacted, isFalse);
      expect(events, ['suspend', 'resume:false']);
      expect(File(dbPath).existsSync(), isTrue);
      expect(File(dbPath).lengthSync(), sizeBefore);
      expect(File('$dbPath.compact.tmp').existsSync(), isFalse);
      expect(File('$dbPath.compact.bak').existsSync(), isFalse);
      expect(const LocalDbVersionReader().read(dbPath).dbVersion, 88);
    },
  );

  test(
    'בדיקת מקום פנוי: אותו volumeId דורש 2x+headroom, וכונן נפרד דורש 1x+headroom בכל כונן',
    () async {
      const headroom = 64 * 1024 * 1024;
      final dbPath = createTestDb(
        'disk_space_volumes.db',
        totalRows: 3000,
        deleteRows: 2000,
      );
      final customTempDir = Directory(p.join(tempDir.path, 'custom_temp'))
        ..createSync();

      // אותו volumeId: ~1.5x (מעל 1x+headroom, מתחת 2x+headroom) -> מדלג.
      final sameVolLowService = LibraryDbCompactionService(
        accessGate: fakeGate(),
        tempDirectoryPath: customTempDir.path,
        diskSpaceProvider: (_) async => const DiskSpaceInfo(
          volumeId: 'C:\\',
          freeBytes: headroom + 2 * 1024 * 1024,
        ),
        enqueueDbOperation: <T>(action) => action(),
        minFreeBytes: 256 * 1024,
      );
      expect(await sameVolLowService.compactIfNeeded(dbPath), isFalse);
      expect(File('$dbPath.compact.tmp').existsSync(), isFalse);

      // כוננים נפרדים: לכל כונן יש 1x+headroom (אך לא 2x) -> מצליח? אם temp מלא רק 1KB -> נכשל.
      final separateVolLowTempService = LibraryDbCompactionService(
        accessGate: fakeGate(),
        tempDirectoryPath: customTempDir.path,
        diskSpaceProvider: (dir) async => dir == customTempDir.path
            ? const DiskSpaceInfo(volumeId: 'D:\\', freeBytes: 1024)
            : const DiskSpaceInfo(
                volumeId: 'C:\\',
                freeBytes: 1024 * 1024 * 1024,
              ),
        enqueueDbOperation: <T>(action) => action(),
        minFreeBytes: 256 * 1024,
      );
      expect(await separateVolLowTempService.compactIfNeeded(dbPath), isFalse);
      expect(File('$dbPath.compact.tmp').existsSync(), isFalse);

      // כוננים נפרדים עם ~1.2x+headroom בכל כונן -> מצליח.
      final separateVolOkService = LibraryDbCompactionService(
        accessGate: fakeGate(),
        tempDirectoryPath: customTempDir.path,
        diskSpaceProvider: (dir) async => dir == customTempDir.path
            ? const DiskSpaceInfo(
                volumeId: 'D:\\',
                freeBytes: headroom + 2 * 1024 * 1024,
              )
            : const DiskSpaceInfo(
                volumeId: 'C:\\',
                freeBytes: headroom + 2 * 1024 * 1024,
              ),
        enqueueDbOperation: <T>(action) => action(),
        minFreeBytes: 256 * 1024,
      );
      expect(await separateVolOkService.compactIfNeeded(dbPath), isTrue);
    },
  );

  test('onCompacting נקרא רק כשבאמת מכווצים ולא כשמדלגים', () async {
    final cleanPath = createTestDb('no_compact.db', totalRows: 2500);
    final fragmentedPath = createTestDb(
      'yes_compact.db',
      totalRows: 3000,
      deleteRows: 2000,
    );

    var compactingCalls = 0;

    final skipService = LibraryDbCompactionService(
      accessGate: fakeGate(),
      diskSpaceProvider: plentyOfSpace,
      enqueueDbOperation: <T>(action) => action(),
      minFreeBytes: 256 * 1024,
    );
    expect(
      await skipService.compactIfNeeded(
        cleanPath,
        onCompacting: () => compactingCalls++,
      ),
      isFalse,
    );
    expect(compactingCalls, 0);

    final lowSpaceService = LibraryDbCompactionService(
      accessGate: fakeGate(),
      diskSpaceProvider: (_) async =>
          const DiskSpaceInfo(volumeId: 'test', freeBytes: 1024),
      enqueueDbOperation: <T>(action) => action(),
      minFreeBytes: 256 * 1024,
    );
    expect(
      await lowSpaceService.compactIfNeeded(
        fragmentedPath,
        onCompacting: () => compactingCalls++,
      ),
      isFalse,
    );
    expect(compactingCalls, 0);

    final okService = LibraryDbCompactionService(
      accessGate: fakeGate(),
      diskSpaceProvider: plentyOfSpace,
      enqueueDbOperation: <T>(action) => action(),
      minFreeBytes: 256 * 1024,
    );
    expect(
      await okService.compactIfNeeded(
        fragmentedPath,
        onCompacting: () => compactingCalls++,
      ),
      isTrue,
    );
    expect(compactingCalls, 1);
  });
}
