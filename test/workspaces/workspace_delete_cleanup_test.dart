import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/workspaces/workspace_delete_cleanup.dart';
import 'package:path/path.dart' as p;

import '../helpers/memory_settings_cache.dart';

Bookmark _bm(int index, {String? workspaceId, String? label}) => Bookmark(
  ref: 'r$index',
  label: label,
  book: TextBook(title: 'ספר $index', filePath: '/fake/$index.txt'),
  index: index,
  workspaceId: workspaceId,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late UserStateDatabase database;
  late BookmarkRepository bookmarks;
  late HistoryRepository history;
  late WorkspaceDeleteCleanup cleanup;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('ws_delete_cleanup');
    database = UserStateDatabase.openAt(p.join(tempDir.path, 'user_state.db'));
    await database.database;
    final store = UserStateListStore(database: database);
    bookmarks = BookmarkRepository(store: store);
    history = HistoryRepository(store: store);
    cleanup = WorkspaceDeleteCleanup(bookmarks: bookmarks, history: history);
  });

  tearDown(() async {
    database.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('סימניות וקבוצות של השולחן שנמחק עוברות לשולחן הפעיל', () async {
    await bookmarks.mutateBookmarks(
      (_) => [_bm(1, workspaceId: 'del'), _bm(2, workspaceId: 'del')],
    );
    await bookmarks.mutateGroups(
      (_) => [BookmarkGroup(name: 'קבוצה', items: [], workspaceId: 'del')],
    );

    await cleanup.run(deletedId: 'del', targetId: 'keep');

    final moved = await bookmarks.loadBookmarks();
    expect(moved.map((b) => b.workspaceId), ['keep', 'keep']);
    expect(moved.map((b) => b.index), [1, 2]);
    final groups = await bookmarks.loadGroups();
    expect(groups.single.workspaceId, 'keep');
    expect(groups.single.name, 'קבוצה');
  });

  test('סימנייה זהה שכבר בשולחן הפעיל גוברת, בלי כפילות', () async {
    await bookmarks.mutateBookmarks(
      (_) => [
        _bm(1, workspaceId: 'keep', label: 'שלי'),
        _bm(1, workspaceId: 'del', label: 'ישן'),
        _bm(2, workspaceId: 'del'),
      ],
    );

    await cleanup.run(deletedId: 'del', targetId: 'keep');

    final result = await bookmarks.loadBookmarks();
    expect(result, hasLength(2));
    expect(result.every((b) => b.workspaceId == 'keep'), isTrue);
    expect(result.firstWhere((b) => b.index == 1).label, 'שלי');
  });

  test('היסטוריה של השולחן שנמחק נמחקת, וכל השאר נשאר', () async {
    await history.mutateHistory(
      (_) => [
        _bm(1, workspaceId: 'del'),
        _bm(2, workspaceId: 'keep'),
        _bm(3, workspaceId: 'other'),
        _bm(4),
        _bm(5, workspaceId: 'gone-orphan'),
      ],
    );
    await bookmarks.mutateBookmarks(
      (_) => [
        _bm(6, workspaceId: 'other'),
        _bm(7),
        _bm(8, workspaceId: 'gone-orphan'),
      ],
    );

    await cleanup.run(deletedId: 'del', targetId: 'keep');

    final remaining = await history.loadHistory();
    expect(remaining.map((b) => b.index), [2, 3, 4, 5]);
    final untouched = await bookmarks.loadBookmarks();
    expect(untouched.map((b) => b.workspaceId), ['other', null, 'gone-orphan']);
  });

  test('הגדרות התצוגה של השולחן שנמחק מתאפסות', () async {
    await PageShapeSettingsManager.setUseWorkspaceSpecificSettings('del', true);
    expect(
      PageShapeSettingsManager.hasWorkspaceSpecificSettings('del'),
      isTrue,
    );

    await cleanup.run(deletedId: 'del', targetId: 'keep');

    expect(
      PageShapeSettingsManager.hasWorkspaceSpecificSettings('del'),
      isFalse,
    );
  });

  test('summarize סופר רק את פריטי השולחן', () async {
    await bookmarks.mutateBookmarks(
      (_) => [_bm(1, workspaceId: 'del'), _bm(2, workspaceId: 'x'), _bm(3)],
    );
    await bookmarks.mutateGroups(
      (_) => [BookmarkGroup(name: 'ק', items: [], workspaceId: 'del')],
    );
    await history.mutateHistory(
      (_) => [_bm(4, workspaceId: 'del'), _bm(5, workspaceId: 'del')],
    );

    final summary = await cleanup.summarize('del');

    expect((summary.bookmarks, summary.groups, summary.history), (1, 1, 2));
  });

  test('נוסחי האישור', () {
    expect(workspaceDeleteMoveText(0, 0), isNull);
    expect(workspaceDeleteMoveText(1, 0), 'סימנייה אחת תועבר לשולחן הפעיל.');
    expect(workspaceDeleteMoveText(3, 0), '3 סימניות יועברו לשולחן הפעיל.');
    expect(
      workspaceDeleteMoveText(2, 1),
      '2 סימניות וסימנייה מרוכזת אחת יועברו לשולחן הפעיל.',
    );
  });
}
