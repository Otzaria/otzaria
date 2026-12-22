// issue #7681: קובץ בתיקייה אישית שנכשל בסריקה דווח שוב בכל סריקה מחדש, כי
// רק ספר שיובא בהצלחה מקבל שורה ב-user_books.db שלפיה מדלגים על קובץ שלא
// השתנה. הכשל נזכר עכשיו לפי נתיב, גודל ותאריך שינוי: קובץ שלא השתנה לא נסרק
// ולא מדווח שוב, קובץ שהשתנה נסרק מחדש.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/sync/file_sync_service.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:path/path.dart' as path;

import '../../utils/file/docx_golden_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory booksDir;
  late String dbPath;
  late MyDatabase database;
  late SeforimRepository repository;
  late List<CustomFolder> folders;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria-scan-failures-');
    booksDir = Directory(path.join(tempDir.path, 'ספרים'))
      ..createSync(recursive: true);
    dbPath = path.join(tempDir.path, 'user_books.db');

    FileSyncService.resetSingletonForTesting();
    database = MyDatabase.withPath(dbPath);
    repository = SeforimRepository(database);
    await repository.ensureInitialized();

    folders = [
      CustomFolder(
        path: booksDir.path,
        addToDatabase: false,
        addedAt: DateTime(2026, 12, 21),
      ),
    ];
  });

  tearDown(() async {
    database.close();
    FileSyncService.resetSingletonForTesting();
    try {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // נעילת קובץ ב-Windows אינה מעניינה של הבדיקה.
    }
  });

  Future<FileSyncResult> sync({String? onlyFolderPath}) async {
    final service = await FileSyncService.getInstance(
      repository,
      userBooksRepository: repository,
    );
    return service!.syncCustomFoldersWithInputs(
      customFolders: folders,
      onlyFolderPath: onlyFolderPath,
    );
  }

  /// דף אינטרנט שנשמר בשם .doc, כמו הקבצים של "המשיב" בדיווח.
  File writeWebPageDoc(String name, [String body = 'שלום']) =>
      File(path.join(booksDir.path, name))
        ..writeAsStringSync('<html><body>$body</body></html>');

  Future<List<String>> failurePaths() async => [
    for (final row in (await database.database).select(
      'SELECT path FROM user_scan_failure ORDER BY path',
    ))
      row['path'] as String,
  ];

  test('קובץ שנכשל ולא השתנה מדווח פעם אחת בלבד', () async {
    writeWebPageDoc('תשובה.doc');

    final first = await sync();
    expect(first.errors, hasLength(1));
    expect(first.errors.single, contains('תשובה.doc'));

    final second = await sync();
    expect(second.errors, isEmpty);
    expect(second.skippedFiles, 1);
  });

  test('קובץ שנכשל ואז השתנה נסרק שוב ומדווח שוב', () async {
    final file = writeWebPageDoc('תשובה.doc');
    expect((await sync()).errors, hasLength(1));

    file.writeAsStringSync('<html><body>תוכן אחר וארוך יותר</body></html>');
    final again = await sync();
    expect(again.errors, hasLength(1));
    expect((await sync()).errors, isEmpty);
  });

  test('הצלחה אחרי כשל מוחקת את הכשל שנזכר', () async {
    final file = File(path.join(booksDir.path, 'ספר.docx'))
      ..writeAsBytesSync([1, 2, 3, 4]);
    expect((await sync()).errors, hasLength(1));
    expect(await failurePaths(), [file.path]);

    file.writeAsBytesSync(buildDocx(document: documentXml(para('שלום'))));
    final fixed = await sync();
    expect(fixed.errors, isEmpty);
    expect(fixed.addedBooks, 1);
    expect(await failurePaths(), isEmpty);
  });

  test('כשל של קובץ שנמחק נמחק בסריקה הבאה', () async {
    final file = writeWebPageDoc('תשובה.doc');
    await sync();
    expect(await failurePaths(), [file.path]);

    file.deleteSync();
    await sync();
    expect(await failurePaths(), isEmpty);
  });

  test('כשל מגרסת ממיר קודמת נבדק שוב גם בלי שינוי בקובץ', () async {
    writeWebPageDoc('תשובה.doc');
    expect((await sync()).errors, hasLength(1));
    expect((await sync()).errors, isEmpty);

    (await database.database).execute(
      "UPDATE user_scan_failure SET converterVersion = 'older-build'",
    );
    expect((await sync()).errors, hasLength(1));
    expect((await sync()).errors, isEmpty);
  });

  test('חתימה שנמדדה לפני שינוי במהלך הסריקה אינה נשמרת', () async {
    final file = File(path.join(booksDir.path, 'ספר.docx'))
      ..writeAsBytesSync(buildDocx(document: documentXml(para('שלום'))));
    final result = await IOOverrides.runWithIOOverrides(
      sync,
      _ScanFileOverrides(file.path, _ChangeAfterFirstStat.new),
    );
    expect(result.errors, hasLength(1));
    expect(await failurePaths(), isEmpty);

    expect((await sync()).errors, hasLength(1));
    expect(await failurePaths(), [file.path]);
    expect((await sync()).errors, isEmpty);
  });

  test('סריקה ממוקדת מנקה כשלים רק בתיקייה שנסרקה', () async {
    final file = writeWebPageDoc('תשובה.doc');
    final other = Directory(path.join(tempDir.path, 'תיקייה אחרת'))
      ..createSync();
    final otherFile = File(path.join(other.path, 'תשובה.doc'))
      ..writeAsStringSync('<html>שלום</html>');
    final originalFolders = [...folders];
    folders.add(
      CustomFolder(path: other.path, addedAt: DateTime(2026, 12, 21)),
    );
    expect((await sync()).errors, hasLength(2));

    file.deleteSync();
    final rejectOtherFile = _ScanFileOverrides(otherFile.path, (_) {
      fail('הסריקה ניגשה לקובץ מחוץ לתיקיית היעד');
    });
    expect(
      (await IOOverrides.runWithIOOverrides(
        () => sync(onlyFolderPath: booksDir.path),
        rejectOtherFile,
      )).errors,
      isEmpty,
    );
    expect(await failurePaths(), [otherFile.path]);

    folders = originalFolders;
    expect(
      (await IOOverrides.runWithIOOverrides(sync, rejectOtherFile)).errors,
      isEmpty,
    );
    expect(await failurePaths(), isEmpty);
    expect(await otherFile.exists(), isTrue);
  });

  test('כשל בניקוי המטמון אינו מעלים את עדכון הספר', () async {
    final file = File(path.join(booksDir.path, 'ספר.docx'))
      ..writeAsBytesSync(buildDocx(document: documentXml(para('שלום'))));
    expect((await sync()).addedBooks, 1);
    final bookId = (await repository.getAllBooksLean()).single.id;
    file.writeAsBytesSync([1, 2, 3, 4]);
    expect((await sync()).errors, hasLength(1));

    final db = await database.database;
    db.execute('''
      CREATE TRIGGER reject_scan_failure_delete
      BEFORE DELETE ON user_scan_failure
      BEGIN
        SELECT RAISE(ABORT, 'cache write failed');
      END;
    ''');
    file.writeAsBytesSync(buildDocx(document: documentXml(para('שלום שוב'))));

    final result = await sync();
    expect(result.errors, isEmpty);
    expect(result.updatedBookIds, [bookId]);
    expect(await failurePaths(), [file.path]);
  });

  test('ספר שיובא ואז נפגם נשאר בספרייה ומדווח פעם אחת', () async {
    final file = File(path.join(booksDir.path, 'ספר.docx'))
      ..writeAsBytesSync(buildDocx(document: documentXml(para('שלום'))));
    expect((await sync()).addedBooks, 1);

    file.writeAsBytesSync([1, 2, 3, 4, 5]);
    expect((await sync()).errors, hasLength(1));
    final second = await sync();
    expect(second.errors, isEmpty);
    expect(
      (await repository.getAllBooksLean()).map((b) => b.title),
      contains('ספר'),
    );
  });

  test(
    'כשל קריאה (הרשאות) לא נזכר: הקובץ נסרק שוב גם בלי שהשתנה',
    () async {
      final file = File(path.join(booksDir.path, 'ספר.docx'))
        ..writeAsBytesSync(buildDocx(document: documentXml(para('שלום'))));
      try {
        expect((await Process.run('chmod', ['000', file.path])).exitCode, 0);
        await expectLater(
          file.readAsBytes(),
          throwsA(isA<FileSystemException>()),
        );
        expect((await sync()).errors, hasLength(1));
        expect((await sync()).errors, hasLength(1));
        expect(await failurePaths(), isEmpty);
      } finally {
        await Process.run('chmod', ['600', file.path]);
      }
      expect((await sync()).addedBooks, 1);
    },
    skip: Platform.isWindows,
  );

  test('מסד מגרסה קודמת, בלי הטבלה, מקבל אותה בפתיחה', () async {
    (await database.database).execute('DROP TABLE IF EXISTS user_scan_failure');
    database.close();

    database = MyDatabase.withPath(dbPath);
    repository = SeforimRepository(database);
    await repository.ensureInitialized();

    writeWebPageDoc('תשובה.doc');
    expect((await sync()).errors, hasLength(1));
    expect((await sync()).errors, isEmpty);
  });

  test('מטמון ישן עם חתימה חלקית נפסל בפתיחה', () async {
    final file = writeWebPageDoc('תשובה.doc');
    final stat = file.statSync();
    final db = await database.database;
    db.execute('DROP TABLE user_scan_failure');
    db.execute('''
      CREATE TABLE user_scan_failure (
        path TEXT PRIMARY KEY, fileSize INTEGER, lastModified INTEGER
      ) WITHOUT ROWID;
    ''');
    db.execute('INSERT INTO user_scan_failure VALUES (?, ?, ?)', [
      file.path,
      stat.size,
      stat.modified.millisecondsSinceEpoch,
    ]);
    database.close();
    database = MyDatabase.withPath(dbPath);
    repository = SeforimRepository(database);
    await repository.ensureInitialized();

    expect((await sync()).errors, hasLength(1));
    expect((await sync()).errors, isEmpty);
  });
}

final class _ScanFileOverrides extends IOOverrides {
  _ScanFileOverrides(this.target, this.overrideFile);

  final String target;
  final File Function(File) overrideFile;

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return path == target ? overrideFile(file) : file;
  }
}

class _ChangeAfterFirstStat implements File {
  _ChangeAfterFirstStat(this.file);

  final File file;
  bool _changed = false;

  @override
  Future<FileStat> stat() async {
    final previous = await file.stat();
    if (!_changed) {
      _changed = true;
      await file.writeAsBytes([1, 2, 3, 4]);
    }
    return previous;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
