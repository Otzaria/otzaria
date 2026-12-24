import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/utils/link_processing.dart';
import 'package:otzaria/user_content_import/models/user_import_models.dart';
import 'package:otzaria/user_content_import/repository/user_content_repository.dart';
import 'package:otzaria/user_content_import/services/user_links_loader.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ציטוט מיובא חד-כיווני גם בטעינת הקורא', () async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final tempDir = await Directory.systemTemp.createTemp('inline_linker');
    final previousRoot = AppPaths.cachedDataRootPath;
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    addTearDown(() async {
      await UserBooksDatabaseHolder.instance.close();
      AppPaths.debugOverrideDataRootPath(previousRoot);
      await tempDir.delete(recursive: true);
    });
    final db = (await UserBooksDatabaseHolder.instance.repository).database;
    await _registerUserBooks(db, ['ספר אישי']);
    await UserContentRepository(db).replaceUserLinks(const [
      UserLinkRecord(
        sourceTitle: 'ספר אישי',
        sourceIsUserBook: true,
        sourceLineIndex: 1,
        targetTitle: 'ספר רשמי',
        targetIsUserBook: false,
        targetLineIndex: 2,
        connectionType: LinkTypes.linker,
        anchorStart: 0,
        anchorEnd: 2,
      ),
      UserLinkRecord(
        sourceTitle: 'ספר אישי',
        sourceIsUserBook: true,
        sourceLineIndex: 1,
        targetTitle: 'ספר רשמי',
        targetIsUserBook: false,
        targetLineIndex: 2,
        connectionType: LinkTypes.reference,
      ),
    ]);
    final forward = await loadUserLinksForBook(
      bookTitle: 'ספר אישי',
      bookCategoryId: null,
      source: BookSource.user,
      startLineIndex: 0,
      endLineIndex: 4,
    );
    final citation = forward.singleWhere(
      (link) => link.connectionType == LinkTypes.linker,
    );
    expect(citation.anchorStart, 0);
    expect(citation.anchorEnd, 2);
    final inverse = await loadUserLinksForBook(
      bookTitle: 'ספר רשמי',
      bookCategoryId: null,
      source: BookSource.official,
      startLineIndex: 0,
      endLineIndex: 4,
    );
    expect(inverse.single.connectionType, LinkTypes.reference);
  });

  test('טווחי מקור נטענים גם כשהחלון מתחיל באמצעם, בשני הכיוונים', () async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final tempDir = await Directory.systemTemp.createTemp('user_link_ranges');
    final previousRoot = AppPaths.cachedDataRootPath;
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(p.join(tempDir.path, 'data'));
    addTearDown(() async {
      await UserBooksDatabaseHolder.instance.close();
      AppPaths.debugOverrideDataRootPath(previousRoot);
      await tempDir.delete(recursive: true);
    });

    final db = (await UserBooksDatabaseHolder.instance.repository).database;
    await _registerUserBooks(db, ['מפרש']);
    await UserContentRepository(db).upsertUserLink(
      const UserLinkRecord(
        sourceTitle: 'בסיס',
        sourceIsUserBook: false,
        sourceLineIndex: 1,
        sourceLineIndexEnd: 8,
        targetTitle: 'מפרש',
        targetIsUserBook: true,
        targetLineIndex: 3,
        targetLineIndexEnd: 10,
        connectionType: 'COMMENTARY',
        anchorStart: 2,
      ),
    );

    final textBooks = TextBookRepository(fileSystem: FileSystemData.instance);
    expect(
      await textBooks.getBookAnchorLinesInRange(
        TextBook(title: 'בסיס', source: BookSource.official),
        startIndex: 5,
        endIndex: 6,
      ),
      {5, 6},
    );
    expect(
      await textBooks.getBookAnchorLinesInRange(
        TextBook(title: 'מפרש', source: BookSource.user),
        startIndex: 6,
        endIndex: 7,
      ),
      isEmpty,
    );

    final forward = await loadUserLinksForBook(
      bookTitle: 'בסיס',
      bookCategoryId: null,
      source: BookSource.official,
      startLineIndex: 5,
      endLineIndex: 6,
    );
    expect(forward.single.index1, 2);
    expect(forward.single.index1End, 9);
    expect(forward.single.overlapsSourceLines(6, 7), isTrue);

    final inverse = await loadUserLinksForBook(
      bookTitle: 'מפרש',
      bookCategoryId: null,
      source: BookSource.user,
      startLineIndex: 6,
      endLineIndex: 7,
    );
    expect(inverse.single.index1, 4);
    expect(inverse.single.index1End, 11);
    expect(inverse.single.overlapsSourceLines(7, 8), isTrue);
  });

  test(
    'קישור שצדו במסד מצורף מוצג בספר המצורף ולא בספר רשמי באותו שם',
    () async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
      final tempDir = await Directory.systemTemp.createTemp(
        'user_link_attached',
      );
      final previousRoot = AppPaths.cachedDataRootPath;
      await UserBooksDatabaseHolder.instance.close();
      AppPaths.debugOverrideDataRootPath(p.join(tempDir.path, 'data'));
      addTearDown(() async {
        await UserBooksDatabaseHolder.instance.close();
        AppPaths.debugOverrideDataRootPath(previousRoot);
        await tempDir.delete(recursive: true);
      });

      final db = (await UserBooksDatabaseHolder.instance.repository).database;
      await _registerUserBooks(db, ['מפרש']);
      await UserContentRepository(db).upsertUserLink(
        const UserLinkRecord(
          sourceTitle: 'בסיס',
          sourceIsUserBook: false,
          sourceDb: 'my-db',
          sourceLineIndex: 2,
          targetTitle: 'מפרש',
          targetIsUserBook: true,
          targetLineIndex: 4,
          connectionType: 'COMMENTARY',
        ),
      );

      final attached = BookSource.attached('my-db');
      final forward = await loadUserLinksForBook(
        bookTitle: 'בסיס',
        bookCategoryId: 7,
        source: attached,
        startLineIndex: 0,
        endLineIndex: 10,
      );
      expect(forward.single.index1, 3);
      expect(forward.single.targetSource, BookSource.user);
      expect(
        (await loadUserCommentatorDetails(
          bookTitle: 'בסיס',
          bookCategoryId: 7,
          source: attached,
        )).keys.toList(),
        ['מפרש'],
      );

      final official = await loadUserLinksForBook(
        bookTitle: 'בסיס',
        bookCategoryId: null,
        source: BookSource.official,
        startLineIndex: 0,
        endLineIndex: 10,
      );
      expect(official, isEmpty);

      final inverse = await loadUserLinksForBook(
        bookTitle: 'מפרש',
        bookCategoryId: null,
        source: BookSource.user,
        startLineIndex: 0,
        endLineIndex: 10,
      );
      expect(inverse.single.targetSource, attached);
      expect(inverse.single.index2, 3);
    },
  );

  test('קישור "מקור" של משתמש מוצג בבסיס כמפרש, כמו בספריות מצורפות', () async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final tempDir = await Directory.systemTemp.createTemp('user_link_source');
    final previousRoot = AppPaths.cachedDataRootPath;
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(p.join(tempDir.path, 'data'));
    addTearDown(() async {
      await UserBooksDatabaseHolder.instance.close();
      AppPaths.debugOverrideDataRootPath(previousRoot);
      await tempDir.delete(recursive: true);
    });

    // כך היבואן שומר שורת CSV מסוג "מקור": מהספר האישי אל בסיסו.
    final db = (await UserBooksDatabaseHolder.instance.repository).database;
    await _registerUserBooks(db, ['חידושים']);
    await UserContentRepository(db).upsertUserLink(
      const UserLinkRecord(
        sourceTitle: 'חידושים',
        sourceIsUserBook: true,
        sourceLineIndex: 2,
        targetTitle: 'בסיס',
        targetIsUserBook: false,
        targetLineIndex: 4,
        connectionType: 'SOURCE',
      ),
    );

    final fromCommentary = await loadUserLinksForBook(
      bookTitle: 'חידושים',
      bookCategoryId: null,
      source: BookSource.user,
      startLineIndex: 0,
      endLineIndex: 10,
    );
    expect(fromCommentary.single.connectionType, 'SOURCE');

    final fromBase = await loadUserLinksForBook(
      bookTitle: 'בסיס',
      bookCategoryId: null,
      source: BookSource.official,
      startLineIndex: 0,
      endLineIndex: 10,
    );
    expect(fromBase.single.connectionType, 'COMMENTARY');
    expect(fromBase.single.path2, 'חידושים');
    expect(fromBase.single.index1, 5);
    expect(
      (await loadUserCommentatorDetails(
        bookTitle: 'בסיס',
        bookCategoryId: null,
        source: BookSource.official,
      )).keys.toList(),
      ['חידושים'],
    );
  });

  test('ספר אישי שנמחק אחרי ייבוא ידני אינו מוצג כמפרש (#7088)', () async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final tempDir = await Directory.systemTemp.createTemp('user_link_deleted');
    final previousRoot = AppPaths.cachedDataRootPath;
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(p.join(tempDir.path, 'data'));
    addTearDown(() async {
      await UserBooksDatabaseHolder.instance.close();
      AppPaths.debugOverrideDataRootPath(previousRoot);
      await tempDir.delete(recursive: true);
    });

    const commentary = "רבינו חננאל בן שמואל על עירובין - פי' על הריף";
    final books = await UserBooksDatabaseHolder.instance.repository;
    final db = books.database;
    final linksRepository = UserContentRepository(db);
    await _registerUserBooks(db, [commentary]);
    // כך שורת links.csv מסוג "פירוש" נשמרת: הבסיס הרשמי הוא המקור.
    await linksRepository.replaceUserLinks(const [
      UserLinkRecord(
        sourceTitle: 'עירובין',
        sourceIsUserBook: false,
        sourceLineIndex: 4,
        targetTitle: commentary,
        targetIsUserBook: true,
        targetCategoryId: 1,
        targetLineIndex: 2,
        connectionType: LinkTypes.commentary,
      ),
      UserLinkRecord(
        sourceTitle: commentary,
        sourceIsUserBook: true,
        sourceCategoryId: 1,
        sourceLineIndex: 3,
        targetTitle: 'עירובין',
        targetIsUserBook: false,
        targetLineIndex: 5,
        connectionType: LinkTypes.source,
      ),
    ]);

    Future<List<Link>> baseLinks() => loadUserLinksForBook(
      bookTitle: 'עירובין',
      bookCategoryId: null,
      source: BookSource.official,
      startLineIndex: 0,
      endLineIndex: 10,
    );
    Future<List<String>> commentators() async =>
        (await loadUserCommentatorDetails(
          bookTitle: 'עירובין',
          bookCategoryId: null,
          source: BookSource.official,
        )).keys.toList();
    expect((await baseLinks()).map((link) => link.path2), [
      commentary,
      commentary,
    ]);
    expect(await commentators(), [commentary]);

    await books.deleteBookCompletely(
      (await linksRepository.bookIdByTitle(commentary))!,
    );

    expect(await baseLinks(), isEmpty);
    expect(await commentators(), isEmpty);

    await _registerUserBooks(db, [commentary], categoryId: 2);
    expect((await baseLinks()).map((link) => link.path2), [
      commentary,
      commentary,
    ]);
    expect(await commentators(), [commentary]);
  });

  test('מפרשי-משתמש נקראים בחיבור נפרד, לא בחיבור הראשי', () async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final tempDir = await Directory.systemTemp.createTemp('user_commentators');
    final previousRoot = AppPaths.cachedDataRootPath;
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(p.join(tempDir.path, 'data'));
    addTearDown(() async {
      await UserBooksDatabaseHolder.instance.close();
      AppPaths.debugOverrideDataRootPath(previousRoot);
      await tempDir.delete(recursive: true);
    });

    final db = (await UserBooksDatabaseHolder.instance.repository).database;
    await _registerUserBooks(db, ['מפרש', 'מפרש חדש']);
    final ucr = UserContentRepository(db);
    UserLinkRecord commentary(String target) => UserLinkRecord(
      sourceTitle: 'בסיס',
      sourceIsUserBook: false,
      sourceLineIndex: 1,
      targetTitle: target,
      targetIsUserBook: true,
      targetLineIndex: 1,
      connectionType: 'COMMENTARY',
    );
    await ucr.upsertUserLink(commentary('מפרש'));

    Future<List<String>> titles() async => (await loadUserCommentatorDetails(
      bookTitle: 'בסיס',
      bookCategoryId: null,
      source: BookSource.official,
    )).keys.toList();
    expect(await titles(), ['מפרש']);

    // רק החיבור הראשי רואה שורה שטרם נכתבה סופית.
    final connection = await db.database;
    connection.execute('BEGIN');
    try {
      await ucr.upsertUserLink(commentary('מפרש חדש'));
      expect(await titles(), ['מפרש']);
    } finally {
      connection.execute('COMMIT');
    }
    expect(await titles(), unorderedEquals(['מפרש', 'מפרש חדש']));
  });

  group('קישור שנשמר בכמה מקורות, עם טווח (issue #4852)', () {
    setUp(() async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
      final tempDir = await Directory.systemTemp.createTemp('user_link_4852');
      final previousRoot = AppPaths.cachedDataRootPath;
      await UserBooksDatabaseHolder.instance.close();
      AppPaths.debugOverrideDataRootPath(p.join(tempDir.path, 'data'));
      addTearDown(() async {
        await UserBooksDatabaseHolder.instance.close();
        AppPaths.debugOverrideDataRootPath(previousRoot);
        await tempDir.delete(recursive: true);
      });
      await _registerUserBooks(
        (await UserBooksDatabaseHolder.instance.repository).database,
        ['מפרש'],
      );
    });

    Future<UserContentRepository> repository() async => UserContentRepository(
      (await UserBooksDatabaseHolder.instance.repository).database,
    );

    Future<List<Link>> load(
      String title,
      BookSource source,
      int from,
      int to,
    ) => loadUserLinksForBook(
      bookTitle: title,
      bookCategoryId: null,
      source: source,
      startLineIndex: from,
      endLineIndex: to,
    );

    const ranged = UserLinkRecord(
      sourceTitle: 'בסיס',
      sourceIsUserBook: false,
      sourceLineIndex: 3,
      sourceLineIndexEnd: 5,
      targetTitle: 'מפרש',
      targetIsUserBook: true,
      targetRef: 'מפרש ג',
      targetLineIndex: 9,
      targetLineIndexEnd: 11,
      connectionType: 'REFERENCE',
    );

    test('הצד ההפוך שומר את טווח המקור', () async {
      await (await repository()).upsertUserLink(ranged);

      final inverse = (await load('מפרש', BookSource.user, 9, 9)).single;
      expect((inverse.index1, inverse.index1End), (10, 12));
      expect((inverse.index2, inverse.index2End), (4, 6));
    });

    test('הרשומה העשירה שורדת בשני הספרים ובכל חלון', () async {
      final ucr = await repository();
      await ucr.upsertUserLink(
        const UserLinkRecord(
          sourceTitle: 'בסיס',
          sourceIsUserBook: false,
          sourceLineIndex: 3,
          targetTitle: 'מפרש',
          targetIsUserBook: true,
          targetLineIndex: 9,
          connectionType: 'REFERENCE',
        ),
        source: 'ידני',
      );
      await ucr.upsertUserLink(ranged, source: 'תיקייה');

      for (final (from, to) in [(0, 3), (3, 3), (4, 5)]) {
        final forward = (await load(
          'בסיס',
          BookSource.official,
          from,
          to,
        )).single;
        expect(forward.heRef, 'מפרש ג', reason: 'חלון $from-$to');
        expect((forward.index1, forward.index1End), (4, 6));
        expect((forward.index2, forward.index2End), (10, 12));
      }
      for (final (from, to) in [(0, 9), (9, 9), (10, 11)]) {
        final inverse = (await load('מפרש', BookSource.user, from, to)).single;
        expect((inverse.index1, inverse.index1End), (10, 12));
        expect((inverse.index2, inverse.index2End), (4, 6));
      }
    });

    test('רשומות בכיוונים מנוגדים שומרות טווח ועוגן מקומי בכל חלון', () async {
      final ucr = await repository();
      await ucr.upsertUserLink(
        const UserLinkRecord(
          sourceTitle: 'בסיס',
          sourceIsUserBook: false,
          sourceLineIndex: 3,
          targetTitle: 'מפרש',
          targetIsUserBook: true,
          targetLineIndex: 9,
          targetRef: 'מפרש ג',
          anchorStart: 2,
          connectionType: 'REFERENCE',
        ),
        source: 'ידני',
      );
      await ucr.upsertUserLink(
        const UserLinkRecord(
          sourceTitle: 'מפרש',
          sourceIsUserBook: true,
          sourceLineIndex: 9,
          sourceLineIndexEnd: 11,
          targetTitle: 'בסיס',
          targetIsUserBook: false,
          targetLineIndex: 3,
          targetLineIndexEnd: 5,
          targetRef: 'בסיס ד',
          anchorStart: 9,
          connectionType: 'REFERENCE',
        ),
        source: 'תיקייה',
      );

      final first = await load('בסיס', BookSource.official, 3, 3);
      final end = await load('בסיס', BookSource.official, 5, 5);
      expect(mergeLinksByIdentity(first, end), hasLength(1));
      expect(first.single.heRef, 'מפרש ג');
      expect(first.single.anchorStart, 2);
      expect((first.single.index1End, first.single.index2End), (6, 12));
      expect(linkIdentityKey(end.single), linkIdentityKey(first.single));

      final inverseFirst = await load('מפרש', BookSource.user, 9, 9);
      final inverseEnd = await load('מפרש', BookSource.user, 11, 11);
      expect(mergeLinksByIdentity(inverseFirst, inverseEnd), hasLength(1));
      expect(inverseEnd.single.heRef, 'בסיס ד');
      expect(inverseEnd.single.anchorStart, 9);
      expect(
        (inverseEnd.single.index1End, inverseEnd.single.index2End),
        (12, 6),
      );

      await ucr.forgetSidecar('תיקייה');
      expect(await load('בסיס', BookSource.official, 5, 5), isEmpty);
      final remaining = (await load('בסיס', BookSource.official, 3, 3)).single;
      expect((remaining.anchorStart, remaining.index1End), (2, null));
    });

    test('טווח מקור קצר ועשיר אינו מעלים את הקישור מסוף הטווח הארוך', () async {
      final ucr = await repository();
      await ucr.upsertUserLink(
        const UserLinkRecord(
          sourceTitle: 'בסיס',
          sourceIsUserBook: false,
          sourceLineIndex: 3,
          sourceLineIndexEnd: 4,
          targetTitle: 'מפרש',
          targetIsUserBook: true,
          targetLineIndex: 9,
          targetLineIndexEnd: 10,
          targetRef: 'מפרש ג',
          targetRefEnd: 'מפרש ד',
          connectionType: 'REFERENCE',
        ),
        source: 'ידני',
      );
      await ucr.upsertUserLink(ranged, source: 'תיקייה');

      final first = (await load('בסיס', BookSource.official, 3, 3)).single;
      final end = (await load('בסיס', BookSource.official, 5, 5)).single;
      expect(linkIdentityKey(end), linkIdentityKey(first));
      expect(buildLinksByLineMap([end])[6], [end]);
      expect((end.index2End, end.heRefEnd), (11, 'מפרש ד'));
    });

    test('מסד מצורף וקטגוריות נשארים נפרדים ובסדר הרשומות', () async {
      final ucr = await repository();
      await ucr.replaceUserLinks([
        const UserLinkRecord(
          sourceTitle: 'בסיס',
          sourceCategoryId: 7,
          sourceIsUserBook: false,
          sourceLineIndex: 3,
          targetTitle: 'משותף',
          targetDb: 'attached',
          targetLineIndex: 9,
          connectionType: 'REFERENCE',
        ),
        for (final category in [12, 13])
          UserLinkRecord(
            sourceTitle: 'בסיס',
            sourceCategoryId: 7,
            sourceIsUserBook: false,
            sourceLineIndex: 3,
            targetTitle: 'משותף',
            targetCategoryId: category,
            targetLineIndex: 9,
            connectionType: 'REFERENCE',
          ),
        const UserLinkRecord(
          sourceTitle: 'בסיס',
          sourceCategoryId: 8,
          sourceIsUserBook: false,
          sourceLineIndex: 3,
          targetTitle: 'לא שייך',
          targetLineIndex: 9,
          connectionType: 'REFERENCE',
        ),
      ], source: 'ידני');
      await ucr.upsertUserLink(
        const UserLinkRecord(
          sourceTitle: 'משותף',
          sourceIsUserBook: false,
          sourceDb: 'attached',
          sourceLineIndex: 9,
          sourceLineIndexEnd: 11,
          targetTitle: 'בסיס',
          targetCategoryId: 7,
          targetLineIndex: 3,
          targetLineIndexEnd: 5,
          connectionType: 'REFERENCE',
        ),
        source: 'תיקייה',
      );

      Future<List<Link>> at(int line) => loadUserLinksForBook(
        bookTitle: 'בסיס',
        bookCategoryId: 7,
        source: BookSource.official,
        startLineIndex: line,
        endLineIndex: line,
      );
      final first = await at(3);
      expect(
        first.map((link) => (link.targetSource.wireKey, link.targetCategoryId)),
        [('d:attached', null), ('o', 12), ('o', 13)],
      );
      expect(
        linkIdentityKey((await at(5)).single),
        linkIdentityKey(first.first),
      );
      final inverse = (await load(
        'משותף',
        BookSource.attached('attached'),
        11,
        11,
      )).single;
      expect((inverse.targetCategoryId, inverse.index2End), (7, 6));
    });
  });

  group('מחזור החיים של קריאות המשתמש', () {
    final holder = UserBooksDatabaseHolder.instance;
    late Directory tempDir;
    String? previousRoot;

    setUp(() async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
      tempDir = await Directory.systemTemp.createTemp('user_links_lifecycle');
      previousRoot = AppPaths.cachedDataRootPath;
      await holder.close();
      AppPaths.debugOverrideDataRootPath(tempDir.path);
      final repo = await holder.repository;
      await _registerUserBooks(repo.database, ['מפרש']);
      await UserContentRepository(repo.database).upsertUserLink(
        const UserLinkRecord(
          sourceTitle: 'בסיס',
          sourceIsUserBook: false,
          sourceLineIndex: 1,
          targetTitle: 'מפרש',
          targetIsUserBook: true,
          targetLineIndex: 1,
          connectionType: 'COMMENTARY',
        ),
      );
    });

    tearDown(() async {
      await holder.close();
      AppPaths.debugOverrideDataRootPath(previousRoot);
      await tempDir.delete(recursive: true);
    });

    for (final entry in <String, Future<List<Object>> Function()>{
      'מפרשים': () async => (await loadUserCommentatorDetails(
        bookTitle: 'בסיס',
        bookCategoryId: null,
        source: BookSource.official,
      )).keys.toList(),
      'קישורים': () => loadUserLinksForBook(
        bookTitle: 'בסיס',
        bookCategoryId: null,
        source: BookSource.official,
        startLineIndex: 0,
        endLineIndex: 2,
      ),
    }.entries) {
      test('close ממתין לקריאת ${entry.key} שממתינה לנעילת כותב', () async {
        final connection = await (await holder.repository).database.database;
        connection.execute('PRAGMA journal_mode=DELETE');
        final path = holder.openDbPath!;
        final ready = ReceivePort();
        final writer = _holdExclusiveLock(holder.openDbPath!, ready.sendPort);
        final release = await ready.first as SendPort;
        ready.close();
        var readFinished = false;
        final read = entry.value().whenComplete(() => readFinished = true);
        final closing = holder.close();
        bool closedBeforeRead;
        try {
          closedBeforeRead = await Future.any([
            closing.then((_) => true),
            Future<bool>.delayed(
              const Duration(milliseconds: 100),
              () => false,
            ),
          ]);
        } finally {
          release.send(null);
          await writer;
        }
        expect(await read, hasLength(1));
        await closing;
        expect(closedBeforeRead, isFalse);
        expect(readFinished, isTrue);
        expect(holder.openDbPath, isNull);
        // החלפת הקובץ אחרי close חייבת לקרות בלי קורא שיפתח אותו באיחור.
        final saved = File('$path.saved');
        await File(path).rename(saved.path);
        await saved.rename(path);
        await holder.repository;
        expect(await entry.value(), hasLength(1));
      });

      test('${entry.key} מדולגים בזמן close וחוזרים אחרי פתיחה מחדש', () async {
        final finish = Completer<void>();
        final active = holder.trackRead(() => finish.future);
        final closing = holder.close();
        try {
          expect(await entry.value(), isEmpty);
        } finally {
          finish.complete();
          await Future.wait([active, closing]);
        }
        expect(await entry.value(), isEmpty);
        expect(holder.openDbPath, isNull);
        await holder.repository;
        expect(await entry.value(), hasLength(1));
      });

      test('כשל בקריאת ${entry.key} מדווח ומשחרר את close', () async {
        final connection = await (await holder.repository).database.database;
        connection.execute('DROP TABLE user_link');
        final failed = expectLater(
          entry.value(),
          throwsA(isA<SqliteException>()),
        );
        await holder.close();
        await failed;
        expect(holder.openDbPath, isNull);
      });
    }
  });

  group('dedupeUserLinks', () {
    Link link(int i1, String p2, int i2, {String type = 'COMMENTARY'}) => Link(
      heRef: 'ref',
      index1: i1,
      path2: p2,
      index2: i2,
      connectionType: type,
    );

    test('קישור דו-כיווני (forward+inverse זהים) נשמר פעם אחת', () {
      final forward = Link(
        heRef: 'הכי גרסינן מגילה ב., א',
        index1: 3,
        path2: 'הכי גרסינן מגילה',
        index2: 5,
        connectionType: 'COMMENTARY',
        targetSource: BookSource.user,
        targetCategoryId: 7,
      );
      final inverse = Link(
        heRef: 'הכי גרסינן מגילה',
        index1: 3,
        path2: 'הכי גרסינן מגילה',
        index2: 5,
        connectionType: 'COMMENTARY',
        targetSource: BookSource.user,
        targetCategoryId: 7,
      );
      final result = dedupeUserLinks([forward, inverse]);
      expect(result, hasLength(1));
      // ה-forward ראשון — ה-heRef העשיר שלו נשמר
      expect(result.single.heRef, 'הכי גרסינן מגילה ב., א');
    });

    // ⚠️ הליבה של עוגני-המילה: שתי מילים בשורת הבסיס שמפנות לאותה שורת מפרש
    // הן שני סמנים. מפתח בלי anchorStart היה משאיר אחד מהם.
    test('עוגנים שונים באותו צמד-שורות נשמרים כשניים', () {
      Link anchored(int start) => Link(
        heRef: 'מפרש א, ב',
        index1: 3,
        path2: 'מפרש',
        index2: 5,
        connectionType: 'COMMENTARY',
        anchorStart: start,
      );

      final result = dedupeUserLinks([anchored(5), anchored(40)]);
      expect(result.map((l) => l.anchorStart), [5, 40]);
    });

    test('אותו עוגן בדיוק עדיין ממוזג לאחד', () {
      Link anchored() => Link(
        heRef: 'מפרש א, ב',
        index1: 3,
        path2: 'מפרש',
        index2: 5,
        connectionType: 'COMMENTARY',
        anchorStart: 5,
      );

      expect(dedupeUserLinks([anchored(), anchored()]), hasLength(1));
    });

    test('כתובת ריקה ברשומת טווח אינה מוחקת את שם ספר היעד', () {
      Link toBook(String reference, {int? end}) => Link(
        heRef: reference,
        index1: 3,
        path2: 'מפרש',
        index2: 5,
        index2End: end,
        connectionType: 'REFERENCE',
      );
      final merged = dedupeUserLinks([toBook('מפרש'), toBook('', end: 7)]);
      expect((merged.single.heRef, merged.single.index2End), ('מפרש', 7));
    });

    test('הצד ההפוך (בלי עוגן) נבלע ברשומה המעוגנת ואינו מוצג פעמיים', () {
      final forward = Link(
        heRef: 'מפרש א, ב',
        index1: 3,
        path2: 'מפרש',
        index2: 5,
        connectionType: 'COMMENTARY',
        anchorStart: 5,
      );
      final inverse = Link(
        heRef: 'מפרש',
        index1: 3,
        path2: 'מפרש',
        index2: 5,
        connectionType: 'COMMENTARY',
      );

      final result = dedupeUserLinks([forward, inverse]);
      expect(result, hasLength(1));
      expect(result.single.anchorStart, 5);
    });

    test('אותה כותרת אך ספר אישי/רשמי או קטגוריה שונה — לא ממוזגים', () {
      Link toBook(int i1, {required bool isUser, int? categoryId}) => Link(
        heRef: 'ref',
        index1: i1,
        path2: 'משותף',
        index2: 5,
        connectionType: 'COMMENTARY',
        targetSource: BookSource.fromUserFlag(isUser),
        targetCategoryId: categoryId,
      );
      final result = dedupeUserLinks([
        toBook(3, isUser: true, categoryId: 7),
        toBook(3, isUser: false, categoryId: 7),
        toBook(3, isUser: true, categoryId: 8),
      ]);
      expect(result, hasLength(3));
    });

    test('קישורים שונים (שורה/ספר/סוג) אינם ממוזגים', () {
      final result = dedupeUserLinks([
        link(3, 'פירוש', 5),
        link(4, 'פירוש', 5),
        link(3, 'פירוש אחר', 5),
        link(3, 'פירוש', 6),
        link(3, 'פירוש', 5, type: 'REFERENCE'),
      ]);
      expect(result, hasLength(5));
    });
  });
}

/// קישור לספר אישי מוצג רק כשהספר רשום בספרייה האישית, כמו אחרי ייבוא.
Future<void> _registerUserBooks(
  MyDatabase db,
  List<String> titles, {
  int categoryId = 1,
}) async {
  final raw = await db.database;
  raw.execute('PRAGMA foreign_keys = OFF');
  for (final title in titles) {
    raw.execute(
      'INSERT INTO book (categoryId, sourceId, title) VALUES (?, 1, ?)',
      [categoryId, title],
    );
  }
}

Future<void> _holdExclusiveLock(String dbPath, SendPort ready) =>
    Isolate.run(() async {
      final release = ReceivePort();
      final db = sqlite3.open(dbPath);
      try {
        db.execute('BEGIN EXCLUSIVE');
        ready.send(release.sendPort);
        await release.first;
        db.execute('COMMIT');
      } finally {
        release.close();
        db.close();
      }
    });
