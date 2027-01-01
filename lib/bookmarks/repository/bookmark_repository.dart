import 'dart:convert';

import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/data/repository/base_list_repository.dart';
import 'package:otzaria/data/repository/user_state_list_repository.dart';
import 'package:otzaria/utils/file/hive_utils.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';

class BookmarkRepository extends BaseListRepository<Bookmark> {
  /// סימניות מרוכזות — באותו מאגר תחת מפתח נפרד. הגיבוי שומר אותן במפורש
  /// (`bookmarkGroups`), כי הוא קורא כל מפתח בנפרד.
  final UserStateListRepository<BookmarkGroup> _groupsRepository;

  BookmarkRepository({super.store})
    : _groupsRepository = UserStateListRepository<BookmarkGroup>(
        boxName: 'bookmarks',
        key: 'key-bookmark-groups',
        fromJson: (json) => BookmarkGroup.fromJson(json),
        toJson: (group) => group.toJson(),
        store: store,
        decodeInBackground: true,
      ),
      super(
        boxName: 'bookmarks',
        key: 'key-bookmarks',
        decodeInBackground: true,
        fromJson: (json) => Bookmark.fromJson(json),
        toJson: (bookmark) => bookmark.toJson(),
      );

  Future<List<Bookmark>> loadBookmarks() async => load();

  /// נתיב הכתיבה. [apply] מקבל את הסימניות **הטריות** — של כל החלונות.
  Future<List<Bookmark>> mutateBookmarks(
    List<Bookmark> Function(List<Bookmark> current) apply,
  ) async => mutate(apply);

  /// סימנייה שכמוה כבר קיימת: אותה זהות, או משותפת עם [sharedIdentity].
  static bool Function(Bookmark) duplicateOf(
    String identity,
    String? sharedIdentity,
  ) =>
      (b) =>
          b.bookmarkIdentity == identity ||
          (sharedIdentity != null &&
              WorkspaceScope.isShared(b.workspaceId) &&
              b.bookmarkIdentity == sharedIdentity);

  /// מוסיף את [bookmark] אם אין ברשימה הטרייה סימנייה כמוה ([duplicateOf]),
  /// ומחזיר את הרשימה ששמורה. הפענוח, הבדיקה והקידוד רצים ב-isolate הכותב;
  /// הסימנייה החדשה חוזרת כאובייקט המקורי.
  Future<List<Bookmark>> addBookmarkUnlessPresent(
    Bookmark bookmark, {
    required String identity,
    String? sharedIdentity,
  }) async {
    final (saved, added) = await mutateInWorker(
      _withBookmark(jsonEncode(bookmark), identity, sharedIdentity),
    );
    return [
      for (var i = 0; i < saved.length; i++) i == added ? bookmark : saved[i],
    ];
  }

  // כטקסט JSON: ה-Book של טאב פתוח מצביע על עץ הקטגוריות של הספרייה.
  static (List<Bookmark>, (List<Bookmark>, int)) Function(List<Bookmark>)
  _withBookmark(String json, String identity, String? sharedIdentity) =>
      (current) {
        if (current.any(duplicateOf(identity, sharedIdentity))) {
          return (current, (current, -1));
        }
        final next = [...current, Bookmark.fromJson(castMap(jsonDecode(json)))];
        return (next, (next, next.length - 1));
      };

  /// מוחק את [identity] ומחזיר את הרשימה ששמורה. הפענוח, המחיקה והקידוד
  /// רצים ב-isolate הכותב, ולא ב-isolate של הממשק.
  Future<List<Bookmark>> removeBookmarkByIdentity(String identity) =>
      mutateInWorker(_without(identity));

  static (List<Bookmark>, List<Bookmark>) Function(List<Bookmark>) _without(
    String identity,
  ) => (current) {
    final next = [
      for (final b in current)
        if (b.bookmarkIdentity != identity) b,
    ];
    return (next, next);
  };

  Future<void> clearBookmarks() async => clear();

  Future<List<BookmarkGroup>> loadGroups() async => _groupsRepository.load();

  Future<List<Map<String, dynamic>>> loadGroupsJson() =>
      _groupsRepository.loadJson();

  List<BookmarkGroup> decodeGroupsJson(List<dynamic> raw) =>
      _groupsRepository.decodeJson(raw);

  /// שחזור מגיבוי: דריסה מוחלטת.
  Future<void> replaceGroupsJson(List<dynamic> raw) =>
      _groupsRepository.overwriteJson(raw);

  Future<List<BookmarkGroup>> mutateGroups(
    List<BookmarkGroup> Function(List<BookmarkGroup> current) apply,
  ) async => _groupsRepository.mutate(apply);

  /// אות ששכבת הסימניות המרוכזות שונתה בחלון אחר.
  Stream<void> get groupsRemoteChanges => _groupsRepository.remoteChanges;
}
