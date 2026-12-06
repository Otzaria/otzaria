import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/data/data_providers/attached_line_ref_reader.dart';
import 'package:otzaria/find_ref/repository/attached_find_ref_worker.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:path/path.dart' as path;

/// כתובת שורה בספר מצורף נקראת ב-worker ולא בחיבור של ה-UI (#6786): עם
/// "כל המפרשים" כל קישור מריץ שאילתה, והדיסק האיטי תקע את החלון.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String dbPath;
  late AttachedLibraryRegistry previousRegistry;
  late AttachedLibraryRegistry registry;
  late Future<bool> Function(String, bool) previousOpenCheck;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria-attached-ref-');
    dbPath = path.join(tempDir.path, 'attached.db');
    final db = MyDatabase.withPath(dbPath);
    await SeforimRepository(db).ensureInitialized();
    final raw = await db.database;
    raw.execute(
      "INSERT INTO book (id, categoryId, sourceId, title) "
      "VALUES (1, 1, 1, 'ישעיהו')",
    );
    for (final (id, text) in [(1, 'ישעיהו'), (2, 'פרק לב'), (3, 'פסוק יא')]) {
      raw.execute('INSERT INTO tocText (id, text) VALUES (?, ?)', [id, text]);
    }
    raw.execute(
      'INSERT INTO tocEntry (id, bookId, parentId, textId, level, lineIndex) '
      'VALUES (1, 1, NULL, 1, 0, 0), (2, 1, 1, 2, 1, 5), (3, 1, 2, 3, 2, 11)',
    );
    for (var i = 0; i < 13; i++) {
      raw.execute(
        'INSERT INTO line (id, bookId, lineIndex, content, heRef) '
        'VALUES (?, 1, ?, ?, ?)',
        [100 + i, i, 'שורה $i', i == 11 ? 'ישעיהו לב, יא' : null],
      );
    }
    raw.execute(
      'INSERT INTO line_toc (lineId, tocEntryId) VALUES (106, 2), (111, 3)',
    );
    db.close();

    previousRegistry = AttachedLibraryRegistry.instance;
    previousOpenCheck = AttachedLibraryRegistry.openCheck;
    registry = AttachedLibraryRegistry(idleTimeout: null)
      ..update([
        AttachedLibrary(
          slug: 'lib',
          displayName: 'lib',
          path: dbPath,
          mode: AttachedLibraryMode.link,
          placement: AttachedLibraryPlacement.separateRoot,
          hidden: false,
          priority: 0,
          status: AttachedLibraryStatus.ok,
          capabilities: const {},
          bookCount: 1,
          addedAt: DateTime(2026),
        ),
      ]);
    AttachedLibraryRegistry.instance = registry;
    AttachedLineRefReader.workerRuns = 0;
  });

  tearDown(() async {
    AttachedLibraryRegistry.openCheck = previousOpenCheck;
    AttachedLibraryRegistry.instance = previousRegistry;
    await registry.closeAll();
    await AttachedFindRefWorker.instance.reset();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  TextBook book() =>
      TextBook(id: 1, title: 'ישעיהו', source: BookSource.attached('lib'));

  test('ספר מצורף: הכתובות של אותו סבב נשלחות ל-worker כעבודה אחת', () async {
    final results = await Future.wait([
      refFromDbLine(book(), 11),
      refFromDbLine(book(), 6),
      heRefFromDbLine(book(), 11),
      refFromDbLine(book(), 0),
    ]);

    expect(results, ['פרק לב, פסוק יא', 'פרק לב', 'ישעיהו לב, יא', isNull]);
    expect(AttachedLineRefReader.workerRuns, 1);
  });

  test('קריאה ראשונה אינה פותחת חיבור דרך ה-registry', () async {
    var registryOpens = 0;
    AttachedLibraryRegistry.openCheck = (_, _) async {
      registryOpens++;
      return false;
    };

    expect(await refFromDbLine(book(), 11), 'פרק לב, פסוק יא');
    expect(registryOpens, 0);
  });

  test('reset מבטל גם בקשה שעדיין לא נשלחה ל-worker', () async {
    final pending = AttachedLineRefReader.read(registry.libraries.single, (
      bookId: 1,
      lineIndex: 11,
      heRef: true,
    ));
    await AttachedFindRefWorker.instance.reset();

    expect(await pending, isNull);
    expect(AttachedLineRefReader.workerRuns, 0);
    expect(await heRefFromDbLine(book(), 11), 'ישעיהו לב, יא');
  });

  test('אחרי reset של ה-worker הקובץ משוחרר להחלפה', () async {
    expect(await heRefFromDbLine(book(), 11), 'ישעיהו לב, יא');
    await registry.closeAll();
    await AttachedFindRefWorker.instance.reset();

    final moved = File(dbPath).renameSync('$dbPath.old');
    expect(moved.existsSync(), isTrue);
  });
}
