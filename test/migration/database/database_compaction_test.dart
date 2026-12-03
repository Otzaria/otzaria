import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/database_compaction.dart';
import 'package:path/path.dart' as path;

/// בדיקות לכיווץ קובצי SQLite — הקטנה בפועל אחרי מחיקות, אמינות מול קוראי
/// WAL מקבילים, ואיסור מוחלט לגעת ב-DB שנפתח read-only (`seforim.db`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String dbPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('db-compaction-');
    dbPath = path.join(tempDir.path, 'user_books.db');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// ממלא את הקובץ ב-[lines] שורות ומוחק את [deleted] הראשונות שבהן, כדי
  /// לייצר דפים פנויים. מחזיר את גודל הקובץ אחרי המחיקה.
  Future<int> seed({required int lines, required int deleted}) async {
    final database = MyDatabase.withPath(dbPath);
    final db = await database.database;
    db.execute('BEGIN');
    final content = 'א' * 500;
    final stmt = db.prepare(
      'INSERT INTO line (bookId, lineIndex, content) VALUES (1, ?, ?)',
    );
    try {
      for (var i = 0; i < lines; i++) {
        stmt.execute([i, content]);
      }
    } finally {
      stmt.close();
    }
    db.execute('COMMIT');
    if (deleted > 0) {
      db.execute('DELETE FROM line WHERE lineIndex < ?', [deleted]);
    }
    db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    database.close();
    return File(dbPath).lengthSync();
  }

  test('מכווץ אחרי מחיקה גורפת, והנתונים שנשארו שורדים', () async {
    final sizeBeforeCompaction = await seed(lines: 2500, deleted: 2400);

    expect(await compactSqliteFile(dbPath), isTrue);
    expect(File(dbPath).lengthSync(), lessThan(sizeBeforeCompaction ~/ 2));

    final database = MyDatabase.withPath(dbPath);
    addTearDown(database.close);
    final db = await database.database;
    expect(db.select('SELECT count(*) FROM line').first.values.first, 100);
  });

  test('לא מכווץ כשאין דפים פנויים', () async {
    final sizeBeforeCompaction = await seed(lines: 2500, deleted: 0);

    expect(await compactSqliteFile(dbPath), isFalse);
    expect(File(dbPath).lengthSync(), sizeBeforeCompaction);
  });

  test('לא מכווץ כששיעור הדפים הפנויים נמוך מהסף', () async {
    // ~5% מהשורות נמחקו — לא מצדיק כתיבה מחדש של כל הקובץ.
    final sizeBeforeCompaction = await seed(lines: 2500, deleted: 125);

    expect(await compactSqliteFile(dbPath), isFalse);
    expect(File(dbPath).lengthSync(), sizeBeforeCompaction);
  });

  test('קובץ שאינו קיים אינו נוצר', () async {
    expect(await compactSqliteFile(dbPath), isFalse);
    expect(await File(dbPath).exists(), isFalse);
  });

  group('checkpoint חסום על ידי קורא WAL מקביל', () {
    /// חיבור ארוך-חיים כמו שהאפליקציה מחזיקה לאורך הסשן. בלעדיו סגירת
    /// הקורא היא סגירת החיבור האחרון, ו-sqlite מריץ checkpoint אוטומטי
    /// שמסתיר את הבאג.
    sqlite3.Database openLongLivedConnection() {
      final connection = sqlite3.sqlite3.open(dbPath);
      connection.execute('PRAGMA busy_timeout=5000');
      connection.select('SELECT count(*) FROM line');
      return connection;
    }

    /// חיבור שמחזיק טרנזקציית קריאה פתוחה — כזה שחוסם
    /// `wal_checkpoint(TRUNCATE)` מלרוקן את היומן לקובץ הראשי.
    sqlite3.Database openBlockingReader() {
      final reader = sqlite3.sqlite3.open(dbPath);
      reader.execute('PRAGMA busy_timeout=100');
      reader.execute('BEGIN');
      reader.select('SELECT count(*) FROM line');
      return reader;
    }

    test('מחזיר false כשהקובץ לא התכווץ בפועל', () async {
      final sizeBeforeCompaction = await seed(lines: 2500, deleted: 2400);
      final appConnection = openLongLivedConnection();
      addTearDown(appConnection.close);
      final reader = openBlockingReader();
      addTearDown(reader.close);

      expect(
        await compactSqliteFile(dbPath),
        isFalse,
        reason: 'ה-PRAGMA מחזיר busy בלי לזרוק — אסור לדווח על הצלחה',
      );
      expect(File(dbPath).lengthSync(), sizeBeforeCompaction);
    });

    test('ריצה עוקבת מקטינה את הקובץ אחרי שהקורא השתחרר', () async {
      final sizeBeforeCompaction = await seed(lines: 2500, deleted: 2400);
      final appConnection = openLongLivedConnection();
      addTearDown(appConnection.close);

      final reader = openBlockingReader();
      expect(await compactSqliteFile(dbPath), isFalse);
      reader.execute('COMMIT');
      reader.close();
      expect(
        File(dbPath).lengthSync(),
        sizeBeforeCompaction,
        reason: 'שחרור הקורא לבדו אינו מקטין את הקובץ',
      );

      // ה-VACUUM כבר רץ, ולכן ה-freelist ריק ורק ההשוואה מול גודל הקובץ
      // מזהה שנשארה עבודה. בלעדיה הקובץ היה נשאר גדול לנצח.
      expect(await compactSqliteFile(dbPath), isTrue);
      expect(File(dbPath).lengthSync(), lessThan(sizeBeforeCompaction ~/ 2));
    });
  });

  test('חיבור read-only (seforim.db) אינו נכתב כלל', () async {
    await seed(lines: 2500, deleted: 2400);
    final bytesBeforeCompaction = md5.convert(File(dbPath).readAsBytesSync());

    final database = MyDatabase.withPath(dbPath, readOnly: true);
    addTearDown(database.close);

    expect(await compactDatabaseIfFragmented(database), isFalse);
    expect(
      md5.convert(File(dbPath).readAsBytesSync()),
      bytesBeforeCompaction,
      reason: 'קובץ שנפתח read-only חייב להישאר זהה בית-בית',
    );
  });

  test('חיבור כתיב מכווץ דרך compactDatabaseIfFragmented', () async {
    final sizeBeforeCompaction = await seed(lines: 2500, deleted: 2400);

    final database = MyDatabase.withPath(dbPath);
    addTearDown(database.close);

    expect(await compactDatabaseIfFragmented(database), isTrue);
    expect(File(dbPath).lengthSync(), lessThan(sizeBeforeCompaction ~/ 2));
  });

  group('assessDatabaseCompaction', () {
    test('מחזיר null כשהקובץ אינו קיים או קטן מהסף', () async {
      expect(await assessDatabaseCompaction(dbPath), isNull);

      await File(dbPath).writeAsBytes(List.filled(1024, 0));
      expect(await assessDatabaseCompaction(dbPath), isNull);
    });

    test('מדווח שאין צורך בכיווץ כשאין פרגמנטציה', () async {
      final size = await seed(lines: 2500, deleted: 0);

      final assessment = await assessDatabaseCompaction(dbPath);
      expect(assessment, isNotNull);
      expect(assessment!.needsCompaction, isFalse);
      expect(assessment.fileBytes, size);
      expect(assessment.estimatedCompactedBytes, lessThanOrEqualTo(size));
      expect(assessment.reclaimableBytes, greaterThanOrEqualTo(0));
    });

    test('מזהה פרגמנטציה ומחשב חיסכון צפוי', () async {
      final size = await seed(lines: 2500, deleted: 2400);

      final assessment = await assessDatabaseCompaction(dbPath);
      expect(assessment, isNotNull);
      expect(assessment!.needsCompaction, isTrue);
      expect(assessment.fileBytes, size);
      expect(assessment.estimatedCompactedBytes, lessThan(size ~/ 2));
      expect(
        assessment.reclaimableBytes,
        size - assessment.estimatedCompactedBytes,
      );
    });

    test('תומך בספי minFreeRatio ו-minFreeBytes מותאמים', () async {
      // ~10% מחיקה: לא עובר את סף ברירת המחדל (25%), אבל עובר סף 5%.
      await seed(lines: 2500, deleted: 250);

      final defaultAssessment = await assessDatabaseCompaction(dbPath);
      expect(defaultAssessment, isNotNull);
      expect(defaultAssessment!.needsCompaction, isFalse);

      final relaxedRatio = await assessDatabaseCompaction(
        dbPath,
        minFreePages: 10,
        minFreeRatio: 0.05,
        minFreeBytes: 100 * 1024,
      );
      expect(relaxedRatio, isNotNull);
      expect(relaxedRatio!.needsCompaction, isTrue);

      final strictBytes = await assessDatabaseCompaction(
        dbPath,
        minFreePages: 10,
        minFreeRatio: 0.05,
        minFreeBytes: 64 * 1024 * 1024,
      );
      expect(strictBytes, isNotNull);
      expect(strictBytes!.needsCompaction, isFalse);
    });

    test(
      'שארית checkpoint של 2MB אינה עוקפת minFreeBytes של 128MB או minFreeRatio',
      () async {
        await seed(lines: 2500, deleted: 0);
        // מדמים שארית checkpoint לא מכווצת של 2MB מעבר ל-pageCount * pageSize.
        await File(
          dbPath,
        ).writeAsBytes(List.filled(2 * 1024 * 1024, 0), mode: FileMode.append);

        final blockedByMinBytes = await assessDatabaseCompaction(
          dbPath,
          minFreeBytes: 128 * 1024 * 1024,
          minFreeRatio: 0.25,
        );
        expect(blockedByMinBytes, isNotNull);
        expect(blockedByMinBytes!.needsCompaction, isFalse);

        final blockedByRatio = await assessDatabaseCompaction(
          dbPath,
          minFreeBytes: 1024 * 1024,
          minFreeRatio: 0.90,
        );
        expect(blockedByRatio, isNotNull);
        expect(blockedByRatio!.needsCompaction, isFalse);

        final allowed = await assessDatabaseCompaction(
          dbPath,
          minFreeBytes: 1024 * 1024,
          minFreeRatio: 0.10,
        );
        expect(allowed, isNotNull);
        expect(allowed!.needsCompaction, isTrue);
      },
    );

    test('לא חוסם קובץ שקטן מ-1MB כשמבוקש minFreeBytes קטן יותר', () async {
      final size = await seed(lines: 300, deleted: 270);
      expect(size, lessThan(1024 * 1024));
      expect(await assessDatabaseCompaction(dbPath), isNull);

      final assessment = await assessDatabaseCompaction(
        dbPath,
        minFreeBytes: 256 * 1024,
      );
      expect(assessment, isNotNull);
      expect(assessment!.needsCompaction, isTrue);
    });
  });

  group('vacuumIntoTempFile', () {
    test(
      'מכווץ לקובץ זמני בלי לשנות את המקור ושומר על תקינות הנתונים',
      () async {
        final sizeBefore = await seed(lines: 2500, deleted: 2400);
        final originalHash = md5.convert(File(dbPath).readAsBytesSync());

        final tempPath = await vacuumIntoTempFile(dbPath);
        expect(tempPath, '$dbPath.compact.tmp');
        expect(File(tempPath!).existsSync(), isTrue);
        expect(File(tempPath).lengthSync(), lessThan(sizeBefore ~/ 2));

        expect(
          md5.convert(File(dbPath).readAsBytesSync()),
          originalHash,
          reason: 'קובץ המקור נפתח read-only ואסור שישתנה',
        );

        final compactedDb = MyDatabase.withPath(tempPath, readOnly: true);
        addTearDown(compactedDb.close);
        final db = await compactedDb.database;
        expect(db.select('SELECT count(*) FROM line').first.values.first, 100);
      },
    );

    test('מנקה קובץ .compact.tmp שאריתי לפני ריצה', () async {
      await seed(lines: 2500, deleted: 2400);
      final staleTempPath = '$dbPath.compact.tmp';
      await File(staleTempPath).writeAsString('stale leftover');
      await File('$staleTempPath-wal').writeAsString('stale wal');
      await File('$staleTempPath-shm').writeAsString('stale shm');

      final result = await vacuumIntoTempFile(dbPath);
      expect(result, staleTempPath);
      expect(File(staleTempPath).existsSync(), isTrue);
      expect(File(staleTempPath).lengthSync(), greaterThan(4096));
    });

    test('מחזיר null כשקובץ המקור אינו קיים', () async {
      expect(await vacuumIntoTempFile(dbPath), isNull);
    });

    test('זורק ArgumentError כש-cacheSizeKib אינו חיובי', () async {
      await expectLater(
        () => vacuumIntoTempFile(dbPath, cacheSizeKib: 0),
        throwsArgumentError,
      );
      await expectLater(
        () => vacuumIntoTempFile(dbPath, cacheSizeKib: -64),
        throwsArgumentError,
      );
    });
  });
}
