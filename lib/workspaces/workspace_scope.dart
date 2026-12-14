import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';

/// מזהה שולחן העבודה הפעיל, או null כשאין WorkspaceBloc בעץ (בדיקות, פתיחה
/// עצמאית של מסך צורת הדף).
String? activeWorkspaceIdOf(BuildContext context) {
  try {
    return context.read<WorkspaceBloc>().state.activeWorkspaceId;
  } catch (_) {
    return null;
  }
}

/// מה שולחן העבודה מציג: פריט גלוי אם הוא של השולחן הפעיל, משותף (בלי שולחן)
/// או יתום (שולחנו נמחק). בלי שולחן פעיל הכול גלוי.
class WorkspaceScope {
  final String? activeId;
  final Set<String> existingIds;

  const WorkspaceScope({this.activeId, this.existingIds = const {}});

  static const all = WorkspaceScope();

  /// קורא את מצב ה-WorkspaceBloc; [listen] נרשם לעדכונים (רק בתוך build).
  static WorkspaceScope of(BuildContext context, {bool listen = false}) {
    try {
      final state = listen
          ? context.watch<WorkspaceBloc>().state
          : context.read<WorkspaceBloc>().state;
      return WorkspaceScope(
        activeId: state.activeWorkspaceId,
        existingIds: {for (final w in state.workspaces) w.id},
      );
    } catch (_) {
      return all;
    }
  }

  bool isVisible(String? itemWorkspaceId) {
    if (activeId == null) return true;
    if (itemWorkspaceId == null || itemWorkspaceId.isEmpty) return true;
    return itemWorkspaceId == activeId ||
        !existingIds.contains(itemWorkspaceId);
  }

  /// מחיקה גורפת נוגעת רק בפריט של השולחן הפעיל או במשותף, לעולם לא ביתום:
  /// רשימת השולחנות בחלון זה עלולה לפגר אחרי חלון אחר.
  bool ownsOrShares(String? itemWorkspaceId) =>
      activeId == null ||
      isShared(itemWorkspaceId) ||
      itemWorkspaceId == activeId;

  /// פריט משותף: לא משויך לשום שולחן.
  static bool isShared(String? itemWorkspaceId) =>
      itemWorkspaceId == null || itemWorkspaceId.isEmpty;
}
