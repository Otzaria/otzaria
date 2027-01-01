part of 'library_update_repository.dart';

extension LibraryDeltaRun on LibraryUpdateRepository {
  Future<LibraryDeltaApplyResult> _applyDeltaPlan(
    LibraryUpdatePlan plan, {
    required String dbPath,
    required Directory cacheDir,
    required LibraryUpdateTimings timings,
    required LibraryUpdateRunProgress progress,
    bool Function()? isCancelled,
  }) async {
    if (LibraryUpdateRepository._hasWindowsReadOnlyAttribute(dbPath)) {
      throw LibraryUpdateReadOnlyException(p.dirname(dbPath));
    }
    // סך-הבתים של ה-hash מהריצה הקודמת — total מדויק למד ההתקדמות (גודל
    // הקובץ הוא הערכת-יתר של ~25%). בריצה הראשונה נופלים לגודל הקובץ.
    final hintFile = File(p.join(cacheDir.path, 'verify_total_bytes.txt'));
    final verifyTotalHint = await LibraryUpdateRepository._readIntQuietly(
      hintFile,
    );

    // רמז בתים לכל טבלה — נדרש כשהמניפסט מאפשר אימות חלקי, שאז ה-total הוא
    // סכום הטבלאות המאומתות בלבד ולא גודל הקובץ.
    final tableBytesFile = File(
      p.join(cacheDir.path, 'verify_table_bytes.json'),
    );
    final verifyTableBytes =
        await LibraryUpdateRepository._readTableBytesQuietly(tableBytesFile);

    final steps = plan.deltaSteps;
    timings.describe(
      'plan: ${plan.kind.name} ${plan.localVersion}->${plan.targetVersion}, '
      '${steps.length} steps, pipeline=${pipeline.name}, '
      'download=${plan.totalDownloadSize}B, '
      'extracted=${plan.deltaUncompressedBytes}B',
    );
    // שרשרת קודמת נקטעה לפני שאומתה: הצעד הראשון מאמת גם את מצב ההתחלה.
    final startsUnverified = await File(
      unverifiedMarker.unverifiedMarkerPathFor(dbPath),
    ).exists();
    final markerVersion = unverifiedMarker.unverifiedVersion(dbPath);
    final startState = startsUnverified
        ? 'unverified (marker v${markerVersion ?? '?'})'
        : 'trusted';
    timings.describe(
      'verification: ${pipeline.chainVerification.name}, '
      'start state: $startState',
    );
    // לפני בדיקת המקום: patch של תוכנית אחרת שנשאר בקאש תופס גיגה-בייטים
    // שבלעדיהם הבדיקה תיכשל, והניקוי שבסוף לא היה מגיע לעולם.
    await _deleteStalePatchFiles(cacheDir, steps);
    final dbInfo = await diskSpaceProvider(p.dirname(dbPath));
    // לפני הצעדים: אחריהם הכונן של עדכון בלי רשת עשוי להיות מנותק.
    final fullDb = plan.fullDbAsset;
    final freshDbBytes = fullDb == null ? null : await fullDbSizeProbe(fullDb);
    // מכינים את הנתיב כעת; מתקינים אותו רק אחרי השהיית חיבורי SQLite.
    final run = _DeltaRun(
      steps: steps,
      dbPath: dbPath,
      cacheDir: cacheDir,
      applier: await applierProvider(),
      maxDatabaseBytes: dbInfo.supportsLargeFiles ? null : fat32MaxFileBytes,
      timings: timings,
      progress: progress,
      isCancelled: isCancelled,
      verification: pipeline.chainVerification,
      startsUnverified: startsUnverified,
      hintFile: hintFile,
      tableBytesFile: tableBytesFile,
      verifyTotalHint: verifyTotalHint,
      verifyTableBytes: verifyTableBytes,
      freshDbBytes: freshDbBytes,
    );
    try {
      try {
        if (run.verification == LibraryChainVerification.perTransaction) {
          for (var start = 0; start < steps.length;) {
            final size = await _chunkSizeForDiskSpace(run, start);
            await _runChunk(run, start, start + size);
            start += size;
          }
        } else {
          for (var i = 0; i < steps.length; i++) {
            await _runStep(run, i);
          }
        }
      } finally {
        // כל יציאה מהלולאה עוצרת את ההבאה שברקע וממתינה לה, כדי שלא תמשיך
        // לכתוב לקאש אחרי שהריצה חזרה.
        final dropped = await run.pending?.patch.discard(_deleteQuietlyAsync);
        if (dropped != null && StagedPatch.isWorthLogging(dropped)) {
          timings.describe(
            'prefetched patch dropped with its error: ${dropped.runtimeType}',
          );
        }
      }
    } catch (error, stackTrace) {
      if (!run.result.hasDatabaseChanges) rethrow;
      await _failAfterAppliedSteps(run, error, stackTrace);
    }
    return _finishRun(run);
  }

  /// מקטע של הצעדים [start] עד [end]: מביא את כל ה-patches שלו לקאש, ואז מחיל
  /// אותם בטרנזקציה אחת. כשל או ביטול לפני ההחלה משאירים את מה שהובא.
  Future<void> _runChunk(_DeltaRun run, int start, int end) async {
    final patchPaths = <String>[];
    for (var i = start; i < end; i++) {
      _throwIfCancelled(run.isCancelled);
      patchPaths.add(
        await run.timings.measure(
          'step ${i + 1}/${run.steps.length} fetch',
          () => _stageStepPatch(
            cacheDir: run.cacheDir,
            dbPath: run.dbPath,
            step: run.steps[i],
            report: _stepReport(run, i),
            isCancelled: run.isCancelled,
          ),
        ),
      );
    }
    _throwIfCancelled(run.isCancelled);
    var keepPatches = false;
    try {
      await _applyChunk(run, start, patchPaths);
    } on LibraryUpdateDatabaseBusyException {
      // הנעילה זמנית; הניסיון הבא משתמש ב-patches בלי הורדה מחדש.
      keepPatches = true;
      rethrow;
    } finally {
      if (!keepPatches) {
        for (final path in patchPaths) {
          await _deleteQuietlyAsync(path);
        }
      }
    }
  }

  LibraryUpdateStepProgress _stepReport(_DeltaRun run, int i) =>
      LibraryUpdateStepProgress(
        sink: run.progress.call,
        stepIndex: i,
        totalSteps: run.steps.length,
      );

  /// כמה צעדים מ-[start] נכנסים במקטע אחד לפי המקום הפנוי, לפחות אחד. צעד בודד
  /// נבדק אחר כך כרגיל, ולכן מקום שמספיק לעדכון צעד-אחר-צעד אינו נכשל כאן.
  Future<int> _chunkSizeForDiskSpace(_DeltaRun run, int start) async {
    final maxSize = math.min(
      kMaxPatchesPerTransaction,
      run.steps.length - start,
    );
    if (maxSize <= 1) return 1;
    final dbDir = p.dirname(run.dbPath);
    final cacheInfo = await diskSpaceProvider(run.cacheDir.path);
    final dbInfo = await diskSpaceProvider(dbDir);
    final sameVolume = isSameVolume(
      run.cacheDir.path,
      cacheInfo,
      dbDir,
      dbInfo,
      isAndroid: isAndroid,
    );
    bool fits(DiskSpaceInfo info, int needed) =>
        info.freeBytes < 0 || info.freeBytes >= needed;
    for (var size = maxSize; size > 1; size--) {
      final files = [
        for (var i = start; i < start + size; i++)
          run.steps[i].manifest.patchFiles.first,
      ];
      final extracted = files.fold<int>(
        0,
        (sum, f) => sum + f.uncompressedSize,
      );
      final compressed = _stagesCompressedCopy
          ? files.map((f) => f.size).reduce(math.max)
          : 0;
      // כל ה-patches חולצו יחד בקאש, וכל דף שהם נוגעים בו נכתב ל-WAL פעם אחת.
      final cacheNeeded = extracted + compressed;
      final ok = sameVolume
          ? fits(cacheInfo, cacheNeeded + extracted)
          : fits(cacheInfo, cacheNeeded) && fits(dbInfo, extracted);
      if (ok) return size;
    }
    return 1;
  }

  /// מחיל את ה-patches של המקטע שמתחיל ב-[start] בטרנזקציה אחת.
  Future<void> _applyChunk(
    _DeltaRun run,
    int start,
    List<String> patchPaths,
  ) async {
    final chunk = run.steps.sublist(start, start + patchPaths.length);
    final verification = stepVerification(
      mode: run.verification,
      manifest: chunk.last.manifest,
      isFirst: start == 0,
      isLast: true,
      startsUnverified: run.startsUnverified,
    );
    var report = _stepReport(run, start);
    report(LibraryUpdatePhase.applying);
    String? currentStage;
    final label = chunk.length == 1
        ? 'step ${start + 1}/${run.steps.length}'
        : 'steps ${start + 1}-${start + chunk.length}/${run.steps.length}';
    final stageClock = run.timings.stageClock('$label apply');
    final applyTimer = Stopwatch()..start();
    final PatchApplyResult chunkResult;
    try {
      chunkResult = await _applyStepInQueue(
        applier: run.applier,
        maxDatabaseBytes: run.maxDatabaseBytes,
        initializeSqliteTempDirectory: () async {
          if (run.sqliteTempDirectoryInitialized) return;
          await sqliteTempDirectoryInitializer();
          run.sqliteTempDirectoryInitialized = true;
        },
        dbPath: run.dbPath,
        patches: [
          for (var i = 0; i < chunk.length; i++)
            (patchPath: patchPaths[i], manifest: chunk[i].manifest),
        ],
        fromVersion: chunk.first.fromVersion,
        toVersion: chunk.last.toVersion,
        verification: verification,
        runId: run.runId,
        stepIndex: start,
        totalSteps: run.steps.length,
        timings: run.timings,
        isCancelled: run.isCancelled,
        verifyTotalBytesHint: run.verifyTotalHint,
        verifyTableBytesHint: run.verifyTableBytes,
        onStepStart: (i) {
          report = _stepReport(run, start + i);
          report(LibraryUpdatePhase.applying, stage: currentStage);
        },
        onStage: (stage) {
          currentStage = stage;
          stageClock.enter(stage);
          report(LibraryUpdatePhase.applying, stage: stage);
        },
        onApplyProgress: (rowsDone, rowsTotal) => report(
          LibraryUpdatePhase.applying,
          stage: currentStage,
          applyProgress: LibraryUpdateRepository._fraction(rowsDone, rowsTotal),
        ),
        onVerifyProgress: (done, total) {
          run.lastVerifyDone = done;
          report(
            LibraryUpdatePhase.applying,
            stage: currentStage ?? 'verifyToHash',
            applyProgress: LibraryUpdateRepository._fraction(done, total),
          );
        },
      );
    } finally {
      stageClock.close();
      run.timings.record('$label apply (total)', applyTimer.elapsed);
    }
    await _recordAppliedStep(
      run,
      chunk.last,
      chunkResult,
      steps: chunk.length,
    );
  }

  /// צעד אחד: קבלת ה-patch, החלתו, וניקויו (נשמר רק כשהמסד היה נעול).
  Future<void> _runStep(_DeltaRun run, int i) async {
    final prefetched = run.pending;
    run.pending = null;
    final report =
        prefetched?.progress ??
        LibraryUpdateStepProgress(
          sink: run.progress.call,
          stepIndex: i,
          totalSteps: run.steps.length,
        );
    final patchPath = await _takeStepPatch(run, i, prefetched?.patch, report);
    var keepPatch = false;
    try {
      await _applyStep(run, i, patchPath, report);
    } on LibraryUpdateDatabaseBusyException {
      // ה-patch אומת, והנעילה זמנית; הניסיון הבא משתמש בו בלי הורדה מחדש.
      keepPatch = true;
      rethrow;
    } finally {
      // מנקה גם בכשל apply, לא רק בהצלחה.
      if (!keepPatch) await _deleteQuietlyAsync(patchPath);
    }
  }

  /// ה-patch של צעד [i]: זה שהובא מראש ([prefetched]), או הבאה רגילה.
  Future<String> _takeStepPatch(
    _DeltaRun run,
    int i,
    StagedPatch? prefetched,
    LibraryUpdateStepProgress report,
  ) async {
    final label = 'step ${i + 1}/${run.steps.length}';
    final step = run.steps[i];
    String? staged;
    if (prefetched != null) {
      // מכאן ההתקדמות של ההבאה מוצגת, והצעד הקודם כבר הסתיים.
      report.muted = false;
      report(LibraryUpdatePhase.downloading);
      final waited = Stopwatch()..start();
      try {
        staged = await prefetched.take();
      } finally {
        run.timings.record('$label waited for prefetch', waited.elapsed);
      }
      if (staged != null) {
        try {
          // ה-patch כבר תופס את מקומו, וההחלה מוסיפה את ה-WAL שלה.
          await _ensureDiskSpaceForDeltaStep(
            cacheDir: run.cacheDir,
            patchFile: step.manifest.patchFiles.first,
            dbDir: p.dirname(run.dbPath),
            reusableExtracted: true,
          );
        } catch (_) {
          await _deleteQuietlyAsync(staged);
          rethrow;
        }
      }
    }
    return staged ??
        await run.timings.measure(
          '$label fetch',
          () => _stageStepPatch(
            cacheDir: run.cacheDir,
            dbPath: run.dbPath,
            step: step,
            report: report,
            isCancelled: run.isCancelled,
          ),
        );
  }

  /// מחיל את [patchPath] של צעד [i], ותוך כדי כך מתחיל להביא את הבא.
  Future<void> _applyStep(
    _DeltaRun run,
    int i,
    String patchPath,
    LibraryUpdateStepProgress report,
  ) async {
    final step = run.steps[i];
    final label = 'step ${i + 1}/${run.steps.length}';
    final overlapped = pipeline == LibraryUpdatePipeline.overlapped;
    final verification = run.verificationFor(i);
    // צעד שאינו מאמת לא מדווח בתים, ואסור שישאיר את הספירה של קודמו.
    if (run.verification == LibraryChainVerification.onceOnLastStep) {
      run.lastVerifyDone = 0;
    }
    // ביטול בדיוק אחרי החילוץ ולפני ההחלה — עוצרים לפני שנוגעים ב-DB.
    _throwIfCancelled(run.isCancelled);
    report(LibraryUpdatePhase.applying);
    if (_shouldPrefetch(run.steps, i)) {
      run.pending = _prefetchStep(
        steps: run.steps,
        index: i + 1,
        cacheDir: run.cacheDir,
        dbPath: run.dbPath,
        timings: run.timings,
        progress: run.progress,
        isCancelled: run.isCancelled,
      );
    } else if (overlapped && i == run.steps.length - 1) {
      // הצעדים הקודמים הוחלו וה-patch האחרון חולץ במלואו: הכונן אינו נקרא עוד.
      run.progress.releaseSource();
    }
    // מד השורות מדווח בלי שם שלב; ה-onStage האחרון הוא השלב שבו הוא נמדד
    // ('upserts' או 'deletes'), וה-BLoC גוזר ממנו את ההודעה.
    String? currentStage;
    final stageClock = run.timings.stageClock('$label apply');
    final applyTimer = Stopwatch()..start();
    final PatchApplyResult stepResult;
    try {
      stepResult = await _applyStepInQueue(
        applier: run.applier,
        maxDatabaseBytes: run.maxDatabaseBytes,
        initializeSqliteTempDirectory: () async {
          if (run.sqliteTempDirectoryInitialized) return;
          await sqliteTempDirectoryInitializer();
          run.sqliteTempDirectoryInitialized = true;
        },
        dbPath: run.dbPath,
        patches: [(patchPath: patchPath, manifest: step.manifest)],
        fromVersion: step.fromVersion,
        toVersion: step.toVersion,
        verification: verification,
        runId: run.runId,
        stepIndex: i,
        totalSteps: run.steps.length,
        timings: run.timings,
        isCancelled: run.isCancelled,
        verifyTotalBytesHint: run.verifyTotalHint,
        verifyTableBytesHint: run.verifyTableBytes,
        onStage: (stage) {
          currentStage = stage;
          stageClock.enter(stage);
          report(LibraryUpdatePhase.applying, stage: stage);
        },
        onApplyProgress: (rowsDone, rowsTotal) => report(
          LibraryUpdatePhase.applying,
          stage: currentStage,
          applyProgress: LibraryUpdateRepository._fraction(rowsDone, rowsTotal),
        ),
        onVerifyProgress: (done, total) {
          run.lastVerifyDone = done;
          report(
            LibraryUpdatePhase.applying,
            stage: currentStage ?? 'verifyToHash',
            applyProgress: LibraryUpdateRepository._fraction(done, total),
          );
        },
      );
    } finally {
      stageClock.close();
      run.timings.record('$label apply (total)', applyTimer.elapsed);
    }
    if (verification.toHash &&
        run.verification == LibraryChainVerification.onceOnLastStep) {
      run.timings.describe('verify (last step, full)');
    }
    await _recordAppliedStep(run, step, stepResult);
  }

  Future<void> _recordAppliedStep(
    _DeltaRun run,
    PatchEdge step,
    PatchApplyResult stepResult, {
    int steps = 1,
  }) async {
    run.result = run.result.addStep(stepResult, steps: steps);
    final deferred = stepResult.deferredTables.toSet();
    if (run.verification == LibraryChainVerification.perTransaction) {
      run.lastAppliedManifest = step.manifest;
      final previousDeferred = run.deferredIntersection;
      run.deferredIntersection = previousDeferred == null
          ? deferred
          : previousDeferred.intersection(deferred);
    }
    if (stepResult.verifyTableBytes.isNotEmpty) {
      final mergedTableBytes = {
        ...?run.verifyTableBytes,
        ...stepResult.verifyTableBytes,
      };
      run.verifyTableBytes = mergedTableBytes;
      await LibraryUpdateRepository._writeTableBytesQuietly(
        run.tableBytesFile,
        mergedTableBytes,
      );
    }
    // באימות מלא הדיווח האחרון הוא ה-total המדויק לריצה הבאה.
    if (run.lastVerifyDone > 0 && deferred.isEmpty) {
      run.verifyTotalHint = run.lastVerifyDone;
      await LibraryUpdateRepository._writeIntQuietly(
        run.hintFile,
        run.lastVerifyDone,
      );
    }
  }

  /// צעד נכשל אחרי שצעדים קודמים כבר נכתבו: מרענן ומדווח עליהם. תמיד זורק.
  Future<Never> _failAfterAppliedSteps(
    _DeltaRun run,
    Object error,
    StackTrace stackTrace,
  ) async {
    // הצעדים שכבר הושלמו נשארים ב-DB גם אם צעד מאוחר נכשל. מרעננים את
    // ה-runtime לפני שמחזירים שליטה ל-BLoC, ושומרים את פרטי השינוי כדי
    // שסירוב ל-fallback לא ישאיר קטלוג ואינדקס ישנים.
    run.progress(
      const LibraryUpdateProgress(phase: LibraryUpdatePhase.refreshing),
    );
    Object? refreshError;
    try {
      await run.timings.measure(
        'refresh',
        () => refreshService.refreshAfterDbUpdate(),
      );
    } catch (failure) {
      // אסור שכשל ריענון יסתיר את העובדה שכבר נכתבו צעדים או את סיבת
      // הכשל המקורית; ה-BLoC עדיין יוכל להציע fallback ולרענן אחרי ההחלטה.
      refreshError = failure;
    }
    final drifted = await _verifyRunDeferredTables(run);
    _throwIfContentDrifted(drifted, run.result);
    Error.throwWithStackTrace(
      PartiallyAppliedLibraryDeltaException(
        cause: error,
        appliedResult: run.result,
        refreshError: refreshError,
        appliedStepsUnverified:
            run.verification == LibraryChainVerification.onceOnLastStep,
      ),
      stackTrace,
    );
  }

  Future<LibraryDeltaApplyResult> _finishRun(_DeltaRun run) async {
    run.progress(
      const LibraryUpdateProgress(phase: LibraryUpdatePhase.refreshing),
    );
    try {
      await run.timings.measure(
        'refresh',
        () => refreshService.refreshAfterDbUpdate(),
      );
    } catch (error, stackTrace) {
      if (!run.result.hasDatabaseChanges) rethrow;
      Error.throwWithStackTrace(
        PartiallyAppliedLibraryDeltaException(
          cause: error,
          appliedResult: run.result,
          refreshError: error,
        ),
        stackTrace,
      );
    }

    // אחרי שחיבור ה-RO נפתח מחדש והריענון הסתיים — מעבר קריאה
    // בלבד, בלי תור פעולות, כך שניתן להמשיך לקרוא בזמן הבדיקה.
    final drifted = await _verifyRunDeferredTables(run);
    _throwIfContentDrifted(drifted, run.result);
    if (run.result.hasDatabaseChanges) await _compactIfSwollen(run);

    run.progress(const LibraryUpdateProgress(phase: LibraryUpdatePhase.done));
    return run.result;
  }

  /// מחליף ספרייה מנופחת בעותק צפוף; הקוראים נסגרים רק להחלפה.
  /// כשל אינו מכשיל עדכון שכבר נשמר, ועותק שנקטע נמחק בעלייה הבאה.
  Future<void> _compactIfSwollen(_DeltaRun run) async {
    final fresh = run.freshDbBytes;
    if (fresh == null) return;
    final dbPath = run.dbPath;
    final before = await File(dbPath).stat();
    // העתקת הקובץ כולו משתלמת רק כשהבזבוז ניכר.
    if (before.size < fresh * 1.08) return;
    // rename על קישור היה מחליף אותו בקובץ נפרד.
    if (await FileSystemEntity.isLink(dbPath)) return;
    final space = await diskSpaceProvider(p.dirname(dbPath));
    if (space.freeBytes < withSafetyMargin(fresh)) return;

    run.progress(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        stage: 'compact',
      ),
    );
    final copyPath = '$dbPath.new';
    await run.timings.measure(
      'compact',
      () => DatabaseLibraryProvider.operationQueue.enqueue(() async {
        try {
          // תוכנה אחרת שמחזיקה את הקובץ תכשיל את ההחלפה; בודקים לפני ההעתקה.
          await accessGate.runExclusive<void>(
            dbPath: dbPath,
            body: (_) async {},
          );
          final changeCounter =
              await LibraryUpdateRepository._databaseChangeCounter(dbPath);
          await _deleteQuietlyAsync(copyPath);
          await writeCompactLibraryCopy(dbPath, copyPath);
          await accessGate.runExclusive<void>(
            dbPath: dbPath,
            body: (scope) async {
              // תוכנה אחרת כתבה בזמן ההעתקה, או שנשאר יומן של הקובץ הישן.
              final now = await File(dbPath).stat();
              if (now.modified != before.modified ||
                  now.size != before.size ||
                  await LibraryUpdateRepository._databaseChangeCounter(
                        dbPath,
                      ) !=
                      changeCounter ||
                  await File('$dbPath-wal').exists() ||
                  await File('$dbPath-journal').exists()) {
                return;
              }
              File(copyPath).renameSync(dbPath);
              scope.markDbReplaced();
            },
          );
        } catch (error, stackTrace) {
          // כשהדיסק התמלא, בלי זה לא נשאר מקום גם לרישום השגיאה.
          await _deleteQuietlyAsync(copyPath);
          ErrorLogFile.appendInBackground(
            title: 'Library Update: compaction skipped',
            error: error,
            stackTrace: stackTrace,
          );
        } finally {
          await _deleteQuietlyAsync(copyPath);
        }
      }),
    );
  }
}
