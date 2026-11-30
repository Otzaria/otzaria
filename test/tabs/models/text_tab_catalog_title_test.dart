import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/utils/bookmark_from_tab.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _Provider implements LibraryProvider {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void _seedCatalog(BookSource source) {
  final provider = _Provider();
  final key = BookCompositeKey.create(
    title: 'שו״ת באר מרדכי',
    categoryId: 7,
    source: source,
  );
  LibraryProviderManager.instance.seedMappingsForTesting(
    mapping: {key: provider},
    providers: [provider],
    bookIds: {key: 7458},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  tearDown(LibraryProviderManager.instance.resetForTesting);

  for (final rename in [
    (id: 1963, oldTitle: 'חידושי רמב"ן על שבת', title: 'חידושי הרמב"ן על שבת'),
    (
      id: 2116,
      oldTitle: 'תוספות רי"ד על כתובות',
      title: 'תוספות הרי"ד על כתובות',
    ),
    (
      id: 7418,
      oldTitle: 'חידושי רמב״ן על כתובות',
      title: 'חידושי הרמב״ן על כתובות',
    ),
    (id: 6995, oldTitle: 'אהל משה', title: 'אהל משה (על משנה תורה)'),
    (
      id: 8391,
      oldTitle: 'אהל משה (הורוביץ) חלק א',
      title: 'אהל משה (על הש"ס)',
    ),
    (
      id: 6356,
      oldTitle: 'שו״ת אהל משה',
      title: 'שו"ת אהל משה (קרינס)',
    ),
    (id: 6356, oldTitle: 'שות אהל משה', title: 'שו"ת אהל משה (קרינס)'),
    (id: 6356, oldTitle: 'שות אהל משה', title: 'שו״ת אהל משה'),
    (id: 6356, oldTitle: 'שות אהל משה', title: 'שות אהל משה'),
  ]) {
    test(
      'סימנייה והיסטוריה בשם קודם משמרות זהות ומיקום (#6234): ${rename.oldTitle} → ${rename.title}',
      () {
        final provider = _Provider();
        final key = BookCompositeKey.create(title: rename.title, categoryId: 7);
        LibraryProviderManager.instance.seedMappingsForTesting(
          mapping: {key: provider},
          providers: [provider],
          bookIds: {key: rename.id},
        );
        final saved = Bookmark(
          ref: '${rename.oldTitle} דף ב',
          book: TextBook(
            id: rename.id,
            title: rename.oldTitle,
            categoryId: 7,
            filePath: '/legacy/source.txt',
          ),
          index: 12,
          readingAnchor: const ReadingAnchor(line: 12, intraLineFraction: 0.4),
          historySlot: 'saved-slot',
          workspaceId: 'saved-workspace',
        );
        final restored = Bookmark.fromJson(saved.toJson());
        final tab = tabFromBookmark(restored) as TextBookTab;
        addTearDown(tab.dispose);

        expect(tab.book.title, rename.title);
        expect(tab.book.id, rename.id);
        expect(tab.book.filePath, saved.book.filePath);
        expect(tab.index, saved.index);
        expect(tab.readingAnchor, saved.readingAnchor);
        expect(tab.historySlot, saved.historySlot);
        expect(bookIdentity(tab.book), bookIdentity(saved.book));
        final current = Bookmark(
          ref: saved.ref,
          book: tab.book,
          index: tab.index,
          historySlot: saved.historySlot,
          workspaceId: saved.workspaceId,
        );
        expect(current.bookmarkIdentity, saved.bookmarkIdentity);
        expect(current.historyKey, saved.historyKey);
        expect(tab.toJson()['book']['title'], rename.title);
        expect((tab.bloc.state as TextBookInitial).book.title, rename.title);
      },
    );
  }

  test('טאב מספר שנשמר בכותרת בלי גרשיים נבנה בכותרת הקטלוגית (#2766)', () {
    _seedCatalog(BookSource.official);
    final tab = TextBookTab(
      book: TextBook(title: 'שות באר מרדכי', categoryId: 7),
      index: 0,
    );
    addTearDown(tab.dispose);

    expect(tab.book.title, 'שו״ת באר מרדכי');
    expect(tab.title, 'שו״ת באר מרדכי');
    expect(tab.toJson()['book']['title'], 'שו״ת באר מרדכי');
    expect((tab.bloc.state as TextBookInitial).book.title, 'שו״ת באר מרדכי');
  });

  test('כותרת קטלוגית ממקור אחר אינה מחליפה את הכותרת', () {
    _seedCatalog(BookSource.user);
    final tab = TextBookTab(
      book: TextBook(title: 'שות באר מרדכי', categoryId: 7),
      index: 0,
    );
    addTearDown(tab.dispose);

    expect(tab.book.title, 'שות באר מרדכי');
  });
}
