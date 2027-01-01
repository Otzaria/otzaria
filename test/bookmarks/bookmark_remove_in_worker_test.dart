import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../helpers/memory_settings_cache.dart';

/// סופר כמה סימניות קיימות עוברות ל-isolate של הממשק בשמירה.
class _CountingStore extends UserStateListStore {
  _CountingStore({super.database});

  int entriesOnUiIsolate = 0;

  @override
  Future<List<dynamic>> mutate(
    String box,
    String key,
    List<dynamic> Function(List<dynamic> current) apply, {
    Object? origin,
  }) => super.mutate(box, key, (current) {
    entriesOnUiIsolate += current.length;
    return apply(current);
  }, origin: origin);
}

Bookmark _bookmark(int i) => Bookmark(
  ref: 'בראשית $i',
  book: TextBook(title: 'ספר ${i % 300}'),
  index: i,
  workspaceId: 'w${i % 30}',
  createdAt: DateTime(2026, 1, 1).add(Duration(minutes: i)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late UserStateDatabase database;
  late _CountingStore store;
  late BookmarkRepository repository;
  late BookmarkBloc bloc;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync('bookmark_in_worker_');
    // isolate כותב אמיתי: כך גם נבדק שמה שנשלח אליו ניתן לשליחה.
    database = UserStateDatabase.openAt('${directory.path}/state.db');
    store = _CountingStore(database: database);
    repository = BookmarkRepository(store: store);
    await repository.overwrite([for (var i = 0; i < 3000; i++) _bookmark(i)]);
    store.entriesOnUiIsolate = 0;
    bloc = BookmarkBloc(repository);
    await bloc.stream.firstWhere((state) => state.bookmarks.length == 3000);
  });

  tearDown(() async {
    await bloc.close();
    store.dispose();
    database.close();
    directory.deleteSync(recursive: true);
  });

  test('מחיקת סימנייה אינה מעבירה את כל הסימניות ל-isolate של הממשק', () async {
    final removed = bloc.state.bookmarks[7];

    expect(await bloc.removeBookmarkAndSave(7), isTrue);

    expect(store.entriesOnUiIsolate, 0);
    expect(bloc.state.bookmarks, hasLength(2999));
    expect(bloc.state.bookmarks, isNot(contains(removed)));
    final stored = await repository.loadBookmarks();
    expect(
      stored.map((b) => b.bookmarkIdentity),
      bloc.state.bookmarks.map((b) => b.bookmarkIdentity),
    );
    expect(
      stored.map((b) => b.bookmarkIdentity),
      isNot(contains(removed.bookmarkIdentity)),
    );
  });
}
