part of 'semantic_search_repository.dart';

/// הסט המותקן שמעדכנים מהכונן, והמועמד היחיד שמחפשים לו release.
typedef _MirrorTarget = ({
  SemanticPaths paths,
  SemanticVectorsSummary installed,
  SemanticVectorsCandidate candidate,
});

/// עדכון הוקטורים המותקנים מכונן המראה. מעדכנים רק התקנה קיימת שהמשתמש הפעיל
/// (התקנה ראשונה נשארת בהורדה מהרשת), ורק לגרסת ספרייה חדשה ממה שמותקן.
extension SemanticMirrorUpdate on SemanticSearchRepository {
  /// ה-release שבכונן שחדש באופן מוכח מהסט המותקן, או `null`. זורק
  /// [CompanionSourceUnreadable] או [CompanionItemFailed].
  Future<SemanticVectorsRelease?> mirrorVectorsOffer(
    SemanticMirrorSource source,
  ) async {
    final target = await _localStep(_mirrorUpdateTarget);
    final release = target == null
        ? null
        : await _findMirrorVectors(source, target);
    if (release != null) _requireIdle();
    return release;
  }

  /// כשל מקומי (קבצי האפליקציה, המנוע) אינו כשל של הכונן ואינו נבלע.
  Future<T> _localStep<T>(Future<T> Function() step) async {
    try {
      return await step();
    } on FileSystemException catch (error, stackTrace) {
      Error.throwWithStackTrace(
        CompanionItemFailed(LibraryMessages.mirrorSemanticFailed, error),
        stackTrace,
      );
    } on SemanticFailure catch (failure, stackTrace) {
      Error.throwWithStackTrace(mirrorFailureOf(failure), stackTrace);
    }
  }

  /// עבודה אחרת על הסט רצה: ההודעה מוצגת בסיכום, ולא "הספרייה מעודכנת".
  void _requireIdle() {
    if (_job != null) {
      throw const CompanionItemFailed(
        LibraryMessages.mirrorSemanticBusy,
        'another semantic vectors job is running',
      );
    }
  }

  /// מעדכן מהכונן ומחכה לסיום; `true` כשהותקן סט. התדירות ו"לא מקוון" אינן
  /// חלות. זורק [CompanionSourceUnreadable] או [CompanionItemFailed].
  Future<bool> updateVectorsFromMirror({
    required SemanticMirrorSource source,
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
  }) {
    try {
      _requireIdle();
    } on CompanionItemFailed catch (error, stackTrace) {
      return Future.error(error, stackTrace);
    }
    _listenToConsent();
    // התקנות שנזנחו בביטול: _job נשאר עד שהן מסתיימות באמת, כדי שעבודה אחרת
    // לא תתחיל במקביל להן.
    final lingering = <Future<void>>[];
    final job = _mirrorJobBody(
      source,
      onStatus,
      onProgress,
      isCancelled,
      lingering,
    );
    // רק הקורא מקבל את הכשל: הסרה, העברה וחימום מחכים ל-_job בלי לצפות לו.
    _job = job
        .then<void>((_) {}, onError: (Object _) {})
        .then<void>((_) async {
          await Future.wait(lingering);
        })
        .whenComplete(() {
          _job = null;
          if (_updateRequested) scheduleVectorsUpdate();
        });
    return job;
  }

  Future<_MirrorTarget?> _mirrorUpdateTarget() async {
    if (!_isPlatformSupported() ||
        !_settings.dataEnabled ||
        // עצירה ידנית של הורדות הסט חלה גם על עדכון מהכונן.
        _settings.downloadPaused ||
        _moveInProgress ||
        _removingData ||
        !_isConsentGranted() ||
        _onnxRuntimePath() == null ||
        (await _safeStatus()).state == SemanticBackendState.notInBuild) {
      return null;
    }
    final paths = await _paths(model: modelChoice);
    final SemanticVectorsSummary installed;
    try {
      installed = await _backend.vectorsInfo(paths.vectorsDirectory);
    } on SemanticFailure catch (failure, stackTrace) {
      logCompanionGateIssue('semantic vectors unreadable', failure, stackTrace);
      return null;
    }
    if (installed.libraryVersion <= 0 || !await _isRoutineUpdate(installed)) {
      return null;
    }
    final family = await _installedFamily(installed);
    final identity = await _loadIdentity(family);
    return (
      paths: paths,
      installed: installed,
      candidate: (
        family: family,
        modelFamilyId: identity.familyId,
        chunkingIdentity: identity.chunkingIdentity,
      ),
    );
  }

  Future<SemanticVectorsRelease?> _findMirrorVectors(
    SemanticMirrorSource source,
    _MirrorTarget target,
  ) async {
    final version = await _libraryVersion();
    if (version == null) {
      logCompanionGateIssue('semantic vectors not offered', 'library version');
      return null;
    }
    // מעודכן כבר: בלי קריאה מהכונן ובלי אזהרה על תחיליות לא מוכרות.
    if (target.installed.libraryVersion >= version) return null;
    final SemanticVectorsRelease? release;
    try {
      release = await source.locator.findForLibraryVersion(
        version,
        candidates: [target.candidate],
      );
    } on SemanticFailure catch (failure, stackTrace) {
      Error.throwWithStackTrace(mirrorFailureOf(failure), stackTrace);
    }
    if (release == null) {
      await _failOnUnrecognizedVectors(source, version);
      return null;
    }
    return release.releaseTag == _settings.skippedVectorsRelease
        ? null
        : release;
  }

  /// בכונן יש סט וקטורים של הספרייה הנוכחית בתחילית שהגרסה הזו אינה מכירה:
  /// הכונן הוכן לקטלוג מודלים אחר.
  Future<void> _failOnUnrecognizedVectors(
    SemanticMirrorSource source,
    int version,
  ) async {
    final unknown = await source.locator.findUnrecognizedVectorsTag(version, [
      for (final family in [
        ...SemanticVectorsFamily.values,
        for (final profile in _catalog?.profiles ?? <SemanticCatalogProfile>[])
          profile.family,
      ]) ...[family.releaseTagPrefix, ?family.deltaReleaseTagPrefix],
    ]);
    if (unknown != null) {
      throw CompanionItemFailed(
        LibraryMessages.mirrorSemanticIncompatible,
        'vectors under an unknown release prefix: $unknown',
      );
    }
  }

  Future<bool> _mirrorJobBody(
    SemanticMirrorSource source,
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
    List<Future<void>> lingering,
  ) async {
    _jobCancel = SemanticCancelHandle();
    void propagateCancel() {
      try {
        if (isCancelled?.call() ?? false) _jobCancel.cancel();
      } catch (error, stackTrace) {
        logUpdateIssue('Mirror companions: isCancelled', error, stackTrace);
        _jobCancel.cancel();
      }
    }

    propagateCancel();
    final watchdog = Timer.periodic(
      const Duration(milliseconds: 50),
      (_) => propagateCancel(),
    );
    // כל מעבר שלב בודק ביטול מיד, בלי לחכות לסבב הבא של ה-watchdog.
    void status(String message, CompanionAssetPhase phase) {
      onStatus?.call(message, phase);
      propagateCancel();
    }

    try {
      return await _performMirrorJob(source, status, onProgress, lingering);
    } on PatchDownloadCancelled {
      return false;
    } catch (error, stackTrace) {
      if (isCompanionControlFlow(error)) rethrow;
      final failure = SemanticSearchRepository._failureOf(error);
      if (failure.kind == SemanticFailureKind.cancelled) return false;
      Error.throwWithStackTrace(mirrorFailureOf(failure), stackTrace);
    } finally {
      watchdog.cancel();
      _resetJobState();
      // ביטול חוזר מיד; הרענון אינו עוצר את הריצה הבאה.
      if (_jobCancel.isCancelled) {
        unawaited(refresh());
      } else {
        await refresh();
      }
    }
  }

  Future<bool> _performMirrorJob(
    SemanticMirrorSource source,
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onProgress,
    List<Future<void>> lingering,
  ) async {
    final target = await _localStep(_mirrorUpdateTarget);
    if (target == null) return false;
    final release = await _findMirrorVectors(source, target);
    if (release == null || _jobCancel.isCancelled) return false;
    _vectors = target.installed;
    _jobModelBytes = 0;
    _jobTotalBytes = release.downloadSize;
    // מסומן כנתונים מוכנים: הממשק מציג "מתקין" ולא הורדה מהרשת.
    _jobFromStaged = true;
    _jobSteps = const [
      SemanticDownloadItem.vectors,
      SemanticDownloadItem.install,
    ];
    final skippedBefore = _settings.skippedVectorsRelease;
    final inPlace = source.inPlaceSegment(release);
    final installed = inPlace != null
        ? await _installFromMirrorFile(
            source,
            target,
            release,
            inPlace,
            onStatus,
            onProgress,
            lingering,
            skippedBefore,
          )
        : await _installSplitFromMirror(
            source,
            target,
            release,
            onStatus,
            onProgress,
          );
    if (!installed || _jobCancel.isCancelled) return false;
    // המנוע דחה את הסט כשדה שאינו נקרא, ו-_installStep סימן אותו כמדולג. נתוני
    // כונן אינם נועלים את התג לצמיתות, והרשת מנסה אותו בעצמה.
    if (await _undoSkip(release, skippedBefore)) {
      throw CompanionItemFailed(
        LibraryMessages.mirrorSemanticIncompatible,
        'the engine skipped ${release.releaseTag}',
      );
    }
    await _settings.setLastVectorsUpdate(DateTime.now());
    _compactIfNeeded();
    return true;
  }

  /// נתוני כונן אינם נועלים את התג כמדולג: מחזיר את הערך הקודם ו-`true` כשהמנוע
  /// דחה את הסט והתג סומן.
  Future<bool> _undoSkip(
    SemanticVectorsRelease release,
    String? skippedBefore,
  ) async {
    if (_settings.skippedVectorsRelease != release.releaseTag ||
        skippedBefore == release.releaseTag) {
      return false;
    }
    await _settings.setSkippedVectorsRelease(skippedBefore);
    return true;
  }

  /// מעתיק את החלקים דרך לקוח המראה ומתקין; `false` כשלא הותקן דבר. רק הקבצים
  /// של המסלול הזה נמחקים גם בכשל ובביטול: הכונן עלול להשתנות.
  Future<bool> _installSplitFromMirror(
    SemanticMirrorSource source,
    _MirrorTarget target,
    SemanticVectorsRelease release,
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onProgress,
  ) async {
    onStatus?.call(
      LibraryMessages.mirrorSemanticCopying,
      CompanionAssetPhase.downloading,
    );
    final existing = await _downloadNames(target.paths);
    var declined = false;
    try {
      await _installRelease(
        target.paths,
        release,
        vectorsStart: 0,
        download: _forwardingProgress(source.download, onProgress),
        mayInstall: (next) async {
          final newer = await _isStillNewer(target.paths, next);
          declined = !newer;
          return newer;
        },
        recordUpdate: false,
      );
      return !declined && !_jobCancel.isCancelled;
    } finally {
      await _discardSplitDownloads(target.paths, release, existing);
    }
  }

  /// שמות הקבצים שכבר בתיקיית ההורדות, כדי שהמסלול הזה ימחק רק מה שיצר.
  Future<Set<String>> _downloadNames(SemanticPaths paths) async {
    try {
      return {
        await for (final entity in Directory(
          paths.vectorsDownloadDirectory,
        ).list())
          p.basename(entity.path),
      };
    } on FileSystemException {
      return const {};
    }
  }

  Future<void> _discardSplitDownloads(
    SemanticPaths paths,
    SemanticVectorsRelease release,
    Set<String> existing,
  ) async {
    final directory = paths.vectorsDownloadDirectory;
    try {
      for (final name in {
        for (final file in release.files) file.name,
        release.segmentFileName,
      }.difference(existing)) {
        await CompanionAssetsService.discardDownload(p.join(directory, name));
      }
      if (!await Directory(directory).exists()) return;
      final onlyMarker = await Directory(directory)
          .list()
          .where((entity) => p.basename(entity.path) != kSemanticOwnerMarker)
          .isEmpty;
      if (onlyMarker) await deleteSemanticOwnedDirectory(directory);
    } on FileSystemException catch (error, stackTrace) {
      SemanticSearchRepository._log('mirror cleanup', error, stackTrace);
    }
  }

  /// [base] שמעביר גם ל-[report] את ההתקדמות הכוללת של העבודה.
  SemanticFileDownloader _forwardingProgress(
    SemanticFileDownloader base,
    void Function(int received, int? total)? report,
  ) =>
      ({
        required String url,
        required String destPath,
        required String resumeIdentity,
        int? expectedSize,
        String? expectedSha256,
        void Function(int received, int? total)? onProgress,
        bool Function()? isCancelled,
      }) => base(
        url: url,
        destPath: destPath,
        resumeIdentity: resumeIdentity,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
        onProgress: (received, total) {
          onProgress?.call(received, total);
          final job = _jobProgress;
          if (job != null) report?.call(job.receivedBytes, job.totalBytes);
        },
        isCancelled: isCancelled,
      );

  /// מתקין את ה-segment היחיד ישירות מהכונן, אחרי אימות הגודל וה-SHA-256
  /// שלו: בלי העתקה, והסט המותקן נשאר שלם עד שההתקנה מצליחה.
  Future<bool> _installFromMirrorFile(
    SemanticMirrorSource source,
    _MirrorTarget target,
    SemanticVectorsRelease release,
    LibraryMirrorFile entry,
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onProgress,
    List<Future<void>> lingering,
    String? skippedBefore,
  ) async {
    final segment = release.files.single;
    onStatus?.call(
      LibraryMessages.mirrorSemanticVerifying,
      CompanionAssetPhase.checking,
    );
    _reportProgress(SemanticDownloadItem.vectors, 0, force: true);
    final stamp = await _verifyDriveSegment(
      source,
      entry,
      segment,
      (bytes) {
        _reportProgress(SemanticDownloadItem.vectors, bytes);
        onProgress?.call(bytes, segment.size);
      },
    );
    final path = entry.path;
    if (_jobCancel.isCancelled) return false;
    onStatus?.call(
      LibraryMessages.mirrorSemanticInstalling,
      CompanionAssetPhase.applying,
    );
    await _stopCompaction();
    if (_jobCancel.isCancelled) return false;
    await SemanticSearchRepository._ensureOwnedOrAbsent(
      target.paths.vectorsDirectory,
      allowEmpty: true,
    );
    await _requireRoomFor(target.paths, release);
    if (!await _isStillNewer(target.paths, release)) return false;
    // צמצום חלון השינוי בין האימות להתקנה.
    if (!await _driveUnchanged(source, path, stamp)) {
      throw SemanticFailure(
        SemanticFailureKind.checksumMismatch,
        '${segment.name} on the drive changed after verification',
      );
    }
    try {
      await _untilCancelled(
        source.read(() => _installStep(target.paths, release, path, 0)),
        source.abandonGrace,
        lingering,
        // התקנה שנזנחה עלולה להסתיים אחרי החזרת העבודה ולנעול את התג.
        onLate: () => _undoSkip(release, skippedBefore),
      );
    } on SemanticFailure catch (failure, stackTrace) {
      // כונן שנשלף באמצע ההתקנה אינו כשל של הסט; הסט הישן נשאר שלם.
      final gone =
          (await semanticDriveStat(
            path,
            cancel: _jobCancel,
            stallTimeout: source.stallTimeout,
            read: source.read,
          )).type !=
          FileSystemEntityType.file;
      if (gone) {
        Error.throwWithStackTrace(
          CompanionSourceUnreadable(failure),
          stackTrace,
        );
      }
      rethrow;
    }
    return true;
  }

  /// מאמת שהקובץ בכונן הוא קובץ רגיל בתוך המראה ושתוכנו תואם למניפסט.
  Future<SemanticFileStamp> _verifyDriveSegment(
    SemanticMirrorSource source,
    LibraryMirrorFile entry,
    SemanticVectorsFile segment,
    void Function(int bytes) onProgress,
  ) async {
    try {
      final file = await boundedDriveRead(
        source.read(() => source.readableFile(entry.path)),
        _jobCancel,
        source.stallTimeout,
        'open: ${entry.path}',
      );
      final stamp = await semanticFileMatches(
        file.path,
        size: segment.size,
        sha256: segment.sha256,
        cancel: _jobCancel,
        stallTimeout: source.stallTimeout,
        read: source.read,
        onProgress: onProgress,
      );
      if (stamp == null) {
        throw SemanticFailure(
          SemanticFailureKind.checksumMismatch,
          '${segment.name} on the drive does not match its manifest',
        );
      }
      return stamp;
    } on LibraryMirrorException catch (error, stackTrace) {
      Error.throwWithStackTrace(CompanionSourceUnreadable(error), stackTrace);
    } on FileSystemException catch (error, stackTrace) {
      Error.throwWithStackTrace(CompanionSourceUnreadable(error), stackTrace);
    } on TimeoutException catch (error, stackTrace) {
      Error.throwWithStackTrace(CompanionSourceUnreadable(error), stackTrace);
    }
  }

  Future<bool> _driveUnchanged(
    SemanticMirrorSource source,
    String path,
    SemanticFileStamp stamp,
  ) async {
    try {
      return await semanticFileUnchanged(
        path,
        stamp,
        cancel: _jobCancel,
        stallTimeout: source.stallTimeout,
        read: source.read,
      );
    } on FileSystemException catch (error, stackTrace) {
      Error.throwWithStackTrace(CompanionSourceUnreadable(error), stackTrace);
    } on TimeoutException catch (error, stackTrace) {
      Error.throwWithStackTrace(CompanionSourceUnreadable(error), stackTrace);
    }
  }

  /// ממתין ל-[pending]; אחרי ביטול מוותר עליו אחרי [grace]. הוא נשאר רשום
  /// בכונן וב-[lingering], וה-job נסגר רק כשהוא מסתיים באמת.
  Future<T> _untilCancelled<T>(
    Future<T> pending,
    Duration grace,
    List<Future<void>> lingering, {
    Future<void> Function()? onLate,
  }) {
    final result = Completer<T>();
    Timer? giveUp;
    final unregister = _jobCancel.onCancel(() {
      giveUp = Timer(grace, () {
        if (result.isCompleted) return;
        lingering.add(
          pending.then<void>((_) {}, onError: (Object _) {}).then<void>((
            _,
          ) async {
            try {
              await onLate?.call();
            } on Object catch (error, stackTrace) {
              SemanticSearchRepository._log('lateCleanup', error, stackTrace);
            }
          }),
        );
        result.completeError(const PatchDownloadCancelled());
      });
    });
    pending.then(
      (value) {
        if (!result.isCompleted) result.complete(value);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!result.isCompleted) result.completeError(error, stackTrace);
      },
    );
    return result.future.whenComplete(() {
      giveUp?.cancel();
      unregister();
    });
  }

  Future<void> _requireRoomFor(
    SemanticPaths paths,
    SemanticVectorsRelease release,
  ) async {
    final space = await _diskSpace(paths.vectorsDirectory);
    if (space.freeBytes >= 0 &&
        space.freeBytes < release.segmentUncompressedSize) {
      throw SemanticFailure(
        SemanticFailureKind.insufficientDiskSpace,
        'needs ${release.segmentUncompressedSize} bytes, '
        '${space.freeBytes} free',
      );
    }
  }

  /// בדיקה חוזרת ממש לפני ההחלפה: סט חדש שהותקן בינתיים (גם מתהליך אחר) אינו
  /// נדרס בישן.
  Future<bool> _isStillNewer(
    SemanticPaths paths,
    SemanticVectorsRelease release,
  ) async {
    final installed = await _backend.vectorsInfo(paths.vectorsDirectory);
    return installed.present &&
        installed.libraryVersion < release.toLibraryVersion;
  }
}
