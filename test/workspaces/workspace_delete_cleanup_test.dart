import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/core/user_state/window_session_store.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_delete_cleanup.dart';
import 'package:otzaria/workspaces/workspace_repository.dart';
import 'package:path/path.dart' as p;

import '../helpers/memory_settings_cache.dart';

Bookmark _bm(
  int index, {
  String? workspaceId,
  String? workspaceName,
  String? label,
  bool isSearch = false,
}) => Bookmark(
  ref: 'r$index',
  label: label,
  book: TextBook(title: 'ספר $index', filePath: '/fake/$index.txt'),
  index: index,
  workspaceId: workspaceId,
  workspaceName: workspaceName,
  isSearch: isSearch,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late UserStateDatabase database;
  late UserStateListStore store;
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
    store = UserStateListStore(database: database);
    bookmarks = BookmarkRepository(store: store);
    history = HistoryRepository(store: store);
    cleanup = WorkspaceDeleteCleanup(bookmarks: bookmarks, history: history);
  });

  tearDown(() async {
    database.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  WorkspaceRepository workspacesAt(int slot) => WorkspaceRepository(
    store: store,
    sessions: WindowSessionStore(database: database),
    slot: () => slot,
  );

  Future<void> reloadAfterPendingEvents(WorkspaceBloc bloc) async {
    final loaded = bloc.stream
        .skipWhile((state) => !state.isLoading)
        .firstWhere((state) => !state.isLoading);
    bloc.add(LoadWorkspaces());
    await loaded;
  }

  Future<WorkspaceBloc> workspaceBloc(WorkspaceRepository repository) async {
    final bloc = WorkspaceBloc(repository: repository, deleteCleanup: cleanup);
    addTearDown(bloc.close);
    await reloadAfterPendingEvents(bloc);
    return bloc;
  }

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

  test('העברת סימניית ספר בשולחן נפרדת מסימניה קבועה באותו אינדקס', () async {
    final fixed = _bm(0, workspaceId: 'keep');
    final last = Bookmark(
      ref: fixed.ref,
      book: fixed.book,
      index: fixed.index,
      followsLastPosition: true,
      workspaceId: 'del',
    );
    await bookmarks.mutateBookmarks((_) => [fixed, last]);
    await cleanup.run(deletedId: 'del', targetId: 'keep');
    final moved = await bookmarks.loadBookmarks();
    expect(moved, hasLength(2));
    expect(moved.every((b) => b.workspaceId == 'keep'), isTrue);
    expect(moved.map((b) => b.followsLastPosition), [false, true]);
  });

  test('היסטוריה של השולחן שנמחק נמחקת, וכל השאר נשאר', () async {
    await history.mutateHistory(
      (_) => [
        _bm(1, workspaceId: 'del'),
        _bm(2, workspaceId: 'keep'),
        _bm(3, workspaceId: 'other'),
        _bm(4),
        _bm(5, workspaceId: 'gone-orphan'),
        _bm(9, workspaceId: 'del', isSearch: true),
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
    expect(remaining.map((b) => b.index), [2, 3, 4, 5, 9]);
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
      (_) => [
        _bm(4, workspaceId: 'del'),
        _bm(5, workspaceId: 'del'),
        _bm(6, workspaceId: 'del', isSearch: true),
      ],
    );

    final summary = await cleanup.summarize('del');

    expect((summary.bookmarks, summary.groups, summary.history), (1, 1, 2));
  });

  test('חלון בלי שולחן פעיל מנקה קריאה והגדרות ומשאיר סימניות', () async {
    final deleted = Workspace(id: 'del', name: 'תנ״ך', tabs: const []);
    final kept = Workspace(id: 'keep', name: 'תלמוד', tabs: const []);
    final repository = workspacesAt(2);
    await repository.replaceWorkspaces([deleted, kept], null);
    await bookmarks.mutateBookmarks((_) => [_bm(1, workspaceId: deleted.id)]);
    await history.mutateHistory(
      (_) => [
        _bm(2, workspaceId: deleted.id),
        _bm(3, workspaceName: deleted.name),
        _bm(4, workspaceId: kept.id, workspaceName: deleted.name),
        _bm(5, workspaceName: deleted.name, isSearch: true),
        _bm(6),
      ],
    );
    await PageShapeSettingsManager.setUseWorkspaceSpecificSettings(
      deleted.id,
      true,
    );
    final bloc = await workspaceBloc(repository);
    expect(bloc.state.activeWorkspaceId, isNull);
    expect((await bloc.summarizeDeletion(deleted))?.history, 2);

    bloc.add(RemoveWorkspace(deleted.id, targetWorkspaceId: null));
    await reloadAfterPendingEvents(bloc);

    expect((await repository.loadWorkspaces()).$1, [kept]);
    expect((await history.loadHistory()).map((b) => b.index), [4, 5, 6]);
    expect((await bookmarks.loadBookmarks()).single.workspaceId, deleted.id);
    expect(
      PageShapeSettingsManager.hasWorkspaceSpecificSettings(deleted.id),
      isFalse,
    );
  });

  test('שם ישן שאינו ייחודי נשמר במחיקת אחד משני השולחנות', () async {
    final deleted = Workspace(id: 'del', name: 'תנ״ך', tabs: const []);
    final kept = Workspace(id: 'keep', name: deleted.name, tabs: const []);
    final repository = workspacesAt(1);
    await repository.replaceWorkspaces([deleted, kept], kept.id);
    await history.mutateHistory(
      (_) => [
        _bm(1, workspaceId: deleted.id),
        _bm(2, workspaceName: deleted.name),
      ],
    );
    final bloc = await workspaceBloc(repository);
    expect((await bloc.summarizeDeletion(deleted))?.history, 1);

    bloc.add(RemoveWorkspace(deleted.id, targetWorkspaceId: kept.id));
    await reloadAfterPendingEvents(bloc);

    expect((await repository.loadWorkspaces()).$1, [kept]);
    expect((await history.loadHistory()).single.index, 2);
  });

  test('אישורי מחיקה בשני חלונות לא משייכים סימנייה ליעד שנמחק', () async {
    final first = Workspace(id: 'keep', name: 'תלמוד', tabs: const []);
    final second = Workspace(id: 'del', name: 'תנ״ך', tabs: const []);
    final firstRepository = workspacesAt(1);
    final secondRepository = workspacesAt(2);
    await firstRepository.replaceWorkspaces([first, second], first.id);
    await secondRepository.saveActiveWorkspaceId(second.id);
    await bookmarks.mutateBookmarks(
      (_) => [_bm(1, workspaceId: first.id), _bm(2, workspaceId: second.id)],
    );
    await history.mutateHistory((_) => [_bm(3, workspaceId: first.id)]);
    final firstBloc = await workspaceBloc(firstRepository);
    final secondBloc = await workspaceBloc(secondRepository);

    firstBloc.add(RemoveWorkspace(second.id, targetWorkspaceId: first.id));
    secondBloc.add(RemoveWorkspace(first.id, targetWorkspaceId: second.id));
    await Future.wait([
      reloadAfterPendingEvents(firstBloc),
      reloadAfterPendingEvents(secondBloc),
    ]);

    expect((await firstRepository.loadWorkspaces()).$1, [first]);
    expect((await bookmarks.loadBookmarks()).map((b) => b.workspaceId), [
      first.id,
      first.id,
    ]);
    expect((await history.loadHistory()).single.workspaceId, first.id);
  });

  test('כשל בכתיבת השולחנות משאיר את הנתונים עד למחיקה חוזרת', () async {
    final deleted = Workspace(id: 'del', name: 'תנ״ך', tabs: const []);
    final kept = Workspace(id: 'keep', name: 'תלמוד', tabs: const []);
    final repository = workspacesAt(1);
    await repository.replaceWorkspaces([deleted, kept], kept.id);
    await bookmarks.mutateBookmarks((_) => [_bm(1, workspaceId: deleted.id)]);
    await bookmarks.mutateGroups(
      (_) => [
        BookmarkGroup(name: 'קבוצה', items: const [], workspaceId: deleted.id),
      ],
    );
    await history.mutateHistory((_) => [_bm(2, workspaceId: deleted.id)]);
    await PageShapeSettingsManager.setUseWorkspaceSpecificSettings(
      deleted.id,
      true,
    );
    await database.enqueueWrite([
      (
        '''
        CREATE TRIGGER fail_workspace_update BEFORE UPDATE ON lists
        WHEN old.box = 'workspaces'
        BEGIN SELECT RAISE(ABORT, 'workspace write failed'); END
        ''',
        [],
      ),
    ]);
    final bloc = await workspaceBloc(repository);
    final removal = RemoveWorkspace(deleted.id, targetWorkspaceId: kept.id);

    bloc.add(removal);
    await reloadAfterPendingEvents(bloc);
    expect((await repository.loadWorkspaces()).$1, [deleted, kept]);
    expect((await bookmarks.loadBookmarks()).single.workspaceId, deleted.id);
    expect((await bookmarks.loadGroups()).single.workspaceId, deleted.id);
    expect((await history.loadHistory()).single.workspaceId, deleted.id);
    expect(
      PageShapeSettingsManager.hasWorkspaceSpecificSettings(deleted.id),
      isTrue,
    );

    await database.enqueueWrite([('DROP TRIGGER fail_workspace_update', [])]);
    bloc.add(removal);
    await reloadAfterPendingEvents(bloc);

    expect((await repository.loadWorkspaces()).$1, [kept]);
    expect((await bookmarks.loadBookmarks()).single.workspaceId, kept.id);
    expect((await bookmarks.loadGroups()).single.workspaceId, kept.id);
    expect(await history.loadHistory(), isEmpty);
    expect(
      PageShapeSettingsManager.hasWorkspaceSpecificSettings(deleted.id),
      isFalse,
    );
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
