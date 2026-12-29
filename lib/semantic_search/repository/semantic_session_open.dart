part of 'semantic_search_repository.dart';

extension SemanticSessionOpen on SemanticSearchRepository {
  // ── פתיחה ───────────────────────────────────────────────────────────────

  Future<void> _open() async {
    final epoch = _lifecycleEpoch;
    if (_moveInProgress) {
      throw const SemanticFailure(SemanticFailureKind.libraryMoving);
    }
    final availability = await refresh();
    if (!availability.consentGranted) {
      throw const SemanticFailure(SemanticFailureKind.consentRequired);
    }
    if (!availability.isUsable) {
      throw SemanticFailure(
        availability.failure?.kind ?? SemanticFailureKind.notReady,
      );
    }
    final quantization = this.quantization;
    // פתיחה מחדש של האינדקס יוצרת מנוע חדש בלי session; בלי הבדיקה כל
    // חיפוש נופל למילולי עד הפעלה מחדש של התוכנה.
    if (_openQuantization == quantization &&
        !_reopenSet &&
        !{
          SemanticBackendState.notConfigured,
          SemanticBackendState.notInBuild,
        }.contains((await _safeStatus()).state)) {
      if (epoch != _lifecycleEpoch || !_isConsentGranted() || _moveInProgress) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      return;
    }
    await _closeSession(waitForOpening: false, invalidateOpening: false);
    _reopenSet = false;
    final paths = await _paths();
    final keyed = await _engineManaged(paths.vectorsDirectory);
    final identity = keyed
        ? null
        : await _loadIdentity(await _installedFamily(_vectors));
    if (epoch != _lifecycleEpoch || !_isConsentGranted() || _moveInProgress) {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    try {
      await _backend.open(
        SemanticOpenRequest(
          vectorsDir: paths.vectorsDirectory,
          // a keyed set carries its own model
          modelPath: keyed ? '' : paths.modelFile(quantization),
          modelIdentityJson: identity?.rawJson ?? '',
          onnxRuntimePath: _onnxRuntimePath(),
        ),
      );
    } on SemanticFailure catch (failure) {
      // סט פגום, או של מתכון שהמנוע כבר לא קורא, מוחלף בהורדת ה-base מחדש.
      if (failure.kind == SemanticFailureKind.artifactCorrupt ||
          failure.kind == SemanticFailureKind.artifactIncompatible) {
        _needsRepair = true;
      }
      if ({
        SemanticFailureKind.modelInvalid,
        SemanticFailureKind.modelIdentityMismatch,
        SemanticFailureKind.tokenizerMissing,
        if (keyed) SemanticFailureKind.modelMissing,
      }.contains(failure.kind)) {
        _repairModel = true;
      }
      failureLog.record('open', failure, details: _failureDetails);
      if (epoch == _lifecycleEpoch) {
        _lastFailure = failure;
        await refresh();
      }
      rethrow;
    }
    if (epoch != _lifecycleEpoch || !_isConsentGranted() || _moveInProgress) {
      await _backend.disable();
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    _openQuantization = quantization;
    _retiredGeneration = null;
    if (keyed) unawaited(_removeSegmentSetLeftovers());
    final warmUp = _warmingUp = _warmUp();
    unawaited(
      warmUp.whenComplete(() async {
        // ההתקנה יכולה להיכשל לפני שמסלול העדכון מפעיל תחזוקה.
        if (_jobPhase == SemanticAvailabilityPhase.installing) {
          await _job;
          await _compaction;
        }
        if (_warmingUp != warmUp) return;
        _warmingUp = null;
        _compactIfNeeded();
      }),
    );
  }

  Future<void> _warmUp() async {
    final handle = SemanticCancelHandle();
    _activeSearches.add(handle);
    try {
      await _backend.search(
        const SemanticSearchRequest(
          query: kSemanticWarmUpQuery,
          lexicalCount: false,
          facets: [kSemanticWarmUpFacet],
          limit: 1,
          retrievalMode: SemanticRetrievalMode.semanticOnly,
        ),
        cancel: handle,
      );
    } catch (error, stackTrace) {
      SemanticSearchRepository._log('warmUp', error, stackTrace);
    } finally {
      _activeSearches.remove(handle);
    }
  }

  Future<void> _closeSession({
    bool waitForOpening = true,
    bool invalidateOpening = true,
  }) async {
    // הסגירה שבתוך פתיחה אינה משנה את הסט; סגירה מבחוץ (מחיקה, העברה) כן.
    if (invalidateOpening) {
      _lifecycleEpoch++;
      for (final call in List.of(_backgroundCalls)) {
        call.cancel();
      }
      _invalidateCoveredBooks();
    }
    final wasOpen = _openQuantization != null;
    _openQuantization = null;
    _warmingUp = null;
    _cancelRetirementRetry();
    if (waitForOpening) {
      try {
        await _opening;
      } catch (_) {
        /* הפותח כבר קיבל את הכשל. */
      }
    }
    if (!wasOpen && _disablingSession == null) return;
    try {
      await (_disablingSession ??= _backend.disable().whenComplete(
        () => _disablingSession = null,
      ));
    } catch (error, stackTrace) {
      SemanticSearchRepository._log('disable', error, stackTrace);
    }
  }
}
