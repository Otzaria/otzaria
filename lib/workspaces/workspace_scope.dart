import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';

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
  final Map<String, String?> _idsByName;

  const WorkspaceScope({this.activeId, this.existingIds = const {}})
    : _idsByName = const {};

  WorkspaceScope.fromState(WorkspaceState state)
    : activeId = state.activeWorkspaceId,
      existingIds = {for (final w in state.workspaces) w.id},
      _idsByName = _uniqueIdsByName(state);

  static Map<String, String?> _uniqueIdsByName(WorkspaceState state) {
    final ids = <String, String?>{};
    for (final w in state.workspaces) {
      if (w.name.isEmpty) continue;
      ids.update(w.name, (_) => null, ifAbsent: () => w.id);
    }
    return ids;
  }

  static const all = WorkspaceScope();

  /// קורא את מצב ה-WorkspaceBloc; [listen] נרשם לעדכונים (רק בתוך build).
  static WorkspaceScope of(BuildContext context, {bool listen = false}) {
    try {
      final state = listen
          ? context.watch<WorkspaceBloc>().state
          : context.read<WorkspaceBloc>().state;
      return WorkspaceScope.fromState(state);
    } catch (_) {
      return all;
    }
  }

  /// עדכוני [WorkspaceScope] בלי תלות ב-build; null בלי WorkspaceBloc.
  static Stream<WorkspaceScope>? changes(BuildContext context) {
    try {
      return context.read<WorkspaceBloc>().stream.map(WorkspaceScope.fromState);
    } catch (_) {
      return null;
    }
  }

  /// שם היסטורי שאינו ייחודי או אינו מוכר משאיר את הרשומה גלויה כיתומה.
  bool isVisible(String? itemWorkspaceId, {String? legacyName}) {
    if (activeId == null) return true;
    final id = _resolvedId(itemWorkspaceId, legacyName);
    return id == null || id == activeId || !existingIds.contains(id);
  }

  /// מחיקה גורפת נוגעת רק בפריט של השולחן הפעיל או במשותף, לעולם לא ביתום:
  /// רשימת השולחנות בחלון זה עלולה לפגר אחרי חלון אחר.
  bool ownsOrShares(String? itemWorkspaceId, {String? legacyName}) {
    if (activeId == null) return true;
    final id = _resolvedId(itemWorkspaceId, legacyName);
    return id == activeId || (id == null && (legacyName?.isEmpty ?? true));
  }

  String? _resolvedId(String? id, String? legacyName) =>
      isShared(id) ? _idsByName[legacyName] : id;

  /// פריט משותף: לא משויך לשום שולחן.
  static bool isShared(String? itemWorkspaceId) =>
      itemWorkspaceId == null || itemWorkspaceId.isEmpty;
}
