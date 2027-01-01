part of 'semantic_search_repository.dart';

extension SemanticAvailabilityCompute on SemanticSearchRepository {
  // ── זמינות ──────────────────────────────────────────────────────────────

  Future<SemanticAvailability> _compute(bool consentGranted) async {
    var installedDataUsable = false;
    SemanticAvailability of(
      SemanticAvailabilityPhase phase, {
      SemanticHiddenReason? hiddenReason,
      SemanticFailure? failure,
      bool stagedDataFound = false,
    }) => SemanticAvailability(
      phase: phase,
      consentGranted: consentGranted,
      hiddenReason: hiddenReason,
      progress: _jobProgress,
      failure: failure,
      unpublishedLibraryVersion: _unpublishedVersion,
      pausedByUser: _settings.downloadPaused,
      stagedDataFound: stagedDataFound,
      installedDataUsable: installedDataUsable,
      catalogRevision: _catalog?.current?.revision,
    );

    if (!_isPlatformSupported()) {
      return of(
        SemanticAvailabilityPhase.hidden,
        hiddenReason: SemanticHiddenReason.unsupportedPlatform,
      );
    }
    final status = await _safeStatus();
    // a keyed set is served by the engine even where the other backend is
    // not in the build
    if (status.state == SemanticBackendState.notInBuild &&
        _vectorsUpdate == null &&
        !await _engineManaged((await _basePaths()).vectorsDirectory)) {
      return of(
        SemanticAvailabilityPhase.hidden,
        hiddenReason: SemanticHiddenReason.engineNotInBuild,
      );
    }
    if (!consentGranted) return of(SemanticAvailabilityPhase.consentRequired);
    final jobPhase = _jobPhase;
    installedDataUsable =
        jobPhase != SemanticAvailabilityPhase.installing &&
        !_repairModel &&
        await _isInstalled();
    if (jobPhase != null) return of(jobPhase);
    final failure = _lastFailure;
    if (failure != null) {
      return of(SemanticAvailabilityPhase.failed, failure: failure);
    }
    if (installedDataUsable) {
      return of(
        SemanticAvailabilityPhase.ready,
        stagedDataFound: await _hasStagedUpdate(),
      );
    }
    if (_unpublishedVersion != null) {
      return of(SemanticAvailabilityPhase.vectorsNotPublished);
    }
    return of(
      SemanticAvailabilityPhase.needsDownload,
      stagedDataFound: _vectorsUpdate == null
          ? await _staged.hasData()
          : await _preparedMirror(verify: false) != null,
    );
  }

  /// The vectors folder holds a set in the engine's keyed format: the
  /// engine opens and maintains it, the OXV download path stays out
  /// ([RoutingSemanticBackend.isKeyed], the one decision).
  Future<bool> _engineManaged(String dir) async {
    final backend = _backend;
    return backend is RoutingSemanticBackend && await backend.isKeyed(dir);
  }

  Future<bool> _isInstalled() async {
    try {
      final base = await _basePaths();
      if (await _engineManaged(base.vectorsDirectory)) {
        final vectors = _vectors = await _backend.vectorsInfo(
          base.vectorsDirectory,
        );
        return vectors.present && !_needsRepair;
      }
      final vectors = _vectors = await _backend.vectorsInfo(
        base.vectorsDirectory,
      );
      final paths = await _paths();
      if (!await File(paths.modelFile(quantization)).exists() ||
          !await File(paths.tokenizerFile).exists()) {
        return false;
      }
      return !_needsRepair && await _hasCurrentModel(vectors);
    } on SemanticFailure catch (failure) {
      if (failure.kind != SemanticFailureKind.artifactCorrupt) rethrow;
      _needsRepair = true;
      _lastFailure = failure;
      return false;
    }
  }

  void _emit(SemanticAvailability next) {
    if (next == _availability) return;
    _availability = next;
    _changes.add(next);
    if (identical(this, SemanticSearchRepository._instance)) {
      SemanticSearchRepository._sharedChanges.add(next);
    }
  }

  bool _isConsentGranted() {
    try {
      return _consent.consent == SearchFeedbackConsent.granted;
    } catch (error, stackTrace) {
      SemanticSearchRepository._log('consent', error, stackTrace);
      return false;
    }
  }

  void _listenToConsent() {
    if (_consentSubscription != null) return;
    try {
      _consentSubscription = _consent.changes.listen((consent) async {
        if (consent != SearchFeedbackConsent.granted) {
          _jobCancel.cancel();
          _compactCancel.cancel();
          _cancelAllSearches();
          await _closeSession();
        }
        await refresh();
      });
    } catch (error, stackTrace) {
      SemanticSearchRepository._log('consent', error, stackTrace);
    }
  }
}
