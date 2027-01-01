import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/library/models/library.dart';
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

Bookmark _bookmark(int i, {String? workspaceId}) => Bookmark(
  ref: 'בראשית $i',
  book: TextBook(title: 'ספר ${i % 300}'),
  index: i,
  workspaceId: workspaceId ?? 'w${i % 30}',
  createdAt: DateTime(2026, 1, 1).add(Duration(minutes: i)),
);

/// ה-Book של טאב פתוח מחזיק את עץ הקטגוריות, עם הורה שמצביע על עצמו.
TextBook _libraryBook() {
  final library = Library(categories: []);
  final category = Category(
    title: 'תנ"ך',
    description: '',
    shortDescription: '',
    order: 1,
    subCategories: [],
    books: [],
    parent: library,
  );
  library.subCategories.add(category);
  final book = TextBook(title: 'בראשית', category: category);
  category.books.add(book);
  return book;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late UserStateDatabase database;
  late _CountingStore store;
  late BookmarkRepository repository;
  late BookmarkBloc bloc;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync('bookmark_add_worker_');
    // isolate כותב אמיתי: כך גם נבדק שמה שנשלח אליו ניתן לשליחה.
    database = UserStateDatabase.openAt('${directory.path}/state.db');
    store = _CountingStore(database: database);
    repository = BookmarkRepository(store: store);
    await repository.overwrite([
      for (var i = 0; i < 3000; i++) _bookmark(i),
      _bookmark(5000, workspaceId: ''),
    ]);
    store.entriesOnUiIsolate = 0;
    bloc = BookmarkBloc(repository);
    await bloc.stream.firstWhere((state) => state.bookmarks.length == 3001);
  });

  tearDown(() async {
    await bloc.close();
    store.dispose();
    database.close();
    directory.deleteSync(recursive: true);
  });

  test('הוספת סימנייה אינה מעבירה את כל הסימניות ל-isolate של הממשק', () async {
    final book = _libraryBook();

    expect(
      await bloc.addBookmarkAndSave(ref: 'בראשית א', book: book, index: 9),
      isTrue,
    );

    expect(store.entriesOnUiIsolate, 0);
    expect(bloc.state.bookmarks, hasLength(3002));
    // הסימנייה החדשה נשארת האובייקט המקורי, עם עץ הקטגוריות.
    expect(identical(bloc.state.bookmarks.last.book, book), isTrue);
    final stored = await repository.loadBookmarks();
    expect(
      stored.map((b) => b.bookmarkIdentity),
      bloc.state.bookmarks.map((b) => b.bookmarkIdentity),
    );
  });

  test('סימנייה שחלון אחר כבר הוסיף אינה מוכפלת', () async {
    final duplicate = _bookmark(3100);
    await repository.mutateBookmarks((current) => [...current, duplicate]);

    expect(
      await bloc.addBookmarkAndSave(
        ref: duplicate.ref,
        book: duplicate.book,
        index: duplicate.index,
        workspaceId: duplicate.workspaceId,
      ),
      isTrue,
    );

    final stored = await repository.loadBookmarks();
    expect(stored, hasLength(3002));
    expect(bloc.state.bookmarks, hasLength(3002));
  });

  test('סימנייה משותפת באותו מקום אינה מוכפלת בשולחן', () async {
    final shared = _bookmark(3200, workspaceId: '');
    await repository.mutateBookmarks((current) => [...current, shared]);

    expect(
      await bloc.addBookmarkAndSave(
        ref: shared.ref,
        book: shared.book,
        index: shared.index,
        workspaceId: 'w1',
      ),
      isTrue,
    );

    final stored = await repository.loadBookmarks();
    expect(stored, hasLength(3002));
    expect(bloc.state.bookmarks, hasLength(3002));
  });
}
