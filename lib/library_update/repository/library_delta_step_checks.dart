part of 'library_update_repository.dart';

extension LibraryDeltaStepChecks on LibraryUpdateRepository {
  Future<List<String>> _verifyRunDeferredTables(_DeltaRun run) =>
      _verifyDeferredTables(
        applier: run.applier,
        dbPath: run.dbPath,
        manifest: run.lastAppliedManifest,
        deferred: run.deferredIntersection,
        tableBytesHint: run.verifyTableBytes,
        timings: run.timings,
        onProgress: run.progress.call,
      );

  /// מביא ומחלץ את ה-patch של [step] לקאש. עם [besideApplying] ללא מקום לשני
  /// ה-patches זורק [LibraryUpdateDiskSpaceException].
  Future<String> _stageStepPatch({
    required Directory cacheDir,
    required String dbPath,
    required PatchEdge step,
    required LibraryUpdateStepProgress report,
    PatchFileEntry? besideApplying,
    bool Function()? isCancelled,
  }) async {
    final patchFile = step.manifest.patchFiles.first;
    final url = step.patchFileUrls[patchFile.file];
    if (url == null) {
      throw StateError('חסר URL להורדת ${patchFile.file}');
    }
    void reportVerify(int done, int total) => report(
      LibraryUpdatePhase.verifying,
      applyProgress: LibraryUpdateRepository._fraction(done, total),
    );

    final reusablePatchPath = downloader is StreamingPatchDownloader
        ? await (downloader as StreamingPatchDownloader).findReusableExtracted(
            patchFile: patchFile,
            destDir: cacheDir,
            isCancelled: isCancelled,
            onVerifyProgress: reportVerify,
          )
        : null;

    // נבדק לכל patch לפי המקום הפנוי באותו רגע; גודל המקטע כבר נבחר לפי המקום.
    await _ensureDiskSpaceForDeltaStep(
      cacheDir: cacheDir,
      patchFile: patchFile,
      dbDir: p.dirname(dbPath),
      reusableExtracted: reusablePatchPath != null,
      besideApplying: besideApplying,
    );

    report(LibraryUpdatePhase.downloading);
    return reusablePatchPath ??
        await _runDownload<String>(
          () => downloader.downloadAndExtract(
            patchFile: patchFile,
            downloadUrl: url,
            destDir: cacheDir,
            isCancelled: isCancelled,
            onProgress: (downloaded, total) => report(
              LibraryUpdatePhase.downloading,
              bytesDownloaded: downloaded,
              bytesTotal: total,
            ),
            // אימות patch פרוס של כמה GB נמשך עשרות שניות — בלי מד הוא נראה קפוא.
            onVerifyProgress: reportVerify,
          ),
          isCancelled: isCancelled,
          onWaiting: () =>
              report(LibraryUpdatePhase.downloading, waitingForWifi: true),
        );
  }

  /// האם ה-patch של הצעד שאחרי [index] מובא בזמן שהצעד [index] מוחל.
  bool _shouldPrefetch(List<PatchEdge> steps, int index) {
    if (pipeline != LibraryUpdatePipeline.overlapped) return false;
    if (index + 1 >= steps.length) return false;
    final current = steps[index].manifest.patchFiles.first;
    final next = steps[index + 1].manifest.patchFiles.first;
    // שני צעדים על אותו קובץ מחולץ היו דורסים זה את זה.
    return extractedPatchFileName(current.file) !=
        extractedPatchFileName(next.file);
  }

  /// מתחיל להביא את הצעד [index] ברקע. ההתקדמות שלו מושתקת עד שהצעד מגיע,
  /// ואי-הוכחת מקום לשני ה-patches מבטלת את ההבאה (הצעד יובא אז כרגיל).
  ({StagedPatch patch, LibraryUpdateStepProgress progress}) _prefetchStep({
    required List<PatchEdge> steps,
    required int index,
    required Directory cacheDir,
    required String dbPath,
    required LibraryUpdateTimings timings,
    required LibraryUpdateRunProgress progress,
    bool Function()? isCancelled,
  }) {
    final label = 'step ${index + 1}/${steps.length}';
    final stepProgress = LibraryUpdateStepProgress(
      sink: progress.call,
      stepIndex: index,
      totalSteps: steps.length,
      muted: true,
    );
    final applying = steps[index - 1].manifest.patchFiles.first;
    final patch = StagedPatch((staged) async {
      final timer = Stopwatch()..start();
      try {
        final path = await _stageStepPatch(
          cacheDir: cacheDir,
          dbPath: dbPath,
          step: steps[index],
          report: stepProgress,
          besideApplying: applying,
          isCancelled: () => staged.aborted || (isCancelled?.call() ?? false),
        );
        timings.record('$label prefetch (copy+extract)', timer.elapsed);
        return path;
      } on LibraryUpdateDiskSpaceException {
        timings.describe('$label prefetch skipped: space for two not proven');
        return null;
      }
    });
    return (patch: patch, progress: stepProgress);
  }

  void _throwIfContentDrifted(
    List<String> drifted,
    LibraryDeltaApplyResult result,
  ) {
    if (drifted.isEmpty) return;
    try {
      ErrorLogFile.appendInBackground(
        title: 'Library Update: content drift in untouched tables',
        error: 'tables: ${drifted.join(', ')}',
      );
    } catch (_) {}
    throw LibraryDeltaContentDriftException(
      driftedTables: drifted,
      appliedResult: result,
    );
  }

  /// בודק את הטבלאות שאף צעד לא נגע בהן מול ה-hash של הצעד האחרון, ומחזיר
  /// את אלה שסטו. כשל בבדיקה עצמה אינו הופך עדכון תקין לשגיאה.
  Future<List<String>> _verifyDeferredTables({
    required PatchApplier applier,
    required String dbPath,
    required DeltaManifest? manifest,
    required Set<String>? deferred,
    required Map<String, int>? tableBytesHint,
    required LibraryUpdateTimings timings,
    LibraryUpdateProgressCallback? onProgress,
  }) async {
    final expected = manifest?.toTableContentHashes;
    if (manifest == null || expected == null) return const [];
    if (deferred == null || deferred.isEmpty) return const [];
    onProgress?.call(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        stage: 'verifyDeferred',
      ),
    );
    try {
      return await timings.measure(
        'deferred verification',
        () => LibraryUpdateRepository._verifyTablesInIsolateWithProgress(
          applier: applier,
          dbPath: dbPath,
          schemaVersion: manifest.toSchemaVersion,
          expected: expected,
          tables: deferred.toList(),
          tableBytesHint: tableBytesHint,
          onVerifyProgress: (done, total) => onProgress?.call(
            LibraryUpdateProgress(
              phase: LibraryUpdatePhase.applying,
              stage: 'verifyDeferred',
              applyProgress: LibraryUpdateRepository._fraction(done, total),
            ),
          ),
        ),
      );
    } catch (error, stackTrace) {
      debugPrint('Deferred table verification failed: $error\n$stackTrace');
      try {
        ErrorLogFile.appendInBackground(
          title: 'Library Update: deferred verification failed',
          error: error,
          stackTrace: stackTrace,
        );
      } catch (_) {}
      return const [];
    }
  }

  /// מוחק patch-ים מחולצים של תוכניות אחרות שנשארו בקאש מריצה שנקטעה;
  /// הקבצים של התוכנית הנוכחית נשמרים לשימוש חוזר.
  Future<void> _deleteStalePatchFiles(
    Directory cacheDir,
    List<PatchEdge> steps,
  ) async {
    final planFiles = <String>{
      for (final step in steps)
        for (final patch in step.manifest.patchFiles)
          extractedPatchFileName(patch.file),
    };
    try {
      if (!await cacheDir.exists()) return;
      await for (final entity in cacheDir.list()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!name.startsWith('patch-') || !name.endsWith('.db')) continue;
        if (planFiles.contains(name)) continue;
        await _deleteQuietlyAsync(entity.path);
      }
    } catch (_) {}
  }

  /// בדיקה מקדימה חלקית: ACL של קובץ המסד מתגלה רק בעת ההחלה או ההחלפה.
  Future<void> _ensureDbDirectoryWritable(String dbPath) async {
    final dir = p.dirname(dbPath);
    if (!await isDirectoryWritable(dir)) {
      throw LibraryUpdateReadOnlyException(dir);
    }
  }

  /// זורק [LibraryUpdateDiskSpaceException] אם אין מקום ל-patch של הצעד.
  /// [besideApplying]: הבאה בצד החלה — כולל ה-WAL שלה, ומקום לא ידוע אינו הוכחה.
  Future<void> _ensureDiskSpaceForDeltaStep({
    required Directory cacheDir,
    required PatchFileEntry patchFile,
    required String dbDir,
    required bool reusableExtracted,
    PatchFileEntry? besideApplying,
  }) async {
    await cacheDir.create(recursive: true);
    int cacheNeeded = 0;
    if (!reusableExtracted) {
      final partial = File(p.join(cacheDir.path, patchFile.file));
      final resumed = await _resumablePatchBytes(partial, patchFile);
      final compressed = _stagesCompressedCopy
          ? (patchFile.size - resumed).clamp(0, patchFile.size)
          : 0;
      cacheNeeded = compressed + patchFile.uncompressedSize;
    }
    // כל דף שה-patch נוגע בו נכתב ל-WAL פעם אחת — נפח ה-patch הוא האומדן.
    final walNeeded = besideApplying == null ? patchFile.uncompressedSize : 0;
    // בלי גודל ה-DB: beginApply עם createBackup:false הוא rename ולא העתקה.
    final runningWal = besideApplying?.uncompressedSize ?? 0;

    final cacheInfo = await diskSpaceProvider(cacheDir.path);
    final dbInfo = await diskSpaceProvider(dbDir);
    String gb(int bytes) => (bytes / (1 << 30)).toStringAsFixed(1);
    if (besideApplying != null &&
        (cacheInfo.freeBytes < 0 || dbInfo.freeBytes < 0)) {
      throw const LibraryUpdateDiskSpaceException(
        LibraryMessages.libraryPrefetchSpaceUnknown,
      );
    }

    final sameVolume = isSameVolume(
      cacheDir.path,
      cacheInfo,
      dbDir,
      dbInfo,
      isAndroid: isAndroid,
    );
    if (sameVolume) {
      final needed = cacheNeeded + walNeeded + runningWal;
      if (cacheInfo.freeBytes >= 0 && cacheInfo.freeBytes < needed) {
        throw LibraryUpdateDiskSpaceException(
          'אין מספיק מקום פנוי בכונן: נדרש ~${gb(needed)}GB להורדת עדכון '
          'הדלתא ולהחלתו, פנוי ${gb(cacheInfo.freeBytes)}GB',
        );
      }
      return;
    }
    if (cacheInfo.freeBytes >= 0 && cacheInfo.freeBytes < cacheNeeded) {
      throw LibraryUpdateDiskSpaceException(
        'אין מספיק מקום פנוי להורדת עדכון הדלתא: נדרש ~${gb(cacheNeeded)}GB, '
        'פנוי ${gb(cacheInfo.freeBytes)}GB',
      );
    }
    if (dbInfo.freeBytes >= 0 && dbInfo.freeBytes < walNeeded) {
      throw LibraryUpdateDiskSpaceException(
        'אין מספיק מקום פנוי להחלת עדכון הדלתא: נדרש ~${gb(walNeeded)}GB '
        'ליד הספרייה, פנוי ${gb(dbInfo.freeBytes)}GB',
      );
    }
  }

  Future<int> _resumablePatchBytes(
    File partial,
    PatchFileEntry patchFile,
  ) async {
    try {
      if (!await partial.exists()) return 0;
      final length = await partial.length();
      final sidecar = File(PatchDownloader.resumeSidecarPath(partial.path));
      if (!await sidecar.exists()) return 0;
      final lines = (await sidecar.readAsString()).split('\n');
      if (lines.first != patchFile.sha256) return 0;
      if (length == patchFile.size) return length;
      if (length <= 0 || length > patchFile.size || lines.length < 2) return 0;
      final etag = lines[1].trim();
      return etag.isNotEmpty && !etag.startsWith('W/') ? length : 0;
    } catch (_) {
      return 0;
    }
  }
}
