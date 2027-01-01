part of 'library_update_bloc.dart';

extension _LibraryUpdateApply on LibraryUpdateBloc {
  Future<void> _runDelta(
    LibraryUpdatePlan plan,
    Emitter<LibraryUpdateState> emit,
    int opId,
  ) async {
    _deltaWriteStarted = false;
    _activePlan = plan;
    // השלמה אחרי הורדה מלאה ממשיכה את מה שכבר הוחל; בריצה רגילה הוא ריק.
    final carried = state;
    try {
      final deltaResult = await _source.library.applyDeltaPlan(
        plan,
        isCancelled: () => _isStale(opId),
        onProgress: (progress) {
          if (progress.phase == LibraryUpdatePhase.applying) {
            _deltaWriteStarted = true;
          }
          _reportProgress(progress, opId);
        },
      );
      // הגענו לכאן ⇒ ה-apply וה-ריענון הצליחו וה-DB עודכן. אם בוטל/הוחלף
      // בינתיים — לא נדרוס את ה-state של הריצה החדשה (ה-DB כבר רוענן ממילא).
      if (_isStale(opId)) return;
      // נקודת אל-חזור: ביטול במהלך הקבצים הנלווים יפלוט את זה מ-_onCancel.
      _pendingCompleted = state.copyWith(
        status: LibraryUpdateStatus.completed,
        message: 'הספרייה עודכנה לגרסה ${plan.targetVersion}',
        hasUpdate: true,
        changedBookIds: {
          ...carried.changedBookIds,
          ...deltaResult.changedBookIds,
        },
        requiresFullIndexRefresh:
            carried.requiresFullIndexRefresh ||
            deltaResult.requiresFullIndexRefresh,
        appliedReleaseTags: [
          ...carried.appliedReleaseTags,
          ...LibraryUpdateBloc.releaseTagsOf(plan.deltaSteps),
        ],
      );
      await _runCompanionAssets(
        emit,
        opId,
        libraryTag: LibraryUpdateBloc.libraryTagOf(plan),
      );
      final completed = _pendingCompleted;
      _pendingCompleted = null;
      if (_isStale(opId) || completed == null) return;
      emit(completed);
    } on PatchDownloadCancelled {
      // ביטול לפני apply — לא שגיאה; _onCancel כבר העביר ל-idle.
    } catch (e, st) {
      if (_isStale(opId)) return;
      final drift = e is LibraryDeltaContentDriftException ? e : null;
      // סטייה אחרי commit כבר נרשמה ל-errors.txt על ידי הריפוזיטורי.
      if (drift == null) _logUpdateError('applyDeltaPlan', e, st);
      final partial = switch (e) {
        PartiallyAppliedLibraryDeltaException(:final appliedResult) =>
          appliedResult,
        LibraryDeltaContentDriftException(:final appliedResult) =>
          appliedResult,
        _ => null,
      };
      final applyError = e is PartiallyAppliedLibraryDeltaException
          ? e.cause
          : e;
      final hasUpdate =
          carried.hasUpdate || (partial?.hasDatabaseChanges ?? false);
      final changedBookIds = {
        ...carried.changedBookIds,
        ...?partial?.changedBookIds,
      };
      final requiresFullIndexRefresh =
          carried.requiresFullIndexRefresh ||
          drift != null ||
          (partial?.requiresFullIndexRefresh ?? false);
      final appliedTags = [
        ...carried.appliedReleaseTags,
        ...LibraryUpdateBloc.releaseTagsOf(
          plan.deltaSteps.take(partial?.appliedSteps ?? 0),
        ),
      ];
      // כל כשל apply (וגם סטייה שהתגלתה אחרי commit) מנותב להורדה מלאה — אחרת
      // כשל שאינו אי-התאמת תוכן משאיר את המשתמש בלולאת שגיאה עד עדכון אפליקציה.
      final diskFull = LibraryUpdateBloc._isDiskFull(applyError);
      // נעילה זמנית אינה סטיית תוכן: הורדה מלאה לא תעזור ועלולה להיכשל מאותה סיבה.
      final dbBusy = LibraryUpdateBloc._isDatabaseBusy(applyError);
      final mismatchReason = drift != null
          ? LibraryMessages.libraryContentDriftAfterUpdate
          : !diskFull && !dbBusy && applyError is PatchApplyException
          ? _applyMismatchReason(applyError)
          : null;
      if (mismatchReason != null) {
        final fallback = LibraryUpdateBloc._fullFallbackOf(
          plan,
          reason: mismatchReason,
        );
        if (fallback != null) {
          final size = _formatSize(fallback.totalDownloadSize);
          emit(
            LibraryUpdateState(
              status: LibraryUpdateStatus.needsFullConfirmation,
              message:
                  e is PartiallyAppliedLibraryDeltaException &&
                      e.appliedStepsUnverified
                  ? LibraryMessages.fullLibraryDownloadRequiredUnverified(
                      mismatchReason,
                      size,
                    )
                  : LibraryMessages.fullLibraryDownloadRequired(
                      mismatchReason,
                      size,
                    ),
              plan: fallback,
              hasUpdate: hasUpdate,
              changedBookIds: changedBookIds,
              requiresFullIndexRefresh: requiresFullIndexRefresh,
              appliedReleaseTags: appliedTags,
              appliedUnverified:
                  e is PartiallyAppliedLibraryDeltaException &&
                  e.appliedStepsUnverified,
            ),
          );
          return;
        }
      }
      final refreshFailed =
          e is PartiallyAppliedLibraryDeltaException &&
          identical(e.cause, e.refreshError);
      final canResume =
          !refreshFailed && await _canResumeAfter(applyError, plan);
      if (isClosed || _isStale(opId)) return;
      emit(
        LibraryUpdateState(
          status: LibraryUpdateStatus.error,
          // חוסר מקום אינו מציע הורדה מלאה — היא דורשת עוד יותר מקום.
          message: refreshFailed
              ? LibraryMessages.updateSavedRefreshFailed
              : canResume
              ? LibraryMessages.downloadPausedResumable
              : applyError is LibraryUpdateFat32SpaceException
              ? LibraryMessages.deltaApplyFailed
              : diskFull
              ? LibraryMessages.updateDiskSpaceError
              : dbBusy
              ? LibraryMessages.updateDatabaseBusy
              : 'שגיאה בהחלת העדכון',
          hasUpdate: hasUpdate,
          changedBookIds: changedBookIds,
          requiresFullIndexRefresh: requiresFullIndexRefresh,
          appliedReleaseTags: appliedTags,
          // רענון שנכשל בנעילה אחרי החלה מוצלחת: אין patch שנשמר, והעדכון הוחל.
          errorMessage: refreshFailed && dbBusy
              ? LibraryMessages.refreshDatabaseBusyDetail
              : _errorDetail(applyError),
          canResumeDownload: canResume,
        ),
      );
    } finally {
      // ריצה שנדחקה מסתיימת אחרי שהחדשה כבר אולי כותבת — הדגל שייך לחדשה.
      if (!_isStale(opId)) _deltaWriteStarted = false;
    }
  }

  String _applyMismatchReason(PatchApplyException error) {
    if (!error.isContentMismatch) return LibraryMessages.deltaApplyFailed;
    return error.hashMismatchStage == PatchHashMismatchStage.toContentHash
        ? LibraryMessages.deltaResultMismatch
        : LibraryMessages.localLibraryContentMismatch;
  }

  Future<void> _onConfirmFull(
    ConfirmFullDownload event,
    Emitter<LibraryUpdateState> emit,
  ) async {
    if (state.isBusy) return; // הורדה כבר רצה — מתעלמים מאישור כפול.
    // בבחירת מסלול, ה-plan שב-state הוא תוכנית הדלתא — ההורדה המלאה היא
    // ה-fallback שלה. חייב להיכנס ל-state, אחרת אין reconcile של האינדקס.
    final plan = state.status == LibraryUpdateStatus.needsRouteChoice
        ? switch (state.plan) {
            final delta? => LibraryUpdateBloc._fullFallbackOf(
              delta,
              reason: delta.heavyDeltaReason,
            ),
            null => null,
          }
        : state.plan;
    if (plan == null || plan.kind != LibraryUpdatePlanKind.fullDownload) {
      emit(const LibraryUpdateState());
      return;
    }
    final opId = ++_operationId;
    _heavyDeltaNotice = false;
    _fullDownloadDbReplaced = false;
    _activePlan = plan;
    _userInitiated = true;
    _resetProgressThrottle();
    emit(
      state.copyWith(
        status: LibraryUpdateStatus.downloading,
        message: 'מוריד ספרייה מלאה',
        plan: plan,
      ),
    );
    try {
      await _source.library.applyFullDownload(
        plan,
        isCancelled: () => _isStale(opId),
        onDbReplaced: () => _fullDownloadDbReplaced = true,
        onProgress: (progress) => _reportProgress(progress, opId),
      );
      if (_isStale(opId)) return;
      final followUp = plan.followUpDelta;
      if (followUp != null) {
        // מסד מלא ישן מהמראה: המסד כבר הוחלף בשלמותו, וה-patches שאחריו
        // מתווספים לאותה ריצה. מכאן ביטול שוב אפשרי עד הכתיבה הבאה.
        _fullDownloadDbReplaced = false;
        emit(
          state.copyWith(
            status: LibraryUpdateStatus.downloading,
            message: LibraryMessages.libraryUpdateDownloading,
            hasUpdate: true,
            requiresFullIndexRefresh: true,
            appliedReleaseTags: _withFullDbTag(plan),
            appliedUnverified: false,
          ),
        );
        await _runDelta(followUp, emit, opId);
        return;
      }
      _pendingCompleted = state.copyWith(
        status: LibraryUpdateStatus.completed,
        message: 'הספרייה הותקנה מחדש לגרסה ${plan.targetVersion}',
        hasUpdate: true,
        appliedReleaseTags: _withFullDbTag(plan),
        appliedUnverified: false,
      );
      await _runCompanionAssets(
        emit,
        opId,
        libraryTag: LibraryUpdateBloc.libraryTagOf(plan),
      );
      final completed = _pendingCompleted;
      _pendingCompleted = null;
      if (_isStale(opId) || completed == null) return;
      emit(completed);
    } on PatchDownloadCancelled {
      // ביטול — _onCancel כבר העביר ל-idle.
    } catch (e, st) {
      if (_isStale(opId)) return;
      _logUpdateError('applyFullDownload', e, st);
      final dbReplaced = _fullDownloadDbReplaced;
      final canResume = !dbReplaced && await _canResumeAfter(e, plan);
      if (isClosed || _isStale(opId)) return;
      emit(
        LibraryUpdateState(
          status: LibraryUpdateStatus.error,
          message: dbReplaced && e is LibraryDbNotReleased
              ? LibraryMessages.updateSavedRefreshFailed
              : canResume
              ? LibraryMessages.downloadPausedResumable
              : LibraryUpdateBloc._isDiskFull(e)
              ? LibraryMessages.updateDiskSpaceError
              : 'שגיאה בהורדה המלאה',
          // fallback אחרי דלתא חלקית: ההורדה המלאה נכשלה, אבל הצעדים שכבר
          // נכתבו ל-DB עדיין דורשים ריענון ספרייה ואינדקס.
          hasUpdate: dbReplaced || state.hasUpdate,
          changedBookIds: state.changedBookIds,
          // אחרי החלפת DB מלאה אין רשימת מזהים אמינה; נדרש reconcile מלא.
          requiresFullIndexRefresh:
              dbReplaced || state.requiresFullIndexRefresh,
          plan: dbReplaced ? plan : null,
          appliedReleaseTags: dbReplaced
              ? _withFullDbTag(plan)
              : state.appliedReleaseTags,
          errorMessage: _errorDetail(e),
          canResumeDownload: canResume,
        ),
      );
    } finally {
      if (!_isStale(opId)) _fullDownloadDbReplaced = false;
    }
  }

  Future<void> _onConfirmHeavyDelta(
    ConfirmHeavyDelta event,
    Emitter<LibraryUpdateState> emit,
  ) async {
    if (state.isBusy) return;
    final plan = state.plan;
    if (plan == null || plan.kind != LibraryUpdatePlanKind.delta) {
      emit(const LibraryUpdateState());
      return;
    }
    final opId = ++_operationId;
    _heavyDeltaNotice = plan.isHeavyDelta;
    _userInitiated = true;
    _resetProgressThrottle();
    emit(
      state.copyWith(
        status: LibraryUpdateStatus.downloading,
        message: 'מוריד עדכון ספרייה',
      ),
    );
    await _runDelta(plan, emit, opId);
  }
}
