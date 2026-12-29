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
}
