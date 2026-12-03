import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart' as migration_models;
import 'package:otzaria/migration/models/category.dart' as migration_models;
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:path/path.dart' as path;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late MyDatabase database;
  late SeforimRepository repository;
  late int categoryId;

  Future<int> insertBook(String title) async {
    final sourceId = await repository.insertSource('src', -1);
    return repository.insertBook(
      migration_models.Book(
        categoryId: categoryId,
        sourceId: sourceId,
        title: title,
      ),
    );
  }

  Future<void> createTables() async {
    final db = await database.database;
    db.execute(
      'CREATE TABLE banner (id INTEGER PRIMARY KEY NOT NULL, '
      'text TEXT NOT NULL)',
    );
    db.execute(
      'CREATE TABLE book_banner (bookId INTEGER PRIMARY KEY NOT NULL, '
      'bannerId INTEGER NOT NULL REFERENCES banner(id))',
    );
    db.execute(
      'CREATE TABLE book_protection (bookId INTEGER PRIMARY KEY NOT NULL, '
      'level INTEGER NOT NULL CHECK (level >= 1))',
    );
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria-protection-');
    database = MyDatabase.withPath(path.join(tempDir.path, 'seforim.db'));
    repository = SeforimRepository(database);
    await repository.ensureInitialized();
    categoryId = await repository.insertCategory(
      migration_models.Category(title: 'קטגוריה', level: 0),
    );
    BookProtectionRepository.instance.debugRepositoryFor = (source) async =>
        source.isOfficial ? repository : null;
  });

  tearDown(() async {
    BookProtectionRepository.instance.debugReset();
    database.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('בלי הטבלאות — אין הגבלה ואין באנר', () async {
    await insertBook('ספר');
    final tables = await repository.getBookProtectionTables();
    expect(tables.levels, isEmpty);
    expect(tables.banners, isEmpty);
    expect(
      await BookProtectionRepository.instance.forBook(TextBook(title: 'ספר')),
      BookProtection.none,
    );
    expect(
      await BookProtectionRepository.instance.forBook(
        TextBook(title: 'ספר'),
        requireAvailable: true,
      ),
      BookProtection.none,
      reason: 'מסד ישן שנקרא בהצלחה ללא טבלאות הגנה עדיין מותר לייצוא',
    );
  });

  test('ייצוא מחייב מדיניות זמינה ואינו מתיר ספר אחרי כשל קריאה', () async {
    final service = BookProtectionRepository.instance;
    service.debugRepositoryFor = (_) async => throw StateError('קריאה נכשלה');
    final book = TextBook(title: 'ספר');
    await expectLater(
      service.forBook(book, requireAvailable: true),
      throwsStateError,
    );
    expect(await service.forBook(book), BookProtection.none);
  });

  test('מסד חסר אינו מתיר ייצוא, ואינו משנה הגנה של ספר אישי', () async {
    final service = BookProtectionRepository.instance;
    service.debugRepositoryFor = (_) async => null;
    for (final source in [
      BookSource.official,
      BookSource.attached('extra'),
    ]) {
      await expectLater(
        service.forBook(
          TextBook(title: 'ספר', source: source),
          requireAvailable: true,
        ),
        throwsStateError,
      );
    }
    expect(
      await service.forBook(
        TextBook(title: 'ספר', source: BookSource.user),
        requireAvailable: true,
      ),
      BookProtection.none,
    );
  });

  test('מדיניות ייצוא מוכרעת לפי מזהה הספר באותו מסד', () async {
    final freeId = await insertBook('ספר');
    final protectedId = await insertBook('ספר');
    await createTables();
    final db = await database.database;
    db.execute('INSERT INTO book_protection VALUES (?, 1)', [protectedId]);

    final service = BookProtectionRepository.instance;
    final protected = TextBook(
      id: protectedId,
      title: 'שם תצוגה',
      categoryId: categoryId,
      versionTitle: 'מהדורה חלופית',
    );
    final free = TextBook(id: freeId, title: 'ספר', categoryId: categoryId);
    expect(
      (await service.forBook(protected, requireAvailable: true)).isProtected,
      isTrue,
    );
    expect(
      (await service.forBook(free, requireAvailable: true)).isProtected,
      isFalse,
    );
  });

  test('טבלאות קיימות — נטענות למפה לפי bookId', () async {
    final protectedId = await insertBook('ספר מוגן');
    final bannerId = await insertBook('ספר עם באנר');
    await createTables();
    final db = await database.database;
    db.execute('INSERT INTO book_protection VALUES (?, 2)', [protectedId]);
    db.execute("INSERT INTO banner VALUES (5, 'שורה\nב')");
    db.execute('INSERT INTO book_banner VALUES (?, 5)', [bannerId]);

    final tables = await repository.getBookProtectionTables();
    expect(tables.levels, {protectedId: 2});
    expect(tables.banners, {bannerId: 'שורה\nב'});
    expect(tables.booksByTitle.keys.toSet(), {'ספר מוגן', 'ספר עם באנר'});
  });

  test('טקסט אחד משותף, ו-{title} מורחב בשם כל ספר', () async {
    final first = await insertBook('ספר א');
    final second = await insertBook('ספר (ב)');
    await createTables();
    final db = await database.database;
    db.execute(
      'INSERT INTO banner VALUES (3, ?)',
      ['על {title}\n[בוויקי](https://w.org/wiki/{title})'],
    );
    db.execute('INSERT INTO book_banner VALUES (?, 3), (?, 3)', [
      first,
      second,
    ]);

    expect((await repository.getBookProtectionTables()).banners, {
      first:
          'על ספר א\n[בוויקי](https://w.org/wiki/%D7%A1%D7%A4%D7%A8%20%D7%90)',
      second:
          'על ספר (ב)\n[בוויקי](https://w.org/wiki/'
          '%D7%A1%D7%A4%D7%A8%20%28%D7%91%29)',
    });
  });

  test('טבלה שנוספה אחרי הטעינה הראשונה נקלטת', () async {
    final id = await insertBook('ספר');
    expect((await repository.getBookProtectionTables()).levels, isEmpty);
    await createTables();
    final db = await database.database;
    db.execute('INSERT INTO book_protection VALUES (?, 1)', [id]);
    expect((await repository.getBookProtectionTables()).levels, {id: 1});
  });

  test('ספר בשם זהה בקטגוריה אחרת אינו יורש את ההגבלה', () async {
    final id = await insertBook('ספר מוגן');
    await createTables();
    final db = await database.database;
    db.execute('INSERT INTO book_protection VALUES (?, 1)', [id]);
    final service = BookProtectionRepository.instance;

    expect(
      (await service.forTitle('ספר מוגן', categoryId: categoryId)).level,
      1,
    );
    expect(
      (await service.forTitle(
        'ספר מוגן',
        categoryId: categoryId + 1,
      )).isProtected,
      isFalse,
    );
    expect((await service.forTitle('ספר מוגן')).level, 1);
  });

  test('איתור לפי ספר, גרסה חלופית, קישור וכותרת', () async {
    final id = await insertBook('ספר מוגן');
    await insertBook('ספר חופשי');
    await createTables();
    final db = await database.database;
    db.execute('INSERT INTO book_protection VALUES (?, 1)', [id]);
    db.execute("INSERT INTO banner VALUES (1, 'כל הזכויות')");
    db.execute('INSERT INTO book_banner VALUES (?, 1)', [id]);
    final service = BookProtectionRepository.instance;

    final byBook = await service.forBook(
      TextBook(title: 'ספר מוגן', categoryId: categoryId),
    );
    expect(byBook.level, 1);
    expect(byBook.bannerText, 'כל הזכויות');

    final version = await service.forBook(
      TextBook(title: 'ספר מוגן', versionTitle: 'מהדורה אחרת'),
    );
    expect(version.level, 1);

    expect(
      (await service.forBook(TextBook(title: 'ספר חופשי'))).isProtected,
      isFalse,
    );

    final link = Link(
      heRef: 'x',
      index1: 1,
      path2: 'ספר מוגן',
      index2: 1,
      connectionType: 'commentary',
      targetBookId: id,
    );
    expect((await service.forLink(link)).level, 1);

    final linkByTitle = Link(
      heRef: 'x',
      index1: 1,
      path2: 'ספר מוגן',
      index2: 1,
      connectionType: 'commentary',
    );
    expect((await service.forLink(linkByTitle)).level, 1);
  });

  test('ספר אישי — לעולם ללא הגבלה, גם כשהכותרת זהה', () async {
    final id = await insertBook('ספר מוגן');
    await createTables();
    final db = await database.database;
    db.execute('INSERT INTO book_protection VALUES (?, 2)', [id]);

    final userBook = TextBook(title: 'ספר מוגן', source: BookSource.user);
    expect(
      await BookProtectionRepository.instance.forBook(userBook),
      BookProtection.none,
    );
  });
}
