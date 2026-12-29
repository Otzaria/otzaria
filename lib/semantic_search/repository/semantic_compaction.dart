part of 'semantic_search_repository.dart';

extension SemanticCompaction on SemanticSearchRepository {
  /// מאחד ברקע סט שהמנוע מבקש לאחד (אחרי deltas), ומפנה את הגיבוי של דור
  /// שהסשן הפתוח משרת; לעולם לא בעליית התוכנה.
  void _compactIfNeeded() {
    if ((_vectors?.needsCompaction != true && !_shouldRetirePrevious) ||
        _compaction != null ||
        _moveInProgress ||
        _removingData) {
      return;
    }
    final cancel = _compactCancel = SemanticCancelHandle();
    _compaction = _compact(cancel).whenComplete(() => _compaction = null);
  }

  Future<void> _compact(SemanticCancelHandle cancel) async {
    var retiring = false;
    try {
      final dir = (await _paths()).vectorsDirectory;
      // גרסת המסד אינה מוכיחה שהאינדקס מלא ועדכני; בלי גרסת אינדקס מאומתת
      // מאחדים בלי לנפות רשומות מול האינדקס, שעשוי להיות חלקי.
      if (_vectors?.needsCompaction == true) {
        await _backend.compactVectors(dir, cancel: cancel);
        _invalidateCoveredBooks();
        if (!cancel.isCancelled) _vectors = await _backend.vectorsInfo(dir);
      }
      if (!_shouldRetirePrevious || cancel.isCancelled) return;
      _cancelRetirementRetry();
      retiring = true;
      _retiredGeneration = _vectors!.generation;
      // המנוע מפנה רק אם הסשן שלו משרת את הדור החי השלם, תחת נעילת הסט.
      final retired = await _backend.retirePreviousGeneration(
        dir,
        cancel: cancel,
      );
      retiring = false;
      if (retired && !cancel.isCancelled) {
        _vectors = await _backend.vectorsInfo(dir);
      }
    } on SemanticFailure catch (failure) {
      if (retiring &&
          (failure.kind == SemanticFailureKind.vectorsBusy ||
              failure.kind == SemanticFailureKind.cancelled)) {
        _retiredGeneration = null;
      }
      if (failure.kind == SemanticFailureKind.vectorsBusy) {
        if (retiring) {
          if (!cancel.isCancelled && _shouldRetirePrevious) {
            _scheduleRetirementRetry();
          }
        } else {
          _scheduleBusyRetry();
        }
      } else if (failure.kind != SemanticFailureKind.cancelled) {
        SemanticSearchRepository._log('compact', failure, StackTrace.current);
      }
    } catch (error, stackTrace) {
      SemanticSearchRepository._log('compact', error, stackTrace);
    }
  }

  bool get _shouldRetirePrevious =>
      _openQuantization != null &&
      _warmingUp == null &&
      _vectors?.present == true &&
      _vectors?.generation != _retiredGeneration;

  void _scheduleRetirementRetry() {
    _retirementRetry ??= Timer(_busyRetryDelay, () {
      _retirementRetry = null;
      if (_shouldRetirePrevious &&
          _jobPhase != SemanticAvailabilityPhase.installing) {
        _compactIfNeeded();
      }
    });
  }

  void _cancelRetirementRetry() {
    _retirementRetry?.cancel();
    _retirementRetry = null;
  }

  /// מבטל איחוד שרץ וממתין לו: התקנה, מחיקה והעברה צריכות את הסט פנוי.
  Future<void> _stopCompaction() async {
    _cancelRetirementRetry();
    _compactCancel.cancel();
    await _compaction;
  }
}
