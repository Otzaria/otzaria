part of 'db_read_worker_test.dart';

void _queryTests() {
  test('תוכן קישור, נתיב כותרות ו-heRef מה-worker זהים למסלול הישיר', () async {
    final dbPath = await seedDb('seforim');

    final direct = await onDirectConnection(dbPath, (repo) async {
      return [
        await linkContentFromDbLines(repo, 2, 1, null),
        await linkContentFromDbLines(repo, 2, 1, 3),
        await linkContentFromDbLines(repo, 2, 99, null),
        await repo.getLineBreadcrumb(1, 3),
        await repo.getLineBreadcrumb(1, 0),
        await repo.getLineHeRef(1, 3),
      ];
    });
    expect(direct.take(3), [
      'פירוש 0',
      'פירוש 0<br>פירוש 1<br>פירוש 2',
      'שגיאה: אינדקס מחוץ לטווח',
    ]);

    final viaWorker = await Future.wait([
      DbReadWorker.batched('linkContent', linkArgs(dbPath, 'מפרש', 1)),
      DbReadWorker.batched('linkContent', linkArgs(dbPath, 'מפרש', 1, 3)),
      DbReadWorker.batched('linkContent', linkArgs(dbPath, 'מפרש', 99)),
      DbReadWorker.batched('breadcrumb', {
        'dbPath': dbPath,
        'bookId': 1,
        'lineIndex': 3,
      }),
      DbReadWorker.batched('breadcrumb', {
        'dbPath': dbPath,
        'bookId': 1,
        'lineIndex': 0,
      }),
      DbReadWorker.batched('heRef', {
        'dbPath': dbPath,
        'bookId': 1,
        'lineIndex': 3,
      }),
    ]);
    expect([
      for (final r in viaWorker.take(3)) (r! as Map)['content'],
      ...viaWorker.skip(3),
    ], direct);
  });

  test('מפרשי ספר מה-worker זהים לשאילתה הישירה', () async {
    final dbPath = await seedDb('seforim');
    addCommentaryLink(dbPath);
    final direct = await onDirectConnection(
      dbPath,
      (repo) => repo.database.linkDao.selectCommentatorsByBook(1),
    );
    expect([for (final row in direct) row['targetBookTitle']], ['מפרש']);

    expect(
      await DbReadWorker.request('commentatorsByBook', {
        'dbPath': dbPath,
        'bookId': 1,
      }),
      direct,
    );
  });

  test('קטלוג הספרים מה-worker זהה לשאילתה הישירה', () async {
    final dbPath = await seedDb('seforim');
    final direct = await onDirectConnection(
      dbPath,
      (repo) async => (
        books: await repo.getAllBooksLean(),
        categories: await repo.getAllCategories(),
      ),
    );
    expect(direct.books.map((b) => b.title), ['בראשית', 'מפרש', 'ספר גדול']);

    final viaWorker = await DbReadWorker.request('bookCatalog', {
      'dbPath': dbPath,
    }) as ({List<db_models.Book> books, List<db_models.Category> categories});
    expect(viaWorker.books, direct.books);
    expect(viaWorker.categories, direct.categories);
  });

  test('מפרשים נוספים על שורה מה-worker זהים לשאילתה הישירה', () async {
    final dbPath = await seedDb('seforim');
    addCommentaryLink(dbPath);
    final args = {
      'bookId': 1,
      'bookTitle': 'בראשית',
      'lineIndex': 2,
      'excludeBookId': -1,
    };
    final direct = await onDirectConnection(
      dbPath,
      (repo) => repo.getSiblingCommentaryLinkRowsForLine(
        bookId: 1,
        bookTitle: 'בראשית',
        lineIndex: 2,
        excludeBookId: -1,
      ),
    );
    expect([for (final row in direct) row['targetBookTitle']], ['מפרש']);

    expect(
      await DbReadWorker.request('siblingCommentaryRows', {
        ...args,
        'dbPath': dbPath,
      }),
      direct,
    );
  });

  for (final (lineIndex, expectedPlan) in [(2, 'range'), (0, 'book')]) {
    test(
      'fallback שומר את בחירת שאילתת הטווח של המסד הרשמי ($expectedPlan)',
      () async {
        final dbPath = await seedDb('seforim');
        addCommentaryLink(dbPath);
        final db = sqlite3.sqlite3.open(dbPath);
        try {
          db.execute("INSERT INTO tocText (id, text) VALUES (3, 'פרק ב')");
          db.execute(
            'INSERT INTO tocEntry (id, bookId, parentId, textId, level, lineIndex) '
            'VALUES (3, 1, 1, 3, 1, 4)',
          );
        } finally {
          db.close();
        }
        final originalQueries = QueryLoader.cacheSnapshot;
        final markedQueries = QueryLoader.cacheSnapshot;
        final links = markedQueries['LinkQueries.sq']!;
        for (final suffix in ['', 'Official']) {
          final name = 'selectCommentaryLinksByLineRange$suffix';
          // מזהים את ה-SQL שנבחר בלי לשנות את הסינון או למדוד זמן ריצה.
          links[name] = links[name]!.replaceFirst(
            'SELECT ',
            "SELECT '${suffix.isEmpty ? 'book' : 'range'}' AS queryPlan, ",
          );
        }
        QueryLoader.seedCache(markedQueries);
        try {
          final args = <String, Object?>{
            'dbPath': dbPath,
            'bookId': 1,
            'bookTitle': 'בראשית',
            'lineIndex': lineIndex,
            'excludeBookId': -1,
          };
          final workerRows =
              await DbReadWorker.request('siblingCommentaryRows', args) as List;
          expect(workerRows.single['queryPlan'], expectedPlan);
          expect(workerRows.single['targetBookTitle'], 'מפרש');

          DbReadWorker.stallTimeout = Duration.zero;
          final fallbackRows =
              await DbReadWorker.batched('siblingCommentaryRows', args) as List;
          expect(fallbackRows, workerRows);
        } finally {
          QueryLoader.seedCache(originalQueries);
        }
      },
    );
  }

  test('ברירות המחדל ב-worker וב-fallback זהות לשאילתה הישירה', () async {
    final dbPath = await seedDb('seforim');
    final db = sqlite3.sqlite3.open(dbPath);
    try {
      db.execute(
        "INSERT INTO category (id, title, level) VALUES (8, 'אחר', 0)",
      );
      db.execute(
        'INSERT INTO book (id, categoryId, sourceId, title) '
        "VALUES (4, 8, 1, 'בראשית')",
      );
      db.execute(
        'INSERT INTO default_commentator (bookId, commentatorBookId, '
        'position) VALUES (1, 3, 3), (1, 2, 0), (4, 3, 2)',
      );
      db.execute(
        'INSERT INTO default_targum (bookId, targumBookId, position) '
        'VALUES (1, 2, 1), (1, 3, 0)',
      );
    } finally {
      db.close();
    }
    Future<DefaultCommentatorRows> direct(int bookId) => onDirectConnection(
      dbPath,
      (repo) async => (
        commentators: await repo.database.linkDao.selectDefaultCommentators(
          bookId,
        ),
        targums: await repo.database.linkDao.selectDefaultTargums(bookId),
      ),
    );
    final first = await direct(1);
    final otherCategory = await direct(4);
    expect(first.commentators, [
      {'targetBookTitle': 'מפרש', 'position': 0, 'targetBookId': 2},
      {'targetBookTitle': 'ספר גדול', 'position': 3, 'targetBookId': 3},
    ]);
    expect(first.targums, [
      {'targetBookTitle': 'ספר גדול', 'position': 0},
      {'targetBookTitle': 'מפרש', 'position': 1},
    ]);

    Future<void> verifyDefaults() async {
      for (final (title, categoryId, expected) in [
        ('בראשית', 7, first),
        ('בראשית', 8, otherCategory),
        ('בראשית', -1, first),
        ('ספר חסר', 7, null),
      ]) {
        final rows = await DbReadWorker.readBooks(
          dbPath,
          BookReadOperation.defaultCommentators,
          [title, categoryId],
          includeRelations: false,
        ) as DefaultCommentatorRows?;
        expect(rows?.commentators, expected?.commentators);
        expect(rows?.targums, expected?.targums);
      }
    }

    await verifyDefaults();
    DbReadWorker.stallTimeout = Duration.zero;
    await verifyDefaults();
  });

  test('ברירות מחדל במסד בלי טבלת מפרשים ובלי עמודת קטגוריה', () async {
    final dbPath = path.join(tempDir.path, 'minimal-defaults.db');
    final db = sqlite3.sqlite3.open(dbPath);
    try {
      db.execute('CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT)');
      db.execute("INSERT INTO book VALUES (1, 'בראשית'), (2, 'תרגום')");
      db.execute(
        'CREATE TABLE default_targum (bookId INTEGER, targumBookId INTEGER, '
        'position INTEGER)',
      );
      db.execute('INSERT INTO default_targum VALUES (1, 2, 0)');
    } finally {
      db.close();
    }
    final rows = await DbReadWorker.readBooks(
      dbPath,
      BookReadOperation.defaultCommentators,
      ['בראשית', 7],
      includeRelations: false,
    ) as DefaultCommentatorRows;
    expect(rows.commentators, isEmpty);
    expect(rows.targums, [
      {'targetBookTitle': 'תרגום', 'position': 0},
    ]);
  });

  test('ספר שאינו ברשמי מוחזר למסלול הישיר ולא כשגיאה', () async {
    final dbPath = await seedDb('seforim');
    expect(
      await DbReadWorker.batched('linkContent', linkArgs(dbPath, 'אין', 1)),
      {'fallback': true},
    );
  });

  test('כשל ב-worker נרשם ב-errors.txt פעם אחת לכל סוג, עם stack', () async {
    final dbPath = await seedDb('seforim');
    AppPaths.debugOverrideDataRootPath(path.join(tempDir.path, 'data'));
    DbReadWorker.logFailuresInDebug = true;
    DbReadWorker.resetLoggedFailuresForTesting();
    addTearDown(() {
      DbReadWorker.logFailuresInDebug = false;
      DbReadWorker.resetLoggedFailuresForTesting();
      AppPaths.debugOverrideDataRootPath(null);
    });
    final badCommentators = {'dbPath': dbPath, 'bookId': 'x'};
    final badLink = {...linkArgs(dbPath, 'מפרש', 1), 'index2': 'x'};

    for (var i = 0; i < 2; i++) {
      await expectLater(
        DbReadWorker.request('commentatorsByBook', badCommentators),
        throwsStateError,
      );
      await expectLater(
        DbReadWorker.batched('linkContent', badLink),
        throwsStateError,
      );
    }

    await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));
    final log = await ErrorLogFile.resolveFile().readAsString();
    expect('DB read worker failure'.allMatches(log), hasLength(2));
    expect(log, contains('Method: commentatorsByBook'));
    expect(log, contains('Connection: db_read_worker'));
    expect(log, contains('Method: linkContent'));
    expect(log, contains('Connection: one-shot isolate'));
    expect(log, contains('Database: $dbPath'));
    expect(log, contains('bookId=x'));
    expect('Stack:'.allMatches(log), hasLength(2));
  });

  test('פתיחה מחדש משמרת סימון פגימה', () async {
    final validPath = await seedDb('seforim');
    final corruptPath = await seedDb('corrupt');
    // דף הכותרת נשאר שלם, וכל שאר הדפים נדרסים.
    final bytes = File(corruptPath).readAsBytesSync();
    final pageSize = bytes[16] << 8 | bytes[17];
    bytes.fillRange(pageSize, bytes.length, 0xA5);
    File(corruptPath).writeAsBytesSync(bytes);
    addTearDown(() => DbReadWorker.corruptDatabaseDetected.value = false);

    await expectLater(
      DbReadWorker.request('commentatorsByBook', {
        'dbPath': validPath,
        'bookId': 'x',
      }),
      throwsStateError,
    );
    expect(DbReadWorker.corruptDatabaseDetected.value, isFalse);

    await expectLater(
      DbReadWorker.request('commentatorsByBook', {
        'dbPath': corruptPath,
        'bookId': 1,
      }),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('SqliteException(11)'),
        ),
      ),
    );
    expect(DbReadWorker.corruptDatabaseDetected.value, isTrue);

    await DbReadWorker.suspendForExternalWrite();
    await DbReadWorker.resumeAfterExternalWrite();
    expect(DbReadWorker.corruptDatabaseDetected.value, isTrue);
  });

  test('בקשות של אותו סבב נשלחות ל-worker כהודעה אחת', () async {
    final dbPath = await seedDb('seforim');
    // מעלה את ה-worker, כדי שה-spawn לא ייספר.
    await DbReadWorker.batched('linkContent', linkArgs(dbPath, 'מפרש', 1));

    final before = DbReadWorker.sentMessageCount;
    final results = await Future.wait([
      for (var i = 1; i <= 3; i++)
        DbReadWorker.batched('linkContent', linkArgs(dbPath, 'מפרש', i)),
    ]);
    expect(DbReadWorker.sentMessageCount - before, 1);
    expect(
      [for (final r in results) (r! as Map)['content']],
      ['פירוש 0', 'פירוש 1', 'פירוש 2'],
    );
  });

  test(
    'timeout של אצווה קורא תוכן, כותרת ו-heRef מחוץ ל-worker ומשחרר את הקובץ',
    () async {
      final dbPath = await seedDb('seforim');
      final expectedBreadcrumb = await onDirectConnection(
        dbPath,
        (repo) => repo.getLineBreadcrumb(1, 3),
      );
      final expectedHeRef = await onDirectConnection(
        dbPath,
        (repo) => repo.getLineHeRef(1, 3),
      );
      DbReadWorker.stallTimeout = Duration.zero;

      final results = await Future.wait([
        DbReadWorker.batched('linkContent', linkArgs(dbPath, 'מפרש', 2)),
        DbReadWorker.batched('breadcrumb', {
          'dbPath': dbPath,
          'bookId': 1,
          'lineIndex': 3,
        }),
        DbReadWorker.batched('heRef', {
          'dbPath': dbPath,
          'bookId': 1,
          'lineIndex': 3,
        }),
      ]);

      expect((results.first as Map)['content'], 'פירוש 1');
      expect(results[1], expectedBreadcrumb);
      expect(results.last, expectedHeRef);
      expect(await DbReadWorker.suspendForExternalWrite(), isTrue);
      await File(dbPath).delete();
    },
  );

  test('כשל בהחלפת מסד באצוות fallback אינו מזהם את הפריט הבא', () async {
    final dbPath = await seedDb('seforim');
    final missingPath = path.join(tempDir.path, 'missing.db');
    final results = await Future.wait([
      for (final targetPath in [dbPath, missingPath, dbPath])
        DbReadWorker.batched('heRef', {
          'dbPath': targetPath,
          'bookId': 1,
          'lineIndex': 3,
        }).then<Object?>((value) => value, onError: (Object error) => error),
    ]);

    expect(results.first, 'בראשית א, 4');
    expect(results[1], isA<StateError>());
    expect(results.last, 'בראשית א, 4');
    expect(await DbReadWorker.suspendForExternalWrite(), isTrue);
    await File(dbPath).delete();
  });

  test('טווחי טקסט וקישורים מה-worker זהים לפונקציה על חיבור חדש', () async {
    final dbPath = await seedDb('seforim');
    final linksArgs = {
      'dbPath': dbPath,
      'title': 'בראשית',
      'categoryId': 7,
      'fileType': 'txt',
      'startLineIndex': 0,
      'endLineIndex': 4,
      'targetBookTitles': null,
    };

    final direct = await onDirectConnection(dbPath, (repo) async {
      final db = await repo.database.database;
      final connection = (db: db, capabilities: DbCapabilities.probe(db));
      return (
        text: runRangeRequestOnConnection(
          'textRange',
          textRangeArgs(dbPath, 'בראשית'),
          connection,
        ),
        links: runRangeRequestOnConnection('linksRange', linksArgs, connection),
      );
    });

    final text = await DbReadWorker.request(
      'textRange',
      textRangeArgs(dbPath, 'בראשית'),
    ) as ({int startLine, int endLine, int totalLines, List<String> lines});
    final expected =
        direct.text!
            as ({
              int startLine,
              int endLine,
              int totalLines,
              List<String> lines,
            });
    expect(text.lines, ['שורה 1', 'שורה 2', 'שורה 3']);
    expect(text.lines, expected.lines);
    expect(
      (text.startLine, text.endLine, text.totalLines),
      (expected.startLine, expected.endLine, expected.totalLines),
    );

    final links = await DbReadWorker.request('linksRange', linksArgs);
    expect(links, hasLength(1));
    expect(links, direct.links);
  });

  test('טווח וקישור מתקדמים בזמן שקריאת ספר שלם ממתינה', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    final full = await pausedBookRead(dbPath);
    var finished = false;
    final result = full.result.whenComplete(() => finished = true);
    try {
      expect(
        await DbReadWorker.request(
          'textRange',
          textRangeArgs(dbPath, 'בראשית'),
        ),
        isNotNull,
      );
      expect(
        await DbReadWorker.batched('linkContent', linkArgs(dbPath, 'מפרש', 2)),
        {'content': 'פירוש 1'},
      );
      expect(finished, isFalse);
    } finally {
      full.release.send(null);
    }
    expect(await result, isA<TransferableBookContent>());
  });

  test('dispose מסיים קריאת SQLite פעילה ו-worker חדש יכול לקרוא', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    final exitPort = ReceivePort();
    final exits = StreamIterator<Object?>(exitPort);
    final previousSetUp = DbReadWorker.workerSetUpForTesting;
    final previousCheckpoint = DbReadWorker.bookReadCheckpointPort;
    addTearDown(() async {
      DbReadWorker.disposeForTesting();
      DbReadWorker.workerSetUpForTesting = previousSetUp;
      DbReadWorker.bookReadCheckpointPort = previousCheckpoint;
      await exits.cancel();
      exitPort.close();
    });
    DbReadWorker.workerSetUpForTesting = _observeWorkerExit(
      exitPort.sendPort,
      previousSetUp,
    );

    // המחסום מגיע מתוך קריאת הספר, אחרי פתיחת SQLite וקריאת 4096 שורות.
    // לא משחררים אותו: היציאה חייבת להגיע מה-dispose, ולא מסיום הקריאה.
    final full = await pausedBookRead(dbPath);
    expect(DbReadWorker.resourceUsage.pendingWorkerReads, 1);
    final stopped = exits.moveNext();
    DbReadWorker.disposeForTesting();

    expect(await full.result, isA<DbReadWorkerSuspended>());
    expect(await stopped, isTrue);
    expect(DbReadWorker.resourceUsage.liveWorkers, 0);
    expect(DbReadWorker.resourceUsage.pendingWorkerReads, 0);

    expect(
      await DbReadWorker.request('bookText', {
        'dbPath': dbPath,
        'bookId': 1,
        'title': 'בראשית',
      }),
      List.generate(5, (i) => 'שורה $i').join('\n'),
    );
    final restartedStopped = exits.moveNext();
    DbReadWorker.disposeForTesting();
    expect(await restartedStopped, isTrue);
  });
}
