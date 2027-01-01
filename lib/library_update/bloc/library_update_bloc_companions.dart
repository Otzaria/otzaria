part of 'library_update_bloc.dart';

extension _LibraryUpdateCompanions on LibraryUpdateBloc {
  /// מוודא שהקבצים הנלווים (קטלוג, מילון, ביוגרפיות) מעודכנים; best-effort.
  /// בריצה מהכונן הוא גם משחרר אותו בסיומם ([_releasesSourceAfterCompanions]).
  Future<bool> _runCompanionAssets(
    Emitter<LibraryUpdateState> emit,
    int opId, {
    String? libraryTag,
  }) => NativeIncidentContext.track(IncidentActivity.libraryUpdate, () async {
    _companionsUnreadable = false;
    _companionsSkipped = false;
    _companionFailures.clear();
    _companionUpdates.clear();
    final service = _source.companions;
    if (service == null) return false;
    final run = _companionRuns.begin();
    var changed = false;
    try {
      // ריצה שהוחלפה כותבת לאותם קבצים עד שהיא מזהה את הביטול.
      final previousStopped = await run.previousStopped();
      if (_isStale(opId)) return false;
      if (!previousStopped) {
        _companionsSkipped = true;
        return false;
      }
      return changed = await _verifyCompanions(service, emit, opId, libraryTag);
    } catch (e, st) {
      _logUpdateError('companionAssets', e, st);
      return false;
    } finally {
      // שינוי שהותקן בריצה שנעצרה עובר למי שעצר אותה או לריצה הבאה.
      if (changed && _isStale(opId)) _unreportedAssetsChange = true;
      await _releaseSourceAfterCompanions(emit, opId);
      _warnPendingAboutCompanions();
      run.finish();
    }
  });

  Future<bool> _verifyCompanions(
    CompanionAssetsService service,
    Emitter<LibraryUpdateState> emit,
    int opId,
    String? libraryTag,
  ) => service.verifyAndUpdate(
    libraryReleaseTag: libraryTag,
    isCancelled: () => _isStale(opId),
    onSourceUnreadable: () {
      if (!_isStale(opId)) _companionsUnreadable = true;
    },
    onItemFailed: (message) {
      if (!_isStale(opId)) _companionFailures.add(message);
    },
    onItemUpdated: (message) {
      if (!_isStale(opId)) _companionUpdates.add(message);
    },
    onStatus: (message, phase) {
      if (_isStale(opId)) return;
      emit(
        state.copyWith(
          status: LibraryUpdateBloc._statusOfPhase(phase),
          message: message,
        ),
      );
    },
    onDownloadProgress: (received, total) {
      if (_isStale(opId)) return;
      // ההתקדמות מגיעה על כל chunk — מוויסתת באותו מנגנון.
      if (!_throttleAllows(structural: total != null && received == total)) {
        return;
      }
      emit(
        state.copyWith(
          status: LibraryUpdateStatus.downloading,
          bytesDownloaded: received,
          // total לא ידוע ⇒ 0, כדי לא לרשת bytesTotal ישן מהורדת ה-DB.
          bytesTotal: total ?? 0,
        ),
      );
    },
  );

  /// ה-completed ששמור עד סוף הנלווים נושא גם את האזהרה על הנלווים.
  void _warnPendingAboutCompanions() {
    final pending = _pendingCompleted;
    if (pending == null ||
        !(_companionsUnreadable ||
            _companionsSkipped ||
            _companionFailures.isNotEmpty ||
            _companionUpdates.isNotEmpty)) {
      return;
    }
    _pendingCompleted = pending.copyWith(
      message: _withCompanionsWarning(pending.message),
    );
  }

  String _withCompanionsWarning(String message) =>
      [..._companionUpdates, ..._companionFailures].fold(
        _companionsUnreadable
            ? LibraryMessages.mirrorCompanionsUnreadable(message)
            : _companionsSkipped
            ? LibraryMessages.companionsSkippedNetworkBusy(message)
            : message,
        LibraryMessages.withCompanionFailure,
      );

  /// ההערות עוד נקראות מהכונן, לכן יורדות לפני השחרור, אלא אם הכונן נקטע.
  Future<void> _releaseSourceAfterCompanions(
    Emitter<LibraryUpdateState> emit,
    int opId,
  ) async {
    if (!_releasesSourceAfterCompanions || isClosed || _isStale(opId)) return;
    await _fetchChangesNotes(emit, opId);
    if (isClosed ||
        _isStale(opId) ||
        state.sourceReleased ||
        _source.pendingSourceReads?.call() != null) {
      return;
    }
    _pendingCompleted = _pendingCompleted?.copyWith(sourceReleased: true);
    emit(state.copyWith(sourceReleased: true));
  }

  Future<void> _fetchChangesNotes(
    Emitter<LibraryUpdateState> emit,
    int opId,
  ) async {
    final tags = (_pendingCompleted ?? state).appliedReleaseTags;
    final fetchNotes = _source.fetchChangesNotes;
    if (fetchNotes == null || tags.isEmpty || _companionsUnreadable) return;
    emit(state.copyWith(message: LibraryMessages.mirrorReadingChangesNotes));
    try {
      await fetchNotes(tags, isCancelled: () => _isStale(opId));
    } on CompanionSourceUnreadable {
      if (!_isStale(opId)) _companionsUnreadable = true;
    } catch (e, st) {
      _logUpdateError('changesNotes', e, st);
    }
  }
}
