import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';

/// למימושים מדומים: ההוספה והמחיקה רצות דרך [mutateBookmarks] של המימוש,
/// כי אין להם isolate כותב.
mixin InlineBookmarkWrites implements BookmarkRepository {
  @override
  Future<List<Bookmark>> removeBookmarkByIdentity(String identity) =>
      mutateBookmarks(
        (current) => [
          for (final b in current)
            if (b.bookmarkIdentity != identity) b,
        ],
      );

  @override
  Future<List<Bookmark>> addBookmarkUnlessPresent(
    Bookmark bookmark, {
    required String identity,
    String? sharedIdentity,
  }) => mutateBookmarks(
    (current) =>
        current.any(BookmarkRepository.duplicateOf(identity, sharedIdentity))
        ? current
        : [...current, bookmark],
  );
}
