import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/work_status/work_status_item.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// מזהה פריט חיווי העבודה של עדכון הספרייה.
const kLibraryUpdateWorkStatusId = 'library_update';

/// משך הצגת כשל בדיקת העדכונים לפני סגירה אוטומטית.
const kCheckFailureAutoDismiss = Duration(seconds: 8);

/// משך הצגת כרטיס העדכון לפני שהוא מצטמצם לגלולה בשורת הכותרת.
const kLibraryCardCollapseAfter = Duration(seconds: 6);

/// שם העבודה בגלולת שורת הכותרת.
const _kChipLabel = 'ספרייה';

/// תיאור מצב העדכון במשפט אחד.
String libraryUpdateStatusText(LibraryUpdateState state) =>
    switch (state.status) {
      LibraryUpdateStatus.completed =>
        state.hasUpdate ? 'העדכון הושלם' : 'הספרייה מעודכנת',
      LibraryUpdateStatus.error => 'שגיאה בעדכון - לחץ לנסות שוב',
      LibraryUpdateStatus.disconnected => '${state.message} - לחץ לנסות שוב',
      LibraryUpdateStatus.needsFullConfirmation => state.message,
      LibraryUpdateStatus.needsRouteChoice => state.message,
      LibraryUpdateStatus.blocked when !state.isUnsupportedByAppVersion =>
        state.message,
      _ when state.isBusy => state.message,
      _ => 'עדכון ספרייה',
    };

/// פריט חיווי העבודה לעדכון הספרייה, או `null` כשאין מה להציג.
///
/// [collapsible] — יש שורת כותרת להציג בה גלולה (דסקטופ). בלעדיו הכרטיס אינו
/// מצטמצם, ואין לאן לחזור אחרי סגירה.
///
/// [LibraryUpdateStatus.checking] שקט; עבודה ממשית ממופה למצבים הפעילים.
///
/// [LibraryUpdateStatus.disconnected] מחזיר `null` בכוונה: היעדר אינטרנט אינו
/// כשל לדווח עליו. מי שמבקש עדכון מההגדרות מקבל עליו הודעה שם.
WorkStatusItem? libraryUpdateWorkStatusItem(
  LibraryUpdateState state, {
  required VoidCallback onRetry,
  required VoidCallback onCancel,
  required VoidCallback onChooseDelta,
  required VoidCallback onChooseFullDownload,
  bool collapsible = false,
}) {
  final chipLabel = collapsible ? _kChipLabel : null;
  // שתי אפשרויות שקולות — אין המלצה: הבחירה תלויה במהירות הרשת של המשתמש.
  if (state.status == LibraryUpdateStatus.needsRouteChoice) {
    return WorkStatusItem(
      id: kLibraryUpdateWorkStatusId,
      title: 'עדכון ספרייה',
      message: state.message,
      detail: 'בחר כיצד לעדכן',
      kind: WorkStatusKind.awaitingInput,
      chipLabel: chipLabel,
      actions: [
        WorkStatusAction(
          label: 'עדכון דלתא',
          icon: FluentIcons.arrow_download_24_regular,
          onPressed: onChooseDelta,
        ),
        WorkStatusAction(
          label: 'הורדה מלאה',
          icon: OtzariaIcons.library_download_24_regular,
          onPressed: onChooseFullDownload,
        ),
      ],
    );
  }

  if (state.isBusy && state.status != LibraryUpdateStatus.checking) {
    return WorkStatusItem(
      id: kLibraryUpdateWorkStatusId,
      title: 'עדכון ספרייה',
      message: state.message,
      progress: _busyProgress(state),
      closeTooltip: state.status == LibraryUpdateStatus.downloading
          ? 'סגור את החלונית: ההורדה תמשיך לפעול'
          : 'סגור את החלונית: העדכון ימשיך לפעול',
      chipLabel: chipLabel,
      collapseAfter: collapsible ? kLibraryCardCollapseAfter : null,
      actions: [
        WorkStatusAction(
          label: 'ביטול העדכון',
          icon: FluentIcons.dismiss_circle_24_regular,
          onPressed: onCancel,
        ),
      ],
    );
  }

  if (state.status == LibraryUpdateStatus.error) {
    // כשל בבדיקה בלבד נסגר מעצמו: אפשר לבדוק שוב מההגדרות.
    // כשל בהורדה/החלה נשאר עד סגירה ידנית.
    return WorkStatusItem(
      id: kLibraryUpdateWorkStatusId,
      title: 'עדכון ספרייה',
      message: _messageWithErrorDetail(state),
      detail: state.canResumeDownload
          ? LibraryMessages.tapToResumeDownload
          : 'לחץ לניסיון חוזר',
      kind: WorkStatusKind.failed,
      chipLabel: chipLabel,
      onTap: onRetry,
      autoDismissAfter: state.isCheckFailure ? kCheckFailureAutoDismiss : null,
    );
  }

  return null;
}

/// מצרף את סיבת הכשל להודעה — בלעדיה המשתמש נותר עם "שגיאה" בלי לדעת מה
/// נכשל. נחתך כדי שהחיווי לא יתנפח על הודעות שגיאה ארוכות.
String _messageWithErrorDetail(LibraryUpdateState state) {
  final error = state.errorMessage?.trim();
  if (error == null || error.isEmpty || error == state.message) {
    return state.message;
  }
  const maxChars = 200;
  final trimmed = error.length <= maxChars
      ? error
      : '${error.substring(0, maxChars)}…';
  return '${state.message}\n$trimmed';
}

/// מד הבתים תקף רק בזמן ההורדה — בשלבים הבאים הוא שארית דבוקה על 100%.
/// ב-apply המדד הוא applyProgress (null = אין מדידה).
double? _busyProgress(LibraryUpdateState state) {
  switch (state.status) {
    case LibraryUpdateStatus.downloading:
      final total = state.bytesTotal ?? 0;
      return total > 0
          ? ((state.bytesDownloaded ?? 0) / total).clamp(0.0, 1.0)
          : null;
    case LibraryUpdateStatus.applying:
      return state.applyProgress;
    default:
      return null;
  }
}
