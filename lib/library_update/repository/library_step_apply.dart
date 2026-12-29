part of 'library_update_repository.dart';

extension LibraryStepApply on LibraryUpdateRepository {
  Future<PatchApplyResult> _applyStepInQueue({
    required PatchApplier applier,
    required int? maxDatabaseBytes,
    required Future<void> Function() initializeSqliteTempDirectory,
    required String dbPath,
    required List<({String patchPath, DeltaManifest manifest})> patches,
    required int fromVersion,
    required int toVersion,
    required StepVerification verification,
    required String runId,
    required int stepIndex,
    required int totalSteps,
    required LibraryUpdateTimings timings,
    bool Function()? isCancelled,
    int? verifyTotalBytesHint,
    Map<String, int>? verifyTableBytesHint,
    void Function(int index)? onStepStart,
    void Function(String stage)? onStage,
    void Function(int done, int total)? onVerifyProgress,
    void Function(int rowsDone, int rowsTotal)? onApplyProgress,
  }) {
    final label = patches.length == 1
        ? 'step ${stepIndex + 1}/$totalSteps'
        : 'steps ${stepIndex + 1}-${stepIndex + patches.length}/$totalSteps';
    final queueTimer = Stopwatch()..start();
    return DatabaseLibraryProvider.operationQueue.enqueue(() async {
      timings.record('$label apply queue wait', queueTimer.elapsed);
      await initializeSqliteTempDirectory();
      _throwIfCancelled(isCancelled);
      final report = LibraryUpdateLockReport(
        runId: runId,
        fromVersion: fromVersion,
        toVersion: toVersion,
        stepIndex: stepIndex,
        totalSteps: totalSteps,
        dbPath: dbPath,
      );
      final journalTimeout = lockPolicy.journalModeBusyTimeout;
      // WAL מאפשר לקוראים להמשיך לקרוא את ה-snapshot שלפני העדכון בזמן
      // שהאיזולייט כותב — בלי לסגור את חיבור ה-RO (שחסם פתיחת ספרים לדקות).
      // קריאה ארוכה חוסמת את ההמרה, ולכן סוגרים את הקוראים רק לרגע ההמרה.
      var walAttempt = await timings.measure(
        '$label journal_mode=WAL',
        () => LibraryDbLocks.setJournalMode(dbPath, 'WAL', journalTimeout),
      );
      report.walAttempts.add(walAttempt);
      final readersClosed = walAttempt.failure != null;
      if (readersClosed) {
        await timings.measure(
          '$label closeForExternalWrite (WAL retry)',
          () => SqliteDataProvider.instance.closeForExternalWrite(),
        );
        walAttempt = await timings.measure(
          '$label journal_mode=WAL (retry)',
          () => LibraryDbLocks.setJournalMode(dbPath, 'WAL', journalTimeout),
        );
        report.walAttempts.add(walAttempt);
      }
      final walFailure = walAttempt.failure;
      final concurrentReads = walFailure == null;
      if (walFailure != null) {
        // הקוראים נשארים סגורים למשך הכתיבה (המסלול הישן).
        _logJournalModeFailure(
          'WAL',
          walFailure,
          details: report.toDetails(applyStarted: false),
        );
      }
      SqliteDataProvider.instance.keepWalJournal = concurrentReads;
      if (concurrentReads && readersClosed) {
        try {
          await timings.measure(
            '$label reopenAfterExternalWrite (WAL)',
            () => SqliteDataProvider.instance.reopenAfterExternalWrite(),
          );
        } catch (_) {
          SqliteDataProvider.instance.keepWalJournal = false;
          rethrow;
        }
      }
      Object? failure;
      LibraryUpdateDatabaseBusyException? busyFailure;
      var applyStarted = false;
      var markerWritten = false;
      var markerExistedBefore = false;
      final applyTimer = Stopwatch()..start();
      try {
        // PatchApplier פותח transaction רגיל, שתופס נעילת כתיבה רק בכתיבה
        // הראשונה; לכן במסלול ללא WAL מוודאים מראש שאפשר לתפוס אותה.
        if (!concurrentReads) {
          await timings.measure(
            '$label write lock',
            () => _requireWriteLock(dbPath, report, isCancelled),
          );
        }
        _throwIfCancelled(isCancelled);
        // ללא גיבוי מלא: ה-apply עטוף ב-transaction יחיד של SQLite, אז קריסה
        // באמצע מתגלגלת אחורה אוטומטית — ה-DB תמיד נשאר תקין (מקור או יעד).
        applyStarted = true;
        await timings.measure(
          '$label recovery.beginApply',
          () => recovery.beginApply(
            dbPath: dbPath,
            fromVersion: fromVersion,
            toVersion: toVersion,
            timestamp: nowTimestamp(),
            createBackup: false,
          ),
        );
        // נכתב לפני ההחלה, כדי לכסות גם קריסה אחרי ה-COMMIT; כשל בכתיבה עוצר
        // את הצעד לפני שה-DB משתנה.
        if (verification.leavesUnverified) {
          final markerPath = unverifiedMarker.unverifiedMarkerPathFor(dbPath);
          markerExistedBefore = await File(markerPath).exists();
          markerWritten = true;
          await timings.measure(
            '$label mark unverified',
            () => _markUnverified(markerPath, toVersion),
          );
        }
        final booksTouched = await timings.measure(
          '$label PatchApplier isolate',
          () => LibraryUpdateRepository._applyPatchInIsolate(
            applier: applier,
            maxDatabaseBytes: maxDatabaseBytes,
            dbPath: dbPath,
            patches: patches,
            verification: verification,
            verifyTotalBytesHint: verifyTotalBytesHint,
            verifyTableBytesHint: verifyTableBytesHint,
            onStepStart: onStepStart,
            onStage: (stage) {
              report.lastStage = stage;
              onStage?.call(stage);
            },
            onVerifyProgress: onVerifyProgress,
            onApplyProgress: onApplyProgress,
          ),
        );
        DbReadWorker.clearBookCacheIfRunning();
        if (verification.clearsUnverified) {
          await _deleteQuietlyAsync(
            unverifiedMarker.unverifiedMarkerPathFor(dbPath),
          );
        }
        recovery.finishSuccess(dbPath);
        return booksTouched;
      } catch (error, stackTrace) {
        failure = error;
        report.applyElapsedMs = applyTimer.elapsedMilliseconds;
        if (applyStarted) {
          report.rollbackResult = await _rollbackQuietly(dbPath);
        }
        if (markerWritten && !markerExistedBefore) {
          await _clearMarkerIfNotAdvanced(dbPath, fromVersion);
        }
        if (error is sqlite3.SqliteException && error.resultCode == 8) {
          throw LibraryUpdateReadOnlyException(p.dirname(dbPath));
        }
        final sqliteError = sqliteBusyCause(error);
        busyFailure = switch (error) {
          LibraryUpdateDatabaseBusyException() => error,
          _ when sqliteError != null => LibraryUpdateDatabaseBusyException(
            stage: 'apply',
            primaryCode: sqliteError.resultCode,
            extendedCode: sqliteError.extendedResultCode,
            cause: sqliteError,
          ),
          _ => null,
        };
        final busy = busyFailure;
        if (busy == null) rethrow;
        await _collectBusyDiagnostics(
          dbPath,
          patches.first.patchPath,
          busy,
          report,
        );
        Error.throwWithStackTrace(busy, stackTrace);
      } finally {
        SqliteDataProvider.instance.keepWalJournal = false;
        Object? cleanupError;
        StackTrace? cleanupStack;
        try {
          if (concurrentReads) {
            // היציאה מ-WAL דורשת שאין חיבורים אחרים — סוגרים לרגע את ה-RO,
            // אחרת ההמרה נתקעת על מלוא ה-busy_timeout ונכשלת.
            try {
              // השער נשאר סגור גם בכישלון: שחרור הקוראים לפני המעבר ל-DELETE
              // היה פותח אותם מחדש ומכשיל את המעבר.
              await timings.measure(
                '$label closeForExternalWrite (leave WAL)',
                () => SqliteDataProvider.instance.closeForExternalWrite(
                  releaseOnFailure: false,
                ),
              );
            } on LibraryDbNotReleased catch (error) {
              // העדכון כבר נשמר; קורא תקוע (worker הקריאה או איתור המקורות)
              // רק מונע את החזרה ל-DELETE.
              _logJournalModeFailure('DELETE', error.message);
            }
            final revert = await timings.measure(
              '$label journal_mode=DELETE',
              () => LibraryDbLocks.setJournalMode(
                dbPath,
                'DELETE',
                journalTimeout,
              ),
            );
            if (revert.failure != null) {
              _logJournalModeFailure('DELETE', revert.failure!);
            }
          }
        } catch (error, stackTrace) {
          cleanupError = error;
          cleanupStack = stackTrace;
        }
        try {
          await timings.measure(
            '$label reopenAfterExternalWrite',
            () => SqliteDataProvider.instance.reopenAfterExternalWrite(),
          );
          report.reopenResult = 'ok';
        } catch (error, stackTrace) {
          report.reopenResult = 'failed: ${error.runtimeType}';
          cleanupError ??= error;
          cleanupStack ??= stackTrace;
        }
        final busy = busyFailure;
        if (busy != null) _logBusyFailure(busy, report);
        if (cleanupError != null) {
          // כשל ההחלה המקורי הוא הסיבה שהמשתמש צריך לראות; ניקוי שנכשל אחריו
          // נרשם בלבד.
          if (failure == null) {
            Error.throwWithStackTrace(cleanupError, cleanupStack!);
          }
          _logUpdateCleanupFailure(cleanupError);
        }
      }
    });
  }

  /// מוודא שאף חיבור אחר לא מחזיק את המסד, בניסיונות חוזרים מוגבלים. נכשל
  /// רק על SQLITE_BUSY: שגיאה אחרת (הרשאות, קובץ פגום) מתגלה ב-apply עצמו.
  Future<void> _requireWriteLock(
    String dbPath,
    LibraryUpdateLockReport report,
    bool Function()? isCancelled,
  ) async {
    final policy = lockPolicy;
    for (var attempt = 1; ; attempt++) {
      // עדיין לפני כל שינוי במסד, ולכן ביטול כאן בטוח.
      _throwIfCancelled(isCancelled);
      final timer = Stopwatch()..start();
      try {
        await LibraryDbLocks.acquireExclusiveWriteLock(
          dbPath,
          policy.writeLockBusyTimeout,
        );
        report.writeLockAttempts.add((
          acquired: true,
          code: null,
          extendedCode: null,
          elapsedMs: timer.elapsedMilliseconds,
        ));
        return;
      } on sqlite3.SqliteException catch (error, stackTrace) {
        _throwIfCancelled(isCancelled);
        report.writeLockAttempts.add((
          acquired: false,
          code: error.resultCode,
          extendedCode: error.extendedResultCode,
          elapsedMs: timer.elapsedMilliseconds,
        ));
        if (error.resultCode != sqliteBusyCode) return;
        if (attempt >= policy.writeLockAttempts) {
          Error.throwWithStackTrace(
            LibraryUpdateDatabaseBusyException(
              stage: 'write-lock',
              primaryCode: error.resultCode,
              extendedCode: error.extendedResultCode,
              cause: error,
            ),
            stackTrace,
          );
        }
      }
      await Future<void>.delayed(policy.writeLockRetryDelay);
    }
  }

  /// בפורמט של `markUnverified` במנוע, אך אסינכרוני: flush סינכרוני על דיסק
  /// איטי חוסם את ה-UI בזמן שה-patch הבא מחולץ.
  Future<void> _markUnverified(String markerPath, int version) {
    final marker = File(markerPath);
    return marker.writeAsString(jsonEncode({'version': version}), flush: true);
  }

  /// צעד שנכשל כשה-DB נשאר בגרסת ההתחלה לא השאיר תוכן לא מאומת. ההכרעה לפי
  /// הגרסה בלבד, ולא לפי סוג הכשל.
  Future<void> _clearMarkerIfNotAdvanced(String dbPath, int fromVersion) async {
    try {
      final local = await LibraryUpdateRepository._readLocalVersion(
        versionReader,
        dbPath,
      );
      if (local.dbVersion != fromVersion) return;
      final marker = unverifiedMarker.unverifiedMarkerPathFor(dbPath);
      await _deleteQuietlyAsync(marker);
    } catch (_) {
      // לא ברור מה מצב ה-DB: הסימון נשאר, והריצה הבאה תאמת.
    }
  }

  /// rollback שנכשל אינו מחליף את הכשל המקורי של ההחלה.
  Future<String> _rollbackQuietly(String dbPath) async {
    try {
      await recovery.rollback(dbPath);
      return 'ok';
    } catch (error) {
      _logUpdateCleanupFailure(error);
      return 'failed: ${error.runtimeType}';
    }
  }

  Future<void> _collectBusyDiagnostics(
    String dbPath,
    String patchPath,
    LibraryUpdateDatabaseBusyException busy,
    LibraryUpdateLockReport report,
  ) async {
    report.failureStage = busy.stage;
    try {
      report.afterFailureProbe = await LibraryDbLocks.probeAfterFailure(
        dbPath: dbPath,
        patchPath: patchPath,
      );
      report.dbVersionAfter = (await LibraryUpdateRepository._readLocalVersion(
        versionReader,
        dbPath,
      )).dbVersion;
    } catch (_) {
      // האבחון הוא best-effort ואינו מחליף את שגיאת הנעילה.
    }
  }

  void _logBusyFailure(
    LibraryUpdateDatabaseBusyException busy,
    LibraryUpdateLockReport report,
  ) {
    try {
      ErrorLogFile.appendInBackground(
        title: 'Library Update: database busy',
        error: describeSqliteError(busy.cause ?? busy),
        details: report.toDetails(),
      );
    } catch (_) {}
  }

  void _logUpdateCleanupFailure(Object error) {
    try {
      ErrorLogFile.appendInBackground(
        title: 'Library Update: cleanup after failed apply',
        error: error,
      );
    } catch (_) {}
  }

  // ב-release אין debugPrint, ורק errors.txt יכול להסביר למה פתיחת ספרים
  // נחסמה בזמן העדכון (נסיגה לסגירת חיבור ה-RO).
  void _logJournalModeFailure(
    String mode,
    String reason, {
    Map<String, String?> details = const {},
  }) {
    try {
      ErrorLogFile.appendInBackground(
        title: 'Library Update: journal_mode=$mode failed',
        error: reason,
        details: details,
      );
    } catch (_) {}
  }
}
