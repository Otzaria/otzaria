import 'dart:async';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/book_search_worker.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_match_filter.dart';
import 'package:otzaria/models/books.dart';

import '../../helpers/memory_settings_cache.dart';

class _Files extends Fake implements FileSystemData {
  final started = Completer<void>();
  final next = Completer<Library>();
  @override
  String libraryPath = '.';
  @override
  Future<Library> getLibrary({bool sharePendingReaderMetadata = false}) {
    if (!started.isCompleted) started.complete();
    return next.future;
  }
}

class _Repository extends DataRepository {
  _Repository(FileSystemData files) : super(fileSystemData: files);

  int searches = 0;
  int superseded = 0;
  Completer<void>? searchGate;
  Completer<void>? staleFailureGate;
  String? staleFailureQuery;

  @override
  Future<BooksAndCategoriesSearch> findBooksAndCategories(
    String query,
    Category? category, {
    List<String>? topics,
    bool includeOtzar = false,
    bool includeHebrewBooks = false,
    bool includeLocalHebrewBooks = true,
    List<Book> extraBooks = const [],
    bool extraBooksOnly = false,
    Set<String> hiddenHebrewBookIds = const {},
    bool sortByRatio = true,
    Object? supersedeKey,
    bool reuseCatalog = false,
  }) async {
    searches++;
    if (query == staleFailureQuery) {
      await staleFailureGate!.future;
      throw StateError('Delayed failure from a superseded search');
    }
    final BooksAndCategoriesSearch found;
    try {
      found = await super.findBooksAndCategories(
        query,
        category,
        topics: topics,
        includeOtzar: includeOtzar,
        includeHebrewBooks: includeHebrewBooks,
        includeLocalHebrewBooks: includeLocalHebrewBooks,
        extraBooks: extraBooks,
        extraBooksOnly: extraBooksOnly,
        hiddenHebrewBookIds: hiddenHebrewBookIds,
        sortByRatio: sortByRatio,
        supersedeKey: supersedeKey,
        reuseCatalog: reuseCatalog,
      );
    } on BookSearchSupersededException {
      superseded++;
      rethrow;
    }
    await searchGate?.future;
    return found;
  }
}

class _ReadyIndex extends Fake implements TantivyDataProvider {
  @override
  Future<bool> reopenIndex({bool force = false}) async => true;
}

class _Store extends HiddenLibraryStore {
  @override
  HiddenLibrarySelection load() => const HiddenLibrarySelection();
}

Library _library() {
  final root = Library(categories: []);
  for (final name in ['מבחן א', 'מבחן ב']) {
    root.subCategories.add(
      Category(
        title: name,
        description: '',
        shortDescription: '',
        order: 1,
        subCategories: [],
        books: [TextBook(title: '$name ספר')],
        parent: root,
      ),
    );
  }
  return root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LibraryBloc bloc;
  late _Files files;
  late _Repository repo;
  late Library before;
  late TantivyDataProvider previous;
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    files = _Files();
    before = _library();
    previous = TantivyDataProvider.instance;
    TantivyDataProvider.instance = _ReadyIndex();
    repo = _Repository(files)
      ..library = Future.value(before)
      ..localHebrewBooks = Future.value(const []);
    bloc = LibraryBloc(repository: repo, hiddenStore: _Store());
    bloc.emit(LibraryState(library: before, currentCategory: before));
    final done = bloc.stream.firstWhere(
      (s) => s.searchResults != null && !s.isSearching,
    );
    bloc.add(const UpdateSearchQuery('מבחן'));
    bloc.add(const SearchBooks(showLocalHebrewBooks: false));
    await done;
  });
  tearDown(() async {
    final gate = repo.searchGate;
    if (gate != null && !gate.isCompleted) gate.complete();
    final stale = repo.staleFailureGate;
    if (stale != null && !stale.isCompleted) stale.complete();
    await bloc.close();
    repo.bookSearchWorkerForTesting.dispose();
    TantivyDataProvider.instance = previous;
  });
  Future<void> navigate() async {
    final done = bloc.stream.firstWhere(
      (s) => identical(s.currentCategory, before.subCategories.last),
    );
    bloc.add(NavigateToCategory(before.subCategories.last));
    await done;
    expect(bloc.state.searchResults, isNull);
  }

  test('רענון אותה שאילתה שומר סינון תיקיות גם בתצוגה המקדימה', () async {
    final filtered = bloc.stream.firstWhere(
      (state) =>
          state.selectedMatchFilters.contains(LibraryMatchFilter.folders),
    );
    bloc.add(const SelectMatchFilters({LibraryMatchFilter.folders}));
    expect((await filtered).previewBook, isNull);

    final done = bloc.stream.firstWhere(
      (state) => state.searchResults != null && !state.isSearching,
    );
    bloc.add(const SearchBooks(showLocalHebrewBooks: false));
    final refreshed = await done;
    expect(refreshed.selectedMatchFilters, {LibraryMatchFilter.folders});
    expect(refreshed.previewBook, isNull);
  });

  test('failure from an older search does not replace newer results', () async {
    final failure = repo.staleFailureGate = Completer<void>();
    repo.staleFailureQuery = 'חיפוש ישן';

    final oldStarted = bloc.stream.firstWhere(
      (state) => state.searchQuery == 'חיפוש ישן' && state.isSearching,
    );
    bloc.add(const UpdateSearchQuery('חיפוש ישן'));
    bloc.add(const SearchBooks(showLocalHebrewBooks: false));
    await oldStarted;

    final newFinished = bloc.stream.firstWhere(
      (state) =>
          state.searchQuery == 'מבחן ב' &&
          !state.isSearching &&
          state.searchResults != null,
    );
    bloc.add(const UpdateSearchQuery('מבחן ב'));
    bloc.add(const SearchBooks(showLocalHebrewBooks: false));
    await newFinished;

    failure.complete();
    // Let the older future resume and its catch handler run.
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(bloc.state.error, isNull);
    expect(bloc.state.searchQuery, 'מבחן ב');
    expect(bloc.state.searchResults!.first.title, 'מבחן ב ספר');
    expect(bloc.state.isSearching, isFalse);
  });

  test('stale failure after editing query keeps search results', () async {
    final previousResults = bloc.state.searchResults;
    final previousCategories = bloc.state.searchCategoryResults;
    final previousPreview = bloc.state.previewBook;
    expect(previousResults, isNotNull);
    expect(previousCategories, isNotNull);

    final failure = repo.staleFailureGate = Completer<void>();
    repo.staleFailureQuery = 'חיפוש ישן';

    final started = bloc.stream.firstWhere(
      (state) => state.searchQuery == 'חיפוש ישן' && state.isSearching,
    );
    bloc.add(const UpdateSearchQuery('חיפוש ישן'));
    bloc.add(const SearchBooks(showLocalHebrewBooks: false));
    await started.timeout(const Duration(seconds: 2));

    final edited = bloc.stream.firstWhere(
      (state) => state.searchQuery == 'שאילתה חדשה' && state.isSearching,
    );
    bloc.add(const UpdateSearchQuery('שאילתה חדשה'));
    await edited.timeout(const Duration(seconds: 2));
    expect(repo.searches, 2);

    final stopped = bloc.stream.firstWhere(
      (state) => state.searchQuery == 'שאילתה חדשה' && !state.isSearching,
    );
    failure.complete();
    final state = await stopped.timeout(const Duration(seconds: 2));

    expect(state.error, isNull);
    expect(state.searchQuery, 'שאילתה חדשה');
    expect(state.searchResults, same(previousResults));
    expect(state.searchCategoryResults, same(previousCategories));
    expect(state.previewBook, same(previousPreview));
    expect(repo.searches, 2);
  });

  test('failure from the current search still reports an error', () async {
    final failure = repo.staleFailureGate = Completer<void>();
    repo.staleFailureQuery = 'חיפוש נכשל';

    final started = bloc.stream.firstWhere(
      (state) => state.searchQuery == 'חיפוש נכשל' && state.isSearching,
    );
    bloc.add(const UpdateSearchQuery('חיפוש נכשל'));
    bloc.add(const SearchBooks(showLocalHebrewBooks: false));
    await started.timeout(const Duration(seconds: 2));

    final failed = bloc.stream.firstWhere(
      (state) =>
          state.searchQuery == 'חיפוש נכשל' &&
          !state.isSearching &&
          state.error != null,
    );
    failure.complete();
    final state = await failed.timeout(const Duration(seconds: 2));

    expect(state.searchQuery, 'חיפוש נכשל');
    expect(state.error, isNotNull);
    expect(state.searchResults, isNull);
    expect(state.searchCategoryResults, isNull);
  });

  test('איתור שהוחלף באיתור חדש אינו מציג שגיאה', () async {
    final states = <LibraryState>[];
    final sub = bloc.stream.listen(states.add);
    final done = bloc.stream.firstWhere(
      (s) =>
          s.searchQuery == 'מבחן ב' &&
          s.searchResults != null &&
          !s.isSearching,
    );
    bloc.add(const UpdateSearchQuery('מבחן א'));
    bloc.add(const SearchBooks(showLocalHebrewBooks: false));
    bloc.add(const UpdateSearchQuery('מבחן ב'));
    bloc.add(const SearchBooks(showLocalHebrewBooks: false));
    final last = await done;
    await sub.cancel();

    expect(repo.superseded, 1);
    expect(states.where((s) => s.error != null), isEmpty);
    expect(last.searchResults!.first.title, 'מבחן ב ספר');
  });
  test(
    'ניווט בזמן רענון משאיר את תיקיית היעד בלי תוצאות איתור',
    () async {
      bloc.add(const RefreshLibrary(source: RefreshSource.customFoldersScan));
      await files.started.future;
      await navigate();
      final done = bloc.stream.firstWhere((s) => !s.isLoading);
      files.next.complete(_library());
      await done;
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(bloc.state.currentCategory?.title, 'מבחן ב');
      expect(bloc.state.searchQuery, 'מבחן');
      expect(bloc.state.searchResults, isNull);
      expect(repo.searches, 1);
    },
  );
  test(
    'ניווט בזמן שינוי הסתרות משאיר את תיקיית היעד בלי תוצאות איתור',
    () async {
      repo.library = files.next.future;
      bloc.add(const HiddenBooksChanged());
      await Future<void>.delayed(Duration.zero);
      await navigate();
      final done = bloc.stream.firstWhere((s) => !identical(s.library, before));
      files.next.complete(_library());
      await done;
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(bloc.state.currentCategory?.title, 'מבחן ב');
      expect(bloc.state.searchQuery, 'מבחן');
      expect(bloc.state.searchResults, isNull);
      expect(repo.searches, 1);
    },
  );
  test(
    'כשל ברענון אינו מריץ איתור שמוחק את השגיאה',
    () async {
      bloc.add(
        const RefreshLibrary(
          source: RefreshSource.customFoldersScan,
          requestIds: {7},
        ),
      );
      await files.started.future;
      final done = bloc.stream.firstWhere(
        (s) => s.failedRefreshRequestIds != null,
      );
      files.next.completeError(StateError('catalog failed'));
      expect((await done).error, isNotNull);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(bloc.state.error, isNotNull);
      expect(repo.searches, 1);
    },
  );

  test('עדכון ספק חיצוני משאיר סינון פעיל לפי מחבר', () async {
    const author = 'מחבר לדוגמה';
    final book = TextBook(title: 'ספר בספרייה', author: author);
    before.subCategories.first.books.add(book);
    final filtered = bloc.stream.firstWhere((s) => s.authorFilter == author);
    bloc.add(const ShowAuthorBooks(author));
    await filtered;

    bloc.add(const ExternalBooksChanged());
    await Future<void>.delayed(Duration.zero);

    expect(bloc.state.authorFilter, author);
    expect(bloc.state.searchResults, [book]);
    expect(repo.searches, 1);
  });

  for (final hidden in [false, true]) {
    final change = hidden ? 'שינוי הסתרות' : 'רענון';

    Future<void> startChange() async {
      if (hidden) {
        repo.library = files.next.future;
        bloc.add(const HiddenBooksChanged());
        await Future<void>.delayed(Duration.zero);
      } else {
        bloc.add(const RefreshLibrary(source: RefreshSource.customFoldersScan));
        await files.started.future;
      }
    }

    Future<void> finishChange() async {
      final done = bloc.stream.firstWhere((s) => !identical(s.library, before));
      files.next.complete(_library());
      await done;
    }

    test('$change בזמן איתור פעיל מעדכן את התוצאות', () async {
      await startChange();
      final searched = bloc.stream.firstWhere(
        (s) =>
            !identical(s.library, before) &&
            s.searchResults != null &&
            !s.isSearching,
      );
      final after = _library();
      after.subCategories.last.books.clear();
      files.next.complete(after);
      final state = await searched;
      expect(state.searchResults!.map((b) => b.title), ['מבחן א ספר']);
      expect(repo.searches, 2);
    });

    test('$change מעדכן סינון פעיל לפי מחבר על העץ החדש', () async {
      const author = 'מחבר לדוגמה';
      before.subCategories.first.books.add(
        TextBook(title: 'ספר ישן', author: author),
      );
      final filtered = bloc.stream.firstWhere((s) => s.authorFilter == author);
      bloc.add(const ShowAuthorBooks(author));
      expect((await filtered).searchResults!.single.title, 'ספר ישן');

      await startChange();
      final changed = bloc.stream.firstWhere(
        (s) => !identical(s.library, before),
      );
      final after = _library();
      final newBook = TextBook(
        title: 'ספר חדש',
        author: '$author, מחבר נוסף',
        authorNames: const [author, 'מחבר נוסף'],
      );
      after.subCategories.last.books.add(newBook);
      files.next.complete(after);
      await changed;
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state.authorFilter, author);
      expect(bloc.state.searchResults, [newBook]);
      expect(bloc.state.previewBook, same(newBook));
      expect(repo.searches, 1);
    });

    test('ניקוי האיתור בזמן $change אינו מחזיר תוצאות', () async {
      await startChange();
      final cleared = bloc.stream.firstWhere(
        (s) => s.searchResults == null && s.searchQuery == '' && !s.isSearching,
      );
      bloc.add(const UpdateSearchQuery(''));
      bloc.add(const SearchBooks());
      await cleared;
      await finishChange();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(bloc.state.searchQuery, isEmpty);
      expect(bloc.state.searchResults, isNull);
      expect(repo.searches, 1);
    });

    test('איתור חדש בזמן $change משתמש בשאילתה ובאפשרויות העדכניות', () async {
      await startChange();
      final updated = bloc.stream.firstWhere(
        (s) =>
            s.searchQuery == 'נוסף' &&
            !s.isSearching &&
            s.searchResults != null,
      );
      final pluginBook = TextBook(title: 'נוסף מתוסף');
      bloc.add(const UpdateSearchQuery('נוסף'));
      bloc.add(
        SearchBooks(showLocalHebrewBooks: false, extraBooks: [pluginBook]),
      );
      await updated;
      final searched = bloc.stream.firstWhere(
        (s) =>
            !identical(s.library, before) &&
            s.searchResults != null &&
            !s.isSearching,
      );
      await finishChange();
      final state = await searched;
      expect(state.searchQuery, 'נוסף');
      expect(state.searchResults, [pluginBook]);
      expect(repo.searches, 3);
    });

    for (final sameCategory in [false, true]) {
      test(
        'ניווט ${sameCategory ? "לאותה תיקייה" : "למעלה"} בזמן איתור ו$change מבטל את האיתור',
        () async {
          if (!sameCategory) {
            await navigate();
          }
          repo.searchGate = Completer<void>();
          final searching = bloc.stream.firstWhere((s) => s.isSearching);
          bloc.add(const SearchBooks(showLocalHebrewBooks: false));
          await searching;
          await startChange();
          bloc.add(sameCategory ? NavigateToCategory(before) : NavigateUp());
          await Future<void>.delayed(Duration.zero);
          expect(bloc.state.isSearching, isFalse);
          await finishChange();
          repo.searchGate!.complete();
          await Future<void>.delayed(const Duration(milliseconds: 150));
          expect(bloc.state.currentCategory, same(bloc.state.library));
          expect(bloc.state.searchResults, isNull);
          expect(bloc.state.isSearching, isFalse);
          expect(repo.searches, 2);
        },
      );
    }
  }
}
