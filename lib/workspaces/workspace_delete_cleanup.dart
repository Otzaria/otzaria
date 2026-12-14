import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';

/// כמה פריטים של שולחן עבודה יושפעו ממחיקתו.
class WorkspaceDeleteSummary {
  final int bookmarks;
  final int groups;
  final int history;

  const WorkspaceDeleteSummary({
    this.bookmarks = 0,
    this.groups = 0,
    this.history = 0,
  });
}

/// שורת האישור על מה שיועבר לשולחן הפעיל, או null כשאין מה להעביר.
String? workspaceDeleteMoveText(int bookmarks, int groups) {
  final parts = [
    if (bookmarks > 0) bookmarks == 1 ? 'סימנייה אחת' : '$bookmarks סימניות',
    if (groups > 0)
      groups == 1 ? 'סימנייה מרוכזת אחת' : '$groups סימניות מרוכזות',
  ];
  if (parts.isEmpty) return null;
  final verb = bookmarks + groups == 1 ? 'תועבר' : 'יועברו';
  return '${parts.join(' ו')} $verb לשולחן הפעיל.';
}

/// ניקוי נתוני שולחן עבודה שנמחק: סימניות וקבוצות עוברות לשולחן הפעיל,
/// ההיסטוריה שלו נמחקת, והגדרות התצוגה שלו מתאפסות.
///
/// הכתיבה עוברת במופעי מאגר נפרדים, ולכן ה-blocs החיים נטענים מחדש מעצמם.
class WorkspaceDeleteCleanup {
  WorkspaceDeleteCleanup({
    BookmarkRepository? bookmarks,
    HistoryRepository? history,
  }) : _bookmarks = bookmarks ?? BookmarkRepository(),
       _history = history ?? HistoryRepository();

  final BookmarkRepository _bookmarks;
  final HistoryRepository _history;

  Future<WorkspaceDeleteSummary> summarize(
    String workspaceId, {
    String? legacyName,
  }) async {
    final bookmarks = await _bookmarks.loadBookmarks();
    final groups = await _bookmarks.loadGroups();
    final history = await _history.loadHistory();
    return WorkspaceDeleteSummary(
      bookmarks: bookmarks.where((b) => b.workspaceId == workspaceId).length,
      groups: groups.where((g) => g.workspaceId == workspaceId).length,
      history: history
          .where((b) => _ownsReadingHistory(b, workspaceId, legacyName))
          .length,
    );
  }

  Future<void> run({
    required String deletedId,
    required String? targetId,
    String? legacyName,
  }) async {
    if (targetId != null) {
      await _bookmarks.mutateBookmarks(
        (current) => _moveBookmarks(current, deletedId, targetId),
      );
      await _bookmarks.mutateGroups(
        (current) => _moveGroups(current, deletedId, targetId),
      );
    }
    await _history.mutateHistory(
      (current) => current
          .where((b) => !_ownsReadingHistory(b, deletedId, legacyName))
          .toList(),
    );
    await PageShapeSettingsManager.resetWorkspaceDisplaySettings(deletedId);
  }

  static bool _ownsReadingHistory(
    Bookmark bookmark,
    String workspaceId,
    String? legacyName,
  ) {
    if (bookmark.isSearch) return false;
    if (bookmark.workspaceId?.isNotEmpty == true) {
      return bookmark.workspaceId == workspaceId;
    }
    return legacyName != null && bookmark.workspaceName == legacyName;
  }

  /// סימניית [from] עוברת ל-[to]; זהה שכבר קיימת ב-[to] גוברת, והכפולה נשמטת.
  static List<Bookmark> _moveBookmarks(
    List<Bookmark> current,
    String from,
    String to,
  ) {
    final taken = {
      for (final b in current)
        if (b.workspaceId == to) b.bookmarkIdentity,
    };
    final result = <Bookmark>[];
    for (final b in current) {
      if (b.workspaceId != from) {
        result.add(b);
        continue;
      }
      final moved = b.copyWith(workspaceId: to);
      if (taken.add(moved.bookmarkIdentity)) result.add(moved);
    }
    return result;
  }

  static List<BookmarkGroup> _moveGroups(
    List<BookmarkGroup> current,
    String from,
    String to,
  ) => [
    for (final g in current)
      g.workspaceId == from ? g.copyWith(workspaceId: to) : g,
  ];
}
