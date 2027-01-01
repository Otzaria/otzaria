import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';

/// למימושים מדומים: המחיקה רצה דרך [mutateBookmarks] של המימוש, כי אין
/// להם isolate כותב.
mixin InlineBookmarkRemoval implements BookmarkRepository {
  @override
  Future<List<Bookmark>> removeBookmarkByIdentity(String identity) =>
      mutateBookmarks(
        (current) => [
          for (final b in current)
            if (b.bookmarkIdentity != identity) b,
        ],
      );
}
