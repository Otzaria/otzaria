part of 'db_read_worker_test.dart';

void _fallbackTests() {
  test('קריאות fallback במקביל רצות לכל היותר שתיים יחד (#4017)', () async {
    expect(await expectAtMostTwoFallbacks(5), 2);
  });

  test('קריאת קטלוג חד-פעמית ממתינה בתור וחוזרת אחרי שחרור חיבור', () async {
    final gates = [Completer<void>(), Completer<void>()];
    final active = [
      for (final gate in gates)
        DbReadWorker.trackFallbackRead(() => gate.future),
    ];
    addTearDown(() async {
      for (final gate in gates) {
        if (!gate.isCompleted) gate.complete();
      }
      await Future.wait(active);
    });
    final catalog = DbReadWorker.runOnFreshIsolate(() => 7);
    await pumpEventQueue();
    expect(DbReadWorker.resourceUsage.activeFallbackReads, 2);
    expect(DbReadWorker.resourceUsage.queuedReads, 1);
    gates.first.complete();
    expect(await catalog, 7);
    expect(DbReadWorker.resourceUsage.queuedReads, 0);
  });

  test('השהיה מכשילה מיד fallback שבתור, גם כשהפעילות תקועות', () async {
    final gates = [Completer<void>(), Completer<void>()];
    final active = [
      for (final gate in gates)
        DbReadWorker.trackFallbackRead(() => gate.future)
            .then<Object?>((v) => v, onError: (Object e) => e),
    ];
    var queuedStarted = false;
    final queued = DbReadWorker.trackFallbackRead(() async {
      queuedStarted = true;
    }).then<Object?>((v) => v, onError: (Object e) => e);
    await pumpEventQueue();
    final suspending = DbReadWorker.suspendForExternalWrite();
    expect(
      await queued.timeout(const Duration(milliseconds: 200)),
      isA<DbReadWorkerSuspended>(),
    );
    expect(queuedStarted, isFalse);
    for (final gate in gates) {
      gate.complete();
    }
    expect(await suspending, isTrue);
    expect(
      await Future.wait(active),
      everyElement(isA<DbReadWorkerSuspended>()),
    );
  });

  test('fallback תקוע שומר מקום עד סיום הקריאה ולא עד timeout', () async {
    DbReadWorker.stallTimeout = const Duration(milliseconds: 5);
    DbReadWorker.admissionTimeout = const Duration(milliseconds: 30);
    final gates = [Completer<void>(), Completer<void>()];
    final active = <Future<void>>[];
    for (final gate in gates) {
      active.add(DbReadWorker.trackFallbackRead(() => gate.future));
    }
    var queuedStarted = false;
    try {
      await expectLater(
        DbReadWorker.trackFallbackRead(() async {
          queuedStarted = true;
        }),
        throwsA(isA<DbReadWorkerBusy>()),
      );
      expect(queuedStarted, isFalse);
      expect(DbReadWorker.resourceUsage.activeFallbackReads, 2);
      expect(DbReadWorker.resourceUsage.queuedReads, 0);
    } finally {
      for (final gate in gates) {
        gate.complete();
      }
      await Future.wait(active);
    }
    DbReadWorker.admissionTimeout = const Duration(seconds: 10);
    expect(await expectAtMostTwoFallbacks(4), 2);
  });

  test('השהיה ממתינה לחיבור RO של fallback טווח רשמי', () async {
    final dbPath = await seedDb('seforim');
    final checkpoint = ReceivePort();
    addTearDown(checkpoint.close);
    DbReadWorker.workerSetUpForTesting = _failWorkerStartup;
    addTearDown(() => DbReadWorker.workerSetUpForTesting = null);
    final read = DatabaseLibraryProvider.loadOnReadWorkerForTesting(
      trustedDbTarget(dbPath),
      'textRange',
      textRangeArgs(dbPath, 'בראשית'),
      _pausedDbFallback(dbPath, checkpoint.sendPort),
    ).then<Object?>((v) => v, onError: (Object e) => e);
    final release = await checkpoint.first as SendPort;
    final suspending = DbReadWorker.suspendForExternalWrite();
    try {
      await expectLater(
        suspending.timeout(const Duration(milliseconds: 30)),
        throwsA(isA<TimeoutException>()),
      );
    } finally {
      release.send(null);
    }
    expect(await suspending, isTrue);
    expect(await read, isA<DbReadWorkerSuspended>());
    await File(dbPath).delete();
  });

  test(
    'השהיה משחררת את הקובץ ודוחה בקשות; השחרור נפתח על הנתיב החדש',
    () async {
      final first = await seedDb('seforim');
      expect(
        await DbReadWorker.request('textRange', textRangeArgs(first, 'בראשית')),
        isNotNull,
      );

      expect(await DbReadWorker.suspendForExternalWrite(), isTrue);
      // ב-Windows מחיקה עם handle פתוח נכשלת — זו ההוכחה לשחרור.
      await File(first).delete();

      await expectLater(
        DbReadWorker.batched('linkContent', linkArgs(first, 'מפרש', 1)),
        throwsA(isA<DbReadWorkerSuspended>()),
      );
      await expectLater(
        DbReadWorker.request('textRange', textRangeArgs(first, 'בראשית')),
        throwsA(isA<DbReadWorkerSuspended>()),
      );

      final second = await seedDb('replacement');
      await DbReadWorker.resumeAfterExternalWrite();
      final after = await DbReadWorker.batched(
        'linkContent',
        linkArgs(second, 'מפרש', 2),
      ) as Map;
      expect(after['content'], 'פירוש 1');
    },
  );

  test('סגירת החיבור הראשי סוגרת גם את חיבור ה-worker', () async {
    final dbPath = await seedDb('seforim');
    await DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית'));

    await DbReadWorker.closeConnectionIfRunning();
    await File(dbPath).delete();
  });

  test('shrinkMemory רץ על חיבור ה-worker ולא פותח חיבור סגור', () async {
    final dbPath = await seedDb('seforim');
    final sentBefore = DbReadWorker.sentMessageCount;
    expect(await DbReadWorker.shrinkMemoryIfRunning(), isFalse);
    expect(
      DbReadWorker.sentMessageCount,
      sentBefore,
      reason: 'לא מפעיל worker',
    );

    await DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית'));
    expect(await DbReadWorker.shrinkMemoryIfRunning(), isTrue);

    await DbReadWorker.closeConnectionIfRunning();
    expect(await DbReadWorker.shrinkMemoryIfRunning(), isFalse);
    await File(dbPath).delete();
    DbReadWorker.allowReopen();
  });

  test('shrinkMemory רץ גם על worker הספרים השלמים', () async {
    final dbPath = await seedDb('seforim');
    await DbReadWorker.request('bookText', {
      'dbPath': dbPath,
      'bookId': 1,
      'title': 'בראשית',
    });
    expect(await DbReadWorker.shrinkMemoryIfRunning(), isTrue);

    await DbReadWorker.closeConnectionIfRunning();
    await File(dbPath).delete();
    DbReadWorker.allowReopen();
  });

  test('worker שלא עונה בזמן נרשם ב-errors.txt (issue #3325)', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 200000);
    await DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית'));
    AppPaths.debugOverrideDataRootPath(path.join(tempDir.path, 'data'));
    DbReadWorker.logFailuresInDebug = true;
    DbReadWorker.resetLoggedFailuresForTesting();
    addTearDown(() {
      DbReadWorker.logFailuresInDebug = false;
      DbReadWorker.resetLoggedFailuresForTesting();
      AppPaths.debugOverrideDataRootPath(null);
    });

    DbReadWorker.stallTimeout = Duration.zero;
    await expectLater(
      DbReadWorker.request('textRange', {
        ...textRangeArgs(dbPath, 'ספר גדול'),
        'startLine': 0,
        'endLine': 199999,
      }),
      throwsA(isA<DbReadWorkerUnavailable>()),
    );

    final file = ErrorLogFile.resolveFile();
    var log = '';
    for (var i = 0; i < 100 && !log.contains('stalled'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      if (file.existsSync()) log = file.readAsStringSync();
    }
    expect(log, contains('DB read worker stalled'));
    expect(log, contains('Method: textRange'));
    expect(log, contains('endLine=199999'));
    expect(log, isNot(contains(dbPath)));
  });

  test('worker שלא עונה בזמן נופל למסלול הישיר עד שיענה', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 200000);
    // חיבור פתוח מראש — כדי שהבקשה האיטית תהיה השאילתה עצמה.
    await DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית'));

    DbReadWorker.stallTimeout = Duration.zero;
    final slowArgs = {
      ...textRangeArgs(dbPath, 'ספר גדול'),
      'startLine': 0,
      'endLine': 199999,
    };
    await expectLater(
      DbReadWorker.request('textRange', slowArgs),
      throwsA(isA<DbReadWorkerUnavailable>()),
    );
    // בזמן התקיעה בקשה חדשה אינה נכנסת לתור — היא נופלת מיד.
    await expectLater(
      DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית')),
      throwsA(isA<DbReadWorkerUnavailable>()),
    );

    DbReadWorker.stallTimeout = const Duration(seconds: 10);
    Object? recovered;
    for (var i = 0; i < 100 && recovered == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      try {
        recovered = await DbReadWorker.request(
          'textRange',
          textRangeArgs(dbPath, 'בראשית'),
        );
      } on DbReadWorkerUnavailable {
        // עדיין תקוע.
      }
    }
    expect(recovered, isNotNull);
  });

  test('suspend jumps ahead of queued requests and fails them', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 200000);
    await DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית'));

    final queued = [
      for (var i = 0; i < 6; i++)
        DbReadWorker.request(
          'textRange',
          slowTextArgs(dbPath),
        ).then<Object?>((result) => result, onError: (Object e) => e),
    ];
    await Future<void>.delayed(Duration.zero);
    expect(await DbReadWorker.suspendForExternalWrite(), isTrue);

    final results = await Future.wait(queued);
    expect(
      results.whereType<DbReadWorkerSuspended>().length,
      greaterThanOrEqualTo(5),
    );
  });

  test('a stalled worker never bypasses a suspension', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 200000);
    await DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית'));

    DbReadWorker.stallTimeout = Duration.zero;
    await expectLater(
      DbReadWorker.request('textRange', slowTextArgs(dbPath)),
      throwsA(isA<DbReadWorkerUnavailable>()),
    );
    DbReadWorker.stallTimeout = const Duration(seconds: 10);

    final suspending = DbReadWorker.suspendForExternalWrite();
    await expectLater(
      DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית')),
      throwsA(isA<DbReadWorkerSuspended>()),
    );
    await suspending;
  });

  test('closing without waiting does not block on a busy worker', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 200000);
    await DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית'));

    var slowDone = false;
    final slow = DbReadWorker.request(
      'textRange',
      slowTextArgs(dbPath),
    ).whenComplete(() => slowDone = true);
    await Future<void>.delayed(Duration.zero);
    await DbReadWorker.closeConnectionIfRunning(wait: false);
    expect(slowDone, isFalse);
    await slow.then<Object?>((result) => result, onError: (Object e) => e);
  });

  test('close fails queued requests and never reopens until allowed', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 200000);
    await DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית'));

    final queued = [
      for (var i = 0; i < 6; i++)
        DbReadWorker.request(
          'textRange',
          slowTextArgs(dbPath),
        ).then<Object?>((result) => result, onError: (Object e) => e),
    ];
    await Future<void>.delayed(Duration.zero);
    final closing = DbReadWorker.closeConnectionIfRunning();
    final results = await Future.wait(queued);
    await closing;
    expect(
      results.whereType<DbReadWorkerSuspended>().length,
      greaterThanOrEqualTo(5),
    );
    await expectLater(
      DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית')),
      throwsA(isA<DbReadWorkerSuspended>()),
    );
    // אילו בקשה בתור הייתה פותחת מחדש את החיבור, המחיקה הייתה נכשלת ב-Windows.
    await File(dbPath).delete();

    final replacement = await seedDb('replacement');
    DbReadWorker.allowReopen();
    expect(
      await DbReadWorker.request(
        'textRange',
        textRangeArgs(replacement, 'בראשית'),
      ),
      isNotNull,
    );
  });

  test('close during the first spawn keeps the file closed', () async {
    final dbPath = await seedDb('seforim');
    final first = DbReadWorker.request(
      'textRange',
      textRangeArgs(dbPath, ''),
    ).then<Object?>((result) => result, onError: (Object e) => e);
    await DbReadWorker.closeConnectionIfRunning();

    expect(await first, isA<DbReadWorkerSuspended>());
    await File(dbPath).delete();
    DbReadWorker.allowReopen();
  });

  test('suspend stops a batch that is already running', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 200000);
    await DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית'));

    final batch = [
      for (var i = 0; i < 6; i++)
        DbReadWorker.batched(
          'textRange',
          slowTextArgs(dbPath),
        ).then<Object?>((result) => result, onError: (Object e) => e),
    ];
    // הבקשה כבר נשלחה כהודעת batch אחת, כך שה-suspend אינו מוצא אותה בתור.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await DbReadWorker.suspendForExternalWrite(), isTrue);
    await File(dbPath).delete();

    final results = await Future.wait(batch);
    expect(
      results.whereType<DbReadWorkerSuspended>().length,
      greaterThanOrEqualTo(5),
    );
  });

  test('only the book worker runs with an 8MB page cache', () async {
    final dbPath = await seedDb('seforim');
    final defaultCacheSize = await onDirectConnection(dbPath, (repo) async {
      await repo.ensureInitialized();
      final db = await repo.database.database;
      return db.select('PRAGMA cache_size').single.values.single;
    });
    expect(defaultCacheSize, isNot(-8000));

    Future<void> expectCacheSizes() async {
      expect(
        await DbReadWorker.cacheSizeForTesting(dbPath, books: true),
        -8000,
      );
      expect(
        await DbReadWorker.cacheSizeForTesting(dbPath, books: false),
        defaultCacheSize,
      );
    }

    await expectCacheSizes();
    expect(await DbReadWorker.shrinkMemoryIfRunning(), isTrue);
    await expectCacheSizes();
    expect(await DbReadWorker.suspendForExternalWrite(), isTrue);
    await DbReadWorker.resumeAfterExternalWrite();
    await expectCacheSizes();
    await DbReadWorker.closeConnectionIfRunning();
    DbReadWorker.allowReopen();
    await expectCacheSizes();
  });
}
