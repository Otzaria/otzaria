part of 'semantic_search_repository.dart';

extension SemanticDownloadJob on SemanticSearchRepository {
  // ── הורדה והתקנה ────────────────────────────────────────────────────────

  Future<void> _runJob({required bool userInitiated}) {
    _listenToConsent();
    if (userInitiated) _reportJobFailures = true;
    if (_job != null) {
      _updateRequested = true;
      if (userInitiated && _jobCancel.isCancelled) _restartCancelledJob = true;
      return _job!;
    }
    return _job = _jobBody().whenComplete(() => _job = null);
  }

  Future<void> _jobBody() async {
    _jobCancel = SemanticCancelHandle();
    try {
      do {
        _updateRequested = false;
        _restartCancelledJob = false;
        try {
          await _performJob();
          _lastFailure = null;
        } on PatchDownloadCancelled {
          // ביטול מפורש אינו כשל.
        } catch (error, stackTrace) {
          final failure = SemanticSearchRepository._failureOf(error);
          failureLog.record('download', failure, details: _failureDetails);
          if (failure.kind == SemanticFailureKind.vectorsBusy) {
            _scheduleBusyRetry();
          } else if (failure.kind != SemanticFailureKind.cancelled) {
            SemanticSearchRepository._log('download', error, stackTrace);
            // כשל ברקע לא מציף את הממשק; בקשה חדשה מריצה את הגרסה העדכנית.
            if (_reportJobFailures) _lastFailure = failure;
          }
        }
        _jobPhase = null;
        _jobProgress = null;
        await refresh();
        if (_restartCancelledJob &&
            !_settings.downloadPaused &&
            !_moveInProgress &&
            _isConsentGranted()) {
          _jobCancel = SemanticCancelHandle();
        }
      } while (_updateRequested &&
          !_jobCancel.isCancelled &&
          !_settings.downloadPaused &&
          !_moveInProgress &&
          _isConsentGranted());
    } finally {
      _staged.clearVerification();
      _resetJobState();
      _reportJobFailures = false;
      _explicitUpdate = false;
    }
  }

  void _resetJobState() {
    _jobPhase = null;
    _jobProgress = null;
    _jobSteps = const [];
    _jobTotalBytes = 0;
    _jobModelBytes = 0;
    _jobFromStaged = false;
  }

  /// התקנה אחרת של הסט רצה: מנסים שוב מאוחר יותר, בלי כשל.
  void _scheduleBusyRetry() {
    _busyRetry?.cancel();
    _busyRetry = Timer(_busyRetryDelay, scheduleVectorsUpdate);
  }

  /// ברקע מדלג בשקט; בבקשת משתמש זורק [kind].
  void _skipOrThrow(SemanticFailureKind kind) {
    if (_reportJobFailures) throw SemanticFailure(kind);
  }

  Future<void> _performJob() async {
    if (!_isPlatformSupported()) return;
    if (!_isConsentGranted()) {
      return _skipOrThrow(SemanticFailureKind.consentRequired);
    }
    if (_vectorsUpdate case final update?) return _performKeyedJob(update);
    final offline = _settings.isOfflineMode;
    _jobFromStaged = await _staged.hasData();
    if (offline && !_jobFromStaged) {
      return _skipOrThrow(SemanticFailureKind.offline);
    }
    if (_moveInProgress) return _skipOrThrow(SemanticFailureKind.libraryMoving);
    if ((await _safeStatus()).state == SemanticBackendState.notInBuild) return;

    var paths = await _paths(model: modelChoice);
    // a keyed set is the engine's: its own update keeps it current
    if (await _engineManaged(paths.vectorsDirectory)) return;
    final version = await _libraryVersion();
    if (version == null) {
      throw const SemanticFailure(SemanticFailureKind.libraryVersionUnknown);
    }
    SemanticVectorsSummary installed;
    try {
      installed = await _backend.vectorsInfo(paths.vectorsDirectory);
    } on SemanticFailure catch (failure) {
      if (failure.kind != SemanticFailureKind.artifactCorrupt) rethrow;
      installed = SemanticVectorsSummary.absent;
      _needsRepair = true;
    }
    _vectors = installed;
    // בלי רכיב ההרצה הנתונים אינם שמישים; עדיף להיכשל לפני הורדה של כ-1.8GB.
    if (_onnxRuntimePath() == null) {
      throw const SemanticFailure(
        SemanticFailureKind.onnxRuntimeMissing,
        'the bundled ONNX Runtime library is missing',
      );
    }
    final updateDue =
        _explicitUpdate ||
        isSemanticRoutineUpdateDue(
          frequency: _settings.updateFrequency,
          lastUpdate: _settings.lastVectorsUpdate,
          now: DateTime.now(),
        );
    if (!updateDue && isCatalogSwitchPending) return;
    final routineUpdateBlocked =
        !updateDue &&
        installed.libraryVersion != version &&
        await _isRoutineUpdate(installed);
    if (!offline && updateDue) {
      await _refreshCatalog();
      if (_jobCancel.isCancelled) return;
      if (_moveInProgress) {
        return _skipOrThrow(SemanticFailureKind.libraryMoving);
      }
      if (!_isConsentGranted()) {
        return _skipOrThrow(SemanticFailureKind.consentRequired);
      }
      if (_settings.isOfflineMode) {
        return _skipOrThrow(SemanticFailureKind.offline);
      }
      paths = await _paths(model: modelChoice);
    }
    final modelIdentity = await _loadIdentity(
      _requestedModelReleases[quantization]?.family ??
          SemanticVectorsFamily.anchor,
    );
    SemanticVectorsRelease? release;
    if (routineUpdateBlocked) {
      release = await _staged.stagedRelease(
        version,
        await _vectorsCandidates(await _installedFamily(installed)),
      );
      for (final file in release?.files ?? <SemanticVectorsFile>[]) {
        if (await _staged.verifiedStagedFile(
              file.name,
              file.size,
              file.sha256,
              isCancelled: () => _jobCancel.isCancelled,
            ) ==
            null) {
          release = null;
          break;
        }
      }
    }
    if (routineUpdateBlocked && release == null) {
      // הווקטורים ממתינים לתדירות, אבל רכיב החיפוש שנבחר (למשל דיוק אחר) יורד.
      final selected = quantization;
      final model = await _missingModelFiles(paths, selected);
      if (model.missing.isNotEmpty) {
        _jobModelBytes = model.missing.fold(0, (sum, t) => sum + t.file.size);
        _jobTotalBytes = _jobModelBytes;
        _jobSteps = const [SemanticDownloadItem.model];
        await _ensureModel(paths, modelIdentity, model);
      }
      await _removeLegacyModels(paths, selected, model.release, modelIdentity);
      return;
    }

    // ה-release נמצא לפני הורדת המודל: בלי וקטורים לגרסה הזו אין מה להוריד.
    SemanticVectorsRelease? onlineRelease;
    final installedFamily = await _installedFamily(installed);
    final installedModelMatches = await _hasCurrentModel(installed);
    final upToDate =
        installed.present &&
        installed.libraryVersion == version &&
        installedFamily == _preferredFamily &&
        installedModelMatches &&
        !_needsRepair;
    if (!upToDate) {
      final candidates = await _vectorsCandidates(
        installedModelMatches ? installedFamily : null,
      );
      release ??= await _staged.locate(
        version,
        offline: offline,
        candidates: candidates,
        online: () async =>
            onlineRelease = await _locator.findForLibraryVersion(
              version,
              libraryTag: _libraryTagHint,
              candidates: candidates,
            ),
      );
      if (release == null) {
        _unpublishedVersion = version;
      } else {
        _unpublishedVersion = null;
        if (release.releaseTag == _settings.skippedVectorsRelease) {
          release = null;
        } else if (_isInstalledRelease(installed, release)) {
          // המשפחה המועדפת לא פורסמה, והסט של זו שפורסמה כבר מותקן.
          release = null;
        }
      }
    }
    if (release == null &&
        (!installedModelMatches ||
            (_requestedModelReleases[quantization]?.family != null &&
                installedFamily != _preferredFamily))) {
      return;
    }

    // deltas רק מהרשת: נתונים מוכנים של מסייע ההורדה הם base, והוא גובר.
    final chain =
        release != null &&
            identical(release, onlineRelease) &&
            !_jobFromStaged &&
            _deltaChainFailedFor != release.releaseTag &&
            !_needsRepair &&
            installed.present &&
            installedFamily == release.family &&
            installed.identityDigest == release.identityDigest
        ? await _locator.findDeltaChain(
            target: release,
            installedVersion: installed.libraryVersion,
          )
        : null;
    final selected = quantization;
    final model = await _missingModelFiles(paths, selected);
    _jobModelBytes = model.missing.fold(0, (sum, t) => sum + t.file.size);
    _jobTotalBytes =
        _jobModelBytes +
        SemanticSearchRepository._downloadSizeOf(chain ?? [?release]);
    _jobSteps = [
      if (model.missing.isNotEmpty) SemanticDownloadItem.model,
      if (release != null) ...[
        SemanticDownloadItem.vectors,
        SemanticDownloadItem.install,
      ],
    ];
    await _ensureModel(paths, modelIdentity, model);
    await _removeLegacyModels(paths, selected, model.release, modelIdentity);
    if (_jobCancel.isCancelled) return;
    if (release != null) {
      await _installRelease(
        paths,
        release,
        chain: chain,
        // גם שינוי בקובץ אחרי האימות אינו מתיר מעבר לרשת.
        download: routineUpdateBlocked
            ? _staged.wrap(
                _download,
                isOffline: () => true,
                onChecking: _showChecking,
                onSource: _showSource,
              )
            : _fetch,
      );
      if (_jobCancel.isCancelled) return;
    }
    _compactIfNeeded();
  }

  /// מתקין את [base], או את [chain] — ה-deltas אליו — כשיש. delta שהמנוע
  /// דוחה מחזיר ל-[base]; [vectorsStart] הוא מה שכבר נספר בהתקדמות.
  Future<void> _installRelease(
    SemanticPaths paths,
    SemanticVectorsRelease base, {
    List<SemanticVectorsRelease>? chain,
    int? vectorsStart,
    SemanticFileDownloader? download,
  }) async {
    final plan = chain ?? [base];
    await _stopCompaction();
    if (_jobCancel.isCancelled) return;
    await SemanticSearchRepository._ensureOwnedOrAbsent(
      paths.vectorsDirectory,
      allowEmpty: true,
    );
    await SemanticSearchRepository._ensureOwnedOrAbsent(
      paths.vectorsDownloadDirectory,
    );
    await markSemanticDirectory(paths.vectorsDownloadDirectory);
    final downloadDir = Directory(paths.vectorsDownloadDirectory);
    await _removeForeignDownloads(downloadDir, plan);
    var done = vectorsStart ?? _jobModelBytes;
    await _ensureDiskSpace(downloadDir.path, plan, done);
    for (final release in plan) {
      bool installed;
      try {
        final segment = await _downloadVectors(
          downloadDir.path,
          release,
          done,
          download: download,
        );
        if (_jobCancel.isCancelled) return;
        installed = await _installStep(paths, release, segment, done);
      } catch (error, stackTrace) {
        if (chain == null || !SemanticSearchRepository._isBrokenDelta(error)) {
          rethrow;
        }
        SemanticSearchRepository._log(
          'delta ${release.releaseTag}',
          error,
          stackTrace,
        );
        installed = false;
      }
      if (!installed) {
        // בלי זה כל עבודה הייתה מחשבת שוב את אותה שרשרת ונכשלת בה.
        _deltaChainFailedFor = base.releaseTag;
        _jobTotalBytes = done + base.downloadSize;
        return _installRelease(
          paths,
          base,
          vectorsStart: done,
          download: download,
        );
      }
      done += release.downloadSize;
      // צעד שהותקן אינו נחוץ עוד; ההורדות החלקיות של הבאים נשמרות.
      if (plan.length > 1) {
        await _removeForeignDownloads(
          downloadDir,
          plan.sublist(plan.indexOf(release) + 1),
        );
      }
    }
    await _settings.setLastVectorsUpdate(DateTime.now());
    try {
      await deleteSemanticOwnedDirectory(downloadDir.path);
    } on FileSystemException catch (error, stackTrace) {
      SemanticSearchRepository._log('cleanup', error, stackTrace);
    }
  }

  /// סט תקין של המודל והמשפחה הנוכחיים, שרק גרסת הספרייה שלו ישנה.
  Future<bool> _isRoutineUpdate(SemanticVectorsSummary installed) async =>
      installed.present &&
      !_needsRepair &&
      !_repairModel &&
      await _installedFamily(installed) == _preferredFamily &&
      await _hasCurrentModel(installed);

  /// מתקין release אחד מ-[segment]; `false` כשהצעד אינו ממשיך את הסט.
  /// [before] — הבתים שנספרו לפני ההורדה של [release].
  Future<bool> _installStep(
    SemanticPaths paths,
    SemanticVectorsRelease release,
    String segment,
    int before, {
    String? updateFromIdentityDigest,
  }) async {
    final family = release.family;
    final identity = await _loadIdentity(family);
    _setJob(
      SemanticAvailabilityPhase.installing,
      _progressOf(SemanticDownloadItem.install, before + release.downloadSize),
    );
    final repair = _needsRepair;
    // ב-Windows אי אפשר להחליף קובץ ממופה, ומשפחה אחרת נפתחת עם model.json אחר.
    final identityChanges =
        _vectors?.present == true &&
        (_vectors!.identityDigest != release.identityDigest ||
            family != await _installedFamily(_vectors) ||
            !await _hasCurrentModel(_vectors));
    if (repair || identityChanges) {
      _cancelAllSearches();
      await _closeSession();
    }
    // בהחלפה רגילה כותבים מראש לצורך תאימות. עדכון מהכונן מזהה את
    // המשפחה לפי זהות החלוקה שהמנוע קורא מהדור המותקן.
    if (family == SemanticVectorsFamily.windows &&
        release.identityDigest.isNotEmpty &&
        updateFromIdentityDigest == null) {
      await markSemanticDirectory(paths.vectorsDirectory);
      await File(
        SemanticSearchRepository._windowsIdentityFile(paths),
      ).writeAsString(release.identityDigest, flush: true);
    }
    // איחוד או פינוי שהתחילו בזמן ההורדה (אחרי חימום) תופסים את הסט.
    await _stopCompaction();
    try {
      await _backend.installVectors(
        SemanticInstallRequest(
          vectorsDir: paths.vectorsDirectory,
          segmentPath: segment,
          manifestJson: release.manifestJson,
          publishedManifestSha256: release.publishedManifestSha256,
          modelIdentityJson: identity.rawJson,
          updateFromIdentityDigest: updateFromIdentityDigest,
        ),
        cancel: _jobCancel,
      );
    } on SemanticFailure catch (failure) {
      if (failure.kind != SemanticFailureKind.artifactIncompatible) rethrow;
      if (updateFromIdentityDigest != null) {
        if (failure.field == 'update_from_identity_digest') return false;
        rethrow;
      }
      // delta שאינו ממשיך את הסט (delta.*, או פרסום חוזר): ה-base מחליף אותו.
      if (release.isDelta) {
        SemanticSearchRepository._log('install', failure, StackTrace.current);
        return false;
      }
      // פרסום חוזר, או chunking/store שהמנוע לא קורא: לא מורידים שוב.
      if (!const {
        'segment_id',
        'model.chunking_identity',
        'store.store_format_version',
        'store.vector_precision',
      }.contains(failure.field)) {
        rethrow;
      }
      SemanticSearchRepository._log('install', failure, StackTrace.current);
      await _settings.setSkippedVectorsRelease(release.releaseTag);
    }
    _needsRepair = false;
    if (repair) _lastFailure = null;
    _invalidateCoveredBooks();
    _vectors = await _backend.vectorsInfo(paths.vectorsDirectory);
    return true;
  }

  /// [before] — מה שכבר נספר: רכיב החיפוש וצעדים קודמים בשרשרת.
  Future<String> _downloadVectors(
    String downloadDir,
    SemanticVectorsRelease release,
    int before, {
    SemanticFileDownloader? download,
  }) async {
    var done = before;
    final parts = <String>[];
    _reportProgress(SemanticDownloadItem.vectors, done, force: true);
    for (final file in release.files) {
      final dest = p.join(downloadDir, file.name);
      final start = done;
      await (download ?? _fetch)(
        url: file.downloadUrl,
        destPath: dest,
        resumeIdentity:
            '${release.releaseTag}|${file.name}|${file.assetId}|${file.sha256}',
        expectedSize: file.size,
        expectedSha256: file.sha256,
        onProgress: (received, _) =>
            _reportProgress(SemanticDownloadItem.vectors, start + received),
        isCancelled: () => _jobCancel.isCancelled,
      );
      done += file.size;
      parts.add(dest);
    }
    if (parts.length == 1) return parts.single;

    // segment מפוצל: החלקים מחוברים לפי סדר המניפסט ונמחקים בדרך. כל הבתים
    // כבר נספרו, ולכן החיבור מוצג כהתקנה ולא כהורדה שעומדת על 100%.
    _setJob(
      SemanticAvailabilityPhase.installing,
      _progressOf(SemanticDownloadItem.install, done),
    );
    final segment = p.join(downloadDir, release.segmentFileName);
    final sink = File(segment).openWrite();
    try {
      for (final part in parts) {
        await sink.addStream(
          File(part).openRead().map((bytes) {
            if (_jobCancel.isCancelled) throw const PatchDownloadCancelled();
            return bytes;
          }),
        );
        await CompanionAssetsService.discardDownload(part);
      }
    } finally {
      await sink.close();
    }
    return segment;
  }

  /// מוחק מתיקיית ההורדות כל מה שאינו של [plan]; הורדות חלקיות שלו נשמרות.
  Future<void> _removeForeignDownloads(
    Directory dir,
    List<SemanticVectorsRelease> plan,
  ) async {
    final names = [
      for (final release in plan) ...release.files.map((file) => file.name),
    ];
    await for (final entity in dir.list()) {
      final name = p.basename(entity.path);
      if (name == kSemanticOwnerMarker || names.any(name.startsWith)) continue;
      try {
        await entity.delete(recursive: true);
      } on FileSystemException catch (error, stackTrace) {
        SemanticSearchRepository._log('cleanup', error, stackTrace);
      }
    }
  }

  /// צריך מקום להורדות שנותרו ול-segments הפרוסים שההתקנות יכתבו.
  Future<void> _ensureDiskSpace(
    String downloadDir,
    List<SemanticVectorsRelease> plan,
    int done,
  ) async {
    final info = await _diskSpace(downloadDir);
    if (info.freeBytes < 0) return;
    _reportProgress(SemanticDownloadItem.vectors, done, force: true);
    var remaining = 0;
    for (final file in plan.expand((release) => release.files)) {
      // קובץ מוכן באותו כונן עובר ב-rename ואינו תופס מקום נוסף.
      final staged = await _staged.stagedFile(file.name);
      if (staged != null &&
          info.volumeId != null &&
          (await _diskSpace(p.dirname(staged.path))).volumeId ==
              info.volumeId &&
          await _staged.verifiedStagedFile(
                file.name,
                file.size,
                file.sha256,
                onChecking: _showChecking,
                isCancelled: () => _jobCancel.isCancelled,
              ) !=
              null) {
        continue;
      }
      final partial = File(p.join(downloadDir, file.name));
      final have = await partial.exists() ? await partial.length() : 0;
      remaining += (file.size - have).clamp(0, file.size);
    }
    final needed =
        remaining +
        plan.fold(0, (sum, release) => sum + release.segmentUncompressedSize);
    if (info.freeBytes < needed) {
      throw SemanticFailure(
        SemanticFailureKind.insufficientDiskSpace,
        'needs $needed bytes, ${info.freeBytes} free',
      );
    }
  }

  void _setJob(
    SemanticAvailabilityPhase phase,
    SemanticDownloadProgress? progress,
  ) {
    _jobPhase = phase;
    _jobProgress = progress;
    _emit(
      SemanticAvailability(
        phase: phase,
        consentGranted: true,
        progress: progress,
        unpublishedLibraryVersion: _unpublishedVersion,
        installedDataUsable:
            phase == SemanticAvailabilityPhase.downloading &&
            _availability.isUsable,
        catalogRevision: _catalog?.current?.revision,
      ),
    );
  }

  /// בדיקת קובץ מוכן: אותו שלב, בלי מדידה.
  void _showChecking(bool checking) {
    final progress = _jobProgress;
    if (progress == null) return;
    _setJob(
      SemanticAvailabilityPhase.downloading,
      progress.withChecking(checking),
    );
  }

  void _showSource(bool staged) {
    if (_jobFromStaged == staged) return;
    _jobFromStaged = staged;
    final progress = _jobProgress;
    if (progress != null) {
      _reportProgress(progress.item, progress.receivedBytes, force: true);
    }
  }

  /// ההתקדמות הכוללת של העבודה בשלב [item], אחרי [received] בתים.
  SemanticDownloadProgress _progressOf(
    SemanticDownloadItem item,
    int received,
  ) {
    final index = _jobSteps.indexOf(item);
    return SemanticDownloadProgress(
      item: item,
      receivedBytes: received,
      totalBytes: _jobTotalBytes > 0 ? _jobTotalBytes : null,
      step: index < 0 ? 1 : index + 1,
      stepCount: _jobSteps.isEmpty ? 1 : _jobSteps.length,
      staged: _jobFromStaged,
    );
  }

  /// מעדכן את ההתקדמות בצעדים של חצי אחוז, לא בכל chunk.
  void _reportProgress(
    SemanticDownloadItem item,
    int received, {
    bool force = false,
  }) {
    final previous = _jobProgress;
    final total = _jobTotalBytes;
    final step = total > 0 ? total ~/ 200 : 1 << 20;
    if (!force &&
        previous != null &&
        previous.item == item &&
        received - previous.receivedBytes < step &&
        received != total) {
      return;
    }
    _setJob(SemanticAvailabilityPhase.downloading, _progressOf(item, received));
  }
}
