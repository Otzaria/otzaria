part of 'library_update_bloc.dart';

extension _LibraryUpdateCheck on LibraryUpdateBloc {
  Future<void> _check(
    Emitter<LibraryUpdateState> emit, {
    required bool automatic,
  }) async {
    final opId = ++_operationId;
    _heavyDeltaNotice = false;
    _userInitiated = !automatic;
    _resetProgressThrottle();
    emit(
      const LibraryUpdateState(
        status: LibraryUpdateStatus.checking,
        message: 'בודק עדכוני ספרייה',
      ),
    );

    try {
      final plan = await _source.library.checkForUpdate(
        allowPrerelease: allowPrerelease(),
      );
      // אם המשתמש ביטל/התחיל ריצה חדשה במהלך הבדיקה — לא להמשיך.
      if (_isStale(opId)) return;
      // החותמת מתזמנת את הבדיקה מהרשת בעלייה; בדיקה מהכונן אינה דוחה אותה.
      if (_source.fromNetwork) onCheckSucceeded?.call();
      switch (plan.kind) {
        case LibraryUpdatePlanKind.none:
          final assetsChanged =
              await _runCompanionAssets(emit, opId) || _unreportedAssetsChange;
          // ריצה שנעצרה מדווחת רק שינוי שמי שעצר אותה לא דיווח; state.isBusy
          // מגן מדריסת ריצה חדשה — השינוי נשמר לדיווח שלה.
          if (_isStale(opId) && (!_unreportedAssetsChange || state.isBusy)) {
            return;
          }
          // הקטלוג שהותקן משנה את תוכן הספרייה — hasUpdate מפעיל ריענון.
          emit(
            LibraryUpdateState(
              status: LibraryUpdateStatus.completed,
              message: _withCompanionsWarning(
                assetsChanged
                    ? LibraryMessages.libraryUpdated
                    : LibraryMessages.libraryUpToDate,
              ),
              hasUpdate: assetsChanged,
              sourceReleased: state.sourceReleased,
            ),
          );
        case LibraryUpdatePlanKind.delta:
          // דלתא כבדה (issue #1211): ההחלה עשויה להימשך שעה. כשיש הורדה מלאה
          // חלופית הבחירה היא של המשתמש; בלעדיה רק מזהירים וממשיכים.
          final full = LibraryUpdateBloc._fullFallbackOf(plan);
          if (plan.isHeavyDelta && full != null) {
            emit(
              LibraryUpdateState(
                status: LibraryUpdateStatus.needsRouteChoice,
                message: LibraryMessages.heavyDeltaRouteChoice(
                  reason: plan.heavyDeltaReason!,
                  deltaDownloadSize: _formatSize(plan.totalDownloadSize),
                  deltaApplySize: _formatSize(plan.deltaUncompressedBytes),
                  fullDownloadSize: _formatSize(full.totalDownloadSize),
                ),
                plan: plan,
              ),
            );
            return;
          }
          _heavyDeltaNotice = plan.isHeavyDelta;
          await _runDelta(plan, emit, opId);
        case LibraryUpdatePlanKind.fullDownload:
          emit(
            LibraryUpdateState(
              status: LibraryUpdateStatus.needsFullConfirmation,
              message:
                  'נדרשת הורדה מלאה (${_formatSize(plan.totalDownloadSize)})',
              plan: plan,
            ),
          );
        case LibraryUpdatePlanKind.blocked:
          emit(
            LibraryUpdateState(
              status: LibraryUpdateStatus.blocked,
              message: plan.reason ?? 'העדכון חסום',
              errorMessage: plan.reason,
              plan: plan,
            ),
          );
      }
    } catch (e, st) {
      // אם בוטל/הוחלף במהלך הבדיקה — לא לדרוס state של ריצה חדשה בשגיאה.
      if (_isStale(opId)) return;
      _logUpdateError('checkForUpdate', e, st);
      final failure = await _checkFailureState(
        LibraryMessages.updateCheckError,
        e,
      );
      if (isClosed || _isStale(opId)) return;
      emit(failure);
    }
  }

  /// בכשל בבדיקת הזמינות בלבד, רשת שאינה מגיעה לשרת העדכונים אינה שגיאה
  /// למשתמש: ברשת מסוננת הבדיקה תיכשל בכל עלייה ואין לו מה לתקן.
  Future<LibraryUpdateState> _checkFailureState(
    String message,
    Object error,
  ) async {
    // כשל בקריאת הכונן אינו רעש רשת: ההודעה נשארת עד שהמשתמש סוגר אותה.
    if (!_source.fromNetwork) {
      return LibraryUpdateState(
        status: LibraryUpdateStatus.error,
        message: LibraryMessages.mirrorUpdateCheckError,
        errorMessage: _errorDetail(error),
      );
    }
    if (await isSourceReachable()) {
      return LibraryUpdateState(
        status: LibraryUpdateStatus.error,
        message: message,
        errorMessage: _errorDetail(error),
        isCheckFailure: true,
      );
    }
    return LibraryUpdateState(
      status: LibraryUpdateStatus.disconnected,
      message: await hasInternet()
          ? LibraryMessages.updateSourceUnreachable
          : LibraryMessages.noInternetConnection,
    );
  }
}
