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
  /// תג הסט שבכונן שחדש מהמותקן ו-SHA-256 שלו כשידוע, או `null`. זורק כמו
  /// [mirrorVectorsOffer].
  Future<({String tag, String? digest})?> mirrorVectorsMarker(
    SemanticMirrorSource source,
  ) async {
    if (_vectorsUpdate case final update?) {
      final tag = await _keyedMirrorOffer(update, source);
      if (tag == null) return null;
      _requireIdle();
      return (tag: tag, digest: null);
    }
    final release = await mirrorVectorsOffer(source);
    return release == null
        ? null
        : (tag: release.releaseTag, digest: release.publishedManifestSha256);
  }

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
    if (installed.libraryVersion <= 0 ||
        installed.recoveredFromPrevious ||
        installed.identityDigest.isEmpty ||
        !await _isRoutineUpdate(installed)) {
      return null;
    }
    final family = await _installedFamily(installed);
    final identity = await _loadIdentity(family);
    if (installed.chunkingIdentity != null &&
        installed.chunkingIdentity != identity.chunkingIdentity) {
      return null;
    }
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
      if (_vectorsUpdate case final update?) {
        return await _performKeyedMirrorJob(update, source, status, onProgress);
      }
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
          )
        : await _installSplitFromMirror(
            source,
            target,
            release,
            onStatus,
            onProgress,
          );
    if (!installed || _jobCancel.isCancelled) return false;
    await _settings.setLastVectorsUpdate(DateTime.now());
    _compactIfNeeded();
    return true;
  }

  /// מעתיק ומחבר את החלקים בתיקייה נפרדת מהורדות הרשת.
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
    await _stopCompaction();
    if (_jobCancel.isCancelled) return false;
    await SemanticSearchRepository._ensureOwnedOrAbsent(
      target.paths.vectorsDirectory,
      allowEmpty: true,
    );
    final downloads = Directory(target.paths.vectorsDownloadDirectory);
    await SemanticSearchRepository._ensureOwnedOrAbsent(downloads.path);
    await markSemanticDirectory(downloads.path);
    final copy = await downloads.createTemp('mirror-');
    try {
      await _requireRoomFor(
        copy.path,
        release.downloadSize + release.segmentUncompressedSize,
      );
      final segment = await _downloadVectors(
        copy.path,
        release,
        0,
        download: _forwardingProgress(source.download, onProgress),
      );
      if (_jobCancel.isCancelled ||
          !await _isStillNewer(target, release) ||
          _jobCancel.isCancelled) {
        return false;
      }
      return await _installStep(
        target.paths,
        release,
        segment,
        0,
        updateFromIdentityDigest: target.installed.identityDigest,
      );
    } finally {
      try {
        await copy.delete(recursive: true);
        if (await downloads.list().every(
          (entry) => p.basename(entry.path) == kSemanticOwnerMarker,
        )) {
          await deleteSemanticOwnedDirectory(downloads.path);
        }
      } on FileSystemException catch (error, stackTrace) {
        SemanticSearchRepository._log('mirror cleanup', error, stackTrace);
      }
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
    await _requireRoomFor(
      target.paths.vectorsDirectory,
      release.segmentUncompressedSize,
    );
    if (!await _isStillNewer(target, release)) return false;
    // צמצום חלון השינוי בין האימות להתקנה.
    if (!await _driveUnchanged(source, path, stamp)) {
      throw SemanticFailure(
        SemanticFailureKind.checksumMismatch,
        '${segment.name} on the drive changed after verification',
      );
    }
    try {
      return await _untilCancelled(
        source.read(
          () => _installStep(
            target.paths,
            release,
            path,
            0,
            updateFromIdentityDigest: target.installed.identityDigest,
          ),
        ),
        source.abandonGrace,
        lingering,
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
    List<Future<void>> lingering,
  ) {
    final result = Completer<T>();
    Timer? giveUp;
    final unregister = _jobCancel.onCancel(() {
      giveUp = Timer(grace, () {
        if (result.isCompleted) return;
        lingering.add(
          pending.then<void>((_) {}, onError: (Object _) {}),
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

  Future<void> _requireRoomFor(String directory, int neededBytes) async {
    final space = await _diskSpace(directory);
    if (space.freeBytes >= 0 && space.freeBytes < neededBytes) {
      throw SemanticFailure(
        SemanticFailureKind.insufficientDiskSpace,
        'needs $neededBytes bytes, ${space.freeBytes} free',
      );
    }
  }

  /// מדלג לפני קריאת החבילה במנוע אם הסט כבר השתנה. המנוע חוזר על התנאי תחת נעילה.
  Future<bool> _isStillNewer(
    _MirrorTarget target,
    SemanticVectorsRelease release,
  ) async {
    final installed = await _backend.vectorsInfo(target.paths.vectorsDirectory);
    return installed.present &&
        !installed.recoveredFromPrevious &&
        installed.identityDigest == target.installed.identityDigest &&
        installed.libraryVersion < release.toLibraryVersion;
  }
}
