import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';

import 'library_mirror.dart';
import 'library_mirror_update_results_log.dart';

/// מוביל בקשת עדכון מהכונן מהקישור ועד התוצאה ביומן: פתיחת המראה, אישור
/// המשתמש, המתנה לספרייה, הפעלת העדכון ומעקב אחריו.
class LibraryMirrorUpdateCoordinator {
  LibraryMirrorUpdateCoordinator({
    required this.bloc,
    required this.confirm,
    required this.whenLibraryReady,
    required this.showError,
    LibraryMirrorUpdateResultsLog? resultsLog,
    Future<LibraryMirror> Function(String path)? openMirror,
  }) : _log = resultsLog ?? LibraryMirrorUpdateResultsLog.instance,
       _openMirror = openMirror ?? LibraryMirror.open;

  final LibraryUpdateBloc bloc;

  /// מציג למשתמש את הבקשה; `true` כשאישר.
  final Future<bool> Function(String mirrorPath) confirm;

  /// מסתיים כשהספרייה נטענה; `true` כשיש ספרייה מותקנת לעדכן.
  final Future<bool> Function() whenLibraryReady;

  final void Function(String message) showError;

  final LibraryMirrorUpdateResultsLog _log;
  final Future<LibraryMirror> Function(String path) _openMirror;

  /// `true` כשהעדכון התחיל.
  Future<bool> handle(UpdateLibraryFromMirrorAction action) async {
    try {
      return await _handle(action);
    } catch (error, stackTrace) {
      // המבקש ממתין לשורה סופית; כשל לא צפוי לא ישאיר אותו ממתין לעולם.
      debugPrint('Mirror library update failed: $error\n$stackTrace');
      await _log
          .append(
            requestId: action.requestId,
            outcome: LibraryMirrorUpdateOutcome.failed,
            message: LibraryMessages.mirrorUpdateCheckError,
          )
          .catchError((Object _) {});
      return false;
    }
  }

  Future<bool> _handle(UpdateLibraryFromMirrorAction action) async {
    final requestId = action.requestId;
    Future<void> fail(LibraryMirrorUpdateOutcome outcome, String message) {
      showError(message);
      return _log.append(
        requestId: requestId,
        outcome: outcome,
        message: message,
      );
    }

    if (!await confirm(action.mirrorPath)) {
      await _log.append(
        requestId: requestId,
        outcome: LibraryMirrorUpdateOutcome.declined,
      );
      return false;
    }
    final LibraryMirror mirror;
    try {
      mirror = await _openMirror(action.mirrorPath);
    } on LibraryMirrorException catch (e) {
      showError(e.message);
      await _log.append(
        requestId: requestId,
        outcome: LibraryMirrorUpdateOutcome.failed,
        message: LibraryMessages.mirrorUpdateCheckError,
      );
      return false;
    }
    if (!await whenLibraryReady()) {
      await fail(
        LibraryMirrorUpdateOutcome.failed,
        LibraryMessages.mirrorUpdateNeedsLibrary,
      );
      return false;
    }

    final follower = _RunFollower(requestId, _log);
    final subscription = bloc.stream.listen(follower.onState);
    follower.onFinished = subscription.cancel;
    final started = Completer<bool>();
    // ה-BLoC משלים את started לפני ה-emit הראשון של הריצה, והמאזין הזה רשום
    // לפני מסירת ה-state: מה שנמסר עד אז שייך לריצה אחרת.
    started.future.then((ok) {
      if (ok) follower.start();
    });
    bloc.add(
      StartLibraryMirrorUpdate(
        mirror,
        started: started,
        observeSourceReads: (read) => follower.pendingSourceReads = read,
      ),
    );
    if (!await started.future) {
      await subscription.cancel();
      await fail(
        LibraryMirrorUpdateOutcome.busy,
        LibraryMessages.mirrorUpdateBusy,
      );
      return false;
    }
    return true;
  }
}

/// מתרגם את מצבי ה-BLoC של הריצה לשורות ביומן, עד תוצאה סופית.
class _RunFollower {
  _RunFollower(this.requestId, this._log);

  final String? requestId;
  final LibraryMirrorUpdateResultsLog _log;

  bool _active = false;
  bool _waitingForUser = false;
  bool _finished = false;
  bool _sourceReleasedLogged = false;
  Future<void> Function()? onFinished;
  Future<void>? Function()? pendingSourceReads;

  void start() {
    _active = true;
    _append(LibraryMirrorUpdateOutcome.started);
  }

  void onState(LibraryUpdateState state) {
    if (!_active || _finished) return;
    // נכתב פעם אחת; waiting_for_user אחריו פירושו שהכונן נדרש שוב.
    late final pendingReads = pendingSourceReads?.call();
    if (state.sourceReleased &&
        !_sourceReleasedLogged &&
        pendingReads == null) {
      _sourceReleasedLogged = true;
      _append(LibraryMirrorUpdateOutcome.sourceReleased);
    }
    final outcome = switch (state.status) {
      // ריצה תמיד נפתחת ב-checking; אחרי המתנה למשתמש זו ריצה אחרת.
      LibraryUpdateStatus.checking when _waitingForUser =>
        LibraryMirrorUpdateOutcome.superseded,
      LibraryUpdateStatus.checking ||
      LibraryUpdateStatus.downloading ||
      LibraryUpdateStatus.applying ||
      LibraryUpdateStatus.refreshing => null,
      LibraryUpdateStatus.needsFullConfirmation ||
      LibraryUpdateStatus.needsRouteChoice =>
        _waitingForUser ? null : LibraryMirrorUpdateOutcome.waitingForUser,
      LibraryUpdateStatus.completed when state.hasUpdate =>
        state.appliedUnverified
            ? LibraryMirrorUpdateOutcome.completedUnverified
            : LibraryMirrorUpdateOutcome.completed,
      // סיום בלי שינוי אחרי המתנה פירושו שהמשתמש סירב להורדה.
      LibraryUpdateStatus.completed =>
        _waitingForUser
            ? LibraryMirrorUpdateOutcome.declined
            : LibraryMirrorUpdateOutcome.upToDate,
      LibraryUpdateStatus.blocked => LibraryMirrorUpdateOutcome.blocked,
      LibraryUpdateStatus.error ||
      LibraryUpdateStatus.disconnected => LibraryMirrorUpdateOutcome.failed,
      LibraryUpdateStatus.idle => LibraryMirrorUpdateOutcome.cancelled,
    };
    _waitingForUser =
        state.status == LibraryUpdateStatus.needsFullConfirmation ||
        state.status == LibraryUpdateStatus.needsRouteChoice;
    if (outcome == null) return;
    if (outcome.isFinal) {
      _finished = true;
      unawaited(onFinished?.call());
    }
    // errorMessage עלול לשאת טקסט חריגה או נתיב מקומי; ה-message עברי וקבוע.
    final message = outcome == LibraryMirrorUpdateOutcome.completedUnverified
        ? LibraryMessages.mirrorUpdateCompletedUnverified
        : state.message;
    if (outcome.isFinal && pendingReads != null) {
      // גם שורת סיום מתירה למשגר לשחרר את הכונן.
      unawaited(pendingReads.then((_) => _append(outcome, message: message)));
    } else {
      _append(outcome, message: message);
    }
  }

  // היומן מגיע לקורא חיצוני; כשל כתיבה אינו עוצר את העדכון עצמו.
  void _append(LibraryMirrorUpdateOutcome outcome, {String? message}) =>
      unawaited(
        _log
            .append(requestId: requestId, outcome: outcome, message: message)
            .catchError((Object _) {}),
      );
}
