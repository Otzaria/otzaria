import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../helpers/memory_settings_cache.dart';

/// סופר כמה רשומות קיימות עוברות ל-isolate של הממשק בשמירה.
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

Bookmark _entry(int i, {Book? book}) => Bookmark(
  ref: 'בראשית $i',
  book: book ?? TextBook(title: 'ספר $i'),
  index: i,
  workspaceId: 'w${i % 30}',
  workspaceName: 'שולחן ${i % 30}',
  createdAt: DateTime(2026, 1, 1).add(Duration(minutes: i)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late UserStateDatabase database;
  late _CountingStore store;
  late HistoryRepository repository;
  late HistoryBloc bloc;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync('history_in_worker_');
    // isolate אמיתי: כך גם נבדק שמה שנשלח לכותב אכן ניתן לשליחה.
    database = UserStateDatabase.openAt('${directory.path}/state.db');
    store = _CountingStore(database: database);
    repository = HistoryRepository(store: store);
    await repository.overwrite([for (var i = 0; i < 3000; i++) _entry(i)]);
    bloc = HistoryBloc(repository);
    await bloc.stream.firstWhere((state) => state is HistoryLoaded);
  });

  tearDown(() async {
    await bloc.close();
    store.dispose();
    database.close();
    directory.deleteSync(recursive: true);
  });

  test('שמירת היסטוריה אינה מעבירה את כל הרשומות ל-isolate של הממשק', () async {
    // ה-Book של טאב פתוח מחזיק את עץ הקטגוריות, עם הורה שמצביע על עצמו.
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

    final written = bloc.stream.firstWhere(
      (state) => state is HistoryLoaded && state.history.first.index == -1,
    );
    bloc.add(BulkAddHistory([_entry(-1, book: book)]));
    final history = (await written).history;

    expect(store.entriesOnUiIsolate, 0);
    expect(history.first.book.title, 'בראשית');
    expect(history, hasLength(3001));
    final stored = await repository.loadHistory();
    expect(stored.map((b) => b.index), history.map((b) => b.index));
  });

  test('מחיקת רשומה אינה מעבירה את כל ההיסטוריה ל-isolate של הממשק', () async {
    final removed = bloc.state.history[7];

    final written = bloc.stream.firstWhere(
      (state) => state is HistoryLoaded && state.history.length == 2999,
    );
    bloc.add(RemoveHistory(7));
    final history = (await written).history;

    expect(store.entriesOnUiIsolate, 0);
    expect(history.map((b) => b.index), isNot(contains(removed.index)));
    final stored = await repository.loadHistory();
    expect(stored.map((b) => b.index), history.map((b) => b.index));
  });
}
