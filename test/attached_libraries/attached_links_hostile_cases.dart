part of 'attached_external_links_test.dart';

void _hostileDatabaseTests() {
  group('מסד עוין או ענק', () {
    test('מעל תקרת השורות — מדולג, מסומן, ולא נבנה שוב עד שינוי', () async {
      final previous = ExternalLinkRepository.maxIndexRows;
      addTearDown(() => ExternalLinkRepository.maxIndexRows = previous);
      ExternalLinkRepository.maxIndexRows = 1;
      final path = attachedDb(
        'ext',
        rows: [_row(0, targetLineIndex: 1), _row(1, targetLineIndex: 2)],
      );
      final library = await attach(path);
      expect(await links.sync(), isEmpty);
      expect(indexRows(library.slug), 0);
      expect(await links.sync(), isEmpty);

      ExternalLinkRepository.maxIndexRows = previous;
      expect(await links.sync(), isEmpty);
      expect(links.tooLargeSlugs.value, {library.slug});
      touch(path);
      await attached.rescan();
      expect(await links.sync(), {library.slug});
      expect(indexRows(library.slug), 2);
      expect(links.tooLargeSlugs.value, isEmpty);
    });

    String? metaSignature(String slug) {
      final db = sqlite3.sqlite3.open(cachePath());
      try {
        return db.select(
              'SELECT targetsSignature FROM attached_external_link_meta '
              'WHERE sourceSlug = ?',
              [slug],
            ).firstOrNull?['targetsSignature']
            as String?;
      } finally {
        db.close();
      }
    }

    List<ExternalLinkFixtureRow> fiveRows() => [
      for (var i = 0; i < 5; i++) _row(i, targetLineIndex: 1),
    ];

    List<String> indexSnapshot(String slug) {
      final db = sqlite3.sqlite3.open(cachePath());
      try {
        return [
          for (final row in db.select(
            'SELECT sourceBookId, sourceLineIndex, targetLineIndex, connectionType '
            'FROM attached_external_link_index WHERE sourceSlug = ? '
            'ORDER BY sourceBookId, sourceLineIndex, targetLineIndex, connectionType',
            [slug],
          ))
            '${row['sourceBookId']}:${row['sourceLineIndex']}:'
                '${row['targetLineIndex']}:${row['connectionType']}',
        ];
      } finally {
        db.close();
      }
    }

    for (final completedRows in [0, 2]) {
      test('כשל בכתיבה ראשונית אחרי $completedRows שורות נשאר לא שלם ומתחדש', () async {
        final previousBatch = ExternalLinkRepository.insertBatchSize;
        addTearDown(
          () => ExternalLinkRepository.insertBatchSize = previousBatch,
        );
        ExternalLinkRepository.insertBatchSize = 2;
        final library = await attach(attachedDb('ext', rows: fiveRows()));
        expect(await links.sync(), {library.slug});
        final full = indexSnapshot(library.slug);

        final db = sqlite3.sqlite3.open(cachePath());
        try {
          for (final table in ['index', 'target', 'meta']) {
            db.execute(
              'DELETE FROM attached_external_link_$table WHERE sourceSlug = ?',
              [library.slug],
            );
          }
          db.execute('''
              CREATE TRIGGER fail_link_batch
              BEFORE INSERT ON attached_external_link_index
              WHEN NEW.sourceLineIndex >= $completedRows
              BEGIN SELECT RAISE(ABORT, 'injected link batch failure'); END;
            ''');
        } finally {
          db.close();
        }

        expect(await links.sync(), isEmpty);
        expect(links.incompleteSlugs.value, {library.slug});
        expect(metaSignature(library.slug), startsWith('!building:'));
        expect(indexRows(library.slug), completedRows);
        expect(links.buildProgress.value, isEmpty);
        expect(links.buildingSlugs.value, isEmpty);

        final reopened = ExternalLinkRepository(
          registry: registry,
          cacheDbPath: () async => cachePath(),
        );
        expect(await reopened.sync(), isEmpty);
        expect(reopened.incompleteSlugs.value, {library.slug});
        expect(indexRows(library.slug), completedRows);
        expect(
          await reopened.linksInRange(
            title: SeforimFixtureIds.bereshitTitle,
            categoryId: null,
            source: BookSource.official,
            startLineIndex: 0,
            endLineIndex: 10,
          ),
          isEmpty,
        );

        final repaired = sqlite3.sqlite3.open(cachePath());
        try {
          repaired.execute('DROP TRIGGER fail_link_batch');
        } finally {
          repaired.close();
        }
        reopened.requestResume(library.slug);
        await reopened.sync();
        expect(reopened.incompleteSlugs.value, isEmpty);
        expect(metaSignature(library.slug), isNot(startsWith('!')));
        expect(indexSnapshot(library.slug), full);
        expect(indexRows(library.slug), 5);
      });
    }

    test('נבנה במנות תוך כדי הקריאה, וה-meta נכתב בסוף', () async {
      final previous = ExternalLinkRepository.insertBatchSize;
      addTearDown(() => ExternalLinkRepository.insertBatchSize = previous);
      ExternalLinkRepository.insertBatchSize = 2;
      final library = await attach(attachedDb('ext', rows: fiveRows()));
      expect(await links.sync(), {library.slug});
      expect(indexRows(library.slug), 5);
      expect(metaSignature(library.slug), isNot(startsWith('!')));
      expect(links.tooLargeSlugs.value, isEmpty);
    });

    test('נעילת יעד בשורה היחידה אינה מסיימת אינדקס ריק', () async {
      final library = await attach(
        attachedDb('ext', rows: [_row(0, targetLineIndex: 1)]),
      );
      await links.sync();
      final full = indexSnapshot(library.slug);
      expect(full, hasLength(1));

      await withLockedOfficial(() => links.rebuild(library.slug));
      expect(links.incompleteSlugs.value, {library.slug});
      expect(metaSignature(library.slug), startsWith('!building:'));
      expect(indexRows(library.slug), 0);

      links.requestResume(library.slug);
      await links.sync();
      expect(links.incompleteSlugs.value, isEmpty);
      expect(metaSignature(library.slug), isNot(startsWith('!')));
      expect(indexSnapshot(library.slug), full);
    });

    test('נעילת גרסת היעד אינה מוחקת אינדקס תקין או בוחרת מסד חלופי', () async {
      final fallbackPath = attachedDb('fallback');
      final fallback = sqlite3.sqlite3.open(fallbackPath);
      try {
        fallback.execute('UPDATE book SET title = ? WHERE id = ?', [
          SeforimFixtureIds.bereshitTitle,
          SeforimFixtureIds.bereshitId,
        ]);
      } finally {
        fallback.close();
      }
      await attach(fallbackPath);
      final library = await attach(
        attachedDb(
          'ext',
          rows: [_row(0, targetSource: null, targetLineIndex: 1)],
        ),
      );
      await links.sync();
      final signature = metaSignature(library.slug);
      final full = indexSnapshot(library.slug);
      final reopened = ExternalLinkRepository(
        registry: registry,
        cacheDbPath: () async => cachePath(),
        officialTarget: () => trustedDbTarget(officialPath),
      );

      await withLockedOfficial(() async {
        await expectLater(
          reopened.sync(),
          throwsA(
            isA<sqlite3.SqliteException>().having(
              (e) => e.resultCode,
              'resultCode',
              sqlite3.SqlError.SQLITE_BUSY,
            ),
          ),
        );
        expect(metaSignature(library.slug), signature);
        expect(indexSnapshot(library.slug), full);
        await expectLater(
          reopened.rebuild(library.slug),
          throwsA(isA<sqlite3.SqliteException>()),
        );
        expect(metaSignature(library.slug), signature);
        expect(indexSnapshot(library.slug), full);
      });
      expect(await reopened.sync(), isEmpty);
      expect(indexSnapshot(library.slug), full);
      final resolved = await reopened.linksInRange(
        title: _commentaryTitle,
        categoryId: null,
        source: BookSource.attached(library.slug),
        startLineIndex: 0,
        endLineIndex: 10,
      );
      expect(resolved.single.targetSource, BookSource.official);
    });

    for (final resume in [false, true]) {
      test('בקשת ${resume ? 'המשך' : 'בנייה מחדש'} שנכשלת לפני תחילת הבנייה '
          'מדווחת סיום ומאפשרת בקשה חוזרת', () async {
        final library = await attach(attachedDb('ext', rows: fiveRows()));
        await links.sync();
        final full = indexSnapshot(library.slug);
        if (resume) {
          final db = sqlite3.sqlite3.open(cachePath());
          try {
            db.execute('BEGIN');
            db.execute(
              "UPDATE attached_external_link_meta SET targetsSignature = "
              "'!building:' || targetsSignature || ? WHERE sourceSlug = ?",
              ['\u0001stop', library.slug],
            );
            db.execute(
              'DELETE FROM attached_external_link_target WHERE sourceSlug = ?',
              [library.slug],
            );
            db.execute('COMMIT');
          } finally {
            db.close();
          }
        }
        final signature = metaSignature(library.slug);
        final reopened = ExternalLinkRepository(
          registry: registry,
          cacheDbPath: () async => cachePath(),
          officialTarget: () => trustedDbTarget(officialPath),
        );
        Future<void> requestAndWait() async {
          final completed = Completer<void>();
          void observe() {
            if (reopened.buildingSlugs.value.isEmpty &&
                !completed.isCompleted) {
              completed.complete();
            }
          }

          reopened.buildingSlugs.addListener(observe);
          try {
            if (resume) {
              reopened.requestResume(library.slug);
            } else {
              reopened.requestRebuild(library.slug);
            }
            await completed.future.timeout(const Duration(seconds: 5));
          } finally {
            reopened.buildingSlugs.removeListener(observe);
          }
        }

        await withLockedOfficial(() async {
          await requestAndWait();
          expect(metaSignature(library.slug), signature);
          expect(indexSnapshot(library.slug), full);
        });
        await requestAndWait();
        expect(reopened.incompleteSlugs.value, isEmpty);
        expect(metaSignature(library.slug), isNot(startsWith('!')));
        expect(indexSnapshot(library.slug), full);
      });
    }

    test('כשל נעילה אחרי רענון מניע סנכרון אוטומטי בשימוש הבא', () async {
      final library = await attach(
        attachedDb('ext', rows: [_row(0, targetLineIndex: 1)]),
      );
      await links.sync();
      final previousSignature = metaSignature(library.slug);
      final updated = sqlite3.sqlite3.open(officialPath);
      try {
        updated.execute(
          "UPDATE schema_meta SET value = '2' WHERE key = 'db_version'",
        );
      } finally {
        updated.close();
      }
      links.resetRuntime();
      Future<int> targetCount() async => (await links.targetsSummary(
        title: SeforimFixtureIds.bereshitTitle,
        categoryId: null,
        source: BookSource.official,
      )).targets.length;

      await withLockedOfficial(() async {
        await expectLater(
          targetCount(),
          throwsA(isA<sqlite3.SqliteException>()),
        );
        await Future<void>.delayed(Duration.zero);
      });
      final deadline = Stopwatch()..start();
      var count = await targetCount();
      while (count == 0 && deadline.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        count = await targetCount();
      }
      expect(count, 1);
      expect(metaSignature(library.slug), isNot(previousSignature));
      expect(metaSignature(library.slug), isNot(startsWith('!')));
      expect(indexRows(library.slug), 1);
    });

    test('תקרה שנחצית אחרי שמנות נכתבו — הכל נמחק והמסד מסומן', () async {
      final batch = ExternalLinkRepository.insertBatchSize;
      final max = ExternalLinkRepository.maxIndexRows;
      addTearDown(() {
        ExternalLinkRepository.insertBatchSize = batch;
        ExternalLinkRepository.maxIndexRows = max;
      });
      ExternalLinkRepository.insertBatchSize = 2;
      ExternalLinkRepository.maxIndexRows = 3;
      final library = await attach(attachedDb('ext', rows: fiveRows()));
      expect(await links.sync(), isEmpty);
      expect(indexRows(library.slug), 0);
      expect(metaSignature(library.slug), startsWith('!toolarge:'));
      expect(links.tooLargeSlugs.value, {library.slug});
    });

    test(
      'בנייה שנקטעה — מסומנת כלא שלמה, לא נבנית שוב, ו-rebuild מתקן',
      () async {
        final library = await attach(attachedDb('ext', rows: fiveRows()));
        expect(await links.sync(), {library.slug});
        expect(links.incompleteSlugs.value, isEmpty);

        // הפסקה באמצע הבנייה: הסימון !building נשאר והאינדקס חלקי.
        final db = sqlite3.sqlite3.open(cachePath());
        db.execute(
          "UPDATE attached_external_link_meta SET targetsSignature = "
          "'!building:' || targetsSignature WHERE sourceSlug = ?",
          [library.slug],
        );
        db.close();

        expect(await links.sync(), isEmpty);
        expect(links.incompleteSlugs.value, {library.slug});
        expect(metaSignature(library.slug), startsWith('!building:'));

        await links.rebuild(library.slug);
        expect(links.incompleteSlugs.value, isEmpty);
        expect(metaSignature(library.slug), isNot(startsWith('!')));
        expect(indexRows(library.slug), 5);
      },
    );

    test('buildingSlugs מציג את המסד בזמן הבנייה ונוקה בסיומה', () async {
      final seen = <Set<String>>[];
      void record() => seen.add(links.buildingSlugs.value);
      links.buildingSlugs.addListener(record);
      addTearDown(() => links.buildingSlugs.removeListener(record));
      final library = await attach(attachedDb('ext', rows: fiveRows()));

      expect(await links.sync(), {library.slug});
      expect(seen.first, {library.slug});
      expect(links.buildingSlugs.value, isEmpty);

      // בלי שינוי — אין בנייה ולכן אין סימון.
      seen.clear();
      expect(await links.sync(), isEmpty);
      expect(seen.where((slugs) => slugs.isNotEmpty), isEmpty);
    });

    /// מנות קטנות ודיווח על כל מנה, בלי השהיות לפי שעון הקיר.
    void smallBatches({int batchSize = 1}) {
      final batch = ExternalLinkRepository.insertBatchSize;
      final interval = ExternalLinkRepository.progressInterval;
      addTearDown(() {
        ExternalLinkRepository.insertBatchSize = batch;
        ExternalLinkRepository.progressInterval = interval;
      });
      ExternalLinkRepository.insertBatchSize = batchSize;
      ExternalLinkRepository.progressInterval = Duration.zero;
    }

    test('buildProgress עולה עד total, ומתנקה בסיום', () async {
      final batch = ExternalLinkRepository.insertBatchSize;
      final interval = ExternalLinkRepository.progressInterval;
      addTearDown(() {
        ExternalLinkRepository.insertBatchSize = batch;
        ExternalLinkRepository.progressInterval = interval;
      });
      ExternalLinkRepository.insertBatchSize = 2;
      ExternalLinkRepository.progressInterval = Duration.zero;
      final library = await attach(attachedDb('ext', rows: fiveRows()));
      final seen = <ExternalLinkBuildProgress>[];
      links.buildProgress.addListener(() {
        final progress = links.buildProgress.value[library.slug];
        if (progress != null) seen.add(progress);
      });

      expect(await links.sync(), {library.slug});
      expect(
        seen.map((p) => p.done),
        orderedEquals([...seen.map((p) => p.done)]..sort()),
      );
      // הדיווח הראשון הוא רשימת ה-slugs, עוד לפני ספירת השורות.
      expect(seen.first.total, 0);
      expect(seen.skip(1).every((p) => p.total == 5), isTrue);
      expect(seen[1].done, 0);
      expect(seen.last.done, 5);
      expect(seen.last.fraction, 1);
      expect(links.buildProgress.value, isEmpty);
      expect(links.buildingSlugs.value, isEmpty);
    });

    test('כשל בסנכרון מנקה את buildProgress', () async {
      await attach(attachedDb('ext', rows: fiveRows()));
      // נתיב שהוא תיקייה — פתיחת cache.db נכשלת.
      final broken = ExternalLinkRepository(
        registry: registry,
        cacheDbPath: () async => tempDir.path,
      );
      await expectLater(broken.sync(), throwsA(anything));
      expect(broken.buildProgress.value, isEmpty);
      expect(broken.buildingSlugs.value, isEmpty);
    });

    test('הסרת מסד לא שלם מנקה את incompleteSlugs', () async {
      final library = await attach(attachedDb('ext', rows: fiveRows()));
      await links.sync();
      final db = sqlite3.sqlite3.open(cachePath());
      db.execute(
        "UPDATE attached_external_link_meta SET targetsSignature = "
        "'!building:' || targetsSignature WHERE sourceSlug = ?",
        [library.slug],
      );
      db.close();
      await links.sync();
      expect(links.incompleteSlugs.value, {library.slug});

      await attached.remove(library);
      await links.sync();
      expect(links.incompleteSlugs.value, isEmpty);
    });

    test(
      'מסד בלי externalLinks או לא נגיש אינו מופיע ב-buildProgress',
      () async {
        final reachablePath = attachedDb('ext', rows: fiveRows());
        await attach(reachablePath);
        await links.sync();
        final plain = await attach(attachedDb('plain'));
        expect(
          plain.capabilities.contains(AttachedLibraryCapability.externalLinks),
          isFalse,
        );

        await registry.closeAll();
        File(reachablePath).renameSync('$reachablePath.away');
        await attached.rescan();
        final keys = <String>{};
        links.buildProgress.addListener(
          () => keys.addAll(links.buildProgress.value.keys),
        );
        links.buildingSlugs.addListener(
          () => keys.addAll(links.buildingSlugs.value),
        );
        await links.sync();
        expect(keys, isEmpty);
      },
    );

    test('rebuild רץ בשרשרת — סנכרונים מקבילים אינם נכשלים', () async {
      final library = await attach(attachedDb('ext', rows: fiveRows()));
      await links.sync();
      final db = sqlite3.sqlite3.open(cachePath());
      db.execute(
        "UPDATE attached_external_link_meta SET targetsSignature = "
        "'!building:' || targetsSignature WHERE sourceSlug = ?",
        [library.slug],
      );
      db.close();

      await Future.wait([
        links.sync(),
        links.rebuild(library.slug),
        links.sync(),
        links.sync(),
      ]);
      expect(links.incompleteSlugs.value, isEmpty);
      expect(indexRows(library.slug), 5);
    });

    /// מעמיד את הבקרה לפני שה-isolate יכול לעבור את נקודת הבקרה הראשונה.
    void onNextBuild(void Function() action) {
      expect(links.onBuildStart, isNull);
      links.onBuildStart = () {
        links.onBuildStart = null;
        action();
      };
      addTearDown(() => links.onBuildStart = null);
    }

    /// בונה את [slug] מחדש ועוצר בנקודת הבקרה הראשונה, גם אם המנה חלקית.
    Future<void> rebuildAndCancel(String slug) async {
      onNextBuild(links.cancelBuild);
      try {
        await links.rebuild(slug);
      } finally {
        links.onBuildStart = null;
      }
    }

    int doneOf(String slug) => links.buildProgress.value[slug]?.done ?? -1;

    Future<void> waitForProgress(
      String slug,
      int minimum,
      Future<Object?> build,
    ) async {
      final reached = Completer<void>();
      void record() {
        if (doneOf(slug) >= minimum && !reached.isCompleted) {
          reached.complete();
        }
      }

      links.buildProgress.addListener(record);
      try {
        record();
        await Future.any([
          reached.future,
          build.then((_) {
            if (!reached.isCompleted) {
              fail('הבנייה הסתיימה לפני דיווח ההתקדמות המצופה');
            }
          }),
        ]);
      } finally {
        links.buildProgress.removeListener(record);
      }
    }

    test('השהיה עוצרת את ההתקדמות, והמשך ממשיך', () async {
      smallBatches();
      final library = await attach(attachedDb('ext', rows: fiveRows()));
      onNextBuild(links.pauseBuild);
      var finished = false;
      final done = links.sync().whenComplete(() => finished = true);
      try {
        // המנה הראשונה נכתבה והבנייה ממתינה בהשהיה.
        await waitForProgress(library.slug, 1, done);
        expect(links.buildPaused.value, isTrue);
        expect(doneOf(library.slug), 1);
        expect(indexRows(library.slug), 1);
        expect(finished, isFalse);

        links.resumeBuild();
        expect(await done, {library.slug});
        expect(indexRows(library.slug), 5);
        expect(links.buildPaused.value, isFalse);
        expect(links.buildProgress.value, isEmpty);
      } finally {
        links.cancelBuild();
        await done;
      }
    });

    test('בזמן השהיה המסד הרשמי אינו נעול לכתיבה', () async {
      smallBatches();
      final library = await attach(attachedDb('ext', rows: fiveRows()));
      onNextBuild(links.pauseBuild);
      final done = links.sync();
      try {
        await waitForProgress(library.slug, 1, done);
        expect(indexRows(library.slug), 1);
        final writer = sqlite3.sqlite3.open(officialPath);
        try {
          expect(
            writer.select('PRAGMA journal_mode').first.values.first,
            'delete',
          );
          // BEGIN EXCLUSIVE נכשל מיד כשחיבור אחר מחזיק נעילת קריאה.
          writer.execute('BEGIN EXCLUSIVE');
          writer.execute('ROLLBACK');
        } finally {
          writer.close();
        }
        links.resumeBuild();
        expect(await done, {library.slug});
      } finally {
        links.cancelBuild();
        await done;
      }
    });

    test('נעילת יעד אחרי מנה שמורה מתחדשת ללא אובדן או כפילות', () async {
      smallBatches();
      final library = await attach(attachedDb('ext', rows: fiveRows()));
      await links.sync();
      final full = indexSnapshot(library.slug);
      onNextBuild(links.pauseBuild);
      final done = links.rebuild(library.slug);
      try {
        await waitForProgress(library.slug, 1, done);
        expect(indexRows(library.slug), 1);
        await withLockedOfficial(() async {
          links.resumeBuild();
          await done;
        });
      } finally {
        links.cancelBuild();
        await done;
      }
      expect(links.incompleteSlugs.value, {library.slug});
      expect(metaSignature(library.slug), startsWith('!building:'));
      expect(indexRows(library.slug), 1);

      links.requestResume(library.slug);
      await links.sync();
      expect(links.incompleteSlugs.value, isEmpty);
      expect(indexSnapshot(library.slug), full);
      expect(indexRows(library.slug), 5);
    });

    test('ביטול בזמן נעילת יעד אינו ממתין לכל המנה', () async {
      smallBatches(batchSize: 10);
      final library = await attach(
        attachedDb(
          'locked-target',
          rows: [for (var i = 0; i < 30; i++) _row(i, targetLineIndex: 1)],
        ),
      );
      await links.sync();
      final nextLibrary = await attach(
        attachedDb('after-cancel', rows: [_row(0, targetLineIndex: 2)]),
      );
      final ready = ReceivePort();
      final writer = _holdExclusiveWriter(officialPath, ready.sendPort);
      SendPort? release;
      final scanned = <int>[];
      void record() {
        final progress = links.buildProgress.value[library.slug];
        if (progress != null && progress.done > 0) scanned.add(progress.done);
      }

      links.buildProgress.addListener(record);
      try {
        release = await Future.any<SendPort>([
          ready.first.then((message) => message as SendPort),
          writer.then<SendPort>(
            (_) => throw StateError('writer exited before acquiring the lock'),
          ),
        ]);
        onNextBuild(links.cancelBuild);
        await links.rebuild(library.slug);
        expect(scanned, isEmpty);
        expect(indexRows(library.slug), 0);
        expect(links.incompleteSlugs.value, {library.slug});
        expect(metaSignature(library.slug), endsWith('\u0001stop'));
        expect(metaSignature(nextLibrary.slug), isNull);
        expect(indexRows(nextLibrary.slug), 0);
      } finally {
        links.cancelBuild();
        release?.send(null);
        ready.close();
        links.buildProgress.removeListener(record);
        await writer;
      }
      links.requestResume(library.slug);
      await links.sync();
      expect(links.incompleteSlugs.value, isEmpty);
      expect(indexRows(library.slug), 30);
      expect(indexSnapshot(library.slug).toSet(), hasLength(30));
      expect(indexRows(nextLibrary.slug), 1);
    });

    test('עצירה בזמן השהיה מסיימת את הסנכרון ושומרת התקדמות', () async {
      smallBatches();
      final library = await attach(attachedDb('ext', rows: fiveRows()));
      onNextBuild(links.pauseBuild);
      final done = links.sync();
      try {
        await waitForProgress(library.slug, 1, done);
        links.cancelBuild();
        expect(await done, isEmpty);
        expect(indexRows(library.slug), 1);
        expect(links.incompleteSlugs.value, {library.slug});
        expect(metaSignature(library.slug), contains('stop'));
        expect(links.buildPaused.value, isFalse);
        expect(links.buildProgress.value, isEmpty);
      } finally {
        links.cancelBuild();
        await done;
      }
    });

    test('requestRebuild כפול ללחיצה כפולה מתבצע פעם אחת', () async {
      final library = await attach(attachedDb('ext', rows: fiveRows()));
      await links.sync();
      var builds = 0;
      links.buildingSlugs.addListener(() {
        if (links.buildingSlugs.value.isNotEmpty) builds++;
      });

      links.requestRebuild(library.slug);
      links.requestRebuild(library.slug);
      await links.sync();
      expect(builds, 1);
      expect(indexRows(library.slug), 5);

      // אחרי שהסתיימה, בקשה חדשה מתקבלת.
      links.requestRebuild(library.slug);
      await links.sync();
      expect(builds, 2);
    });

    test(
      'ההתקדמות מונוטונית ומגיעה ל-total גם עם שורות לא פתורות והמשך',
      () async {
        final library = await attach(
          attachedDb(
            'ext',
            rows: [
              _row(0, targetLineIndex: 1),
              _row(1, targetTitle: 'אין כזה', targetLineIndex: 1),
              _row(2, targetLineIndex: 1),
              _row(3, targetTitle: 'אין כזה', targetLineIndex: 1),
              _row(4, targetLineIndex: 1),
            ],
          ),
        );
        await links.sync();
        // כל ריצה (הבנייה שנקטעה וההמשך) ברשימה משלה.
        final runs = <List<int>>[];
        var total = 0;
        links.buildProgress.addListener(() {
          final progress = links.buildProgress.value[library.slug];
          if (progress == null) return;
          if (progress.total == 0) runs.add([]);
          runs.last.add(progress.done);
          if (progress.total > 0) total = progress.total;
        });

        smallBatches(batchSize: 2);
        await rebuildAndCancel(library.slug);
        links.requestResume(library.slug);
        await links.sync();
        expect(links.buildProgress.value, isEmpty);

        expect(total, 5);
        expect(runs, hasLength(2));
        for (final run in runs) {
          expect(run, orderedEquals([...run]..sort()));
        }
        expect(runs.last.last, 5);
        expect(indexRows(library.slug), 3);
      },
    );

    /// שורה 0 עם שני קישורים ושורה 1 עם ארבעה: מנה של עד שלושה עשויה
    /// להיחתך באמצע קישורי שורה. ההמשך קורא את השורה האחרונה כולה מחדש.
    List<ExternalLinkFixtureRow> fourPerLine() => [
      for (var target = 0; target < 2; target++)
        _row(0, targetLineIndex: target),
      for (final type in ['SOURCE', 'REFERENCE'])
        for (var target = 0; target < 2; target++)
          _row(1, targetLineIndex: target, connectionType: type),
    ];

    /// ההתקדמות הראשונה (done) שדווחה אחרי ספירת השורות במהלך [action].
    Future<int> firstDoneDuring(String slug, Future<void> Function() action) {
      int? first;
      void record() {
        final progress = links.buildProgress.value[slug];
        if (first == null && progress != null && progress.total > 0) {
          first = progress.done;
        }
      }

      links.buildProgress.addListener(record);
      return action().then((_) {
        links.buildProgress.removeListener(record);
        return first!;
      });
    }

    test('עצירה שומרת התקדמות, מסמנת לא שלם ומנקה את buildProgress', () async {
      final library = await attach(attachedDb('ext', rows: fourPerLine()));
      await links.sync();
      smallBatches(batchSize: 3);
      await rebuildAndCancel(library.slug);

      expect(links.incompleteSlugs.value, {library.slug});
      expect(metaSignature(library.slug), startsWith('!building:'));
      expect(links.buildProgress.value, isEmpty);
      expect(links.buildingSlugs.value, isEmpty);
      expect(indexRows(library.slug), inInclusiveRange(1, 3));
    });

    test(
      'requestResume ממשיך מהנקודה השמורה — אינדקס זהה, בלי כפילויות',
      () async {
        final library = await attach(attachedDb('ext', rows: fourPerLine()));
        await links.sync();
        final continuous = indexSnapshot(library.slug);
        expect(continuous, hasLength(6));

        for (final batchSize in [1, 3]) {
          smallBatches(batchSize: batchSize);
          await rebuildAndCancel(library.slug);
          final saved = indexRows(library.slug);
          expect(saved, inInclusiveRange(1, batchSize));

          final firstDone = await firstDoneDuring(library.slug, () async {
            links.requestResume(library.slug);
            await links.sync();
          });
          // שורה 0 כוללת שני קישורים; חוזרים לתחילת השורה האחרונה שנשמרה.
          expect(firstDone, saved <= 2 ? 0 : 2);
          expect(indexSnapshot(library.slug), continuous);
          expect(links.incompleteSlugs.value, isEmpty);
          expect(metaSignature(library.slug), isNot(startsWith('!')));
        }
      },
    );

    test('טביעת אצבע שונה — המשך בונה מאפס', () async {
      final path = attachedDb('ext', rows: fourPerLine());
      final library = await attach(path);
      await links.sync();
      final continuous = indexSnapshot(library.slug);

      smallBatches(batchSize: 3);
      await rebuildAndCancel(library.slug);
      touch(path);
      await attached.rescan();

      final firstDone = await firstDoneDuring(library.slug, () async {
        links.requestResume(library.slug);
        await links.sync();
      });
      expect(firstDone, 0);
      expect(indexSnapshot(library.slug), continuous);
      expect(links.incompleteSlugs.value, isEmpty);
    });

    test('requestRebuild אחרי עצירה בונה מאפס', () async {
      final library = await attach(attachedDb('ext', rows: fourPerLine()));
      await links.sync();
      final continuous = indexSnapshot(library.slug);

      smallBatches(batchSize: 3);
      await rebuildAndCancel(library.slug);

      final firstDone = await firstDoneDuring(library.slug, () async {
        links.requestRebuild(library.slug);
        await links.sync();
      });
      expect(firstDone, 0);
      expect(indexSnapshot(library.slug), continuous);
      expect(links.incompleteSlugs.value, isEmpty);
    });

    /// כותב ל-meta את סימון `!building` של [slug] עם [suffix], כמו שהיה נשאר
    /// אחרי קריסה (בלי סיומת) או ניסיון אוטומטי שקדם לה.
    void setBuildingMarker(String slug, String suffix) {
      final base = metaSignature(slug)!.split('\u0001').first;
      final db = sqlite3.sqlite3.open(cachePath());
      db.execute(
        'UPDATE attached_external_link_meta SET targetsSignature = ? '
        'WHERE sourceSlug = ?',
        [base + suffix, slug],
      );
      db.close();
    }

    /// בנייה שנקטעה אחרי מנה ראשונה: אינדקס חלקי ונקודת המשך שמורה.
    Future<({String slug, List<String> full})> interruptedBuild() async {
      final library = await attach(attachedDb('ext', rows: fourPerLine()));
      await links.sync();
      final full = indexSnapshot(library.slug);
      smallBatches(batchSize: 3);
      await rebuildAndCancel(library.slug);
      expect(indexRows(library.slug), inInclusiveRange(1, 3));
      return (slug: library.slug, full: full);
    }

    for (final manual in [false, true]) {
      test('המשך ${manual ? 'ידני' : 'אוטומטי'} מעל אינדקס שהושלם בונה מאפס, '
          'בלי כפילות יעדים (issue #2977)', () async {
        final library = await attach(attachedDb('ext', rows: fourPerLine()));
        await links.sync();
        final full = indexSnapshot(library.slug);
        // סימון בנייה מעל האינדקס הקודם, כמו שהשאירה בנייה שנקטעה לפני המנה
        // הראשונה בגרסה 0.9.98: היעדים והשורות הישנות (שורה 0 התיישנה) נשארו.
        final db = sqlite3.sqlite3.open(cachePath());
        db.execute(
          'UPDATE attached_external_link_index SET targetLineIndex = 9 '
          'WHERE sourceSlug = ? AND sourceLineIndex = 0',
          [library.slug],
        );
        db.execute(
          "UPDATE attached_external_link_meta SET targetsSignature = "
          "'!building:' || targetsSignature WHERE sourceSlug = ?",
          [library.slug],
        );
        db.close();

        if (manual) {
          links.requestResume(library.slug);
          await links.sync();
        } else {
          expect(await links.sync(autoResume: true), {library.slug});
        }
        expect(indexSnapshot(library.slug), full);
        expect(metaSignature(library.slug), isNot(startsWith('!')));
        expect(links.incompleteSlugs.value, isEmpty);
      });
    }

    test('המשך אוטומטי: קריסה (בלי סיומת) עם התקדמות ממשיכה', () async {
      final build = await interruptedBuild();
      setBuildingMarker(build.slug, '');

      expect(await links.sync(autoResume: true), {build.slug});
      expect(indexSnapshot(build.slug), build.full);
      expect(links.incompleteSlugs.value, isEmpty);
    });

    test('המשך אוטומטי: התקדמות מאז הניסיון הקודם ממשיכה', () async {
      final build = await interruptedBuild();
      final previousRows = indexRows(build.slug) - 1;
      setBuildingMarker(build.slug, '\u0001auto=$previousRows');

      expect(await links.sync(autoResume: true), {build.slug});
      expect(indexSnapshot(build.slug), build.full);
    });

    test(
      'המשך אוטומטי: בלי התקדמות (גם קריסה באמצע ניסיון) לא ממשיך',
      () async {
        final build = await interruptedBuild();
        final rows = indexRows(build.slug);
        setBuildingMarker(build.slug, '\u0001auto=$rows');

        expect(await links.sync(autoResume: true), isEmpty);
        expect(links.incompleteSlugs.value, {build.slug});
        expect(indexRows(build.slug), rows);
      },
    );

    test('המשך אוטומטי: עצירה ידנית לא ממשיכה, והמשך ידני כן', () async {
      final build = await interruptedBuild();
      expect(metaSignature(build.slug), contains('\u0001stop'));

      expect(await links.sync(autoResume: true), isEmpty);
      expect(links.incompleteSlugs.value, {build.slug});

      links.requestResume(build.slug);
      await links.sync();
      expect(indexSnapshot(build.slug), build.full);
      expect(links.incompleteSlugs.value, isEmpty);
    });

    test('בלי autoResume אין המשך אוטומטי', () async {
      final build = await interruptedBuild();
      setBuildingMarker(build.slug, '');

      expect(await links.sync(), isEmpty);
      expect(links.incompleteSlugs.value, {build.slug});
    });

    test('מצב חסכוני אינו משנה את התוצאה הסופית', () async {
      final batch = ExternalLinkRepository.insertBatchSize;
      addTearDown(() => ExternalLinkRepository.insertBatchSize = batch);
      ExternalLinkRepository.insertBatchSize = 4;
      final library = await attach(attachedDb('ext', rows: fiveRows()));
      var sawEconomy = false;
      onNextBuild(() {
        links.setBuildEconomy(true);
        sawEconomy = links.buildEconomy.value;
      });

      expect(await links.sync(), {library.slug});
      expect(sawEconomy, isTrue);
      expect(indexRows(library.slug), 5);
      expect(metaSignature(library.slug), isNot(startsWith('!')));
      expect(links.buildEconomy.value, isFalse);
    });

    test('המשך שומר על תקרת שורות המקור גם כשיעד אינו נפתר', () async {
      final cap = ExternalLinkRepository.maxIndexRows;
      addTearDown(() => ExternalLinkRepository.maxIndexRows = cap);
      ExternalLinkRepository.maxIndexRows = 5;
      smallBatches(batchSize: 2);
      final library = await attach(
        attachedDb(
          'resume-cap',
          rows: [
            _row(0, targetTitle: 'חסר', targetLineIndex: 1),
            for (var i = 1; i < 6; i++) _row(i, targetLineIndex: 1),
          ],
        ),
      );
      await links.sync();
      expect(links.tooLargeSlugs.value, contains(library.slug));
      await rebuildAndCancel(library.slug);
      expect(indexRows(library.slug), inInclusiveRange(0, 1));
      expect(links.incompleteSlugs.value, {library.slug});
      links.requestResume(library.slug);
      await links.sync();
      expect(links.tooLargeSlugs.value, contains(library.slug));
      expect(indexRows(library.slug), 0);
    });

    test('סריקת יעדים חסרים מכבדת השהיה, עצירה ומנות חסכוניות', () async {
      smallBatches(batchSize: 4);
      final library = await attach(
        attachedDb(
          'unresolved',
          rows: [
            for (var i = 0; i < 30; i++)
              _row(i, targetTitle: 'חסר', targetLineIndex: 1),
          ],
        ),
      );
      final reported = <int>[];
      void record() {
        final progress = links.buildProgress.value[library.slug];
        if (progress != null && progress.total > 0) reported.add(progress.done);
      }

      onNextBuild(() {
        links.setBuildEconomy(true);
        links.pauseBuild();
      });
      links.buildProgress.addListener(record);
      final first = links.sync();
      try {
        await waitForProgress(library.slug, 1, first);
        expect(reported.last, inInclusiveRange(1, 2));
        expect(links.buildEconomy.value, isTrue);
      } finally {
        links.cancelBuild();
        await first;
        links.buildProgress.removeListener(record);
      }
      expect(links.incompleteSlugs.value, {library.slug});
      expect(indexRows(library.slug), 0);
      expect(metaSignature(library.slug), endsWith('\u0001stop'));
    });

    test('כותרת יעד ארוכה מדי אינה נפתרת', () async {
      final library = await attach(
        attachedDb(
          'ext',
          rows: [
            _row(
              0,
              targetTitle: 'x' * (kMaxExternalTextLength + 1),
              targetLineIndex: 1,
            ),
            _row(1, targetLineIndex: 2),
          ],
        ),
      );
      final book = await bookOf(
        BookSource.attached(library.slug),
        _commentaryTitle,
      );
      expect(await externalIn(book), hasLength(1));
    });
  });
}
