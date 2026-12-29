part of 'library_update_repository.dart';

extension LibraryFullDownload on LibraryUpdateRepository {
  Future<void> _applyFullDownload(
    LibraryUpdatePlan plan, {
    required String dbPath,
    required Directory cacheDir,
    required LibraryUpdateTimings timings,
    required LibraryUpdateRunProgress progress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {
    final asset = plan.fullDbAsset;
    if (asset == null) {
      throw StateError('אין DB מלא בתוכנית');
    }
    timings.describe(
      'plan: ${plan.kind.name} ${plan.localVersion}->${plan.targetVersion}, '
      'pipeline=${pipeline.name}, archive=${asset.size}B, '
      'followUpDelta=${plan.followUpDelta != null}',
    );
    await _deleteStalePatchFiles(cacheDir, const []);
    final archivePath = p.join(cacheDir.path, 'seforim.db.zst');
    final sidecarPath = PatchDownloader.resumeSidecarPath(archivePath);
    // מחולץ ליד ה-DB (אותו filesystem) כדי שה-rename יהיה אטומי.
    final newDbPath = '$dbPath.new';
    final resumeToken = LibraryUpdateRepository._fullDbResumeToken(asset);
    final split = asset.split;
    // ארכיון מפוצל: החלקים המאומתים נקראים ישירות בחילוץ, בלי עותק מחובר.
    List<String>? parts;
    Future<void> discardDownload() => split != null
        ? PatchDownloader.invalidateSplitParts(archivePath)
        : _deleteDownloadStateQuietly(archivePath, sidecarPath);
    final frameSize = await fullDbSizeProbe(asset);
    _throwIfCancelled(isCancelled);
    final extractedDbSize = withSafetyMargin(
      estimatedDatabaseExtractedSize(asset.size, firstFrameSize: frameSize),
    );
    await ensureDiskSpaceForFullDownload(
      archivePath: archivePath,
      extractedDbSize: extractedDbSize,
      firstFrameSize: frameSize,
      archiveSpace: await additionalDownloadSpace(
        downloader: downloader,
        destPath: archivePath,
        identity: resumeToken,
        size: asset.size,
        url: asset.downloadUrl,
        sha256: switch (asset.digest) {
          final digest? when digest.startsWith('sha256:') => digest.substring(
            'sha256:'.length,
          ),
          _ => null,
        },
        split: asset.split,
      ),
      dbDir: p.dirname(dbPath),
    );

    try {
      progress(
        const LibraryUpdateProgress(phase: LibraryUpdatePhase.downloading),
      );
      await timings.measure(
        'archive download',
        () => _runDownload<void>(
          () async {
            void onProgress(int downloaded, int? total) => progress(
              LibraryUpdateProgress(
                phase: LibraryUpdatePhase.downloading,
                bytesDownloaded: downloaded,
                bytesTotal: total,
              ),
            );
            if (split != null) {
              parts = await downloader.downloadSplitParts(
                split: split,
                destPath: archivePath,
                resumeToken: resumeToken,
                isCancelled: isCancelled,
                onProgress: onProgress,
              );
              return;
            }
            await downloader.downloadReleaseAssetToFile(
              asset: asset,
              destPath: archivePath,
              // קושר את הקובץ החלקי ל-release — מונע resume על ארכיון מגרסה אחרת.
              resumeToken: resumeToken,
              isCancelled: isCancelled,
              onProgress: onProgress,
            );
          },
          isCancelled: isCancelled,
          onWaiting: () => progress(
            const LibraryUpdateProgress(
              phase: LibraryUpdatePhase.downloading,
              waitingForWifi: true,
            ),
          ),
        ),
      );
      _throwIfCancelled(isCancelled);
      // התוכנית עם followUpDelta ממשיכה לקרוא patches מהמקור.
      if (pipeline == LibraryUpdatePipeline.overlapped &&
          plan.followUpDelta == null) {
        progress.releaseSource();
      }

      progress(const LibraryUpdateProgress(phase: LibraryUpdatePhase.applying));
      await _deleteDbWithSidecarsQuietlyAsync(newDbPath);
      try {
        void onApply(double fraction) => progress(
          LibraryUpdateProgress(
            phase: LibraryUpdatePhase.applying,
            applyProgress: fraction,
          ),
        );
        final sources = parts;
        await timings.measure(
          'extract',
          () => split != null && sources != null
              ? fullDbPartsExtractor(
                  sources,
                  newDbPath,
                  expectedSize: split.size,
                  expectedSha256: split.sha256,
                  maxOutputBytes: maxFullDbBytes,
                  isCancelled: isCancelled,
                  onProgress: onApply,
                )
              : fullDbExtractor(
                  archivePath,
                  newDbPath,
                  maxOutputBytes: maxFullDbBytes,
                  isCancelled: isCancelled,
                  onProgress: onApply,
                ),
        );
      } on Exception catch (e) {
        // רק קלט פגום מחייב הורדה מחדש; ביטול וכשל דיסק משמרים את הארכיון.
        // בארכיון מפוצל גם גודל/sha256 של השלם נבדקים כאן: בתי החלקים
        // נשמרים, וכל חלק מאומת מחדש בניסיון הבא.
        if (e is FormatException ||
            (split != null && e is PatchDownloadException)) {
          await discardDownload();
        }
        rethrow;
      }
      _throwIfCancelled(isCancelled);
      if (await File(newDbPath).length() > maxFullDbBytes) {
        throw ZstdOutputLimitExceeded(maxFullDbBytes);
      }

      progress(
        const LibraryUpdateProgress(phase: LibraryUpdatePhase.verifying),
      );
      // האימות הכבד (quick_check על ~5.5GB) רץ ב-isolate כדי לא לחסום UI.
      try {
        _throwIfCancelled(isCancelled);
        await timings.measure(
          'quick_check verification',
          () => LibraryUpdateRepository._verifyFullDbInIsolate(
            newDbPath,
            plan.targetVersion,
          ),
        );
      } catch (error) {
        if (error is _FullDbValidationFailure ||
            (error is sqlite3.SqliteException &&
                const {11, 26}.contains(error.resultCode))) {
          await discardDownload();
        }
        rethrow;
      }
      _throwIfCancelled(isCancelled);

      await timings.measure(
        'replace database',
        () => _replaceDbInQueue(
          dbPath: dbPath,
          newDbPath: newDbPath,
          plan: plan,
          isCancelled: isCancelled,
          onDbReplaced: onDbReplaced,
        ),
      );
      await _deleteDownloadStateQuietly(archivePath, sidecarPath);
      if (split != null) await PatchDownloader.deleteSplitDownload(archivePath);

      progress(
        const LibraryUpdateProgress(phase: LibraryUpdatePhase.refreshing),
      );
      await timings.measure(
        'refresh',
        () => refreshService.refreshAfterDbUpdate(),
      );

      progress(const LibraryUpdateProgress(phase: LibraryUpdatePhase.done));
    } catch (_) {
      // הארכיון החלקי נשמר בכוונה — ההורדה תתחדש ממנו בניסיון הבא.
      await _deleteDbWithSidecarsQuietlyAsync(newDbPath);
      rethrow;
    }
  }

  Future<void> _replaceDbInQueue({
    required String dbPath,
    required String newDbPath,
    required LibraryUpdatePlan plan,
    bool Function()? isCancelled,
    FullDbReplacedCallback? onDbReplaced,
  }) {
    return DatabaseLibraryProvider.operationQueue.enqueue(() async {
      // ייתכן שהפעולה המתינה זמן רב מאחורי כתיבה אחרת. ביטול שהגיע בזמן
      // ההמתנה חייב לעצור לפני סגירת ה-runtime ולפני יצירת גיבוי כבד.
      _throwIfCancelled(isCancelled);
      Future<void>? backupCleanup;
      // rename על מסד פתוח נכשל ב-Windows.
      final replacement = accessGate.runExclusive<void>(
        dbPath: dbPath,
        body: (scope) async {
          var recoveryStarted = false;
          try {
            _throwIfCancelled(isCancelled);
            recoveryStarted = true;
            await recovery.beginApply(
              dbPath: dbPath,
              fromVersion: plan.localVersion,
              toVersion: plan.targetVersion ?? 0,
              timestamp: nowTimestamp(),
            );
            // מכאן עד ה-rename אין await, ולכן ביטול נבדק מיד אחרי יצירת הגיבוי.
            _throwIfCancelled(isCancelled);
            _deleteDbWithSidecarsQuietly(dbPath);
            File(newDbPath).renameSync(dbPath);
            // ה-DB המלא אומת (quick_check וארכיון מאומת); הסימון כבר מיותר.
            unverifiedMarker.clearUnverified(dbPath);
            _deleteQuietly('$newDbPath-wal');
            _deleteQuietly('$newDbPath-shm');
            final cleanup = recovery.finishSuccessAsync(dbPath);
            cleanup.ignore();
            backupCleanup = cleanup;
          } catch (error) {
            // לפני beginApply אין לפעולה הזו artifacts משלה; rollback בשלב הזה
            // עלול לגעת בטעות בגיבוי ישן שאינו שייך לריצה הנוכחית.
            if (recoveryStarted) await recovery.rollback(dbPath);
            if (error is FileSystemException &&
                LibraryUpdateRepository._isPermissionError(error)) {
              throw LibraryUpdateReadOnlyException(p.dirname(dbPath));
            }
            rethrow;
          }

          scope.markDbReplaced();
          DbReadWorker.corruptDatabaseDetected.value = false;
          // מסמנים את נקודת האל-חזור לפני ה-await של reopen. כך ה-BLoC חוסם
          // Cancel/Reset גם אם הפתיחה מחדש או ריענון ה-runtime נמשכים/נכשלים.
          try {
            onDbReplaced?.call();
          } catch (error, stackTrace) {
            // ההודעה למאזין היא best-effort אחרי השלמת ההחלפה.
            debugPrint(
              'Full DB replacement callback failed: $error\n$stackTrace',
            );
          }
        },
      );
      // פותחים את המסד לפני ההמתנה לניקוי, שעדיין מוגן בתור ובנעילות.
      await replacement.whenComplete(() => backupCleanup);
    });
  }
}
