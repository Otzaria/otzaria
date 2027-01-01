import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../helpers/memory_settings_cache.dart';

/// הוספת סימנייה ומחיקת רשומת היסטוריה שולחות עכשיו את הרשומה ל-isolate
/// הכותב כטקסט JSON. כאן נבדק שהמעבר הזה אינו משנה את מה שנשמר ואת מה
/// שמזהה את הרשומה, בכל סוגי הספרים.
TextBook _libraryBook({String? versionTitle, BookSource? source}) {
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
  final book = TextBook(
    id: 17,
    title: 'בראשית',
    category: category,
    categoryPath: 'תנ"ך/תורה',
    versionTitle: versionTitle,
    source: source ?? BookSource.official,
  );
  category.books.add(book);
  return book;
}

List<Book> _books() => [
  _libraryBook(),
  _libraryBook(versionTitle: 'Miqra according to the Masorah'),
  _libraryBook(source: BookSource.user),
  _libraryBook(source: BookSource.fromJson({'source': 'd:attached-1'})),
  TextBook(title: 'ספר בלי מזהה', filePath: '/ספרים/אישי/ספר.txt'),
  PdfBook(id: 41, title: 'קובץ', path: '/ספרים/קובץ.pdf'),
  PdfBook(
    id: 42,
    title: 'קובץ אישי',
    path: '/בית/קובץ אישי.pdf',
    source: BookSource.user,
  ),
  PdfBook(title: 'קובץ חיצוני', path: '', externalLibraryId: 'ext-9'),
  DocxBook(title: 'מסמך', path: '/ספרים/מסמך.docx'),
  ExternalLibraryBook(title: 'אוצר', id: 88, link: 'https://example.org/88'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('המעבר ב-JSON אינו משנה את מה שנשמר ואת זהות הרשומה', () {
    for (final book in _books()) {
      for (final workspaceId in [null, '', 'w1']) {
        final original = Bookmark(
          ref: 'בראשית א, א',
          book: book,
          index: 12,
          commentatorsToShow: ['רש"י'],
          hasExplicitCommentators: true,
          targetKind: BookmarkTargetKind.book,
          label: 'תווית',
          pdfCommentatorsHeading: 'מפרשים',
          workspaceId: workspaceId,
          workspaceName: workspaceId == null ? null : 'שולחן',
          historySlot: 'slot-2',
          createdAt: DateTime.utc(2026, 5, 4, 3, 2, 1, 123, 456),
          followsLastPosition: workspaceId == 'w1',
        );
        final copy = Bookmark.fromJson(
          castMapForTest(jsonDecode(jsonEncode(original))),
        );
        final what = '${book.runtimeType} ${book.title} ws=$workspaceId';
        expect(jsonEncode(copy), jsonEncode(original), reason: what);
        expect(copy.bookmarkIdentity, original.bookmarkIdentity, reason: what);
        expect(copy.historyKey, original.historyKey, reason: what);
      }
    }
  });

  test('רשומת חיפוש שומרת את מה שה-matcher משווה', () {
    final original = Bookmark(
      ref: 'שבת "הדלקת נר"',
      book: TextBook(title: 'חיפוש'),
      index: 0,
      isSearch: true,
      searchScopeFacets: ['/תלמוד', '/הלכה'],
      searchFilterFacets: ['/תלמוד/בבלי'],
      workspaceId: 'w1',
      workspaceName: 'שולחן',
    );
    final copy = Bookmark.fromJson(
      castMapForTest(jsonDecode(jsonEncode(original))),
    );
    expect(jsonEncode(copy), jsonEncode(original));
    expect(copy.historyKey, original.historyKey);
    expect(copy.searchScopeFacets, original.searchScopeFacets);
    expect(copy.searchFilterFacets, original.searchFilterFacets);
  });

  group('מסד ו-isolate כותב אמיתיים', () {
    late Directory directory;
    late UserStateDatabase database;
    late UserStateListStore store;

    setUp(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
      directory = Directory.systemTemp.createTempSync('bookmark_roundtrip_');
      database = UserStateDatabase.openAt('${directory.path}/state.db');
      store = UserStateListStore(database: database);
    });

    tearDown(() {
      store.dispose();
      database.close();
      directory.deleteSync(recursive: true);
    });

    test('כל סוג ספר: נשמר כמו המקור, ופעם שנייה היא כפילות', () async {
      final repository = BookmarkRepository(store: store);
      final bloc = BookmarkBloc(repository);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final books = _books();
      for (var i = 0; i < books.length; i++) {
        expect(
          await bloc.addBookmarkAndSave(ref: 'r$i', book: books[i], index: i),
          isTrue,
        );
        // רק הסימנייה החדשה נשארת האובייקט המקורי, כמו ב-dev.
        expect(identical(bloc.state.bookmarks.last.book, books[i]), isTrue);
      }
      final stored = await BookmarkRepository(store: store).loadBookmarks();
      expect(stored, hasLength(books.length));
      for (var i = 0; i < books.length; i++) {
        expect(jsonEncode(stored[i]), jsonEncode(bloc.state.bookmarks[i]));
        // לחיצה שנייה: הכפילות נמצאת גם מול ה-state וגם מול המסד.
        expect(
          bloc.addBookmark(ref: 'r$i', book: books[i], index: i),
          isFalse,
        );
      }
      await bloc.close();
    });

    test('הוספה ומחיקה מיד אחריה, בלי לחכות לכותב', () async {
      final repository = BookmarkRepository(store: store);
      final bloc = BookmarkBloc(repository);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final book = _libraryBook();
      final add = bloc.addBookmarkAndSave(ref: 'א', book: book, index: 1);
      final index = bloc.state.bookmarks.length - 1;
      final remove = bloc.removeBookmarkAndSave(index);
      expect(await add, isTrue);
      expect(await remove, isTrue);
      expect(bloc.state.bookmarks, isEmpty);
      expect(await BookmarkRepository(store: store).loadBookmarks(), isEmpty);

      // שתי לחיצות מהירות מחלונות שונים: רשומה אחת בלבד.
      final other = BookmarkBloc(BookmarkRepository(store: store));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final a = bloc.addBookmarkAndSave(ref: 'ב', book: book, index: 2);
      final b = other.addBookmarkAndSave(ref: 'ב', book: book, index: 2);
      await Future.wait([a, b]);
      expect(
        await BookmarkRepository(store: store).loadBookmarks(),
        hasLength(1),
      );
      await other.close();
      await bloc.close();
    });

    test(
      'מחיקת רשומת היסטוריה מכל סוג, גם כשהנבחרת היא האובייקט המקורי',
      () async {
        final repository = HistoryRepository(store: store);
        final books = _books();
        final entries = [
          for (var i = 0; i < books.length; i++)
            Bookmark(
              ref: 'r$i',
              book: books[i],
              index: i,
              workspaceId: 'w1',
              workspaceName: 'שולחן',
            ),
          Bookmark(
            ref: 'חיפוש',
            book: TextBook(title: 'חיפוש'),
            index: 0,
            isSearch: true,
            searchScopeFacets: ['/תלמוד'],
            workspaceId: 'w1',
            workspaceName: 'שולחן',
          ),
        ];
        await repository.overwrite(entries);
        final bloc = HistoryBloc(repository);
        await bloc.stream.firstWhere((s) => s is HistoryLoaded);
        for (var i = entries.length - 1; i >= 0; i--) {
          final written = bloc.stream.firstWhere(
            (s) => s is HistoryLoaded && s.history.length == i,
          );
          bloc.add(RemoveHistory(-1, bookmark: entries[i]));
          final history = (await written).history;
          expect(
            history.map((b) => b.ref),
            entries.sublist(0, i).map((b) => b.ref),
          );
        }
        expect(await repository.loadHistory(), isEmpty);
        await bloc.close();
      },
    );
  });
}

Map<String, dynamic> castMapForTest(Object? value) =>
    Map<String, dynamic>.from(value as Map);
