part of 'db_read_worker_test.dart';

void _providerThroughWorkerTests() {
  group('DatabaseLibraryProvider דרך ה-worker', () {
    late String dbPath;

    setUp(() async {
      dbPath = await seedDb('seforim');
      AppPaths.debugOverrideDataRootPath(path.join(tempDir.path, 'data'));
      await UserBooksDatabaseHolder.instance.close();
      await Settings.setValue<String>(
        SettingsRepository.keyDbEffectivePath,
        dbPath,
      );
      await SqliteDataProvider.instance.dispose();
      await SqliteDataProvider.instance.initialize();
    });

    tearDown(() async {
      await SqliteDataProvider.instance.dispose();
      await UserBooksDatabaseHolder.instance.close();
      AppPaths.debugOverrideDataRootPath(null);
    });

    Link link(String title, int index2, {int? index2End}) => Link(
      heRef: title,
      index1: 1,
      path2: title,
      index2: index2,
      index2End: index2End,
      connectionType: 'commentary',
      targetCategoryId: 7,
    );

    Future<void> shadowMainBookTable() async {
      final mainDb =
          await SqliteDataProvider.instance.repository!.database.database;
      mainDb.execute('PRAGMA query_only=OFF');
      mainDb.execute('CREATE TEMP TABLE book AS SELECT * FROM main.book');
      mainDb.execute('DELETE FROM temp.book');
    }

    test('שורות קישור שומרות br פנימי בשאילתת טווח', () async {
      final db = sqlite3.sqlite3.open(dbPath);
      db.execute(
        "UPDATE line SET content = ? WHERE bookId = ? AND lineIndex = ?",
        ['פירוש<br>המשך', 2, 0],
      );
      db.close();
      expect(
        await DatabaseLibraryProvider.instance.getLinkContentLines(
          link('מפרש', 1, index2End: 2),
        ),
        [
          (lineIndex: 0, content: 'פירוש<br>המשך'),
          (lineIndex: 1, content: 'פירוש 1'),
        ],
      );
    });

    test('טווח דליל שומר את האינדקסים המקוריים ולא מזיז נתוני הערות', () async {
      final db = sqlite3.sqlite3.open(dbPath);
      db.execute('DELETE FROM line WHERE bookId = 2 AND lineIndex = 1');
      db.close();
      final lines = await DatabaseLibraryProvider.instance.getLinkContentLines(
        link('מפרש', 1, index2End: 3),
      );
      expect(lines, [
        (lineIndex: 0, content: 'פירוש 0'),
        (lineIndex: 2, content: 'פירוש 2'),
      ]);
      expect(
        await DatabaseLibraryProvider.instance.getLinkContent(
          link('מפרש', 2, index2End: 3),
        ),
        'שגיאה: אינדקס מחוץ לטווח',
      );
    });

    test('getLinkContent מחזיר את אותן מחרוזות כמו קודם', () async {
      final provider = DatabaseLibraryProvider.instance;
      expect(await provider.getLinkContent(link('מפרש', 2)), 'פירוש 1');
      expect(
        await provider.getLinkContent(link('מפרש', 1, index2End: 2)),
        'פירוש 0<br>פירוש 1',
      );
      expect(
        await provider.getLinkContent(link('מפרש', 9)),
        'שגיאה: אינדקס מחוץ לטווח',
      );
      expect(
        await provider.getLinkContent(link('לא קיים', 1)),
        'שגיאה: הספר לא נמצא במסד הנתונים',
      );
    });
    test('getLinkContent שומר על התוכן אחרי timeout של ה-worker', () async {
      DbReadWorker.stallTimeout = Duration.zero;
      final provider = DatabaseLibraryProvider.instance;
      expect(await provider.getLinkContent(link('מפרש', 2)), 'פירוש 1');
    });

    test('רשימת המפרשים בפתיחת ספר נשלפת ב-worker', () async {
      addCommentaryLink(dbPath);
      await shadowMainBookTable();
      final repository = TextBookRepository(
        fileSystem: FileSystemData.instance,
      );
      final before = DbReadWorker.sentMessageCount;
      final detailed = await repository.getCommentatorsDetailed(
        TextBook(id: 1, title: 'בראשית', categoryId: 7),
      );
      expect([for (final c in detailed.commentators) c.title], ['מפרש']);
      expect(detailed.commentators.single.linkCount, 1);
      expect(
        DbReadWorker.sentMessageCount - before,
        2,
        reason: 'גם איתור הספר וגם שליפת המפרשים רצים ב-worker',
      );
    });

    test('רשימת המפרשים לא רצה על ה-UI isolate כשה-worker אינו זמין', () async {
      addCommentaryLink(dbPath);
      final repository = TextBookRepository(
        fileSystem: FileSystemData.instance,
      );
      // טבלת temp מסתירה את link בחיבור הראשי בלבד: שאילתה עליו מחזירה ריק.
      final mainDb =
          await SqliteDataProvider.instance.repository!.database.database;
      mainDb.execute('PRAGMA query_only=OFF');
      mainDb.execute('CREATE TEMP TABLE link AS SELECT * FROM main.link');
      mainDb.execute('DELETE FROM temp.link');
      DbReadWorker.stallTimeout = Duration.zero;

      final detailed = await repository.getCommentatorsDetailed(
        TextBook(id: 1, title: 'בראשית', categoryId: 7),
      );
      expect([for (final c in detailed.commentators) c.title], ['מפרש']);
    });

    test('heRef של ספר רשמי נקרא ב-worker, לא בחיבור הראשי', () async {
      // טבלת temp מסתירה את line בחיבור הראשי בלבד: שאילתה עליו מחזירה null.
      final mainDb =
          await SqliteDataProvider.instance.repository!.database.database;
      mainDb.execute('PRAGMA query_only=OFF');
      mainDb.execute('CREATE TEMP TABLE line AS SELECT * FROM main.line');
      mainDb.execute('DELETE FROM temp.line');
      final before = DbReadWorker.sentMessageCount;

      final book = TextBook(id: 1, title: 'בראשית', categoryId: 7);
      expect(await heRefFromDbLine(book, 3), 'בראשית א, 4');
      expect(DbReadWorker.sentMessageCount - before, 1);
    });

    test('heRef מחזיר את כתובות המסד גם אם הן כוללות מספר בלבד', () async {
      final db = sqlite3.sqlite3.open(dbPath);
      db.execute("UPDATE line SET heRef = 'מפרש 3' WHERE id = 202");
      db.close();

      final commentary = TextBook(id: 2, title: 'מפרש', categoryId: 7);
      expect(await heRefFromDbLine(commentary, 2), 'מפרש 3');
      expect(await heRefFromDbLine(commentary, 1), 'מפרש א, 2');
    });

    test('סימניה מעדיפה דף ושומרת מספר שורה כשיש רק שם ספר', () async {
      final db = sqlite3.sqlite3.open(dbPath);
      try {
        db.execute("UPDATE line SET heRef = 'מפרש 2' WHERE id = 201");
        db.execute("UPDATE line SET heRef = 'מפרש 3' WHERE id = 202");
        db.execute(
          "INSERT INTO tocText (id, text) VALUES (3, 'מפרש'), (4, 'דף יג:')",
        );
        db.execute(
          'INSERT INTO tocEntry (id, bookId, parentId, textId, level, lineIndex) '
          'VALUES (3, 2, NULL, 3, 1, 0), (4, 2, 3, 4, 2, 2)',
        );
        db.execute(
          'INSERT INTO line_toc (lineId, tocEntryId) VALUES (201, 3), (202, 4)',
        );
      } finally {
        db.close();
      }

      final book = TextBook(id: 2, title: 'מפרש', categoryId: 7);
      for (final (index, ref) in [(1, 'מפרש 2'), (2, 'מפרש, דף יג:')]) {
        final tab = TextBookTab(book: book, index: index);
        addTearDown(tab.dispose);
        final bookmark = await bookmarkFromReadingTab(
          tab,
          useStoredPositionFallback: true,
        );
        expect(bookmark?.ref, ref);
        expect(bookmark?.index, index);
      }
    });

    // בספרייה 44: "רבינו חננאל בן שמואל על עירובין 123" בספר "רבנו חננאל...",
    // ב-51 ספרים שכתיב השם ב-heRef שונה משם הספר.
    test('מספר שורה בכתיב אחר של שם הספר אינו מחליף את הדף', () async {
      final db = sqlite3.sqlite3.open(dbPath);
      try {
        db.execute("UPDATE line SET heRef = 'מפירוש 3' WHERE id = 202");
        db.execute(
          "INSERT INTO tocText (id, text) VALUES (3, 'מפרש'), (4, 'דף יג:')",
        );
        db.execute(
          'INSERT INTO tocEntry (id, bookId, parentId, textId, level, lineIndex) '
          'VALUES (3, 2, NULL, 3, 1, 0), (4, 2, 3, 4, 2, 2)',
        );
        db.execute(
          'INSERT INTO line_toc (lineId, tocEntryId) VALUES (201, 3), (202, 4)',
        );
      } finally {
        db.close();
      }

      final book = TextBook(id: 2, title: 'מפרש', categoryId: 7);
      final tab = TextBookTab(book: book, index: 2);
      addTearDown(tab.dispose);
      final bookmark = await bookmarkFromReadingTab(
        tab,
        useStoredPositionFallback: true,
      );
      expect(bookmark?.ref, 'מפרש, דף יג:');
    });

    test('סימניה משמרת כותרת ממוספרת בספר אישי', () async {
      final repo = await UserBooksDatabaseHolder.instance.repository;
      final db = await repo.database.database;
      db.execute(
        "INSERT INTO book (id, categoryId, sourceId, title) VALUES (1, 1, 1, 'ספר אישי')",
      );
      db.execute(
        'INSERT INTO line (id, bookId, lineIndex, content, heRef) '
        "VALUES (1, 1, 0, '<h1>ספר אישי 1</h1>', 'ספר אישי 1')",
      );
      final book = TextBook(id: 1, title: 'ספר אישי', source: BookSource.user);
      final tab = TextBookTab(book: book, index: 0);
      addTearDown(tab.dispose);

      expect(await heRefFromDbLine(book, 0), 'ספר אישי 1');
      final bookmark = await bookmarkFromReadingTab(
        tab,
        useStoredPositionFallback: true,
      );
      expect(bookmark?.ref, 'ספר אישי 1');
    });

    test('כותרות ספרי המסד נטענות ב-worker', () async {
      final provider = DatabaseLibraryProvider.instance..clearCache();
      final before = DbReadWorker.sentMessageCount;
      final keys = await provider.getDatabaseOnlyBookTitles();
      expect(keys, hasLength(3));
      expect(keys.any((key) => key.contains('בראשית')), isTrue);
      expect(DbReadWorker.sentMessageCount - before, 1);
    });

    test('קריאות קרות במקביל חולקות טעינה אחת של מפתחות הספרים', () async {
      final provider = DatabaseLibraryProvider.instance..clearCache();
      addTearDown(provider.clearCache);
      final before = DbReadWorker.sentMessageCount;

      final results = await Future.wait(
        List.generate(3, (_) => provider.getAvailableBookKeys()),
      );
      expect(results.first, hasLength(3));
      expect(results.skip(1), everyElement(same(results.first)));
      expect(DbReadWorker.sentMessageCount - before, 1);
      expect(await provider.getDatabaseOnlyBookTitles(), hasLength(3));
      expect(DbReadWorker.sentMessageCount - before, 1);
    });

    test('איפוס מטמון מעביר קריאות ממתינות לטעינה העדכנית', () async {
      final provider = DatabaseLibraryProvider.instance..clearCache();
      addTearDown(provider.clearCache);
      final before = DbReadWorker.sentMessageCount;
      final obsolete = provider.getAvailableBookKeys();
      provider.clearCache();
      final current = provider.getAvailableBookKeys();

      final results = await Future.wait([obsolete, current]);
      expect(results.last, hasLength(3));
      expect(results.first, results.last);
      expect(DbReadWorker.sentMessageCount - before, 1);
    });

    test('כשל בטעינה משותפת אינו מונע טעינה חוזרת', () async {
      final provider = DatabaseLibraryProvider.instance..clearCache();
      addTearDown(provider.clearCache);
      final oldLimit = DbReadWorker.maxPendingRequestBytes;
      DbReadWorker.maxPendingRequestBytes = 0;
      try {
        await Future.wait([
          expectLater(
            provider.getAvailableBookKeys(),
            throwsA(isA<DbReadWorkerBusy>()),
          ),
          expectLater(
            provider.getDatabaseOnlyBookTitles(),
            throwsA(isA<DbReadWorkerBusy>()),
          ),
        ]);
      } finally {
        DbReadWorker.maxPendingRequestBytes = oldLimit;
      }

      expect(await provider.getAvailableBookKeys(), hasLength(3));
    });

    test('המפרשים הנוספים על שורה נשלפים ב-worker', () async {
      addCommentaryLink(dbPath);
      await shadowMainBookTable();
      final repository = TextBookRepository(
        fileSystem: FileSystemData.instance,
      );
      final before = DbReadWorker.sentMessageCount;
      final links = await repository.getSiblingCommentaries(
        sourceBookTitle: 'בראשית',
        sourceCategoryId: 7,
        sourceLineIndex: 1,
        currentBookTitle: 'אחר',
        currentCategoryId: 7,
      );
      expect([for (final link in links) link.path2], ['מפרש']);
      expect(links.single.index2, 2);
      expect(
        DbReadWorker.sentMessageCount - before,
        4,
        reason: 'איתור המקור, שני נסיונות לאיתור הספר החסר ושאילתת הקישורים',
      );
    });

    test(
      'המפרשים הנוספים לא רצים על ה-UI isolate כשה-worker אינו זמין',
      () async {
        addCommentaryLink(dbPath);
        final repository = TextBookRepository(
          fileSystem: FileSystemData.instance,
        );
        // טבלת temp מסתירה את link בחיבור הראשי בלבד: שאילתה עליו מחזירה ריק.
        final mainDb =
            await SqliteDataProvider.instance.repository!.database.database;
        mainDb.execute('PRAGMA query_only=OFF');
        mainDb.execute('CREATE TEMP TABLE link AS SELECT * FROM main.link');
        mainDb.execute('DELETE FROM temp.link');
        DbReadWorker.stallTimeout = Duration.zero;

        final links = await repository.getSiblingCommentaries(
          sourceBookTitle: 'בראשית',
          sourceCategoryId: 7,
          sourceLineIndex: 1,
          currentBookTitle: 'אחר',
          currentCategoryId: 7,
        );
        expect([for (final link in links) link.path2], ['מפרש']);
      },
    );

    test('מפרשים נוספים: התצוגה המקדימה מציגה את כל קטעי המפרש על שורת המקור '
        '(issue #3026)', () async {
      final db = sqlite3.sqlite3.open(dbPath);
      for (var i = 3; i < 12; i++) {
        db.execute(
          'INSERT INTO line (id, bookId, lineIndex, content) '
          'VALUES (?, 2, ?, ?)',
          [200 + i, i, 'פירוש $i'],
        );
      }
      db.execute(
        "INSERT INTO connection_type (name) SELECT 'COMMENTARY' WHERE NOT "
        "EXISTS (SELECT 1 FROM connection_type WHERE name = 'COMMENTARY')",
      );
      // שורת מקור 1: ס"ק צמודים, ביניהם שורת הפרדה. שורת מקור 2: בין שני ס"ק
      // שלה ס"ק של שורה 3. שורת מקור 4: ס"ק ועוד אחד רחוק ממנו.
      for (final (sourceLine, targetLine) in [
        (101, 200),
        (101, 201),
        (101, 203),
        (102, 204),
        (102, 206),
        (103, 205),
        (104, 207),
        (104, 211),
      ]) {
        db.execute(
          'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, '
          'targetBookId, connectionTypeId) SELECT 1, ?, ?, 2, id '
          "FROM connection_type WHERE name = 'COMMENTARY'",
          [sourceLine, targetLine],
        );
      }
      db.close();
      final repository = TextBookRepository(
        fileSystem: FileSystemData.instance,
      );

      Future<String> preview(int sourceLineIndex) async {
        final links = await repository.getSiblingCommentaries(
          sourceBookTitle: 'בראשית',
          sourceCategoryId: 7,
          sourceLineIndex: sourceLineIndex,
          currentBookTitle: 'אחר',
          currentCategoryId: 7,
        );
        return DatabaseLibraryProvider.instance.getLinkContent(links.single);
      }

      expect(await preview(1), 'פירוש 0<br>פירוש 1<br>פירוש 2<br>פירוש 3');
      expect(await preview(2), 'פירוש 4');
      expect(await preview(4), 'פירוש 7');
    });

    test('טווחי טקסט וקישורים נטענים דרך ה-worker', () async {
      final provider = DatabaseLibraryProvider.instance;
      final before = DbReadWorker.sentMessageCount;
      final range = await provider.getBookTextRange(
        'בראשית',
        7,
        'txt',
        startLine: 0,
        endLine: 1,
      );
      expect(range?.lines, ['שורה 0', 'שורה 1']);
      final links = await provider.getLinksForBookRange(
        'בראשית',
        7,
        'txt',
        startLineIndex: 0,
        endLineIndex: 4,
      );
      expect(links.single.path2, 'מפרש');
      expect(links.single.index1, 3);
      expect(DbReadWorker.sentMessageCount - before, greaterThanOrEqualTo(2));
    });

    test(
      'השהיה לכתיבה חיצונית סוגרת את ה-worker יחד עם החיבור הראשי',
      () async {
        final provider = DatabaseLibraryProvider.instance;
        expect(await provider.getLinkContent(link('מפרש', 2)), 'פירוש 1');

        await SqliteDataProvider.instance.closeForExternalWrite();
        await File(dbPath).delete();
        await SqliteDataProvider.instance.reopenAfterExternalWrite(
          reopenDatabase: false,
        );
      },
    );

    test(
      'an unreleased read stays suspended when releaseOnFailure is false',
      () async {
        final provider = DatabaseLibraryProvider.instance;
        expect(await provider.getLinkContent(link('מפרש', 2)), isNotEmpty);

        // גם כשל ב-assert לא ישאיר שער כתיבה סגור לבדיקות הבאות.
        addTearDown(
          () => SqliteDataProvider.instance.reopenAfterExternalWrite(
            reopenDatabase: false,
          ),
        );
        final release = Completer<void>();
        final reading = DbReadWorker.trackTemporaryRead(() => release.future)
            .then<Object?>((_) => null, onError: (Object error) => error);
        DbReadWorker.lifecycleCommandTimeout = Duration.zero;
        try {
          await expectLater(
            SqliteDataProvider.instance.closeForExternalWrite(
              releaseOnFailure: false,
            ),
            throwsA(isA<DbReadWorkerNotReleased>()),
          );
        } finally {
          DbReadWorker.lifecycleCommandTimeout = const Duration(seconds: 4);
          release.complete();
          await reading;
        }
        await expectLater(
          DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית')),
          throwsA(isA<DbReadWorkerSuspended>()),
        );

        await SqliteDataProvider.instance.reopenAfterExternalWrite();
        expect(
          await DbReadWorker.request(
            'textRange',
            textRangeArgs(dbPath, 'בראשית'),
          ),
          isNotNull,
        );
      },
    );

    test('קטלוג אחרי timeout אינו חוזר לחיבור ה-UI', () async {
      final provider = DatabaseLibraryProvider.instance;
      provider.clearCache();
      final mainDb =
          await SqliteDataProvider.instance.repository!.database.database;
      mainDb.execute('PRAGMA query_only=OFF');
      mainDb.execute('CREATE TEMP TABLE book AS SELECT * FROM main.book');
      mainDb.execute('DELETE FROM temp.book');
      DbReadWorker.stallTimeout = Duration.zero;
      final keys = await provider.getAvailableBookKeys();
      expect(keys.map((key) => key.title), containsAll(['בראשית', 'מפרש']));
      provider.clearCache();
    });

    test('עומס זמני אינו ספר ריק ואינו עוקף admission בקריאה ישירה', () async {
      final provider = DatabaseLibraryProvider.instance;
      addTearDown(provider.clearCache);
      final sqlite = SqliteDataProvider.instance;
      final repository = TextBookRepository(
        fileSystem: FileSystemData.instance,
      );
      final book = TextBook(id: 1, title: 'בראשית', categoryId: 7);
      final reads = <Future<Object?> Function()>[
        () => provider.getBookTextRange(
          'בראשית',
          7,
          'txt',
          startLine: 0,
          endLine: 2,
        ),
        () => repository.getBookContentRange(book, startLine: 0, endLine: 2),
        () => sqlite.getBookTextRangeFromDb(
          'בראשית',
          startLine: 0,
          endLine: 2,
          categoryId: 7,
          fileType: 'txt',
        ),
        () => sqlite.getBookTextFromDb('בראשית', 7, 'txt'),
        () => sqlite.getBookTextBytesFromDb('בראשית', 7, 'txt'),
        () => provider.getBookText('בראשית', 7, 'txt'),
        () => provider.getLinkContent(link('מפרש', 2)),
        () => provider.getLinkContentLines(link('מפרש', 2)),
        () => provider.getAvailableBookKeys(),
        () => provider.getDatabaseOnlyBookTitles(),
      ];
      for (final read in reads) {
        provider.clearCache();
        DbReadWorker.maxPendingWorkerReads = 0;
        await expectLater(read(), throwsA(isA<DbReadWorkerBusy>()));
        expect(DbReadWorker.resourceUsage.activeFallbackReads, 0);
        DbReadWorker.maxPendingWorkerReads = 64;
        expect(await read(), isNotNull);
      }
    });

    test(
      'a failed close releases the external write gate by default',
      () async {
        final provider = DatabaseLibraryProvider.instance;
        expect(await provider.getLinkContent(link('מפרש', 2)), isNotEmpty);

        final release = Completer<void>();
        final reading = DbReadWorker.trackTemporaryRead(() => release.future)
            .then<Object?>((_) => null, onError: (Object error) => error);
        DbReadWorker.lifecycleCommandTimeout = Duration.zero;
        try {
          await expectLater(
            SqliteDataProvider.instance.closeForExternalWrite(),
            throwsA(isA<DbReadWorkerNotReleased>()),
          );
        } finally {
          DbReadWorker.lifecycleCommandTimeout = const Duration(seconds: 4);
          release.complete();
          await reading;
        }

        expect(SqliteDataProvider.instance.isClosedForExternalWrite, isFalse);
      },
    );
  });
}
