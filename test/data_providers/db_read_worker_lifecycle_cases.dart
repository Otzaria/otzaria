part of 'db_read_worker_test.dart';

void _lifecycleTests() {
  test('תור worker מוגבל לפני שליחה ואינו מונע פקודת סגירה', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    DbReadWorker.maxPendingWorkerReads = 3;
    final full = await pausedBookRead(dbPath);
    final queued = [
      for (var i = 0; i < 2; i++)
        DbReadWorker.request('bookText', {
          'dbPath': dbPath,
          'bookId': 1,
          'title': 'בראשית',
        }).then<Object?>((value) => value, onError: (Object error) => error),
    ];
    try {
      await expectLater(
        DbReadWorker.request('bookText', {
          'dbPath': dbPath,
          'bookId': 1,
          'title': 'בראשית',
        }),
        throwsA(isA<DbReadWorkerBusy>()),
      );
      expect(DbReadWorker.resourceUsage.pendingWorkerReads, 3);
      expect(DbReadWorker.resourceUsage.queuedReads, 2);
      expect(DbReadWorker.resourceUsage.estimatedQueuedBytes, greaterThan(0));
      final closing = DbReadWorker.closeConnectionIfRunning();
      full.release.send(null);
      await closing;
      expect(await full.result, isA<DbReadWorkerSuspended>());
      expect(
        await Future.wait(queued),
        everyElement(isA<DbReadWorkerSuspended>()),
      );
      expect(DbReadWorker.resourceUsage.pendingWorkerReads, 0);
      expect(DbReadWorker.resourceUsage.estimatedQueuedBytes, 0);
    } finally {
      full.release.send(null);
    }
  });

  test('תקרת בייטים נבדקת לפני מילוי תור ה-worker', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    final full = await pausedBookRead(dbPath);
    DbReadWorker.maxPendingRequestBytes = 4096;
    final args = {
      'dbPath': dbPath,
      'bookId': 1,
      'title': 'בראשית',
      'padding': 'x' * 1000,
    };
    final queued = DbReadWorker.request(
      'bookText',
      args,
    ).then<Object?>((value) => value, onError: (Object error) => error);
    try {
      await expectLater(
        DbReadWorker.request('bookText', args),
        throwsA(isA<DbReadWorkerBusy>()),
      );
      expect(DbReadWorker.resourceUsage.pendingWorkerReads, 2);
      expect(
        DbReadWorker.resourceUsage.estimatedQueuedBytes,
        lessThanOrEqualTo(4096),
      );
    } finally {
      full.release.send(null);
    }
    expect(await full.result, isA<TransferableBookContent>());
    expect(await queued, List.generate(5, (i) => 'שורה $i').join('\n'));
  });

  test('פקודות פינוי חוזרות אינן נערמות אחרי timeout של פקודת בקרה', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    final full = await pausedBookRead(dbPath);
    final previousTimeout = DbReadWorker.lifecycleCommandTimeout;
    DbReadWorker.lifecycleCommandTimeout = const Duration(milliseconds: 10);
    final before = DbReadWorker.sentMessageCount;
    try {
      int? firstCount;
      for (var i = 0; i < 4; i++) {
        expect(await DbReadWorker.shrinkMemoryIfRunning(), isFalse);
        DbReadWorker.clearBookCacheIfRunning();
        firstCount ??= DbReadWorker.sentMessageCount - before;
        expect(DbReadWorker.sentMessageCount - before, firstCount);
      }
      expect(firstCount, inInclusiveRange(1, 2));
    } finally {
      DbReadWorker.lifecycleCommandTimeout = previousTimeout;
      full.release.send(null);
    }
    expect(await full.result, isA<TransferableBookContent>());
    await DbReadWorker.cacheSizeForTesting(dbPath, books: true);
    expect(await DbReadWorker.shrinkMemoryIfRunning(), isTrue);
  });

  test(
    'lifecycle admission stays bounded and recovers the latest state',
    () async {
      final dbPath = await seedDb('seforim', bigBookLines: 4097);
      final full = await pausedBookRead(dbPath);
      final previousTimeout = DbReadWorker.lifecycleCommandTimeout;
      DbReadWorker.lifecycleCommandTimeout = const Duration(milliseconds: 10);
      final before = DbReadWorker.sentMessageCount;
      try {
        for (var i = 0; i < 20; i++) {
          await DbReadWorker.closeConnectionIfRunning(wait: false);
          DbReadWorker.allowReopen();
        }
        expect(
          DbReadWorker.sentMessageCount - before,
          lessThanOrEqualTo(4),
          reason:
              'DB_LIFECYCLE_CONTROL_BOUND: a held worker must retain at most '
              'four sent lifecycle commands.',
        );
        await expectLater(
          DbReadWorker.closeConnectionIfRunning(),
          throwsA(isA<DbReadWorkerBusy>()),
        );
        expect(await DbReadWorker.suspendForExternalWrite(), isFalse);
        await DbReadWorker.resumeAfterExternalWrite();
        DbReadWorker.allowReopen();
        final reading = DbReadWorker.request('bookText', {
          'dbPath': dbPath,
          'bookId': 1,
          'title': 'בראשית',
        });
        full.release.send(null);
        expect(await full.result, isA<DbReadWorkerSuspended>());
        expect(await reading, List.generate(5, (i) => 'שורה $i').join('\n'));
        expect(DbReadWorker.resourceUsage.pendingWorkerReads, 0);
      } finally {
        DbReadWorker.lifecycleCommandTimeout = previousTimeout;
        full.release.send(null);
        await full.result;
      }
    },
  );

  test('repeated lifecycle recovery waits share their timeout', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    final full = await pausedBookRead(dbPath);
    final previousTimeout = DbReadWorker.lifecycleCommandTimeout;
    const controlTimeout = Duration(milliseconds: 37);
    DbReadWorker.lifecycleCommandTimeout = controlTimeout;
    final clock = FakeAsync();
    final timerZone = clock.run((_) => Zone.current);
    final waits = <Future<void>>[];
    Future<void> resume() => runZoned(
      DbReadWorker.resumeAfterExternalWrite,
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) =>
            duration == controlTimeout
            ? timerZone.createTimer(duration, callback)
            : parent.createTimer(zone, duration, callback),
      ),
    );
    try {
      for (var i = 0; i < 4; i++) {
        DbReadWorker.allowReopen();
      }
      for (var i = 0; i < 20; i++) {
        waits.add(resume());
      }
      expect(clock.nonPeriodicTimerCount, 1);
      clock.elapse(controlTimeout);
      await Future.wait(waits);
      waits.clear();
      for (var i = 0; i < 20; i++) {
        waits.add(resume());
      }
      await Future.wait(waits);
      expect(clock.nonPeriodicTimerCount, 0);
      full.release.send(null);
      expect(await full.result, isA<TransferableBookContent>());
      expect(
        await DbReadWorker.request('bookText', {
          'dbPath': dbPath,
          'bookId': 1,
          'title': 'בראשית',
        }),
        isNotNull,
      );
    } finally {
      clock.elapse(controlTimeout);
      DbReadWorker.lifecycleCommandTimeout = previousTimeout;
      full.release.send(null);
      await Future.wait(waits);
      await full.result;
    }
  });

  test('fallback drain waits stay bounded and recover after timeout', () async {
    final previousTimeout = DbReadWorker.lifecycleCommandTimeout;
    const controlTimeout = Duration(milliseconds: 43);
    DbReadWorker.lifecycleCommandTimeout = controlTimeout;
    final clock = FakeAsync();
    final timerZone = clock.run((_) => Zone.current);
    final releases = List.generate(3, (_) => Completer<void>());
    final reads = <Future<Object?>>[];
    Future<void> startRead(int index) async {
      reads.add(
        DbReadWorker.trackTemporaryRead(() => releases[index].future)
            .then<Object?>((_) => null, onError: (Object error) => error),
      );
      await Future<void>.delayed(Duration.zero);
    }

    Future<bool> drain() => runZoned(
      DbReadWorker.suspendForExternalWrite,
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) =>
            duration == controlTimeout
            ? timerZone.createTimer(duration, callback)
            : parent.createTimer(zone, duration, callback),
      ),
    );
    try {
      await startRead(0);
      final waiting = [for (var i = 0; i < 20; i++) drain()];
      expect(clock.nonPeriodicTimerCount, 1);
      clock.elapse(controlTimeout);
      expect(await Future.wait(waiting), everyElement(isFalse));
      expect(clock.nonPeriodicTimerCount, 0);

      await DbReadWorker.resumeAfterExternalWrite();
      await startRead(1);
      DbReadWorker.disposeForTesting();
      expect(DbReadWorker.resourceUsage.activeFallbackReads, 2);
      releases[0].complete();
      await reads[0];
      expect(DbReadWorker.resourceUsage.activeFallbackReads, 1);
      final waitingAgain = [for (var i = 0; i < 20; i++) drain()];
      expect(clock.nonPeriodicTimerCount, 1);
      var completed = false;
      waitingAgain.first.then((_) => completed = true).ignore();
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);

      releases[1].complete();
      await reads[1];
      expect(await Future.wait(waitingAgain), everyElement(isTrue));
      expect(clock.nonPeriodicTimerCount, 0);
      expect(DbReadWorker.resourceUsage.activeFallbackReads, 0);
      await DbReadWorker.resumeAfterExternalWrite();
      await startRead(2);
      final recovered = drain();
      expect(clock.nonPeriodicTimerCount, 1);
      releases[2].complete();
      await reads[2];
      expect(await recovered, isTrue);
      expect(clock.nonPeriodicTimerCount, 0);
    } finally {
      clock.elapse(controlTimeout);
      DbReadWorker.lifecycleCommandTimeout = previousTimeout;
      for (final release in releases) {
        if (!release.isCompleted) release.complete();
      }
      await Future.wait(reads);
    }
  });

  test('lifecycle admission preserves close open close ordering', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    final full = await pausedBookRead(dbPath);
    try {
      await DbReadWorker.closeConnectionIfRunning(wait: false);
      DbReadWorker.allowReopen();
      final closing = DbReadWorker.closeConnectionIfRunning();
      full.release.send(null);
      await closing;
      expect(await full.result, isA<DbReadWorkerSuspended>());
      await expectLater(
        DbReadWorker.cacheSizeForTesting(dbPath, books: true),
        throwsA(isA<DbReadWorkerSuspended>()),
      );
      DbReadWorker.allowReopen();
      expect(
        await DbReadWorker.request('bookText', {
          'dbPath': dbPath,
          'bookId': 1,
          'title': 'בראשית',
        }),
        List.generate(5, (i) => 'שורה $i').join('\n'),
      );
    } finally {
      full.release.send(null);
      await full.result;
    }
  });

  test(
    'lifecycle recovery waiters are released when the worker exits',
    () async {
      final dbPath = await seedDb('seforim', bigBookLines: 4097);
      final full = await pausedBookRead(dbPath);
      try {
        for (var i = 0; i < 4; i++) {
          await DbReadWorker.closeConnectionIfRunning(wait: false);
          DbReadWorker.allowReopen();
        }
        final resuming = DbReadWorker.resumeAfterExternalWrite();
        final reading = DbReadWorker.request('bookText', {
          'dbPath': dbPath,
          'bookId': 1,
          'title': 'בראשית',
        }).then<Object?>((value) => value, onError: (Object error) => error);
        await Future<void>.delayed(Duration.zero);
        DbReadWorker.disposeForTesting();
        await resuming.timeout(const Duration(seconds: 1));
        expect(await reading, isA<DbReadWorkerSuspended>());
        expect(await full.result, isA<DbReadWorkerSuspended>());
        expect(
          await DbReadWorker.request('bookText', {
            'dbPath': dbPath,
            'bookId': 1,
            'title': 'בראשית',
          }),
          List.generate(5, (i) => 'שורה $i').join('\n'),
        );
      } finally {
        full.release.send(null);
        await full.result;
      }
    },
  );

  test('a read waits for two separately acknowledged recoveries', () async {
    const timeout = Duration(seconds: 10);
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    final held = await holdSentLifecycleRecovery(dbPath);
    final reading = DbReadWorker.request('bookText', {
      'dbPath': dbPath,
      'bookId': 1,
      'title': 'בראשית',
    });
    // הקריאה כבר ממתינה לתשובה הראשונה לפני שנוצר מצב דחוי נוסף.
    await Future<void>.delayed(Duration.zero);
    final secondRecovery = DbReadWorker.resumeAfterExternalWrite();
    DbReadWorker.allowReopen();
    expect(DbReadWorker.sentMessageCount, held.sentAfterRecovery);

    held.releaseRecovery.send(null);
    await held.firstRecovery.timeout(timeout);
    expect(await held.checkpoints.moveNext().timeout(timeout), isTrue);
    expect(
      DbReadWorker.sentMessageCount,
      held.sentAfterRecovery + 1,
      reason: 'only the second lifecycleState was sent, never the read',
    );

    (held.checkpoints.current as SendPort).send(null);
    await secondRecovery.timeout(timeout);
    expect(
      await reading.timeout(timeout),
      List.generate(5, (i) => 'שורה $i').join('\n'),
    );
  });

  test('the second recovery honors mustClose and the last open', () async {
    const timeout = Duration(seconds: 10);
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    final held = await holdSentLifecycleRecovery(dbPath);
    await expectLater(
      DbReadWorker.closeConnectionIfRunning().timeout(timeout),
      throwsA(isA<DbReadWorkerBusy>()),
    );
    DbReadWorker.allowReopen();
    final secondRecovery = DbReadWorker.resumeAfterExternalWrite();
    expect(DbReadWorker.sentMessageCount, held.sentAfterRecovery);

    held.releaseRecovery.send(null);
    await held.firstRecovery.timeout(timeout);
    expect(await held.checkpoints.moveNext().timeout(timeout), isTrue);
    (held.checkpoints.current as SendPort).send(null);
    await secondRecovery.timeout(timeout);
    expect(DbReadWorker.sentMessageCount, held.sentAfterRecovery + 1);
    expect(await DbReadWorker.shrinkMemoryIfRunning(), isFalse);
    expect(
      await DbReadWorker.request('bookText', {
        'dbPath': dbPath,
        'bookId': 1,
        'title': 'בראשית',
      }).timeout(timeout),
      List.generate(5, (i) => 'שורה $i').join('\n'),
    );
  });

  test(
    'teardown after the recovery was sent releases every waiter once',
    () async {
      const timeout = Duration(seconds: 1);
      const smallBook = {'bookId': 1, 'title': 'בראשית'};
      final dbPath = await seedDb('seforim', bigBookLines: 4097);
      final held = await holdSentLifecycleRecovery(dbPath);
      Future<Object?> read() => DbReadWorker.request('bookText', {
        'dbPath': dbPath,
        ...smallBook,
      }).then<Object?>((value) => value, onError: (Object error) => error);

      final beforeSecondRecovery = read();
      await Future<void>.delayed(Duration.zero);
      final secondRecovery = DbReadWorker.resumeAfterExternalWrite();
      DbReadWorker.allowReopen();
      final afterSecondRecovery = read();
      await Future<void>.delayed(Duration.zero);
      expect(DbReadWorker.sentMessageCount, held.sentAfterRecovery);

      DbReadWorker.disposeForTesting();
      await held.firstRecovery.timeout(timeout);
      await secondRecovery.timeout(timeout);
      expect(
        await beforeSecondRecovery.timeout(timeout),
        isA<DbReadWorkerSuspended>(),
      );
      expect(
        await afterSecondRecovery.timeout(timeout),
        isA<DbReadWorkerSuspended>(),
      );
      expect(DbReadWorker.hasPendingReads, isFalse);
      expect(
        await DbReadWorker.request('bookText', {
          'dbPath': dbPath,
          ...smallBook,
        }).timeout(const Duration(seconds: 10)),
        List.generate(5, (i) => 'שורה $i').join('\n'),
      );
    },
  );

  test('dispose requires an acknowledgement from a held worker', () async {
    const timeout = Duration(seconds: 10);
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    final held = await pausedBookRead(dbPath).timeout(timeout);
    final previousTimeout = DbReadWorker.lifecycleCommandTimeout;
    DbReadWorker.lifecycleCommandTimeout = const Duration(milliseconds: 50);
    final sent = DbReadWorker.sentMessageCount;
    try {
      await expectLater(
        SqliteDataProvider.instance.dispose().timeout(timeout),
        throwsA(isA<LibraryDbNotReleased>()),
      );
      expect(DbReadWorker.sentMessageCount, sent + 1);
      expect(DbReadWorker.resourceUsage.activeWorkerReads, 1);
    } finally {
      DbReadWorker.lifecycleCommandTimeout = previousTimeout;
      held.release.send(null);
      await held.result.timeout(timeout);
    }

    await SqliteDataProvider.instance.dispose().timeout(timeout);
    expect(await DbReadWorker.shrinkMemoryIfRunning(), isFalse);
  });

  test('a full control queue fails a library reset with a clear message but '
      'lets an app restart continue', () async {
    const smallBook = {'bookId': 1, 'title': 'בראשית'};
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    final full = await pausedBookRead(dbPath);
    try {
      for (var i = 0; i < 4; i++) {
        DbReadWorker.allowReopen();
      }
      await expectLater(
        SqliteDataProvider.instance.dispose(),
        throwsA(
          isA<LibraryDbNotReleased>().having(
            (error) => error.message,
            'message',
            LibraryMessages.libraryDbBusy,
          ),
        ),
      );
      await expectLater(
        resetLibraryRuntimeState(),
        throwsA(isA<LibraryDbNotReleased>()),
      );
      var remapped = false;
      await expectLater(
        resetRuntimeStateForAppRestart(
          afterLibraryDbRelease: () async {
            remapped = true;
          },
        ),
        throwsA(isA<LibraryDbNotReleased>()),
      );
      expect(remapped, isFalse);
      await resetRuntimeStateForAppRestart();
    } finally {
      full.release.send(null);
    }
    expect(await full.result, isA<DbReadWorkerSuspended>());
    DbReadWorker.allowReopen();
    expect(
      await DbReadWorker.request('bookText', {
        'dbPath': dbPath,
        ...smallBook,
      }).timeout(const Duration(seconds: 10)),
      List.generate(5, (i) => 'שורה $i').join('\n'),
    );
  });

  test(
    'overflow close open close leaves the worker connection closed',
    () async {
      final dbPath = await seedDb('seforim', bigBookLines: 4097);
      final full = await pausedBookRead(dbPath);
      try {
        for (var i = 0; i < 4; i++) {
          DbReadWorker.allowReopen();
        }
        await DbReadWorker.closeConnectionIfRunning(wait: false);
        DbReadWorker.allowReopen();
        await DbReadWorker.closeConnectionIfRunning(wait: false);
        full.release.send(null);
        expect(await full.result, isA<DbReadWorkerSuspended>());
        for (var i = 0; i < 100 && DbReadWorker.hasPendingReads; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(DbReadWorker.hasPendingReads, isFalse);
        await expectLater(
          DbReadWorker.cacheSizeForTesting(dbPath, books: true),
          throwsA(isA<DbReadWorkerSuspended>()),
        );
        DbReadWorker.allowReopen();
        expect(
          await DbReadWorker.request('bookText', {
            'dbPath': dbPath,
            'bookId': 1,
            'title': 'בראשית',
          }),
          isNotNull,
        );
      } finally {
        full.release.send(null);
        await full.result;
      }
    },
  );

  test(
    'overflow close open closes the old connection before recovery',
    () async {
      final dbPath = await seedDb('seforim', bigBookLines: 4097);
      final full = await pausedBookRead(dbPath);
      try {
        for (var i = 0; i < 4; i++) {
          DbReadWorker.allowReopen();
        }
        await DbReadWorker.closeConnectionIfRunning(wait: false);
        DbReadWorker.allowReopen();
        final resuming = DbReadWorker.resumeAfterExternalWrite();
        full.release.send(null);
        await resuming;
        expect(await full.result, isA<DbReadWorkerSuspended>());
        // רק open/resume התקבלו לפני ההצפה; ההתאוששות חייבת לסגור בעצמה.
        expect(await DbReadWorker.shrinkMemoryIfRunning(), isFalse);
        expect(
          await DbReadWorker.request('bookText', {
            'dbPath': dbPath,
            'bookId': 1,
            'title': 'בראשית',
          }),
          isNotNull,
        );
      } finally {
        full.release.send(null);
        await full.result;
      }
    },
  );

  test('external write under full control queue never writes without a '
      'release ack, and the gate recovers', () async {
    const smallBook = {'bookId': 1, 'title': 'בראשית'};
    final smallText = List.generate(5, (i) => 'שורה $i').join('\n');
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    final full = await pausedBookRead(dbPath);
    final previousTimeout = DbReadWorker.lifecycleCommandTimeout;
    DbReadWorker.lifecycleCommandTimeout = const Duration(milliseconds: 10);
    var writeStarted = false;
    try {
      for (var i = 0; i < 4; i++) {
        DbReadWorker.allowReopen();
      }
      await expectLater(() async {
        await SqliteDataProvider.instance.closeForExternalWrite();
        writeStarted = true;
      }(), throwsA(isA<DbReadWorkerNotReleased>()));
      expect(writeStarted, isFalse);
    } finally {
      DbReadWorker.lifecycleCommandTimeout = previousTimeout;
      full.release.send(null);
    }
    expect(await full.result, isA<DbReadWorkerSuspended>());
    // החיבור נפתח מחדש עצל, ב-initialize הבא של ה-provider.
    DbReadWorker.allowReopen();
    expect(
      await DbReadWorker.request('bookText', {'dbPath': dbPath, ...smallBook}),
      smallText,
      reason: 'the failed session resumed the worker',
    );
    await SqliteDataProvider.instance.closeForExternalWrite();
    await SqliteDataProvider.instance.reopenAfterExternalWrite(
      reopenDatabase: false,
    );
  });

  test(
    'תור בקרה מלא דוחה השהיה בזמן קריאת ספר ומאפשר לקרוא עד השורה האחרונה',
    () async {
      const rowsPerCheckpoint = 4096;
      const checkpointCount = 49;
      final dbPath = await seedDb(
        'seforim',
        bigBookLines: rowsPerCheckpoint * checkpointCount,
      );
      final port = ReceivePort();
      final checkpoints = StreamIterator<dynamic>(port);
      addTearDown(port.close);
      addTearDown(checkpoints.cancel);
      DbReadWorker.bookReadCheckpointPort = port.sendPort;
      final fullRead = DbReadWorker.request('bookTextBytes', {
        'dbPath': dbPath,
        'bookId': 3,
        'title': 'ספר גדול',
      }).then<Object?>((result) => result, onError: (Object error) => error);
      const timeout = Duration(seconds: 10);
      expect(await checkpoints.moveNext().timeout(timeout), isTrue);

      try {
        final before = DbReadWorker.sentMessageCount;
        for (var i = 0; i < 4; i++) {
          DbReadWorker.allowReopen();
        }
        expect(DbReadWorker.sentMessageCount - before, 4);
        expect(
          await DbReadWorker.suspendForExternalWrite().timeout(timeout),
          isFalse,
        );
        expect(DbReadWorker.sentMessageCount - before, 4);
      } finally {
        (checkpoints.current as SendPort).send(null);
      }

      // האות האחרון מגיע מתוך SQLite אחרי השורה האחרונה, לפני החזרת התוצאה.
      for (var i = 1; i < checkpointCount; i++) {
        expect(await checkpoints.moveNext().timeout(timeout), isTrue);
        (checkpoints.current as SendPort).send(null);
      }
      expect(await fullRead.timeout(timeout), isA<DbReadWorkerSuspended>());
      await DbReadWorker.resumeAfterExternalWrite();
      expect(
        await DbReadWorker.request('bookText', {
          'dbPath': dbPath,
          'bookId': 1,
          'title': 'בראשית',
        }).timeout(timeout),
        List.generate(5, (i) => 'שורה $i').join('\n'),
      );
    },
  );

  test('אצווה גדולה מפוצלת להודעות מוגבלות ושומרת את כל התוצאות', () async {
    final dbPath = await seedDb('seforim');
    await DbReadWorker.batched('heRef', {
      'dbPath': dbPath,
      'bookId': 1,
      'lineIndex': 1,
    });
    final before = DbReadWorker.sentMessageCount;
    final results = await Future.wait([
      for (var i = 0; i < 130; i++)
        DbReadWorker.batched('heRef', {
          'dbPath': dbPath,
          'bookId': 1,
          'lineIndex': i % 5,
        }),
    ]);
    expect(results, List.generate(130, (i) => 'בראשית א, ${i % 5 + 1}'));
    expect(DbReadWorker.sentMessageCount - before, 3);
  });

  test('השהיה קוטעת ספר שלם וסוגרת את שני החיבורים לפני החלפת DB', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    await DbReadWorker.request('textRange', textRangeArgs(dbPath, 'בראשית'));
    final full = await pausedBookRead(dbPath);
    final suspending = DbReadWorker.suspendForExternalWrite();
    full.release.send(null);
    expect(await suspending, isTrue);
    expect(await full.result, isA<DbReadWorkerSuspended>());
    for (final method in ['textRange', 'bookText']) {
      await expectLater(
        DbReadWorker.request(method, {'dbPath': dbPath}),
        throwsA(isA<DbReadWorkerSuspended>()),
      );
    }

    await File(dbPath).rename('$dbPath.old');
    final replacement = await seedDb('replacement');
    final database = MyDatabase.withPath(replacement);
    (await database.database).execute(
      "UPDATE line SET content = 'replacement' WHERE bookId = 1",
    );
    database.close();
    await File(replacement).rename(dbPath);
    await DbReadWorker.resumeAfterExternalWrite();
    expect(
      await DbReadWorker.request('bookText', {
        'dbPath': dbPath,
        'bookId': 1,
        'title': 'בראשית',
      }),
      List.filled(5, 'replacement').join('\n'),
    );
    final range = await DbReadWorker.request(
      'textRange',
      textRangeArgs(dbPath, 'בראשית'),
    ) as ({int startLine, int endLine, int totalLines, List<String> lines});
    expect(range.lines, List.filled(3, 'replacement'));
    await DbReadWorker.closeConnectionIfRunning();
    await File(dbPath).delete();
  });

  test('סגירה ופתיחה מחדש דוחות timeout ישן של ספר בלי fallback', () async {
    final dbPath = await seedDb('seforim', bigBookLines: 4097);
    const readTimeout = Duration(milliseconds: 50);
    DbReadWorker.stallTimeout = readTimeout;
    final clock = FakeAsync();
    final timerZone = clock.run((_) => Zone.current);
    final full = await runZoned(
      () => pausedBookRead(dbPath),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) =>
            duration == readTimeout
            ? timerZone.createTimer(duration, callback)
            : parent.createTimer(zone, duration, callback),
      ),
    );
    try {
      expect(clock.nonPeriodicTimerCount, 1);
      await DbReadWorker.closeConnectionIfRunning(wait: false);
      DbReadWorker.allowReopen();
      // הקריאה והמחסום נשארים אמיתיים; רק ה-timeout הישן מופעל אחרי הסגירה.
      clock.elapse(readTimeout);
      expect(await full.result, isA<DbReadWorkerSuspended>());
    } finally {
      DbReadWorker.stallTimeout = const Duration(seconds: 10);
      full.release.send(null);
    }
    expect(
      await DbReadWorker.request('bookText', {
        'dbPath': dbPath,
        'bookId': 1,
        'title': 'בראשית',
      }),
      List.generate(5, (i) => 'שורה $i').join('\n'),
    );
  });

  test(
    'סגירה בזמן spawn של שני ה-workers דוחה בקשות גם אחרי פתיחה מחדש',
    () async {
      final dbPath = await seedDb('seforim');
      final pending =
          [
                DbReadWorker.request(
                  'textRange',
                  textRangeArgs(dbPath, 'בראשית'),
                ),
                DbReadWorker.request('bookText', {
                  'dbPath': dbPath,
                  'bookId': 1,
                  'title': 'בראשית',
                }),
              ]
              .map(
                (read) =>
                    read.then<Object?>((v) => v, onError: (Object e) => e),
              )
              .toList();
      await DbReadWorker.closeConnectionIfRunning();
      DbReadWorker.allowReopen();
      expect(
        await Future.wait(pending),
        everyElement(isA<DbReadWorkerSuspended>()),
      );
      expect(
        await DbReadWorker.request('bookText', {
          'dbPath': dbPath,
          'bookId': 1,
          'title': 'בראשית',
        }),
        isNotNull,
      );
    },
  );

  test('dispose בזמן spawn אינו משאיר worker ישן פתוח', () async {
    final dbPath = await seedDb('seforim');
    final first = DbReadWorker.request('bookText', {
      'dbPath': dbPath,
      'bookId': 1,
      'title': 'בראשית',
    }).then<Object?>((v) => v, onError: (Object e) => e);
    DbReadWorker.disposeForTesting();
    expect(await first, isA<DbReadWorkerSuspended>());
    expect(
      await DbReadWorker.request('bookText', {
        'dbPath': dbPath,
        'bookId': 1,
        'title': 'בראשית',
      }),
      isNotNull,
    );
    expect(await DbReadWorker.suspendForExternalWrite(), isTrue);
    await File(dbPath).delete();
  });

  test('fallback שהסתיים אחרי סגירה ופתיחה מחדש אינו מחזיר תוכן ישן', () async {
    final checkpoint = ReceivePort();
    addTearDown(checkpoint.close);
    final read = DbReadWorker.runOnFreshIsolate(
      _pausedFallback(checkpoint.sendPort),
    ).then<Object?>((v) => v, onError: (Object e) => e);
    final release = await checkpoint.first as SendPort;
    await DbReadWorker.closeConnectionIfRunning(wait: false);
    DbReadWorker.allowReopen();
    release.send(null);
    expect(await read, isA<DbReadWorkerSuspended>());
  });
}
