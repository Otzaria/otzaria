import 'package:otzaria/data/book_identity.dart';

import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/repository/book_search_worker.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/services/hebrew_books_tree_merge.dart';
import 'package:otzaria/library/hidden/hidden_library_filter.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_match_filter.dart';
import 'package:otzaria/library/models/library_navigation_history.dart';
import 'package:otzaria/library/models/library_search_scope.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/migration/sync/file_sync_service.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/utils/file/zip_extractor_service.dart';

class LibraryBloc extends Bloc<LibraryEvent, LibraryState> {
  final DataRepository _repository;

  /// חנות ההסתרות. ניתנת להחלפה בבדיקות.
  final HiddenLibraryStore hiddenStore;

  /// היסטוריית התיקיות של החלון; מתעדכנת יחד עם מצב הספרייה.
  final navigationHistory = LibraryNavigationHistory();

  int _searchGeneration = 0;
  SearchBooks? _lastSearch;

  /// העץ שהממשק מציג — בלי מה שהמשתמש הסתיר (issue #1448).
  ///
  /// ⚠️ הסינון כאן ולא ב-[DataRepository]: העץ שם משותף עם גשר התוספים ועם
  /// קוד התחזוקה, וההסתרה היא של הממשק בלבד.
  Future<Library> _visibleLibrary() async {
    var pending = _repository.library;
    var base = await pending;
    while (true) {
      final library = await _visibleTreeOf(base);
      final latest = _repository.library;
      if (identical(latest, pending)) return library;
      final latestBase = await latest;
      if (identical(latestBase, base)) return library;
      pending = latest;
      base = latestBase;
    }
  }

  ({Library base, LocalHebrewBooksForTree data, Library merged})?
  _hebrewBooksTree;
  Set<String> _hiddenHebrewBookIds = const {};

  /// ספרי היברובוקס שהמשתמש הסתיר, לחיפוש שנעשה מחוץ ל-bloc.
  Set<String> get hiddenHebrewBookIds => _hiddenHebrewBookIds;

  bool? get _localHebrewBooksPreference => Settings.isInitialized
      ? Settings.getValue<bool>(SettingsRepository.keyShowLocalHebrewBooks)
      : null;

  bool get _showLocalHebrewBooks => _localHebrewBooksPreference ?? true;

  Library _filterVisibleTree(Library library, {Library? withHebrewBooks}) {
    final hidden = hiddenStore.load();
    _hiddenHebrewBookIds = const {};
    if (withHebrewBooks != null && !hidden.isEmpty) {
      final hiddenByCategory = hidden.booksHiddenByCategory(withHebrewBooks);
      _hiddenHebrewBookIds = {
        for (final book in withHebrewBooks.getAllBooks())
          if (book.externalLibraryId case final id?
              when id.startsWith('hb:') &&
                  (hiddenByCategory.contains(book) ||
                      hidden.isBookHidden(book)))
            id,
      };
    }
    return filterHiddenFromLibrary(withHebrewBooks ?? library, hidden);
  }

  /// המיזוג נעשה לפני סינון ההסתרות כדי שהסתרת תיקייה תחול גם על ספריה.
  Future<Library> _visibleTreeOf(Library library) async {
    try {
      while (_showLocalHebrewBooks) {
        final pending = _repository.localHebrewBooksForTree;
        final data = await pending;
        if (!_showLocalHebrewBooks) break;
        if (!identical(pending, _repository.localHebrewBooksForTree)) continue;
        final cached = _hebrewBooksTree;
        final merged =
            cached != null &&
                identical(cached.base, library) &&
                identical(cached.data.books, data.books)
            ? cached.merged
            : mergeHebrewBooksIntoLibrary(library, data.books, data.mapping);
        _hebrewBooksTree = (base: library, data: data, merged: merged);
        return _filterVisibleTree(library, withHebrewBooks: merged);
      }
    } catch (e) {
      developer.log(
        'Merging local HebrewBooks into the tree failed: $e',
        name: 'LibraryBloc',
      );
    }
    _hebrewBooksTree = null;
    return _filterVisibleTree(library);
  }

  /// טוען את העץ הגלוי ומציג את שורש הספרייה במקום התצוגה הקודמת.
  Future<void> _emitLibraryRoot(
    Emitter<LibraryState> emit, {
    String? changedHebrewBooksPath,
    bool deferHebrewBooks = false,
  }) async {
    final library = deferHebrewBooks
        ? _filterVisibleTree(await _repository.library)
        : await _visibleLibrary();
    emit(
      state.copyWith(
        library: library,
        currentCategory: library,
        isLoading: false,
        searchResults: null,
        searchQuery: null,
        clearAuthorFilter: true,
        selectedTopics: null,
        searchScope: const LibrarySearchScope(),
        changedHebrewBooksPath: changedHebrewBooksPath,
      ),
    );
  }

  // קיבוץ רענונים: כשרענון כבר רץ, בקשות נוספות נצברות ומתמזגות לרענון יחיד
  // שרץ בסיום — במקום לבנות מחדש את הקטלוג (~7030 ספרים) לכל בקשה.
  bool _refreshInFlight = false;
  bool _refreshPending = false;
  final Set<String> _pendingChangedKeys = {};
  final Set<int> _pendingRequestIds = {};
  final Set<String> _pendingAttachedSlugs = {};
  RefreshSource _pendingSource = RefreshSource.customFoldersScan;
  bool _pendingUserContentChanged = false;

  LibraryBloc({
    this.hiddenStore = const HiddenLibraryStore(),
    DataRepository? repository,
  }) : _repository = repository ?? DataRepository.instance,
       super(LibraryState.initial()) {
    // בעלייה נשלחים שני LoadLibrary סמוכים (reveal + LibraryBrowser.initState):
    // droppable זורק את השני בזמן הטעינה, וה-guard ב-_onLoadLibrary את הבאים.
    on<LoadLibrary>(_onLoadLibrary, transformer: droppable());
    on<RefreshLibrary>(_onRefreshLibrary);
    on<HiddenBooksChanged>(_onHiddenBooksChanged);
    on<LibraryChangedInOtherWindow>(
      (event, emit) => _rebuildVisibleTree(emit),
    );
    on<ExternalBooksChanged>((event, emit) async {
      // טעינה או רענון פעילים קוראים את המטמון העדכני בעצמם.
      if (state.isLoading) return;
      if (!await _rebuildVisibleTree(emit)) _repeatSearch(_showsSearch);
    });
    on<UpdateLibraryPath>(_onUpdateLibraryPath);
    on<UpdateHebrewBooksPath>(_onUpdateHebrewBooksPath);
    on<RemoveHebrewBooksPath>(_onRemoveHebrewBooksPath);
    on<NavigateToCategory>(_onNavigateToCategory);
    on<NavigateUp>(_onNavigateUp);
    on<TravelLibraryHistory>(_onTravelLibraryHistory);
    on<SearchBooks>(_onSearchBooks);
    on<SelectTopics>(_onSelectTopics);
    on<SelectMatchFilters>(_onSelectMatchFilters);
    on<ShowAuthorBooks>(_onShowAuthorBooks);
    on<SelectSearchAuthor>(_onSelectSearchAuthor);
    on<SelectSearchCategory>(_onSelectSearchCategory);
    on<UpdateSearchQuery>(_onUpdateSearchQuery);
    on<SelectBookForPreview>(_onSelectBookForPreview);
    on<SelectCategoryForPreview>(_onSelectCategoryForPreview);
    _hebrewBooksVisibilitySub = Settings.changes
        .where((key) => key == SettingsRepository.keyShowLocalHebrewBooks)
        .listen((_) {
          if (!isClosed) add(const ExternalBooksChanged());
        });
    _hebrewBooksChangedSub = DataRepository.hebrewBooksChanges.listen((source) {
      if (identical(source, _repository) && !isClosed) {
        add(const ExternalBooksChanged());
      }
    });
    _catalogChangedSub = _catalogChanged.stream.listen((source) {
      if (!identical(source, this) && !isClosed) {
        add(const LibraryChangedInOtherWindow());
      }
    });
  }

  /// חלונות Dart חולקים isolate, את הקטלוג ואת ההסתרות, אבל לא את ה-bloc:
  /// מי שבנה את העץ מחדש מודיע כאן, והשאר קוראים את העץ הטרי.
  static final StreamController<LibraryBloc> _catalogChanged =
      StreamController<LibraryBloc>.broadcast();
  late final StreamSubscription<LibraryBloc> _catalogChangedSub;
  late final StreamSubscription<DataRepository> _hebrewBooksChangedSub;
  late final StreamSubscription<String> _hebrewBooksVisibilitySub;

  void _announceCatalogChanged() => _catalogChanged.add(this);

  /// הורדה שהסתיימה מרעננת את כל החלונות החולקים את הספרייה.
  void notifyHebrewBooksChanged() => _repository.notifyHebrewBooksChanged();

  @override
  void onChange(Change<LibraryState> change) {
    final next = change.nextState;
    final path = next.currentCategory?.path;
    if (path != null) {
      navigationHistory.visit(
        libraryPlaceKey(path, author: next.activeAuthorFilter),
      );
    }
    super.onChange(change);
  }

  @override
  Future<void> close() async {
    await _catalogChangedSub.cancel();
    await _hebrewBooksChangedSub.cancel();
    await _hebrewBooksVisibilitySub.cancel();
    await super.close();
    navigationHistory.dispose();
  }

  Future<void> _onLoadLibrary(
    LoadLibrary event,
    Emitter<LibraryState> emit,
  ) async {
    // טעינה ראשונית בלבד; רענון מפורש נעשה דרך RefreshLibrary.
    if (state.library != null && !state.isLoading) {
      return;
    }
    emit(state.copyWith(isLoading: true));
    try {
      // אין כאן `set library = getLibrary()`: ה-getter הממוטמן משתף בנייה שכבר
      // התחילה, ודריסתו הייתה בונה את הקטלוג פעמיים בעלייה.
      await _emitLibraryRoot(emit, deferHebrewBooks: true);
      if (Settings.isInitialized &&
          _showLocalHebrewBooks &&
          (Settings.getValue<String>(SettingsRepository.keyHebrewBooksPath)
                  ?.isNotEmpty ??
              false)) {
        add(const ExternalBooksChanged());
      }

      // ה-prune כולל I/O סינכרוני כבד (1500ms+ על ה-UI thread) ולכן רץ ברקע;
      // תוצאתו תיראה ברענון הבא של הספרייה או בהפעלה הבאה.
      launchBackgroundLibraryMaintenance(
        _pruneRemovedCustomFoldersIfNeeded,
        onError: (Object e) {
          developer.log('Background prune failed: $e', name: 'LibraryBloc');
        },
      );

      developer.log(
        '📚 LibraryBloc: State emitted with isLoading=false',
        name: 'LibraryBloc',
      );
    } catch (e, stackTrace) {
      developer.log(
        '📚 LibraryBloc: Error loading library: $e',
        name: 'LibraryBloc',
      );
      try {
        ErrorLogFile.appendInBackground(
          title: 'כשל טעינת הספרייה',
          error: e,
          stackTrace: stackTrace,
        );
      } catch (_) {}
      emit(
        state.copyWith(
          error: e.toString(),
          isLoading: false,
        ),
      );
    }
  }

  Future<void> _onHiddenBooksChanged(
    HiddenBooksChanged event,
    Emitter<LibraryState> emit,
  ) async {
    if (await _rebuildVisibleTree(emit)) _announceCatalogChanged();
  }

  /// בונה מחדש את העץ הגלוי מהקטלוג הממוטמן. `false` כשהספרייה טרם נטענה.
  Future<bool> _rebuildVisibleTree(Emitter<LibraryState> emit) async {
    if (state.library == null) return false;
    final library = await _visibleLibrary();
    final hadResults = _showsSearch;
    // כל קטגוריה מיוצגת באובייקט אחר בעץ החדש. מי שמחזיק הפניה לישן ימשיך
    // להציג את הספירה הישנה — לכן גם הקטגוריה הנוכחית וגם זו שבתצוגה
    // המקדימה נפתרות מחדש לפי הנתיב.
    final current =
        _categoryByPath(library, state.currentCategory?.path) ?? library;
    final preview = state.previewCategory == null
        ? null
        : _categoryByPath(library, state.previewCategory!.path);
    final authorResults = _activeAuthorResults(library);
    final previewBook = state.previewBook;
    final previewId = previewBook?.externalLibraryId;
    final hiddenHebrewPreview =
        previewBook is PdfBook &&
        previewId != null &&
        previewId.startsWith('hb:') &&
        (!_showLocalHebrewBooks || _hiddenHebrewBookIds.contains(previewId));
    emit(
      state.copyWith(
        library: library,
        currentCategory: current,
        searchResults: authorResults,
        previewBook: authorResults?.firstOrNull,
        previewCategory: authorResults == null ? preview : null,
        clearPreviewBook:
            authorResults?.isEmpty == true ||
            hiddenHebrewPreview ||
            (preview == null && state.previewCategory != null),
      ),
    );
    _repeatSearch(hadResults);
    return true;
  }

  bool get _showsSearch => state.searchResults != null || state.isSearching;

  String? get _activeAuthorFilter => state.activeAuthorFilter;

  List<Book>? _activeAuthorResults(Library library) {
    final author = _activeAuthorFilter;
    return author == null ? null : _booksByAuthor(library, author);
  }

  // סינון מחבר מחושב עם העץ הגלוי; רק איתור טקסטואלי נשלח שוב לחיפוש.
  void _repeatSearch(bool hadResults) {
    final last = _lastSearch;
    if (hadResults && last != null && _activeAuthorFilter == null) add(last);
  }

  /// מאתר בעץ [library] את הקטגוריה שנתיבה [path]. `null` כשהיא הוסתרה.
  Category? _categoryByPath(Library library, String? path) {
    if (path == null || path == '/') return library;
    for (final category in library.getAllCategories()) {
      if (category.path == path) return category;
    }
    return null;
  }

  Future<void> _onRefreshLibrary(
    RefreshLibrary event,
    Emitter<LibraryState> emit,
  ) async {
    // רענון כבר רץ — נצבור את המטען ונריץ רענון יחיד מאוחד בסיום. general גובר
    // על customFoldersScan כדי שלא נדלג על prune כשמישהו כן צריך אותו.
    if (_refreshInFlight) {
      _refreshPending = true;
      _pendingChangedKeys.addAll(event.changedBookKeys);
      _pendingRequestIds.addAll(event.requestIds);
      _pendingAttachedSlugs.addAll(event.changedAttachedSlugs);
      _pendingUserContentChanged |= event.userContentChanged;
      if (event.source == RefreshSource.general) {
        _pendingSource = RefreshSource.general;
      }
      return;
    }

    _refreshInFlight = true;
    try {
      await _runRefresh(event, emit);
    } finally {
      _refreshInFlight = false;
    }

    if (_refreshPending && !isClosed) {
      final mergedEvent = RefreshLibrary(
        changedBookKeys: Set<String>.from(_pendingChangedKeys),
        source: _pendingSource,
        requestIds: Set<int>.from(_pendingRequestIds),
        changedAttachedSlugs: Set<String>.from(_pendingAttachedSlugs),
        userContentChanged: _pendingUserContentChanged,
      );
      _refreshPending = false;
      _pendingChangedKeys.clear();
      _pendingRequestIds.clear();
      _pendingAttachedSlugs.clear();
      _pendingSource = RefreshSource.customFoldersScan;
      _pendingUserContentChanged = false;
      add(mergedEvent);
    }
  }

  /// הספרים שתוכנם השתנה: לפי מפתח, או כל ספרי מסד מצורף שהקובץ שלו השתנה.
  @visibleForTesting
  static List<Book> booksToReindex(
    Iterable<Book> books, {
    required Set<String> changedBookKeys,
    required Set<String> changedAttachedSlugs,
  }) {
    if (changedBookKeys.isEmpty && changedAttachedSlugs.isEmpty) {
      return const [];
    }
    return [
      for (final book in books)
        if (changedBookKeys.contains(
              BookIdentity.keyOf(book),
            ) ||
            switch (book.source) {
              AttachedBookSource(:final slug) => changedAttachedSlugs.contains(
                slug,
              ),
              _ => false,
            })
          book,
    ];
  }

  /// נתיב הקטגוריה שהאינדוקס צורב ב-facet של הספר. `Category.path` נבנה בהליכה
  /// על העץ וספרי קטגוריה חולקים אותו, ולכן הוא מחושב פעם אחת לכל קטגוריה.
  static String Function(Book) _indexedCategoryPaths() {
    final pathByCategory = <Category, String>{};
    return (book) => switch (book.category) {
      final category? => pathByCategory[category] ??= category.path,
      null => book.categoryPath ?? '',
    };
  }

  Future<void> _runRefresh(
    RefreshLibrary event,
    Emitter<LibraryState> emit,
  ) async {
    emit(
      state.copyWith(
        isLoading: true,
        searchResults: state.searchResults,
        searchCategoryResults: state.searchCategoryResults,
      ),
    );
    try {
      // רק רענון כללי עלול לנבוע מתיקייה אישית שנמחקה — האחרים מדלגים על prune.
      if (event.source == RefreshSource.general) {
        await _pruneRemovedCustomFoldersIfNeeded();
      }

      // צלם את מפתחות הספרים ונתיביהם לפני הרענון לזיהוי ספרים חדשים ומוזזים
      final previousLibrary = await _repository.librarySnapshotForRefresh();
      final pathBefore = _indexedCategoryPaths();
      final pathsBeforeRefresh = <String, String>{
        for (final b in previousLibrary?.getIndexableBooks() ?? const <Book>[])
          BookIdentity.keyOf(b): pathBefore(b),
      };

      final libraryPath = Settings.getValue<String>(
        SettingsRepository.keyLibraryPath,
      );
      if (libraryPath != null) {
        FileSystemData.instance.libraryPath = libraryPath;
      }

      // רענון הספרייה מהמערכת קבצים
      final fullLibrary = await _repository.reloadLibrary();
      DataRepository.instance.invalidateExternalBooksCache();
      // ייבוא, מחיקה וסנכרון תיקיות כותבים ל-user_books.db לפני הרענון.
      FindRefRepository.revalidateUserBooks();
      try {
        // פתיחה מחדש סוגרת את ה-writer. גם אחרי ביטול הריצה עוד יכולה
        // לחתום את הכתיבות שכבר הושלמו.
        if (!IndexingRepository.hasActiveRuns) {
          await TantivyDataProvider.instance.reopenIndex();
        }
      } catch (e) {
        // אם יש בעיה עם פתיחת האינדקס מחדש, נמשיך בלי זה
        // הספרייה עדיין תתרענן אבל החיפוש עלול לא לעבוד עד להפעלה מחדש
        developer.log(
          'Warning: Could not reopen search index',
          name: 'LibraryBloc',
          error: e,
        );
      }

      final indexableBooks = fullLibrary.getIndexableBooks();
      final pathAfter = _indexedCategoryPaths();
      final newBooksToIndex = <Book>[];
      final movedBookKeys = <String>{};
      for (final b in indexableBooks) {
        final key = BookIdentity.keyOf(b);
        final before = pathsBeforeRefresh[key];
        if (before == null) {
          newBooksToIndex.add(b);
        } else if (before != pathAfter(b)) {
          // הנתיב נצרב ב-facet באינדקס: ספר שעבר קטגוריה (למשל במיזוג ספרים
          // אישיים לעץ) לא יימצא בסינון לפי קטגוריה עד שיאונדקס מחדש.
          movedBookKeys.add(key);
        }
      }

      // מיפוי מפתחות הספרים שהשתנו (שדווחו ע"י הקורא) לספרים מהקטלוג הטרי
      final changedBooksToIndex = booksToReindex(
        indexableBooks,
        changedBookKeys: event.changedBookKeys,
        changedAttachedSlugs: event.changedAttachedSlugs,
      );
      movedBookKeys.removeAll(changedBooksToIndex.map(BookIdentity.keyOf));
      final booksToCheckForIndex = booksToReindex(
        indexableBooks,
        changedBookKeys: movedBookKeys,
        changedAttachedSlugs: const {},
      );

      final library = await _visibleLibrary();
      final hadResults = _showsSearch;
      final targetCategory = _findCategoryByPath(
        library,
        _getCurrentCategoryPath(state.currentCategory),
      );

      final authorResults = _activeAuthorResults(library);
      emit(
        state.copyWith(
          library: library,
          currentCategory: targetCategory ?? library,
          isLoading: false,
          searchResults: authorResults,
          previewBook: authorResults?.firstOrNull,
          clearPreviewBook: authorResults?.isEmpty == true,
          newBooksToIndex: newBooksToIndex.isNotEmpty ? newBooksToIndex : null,
          changedBooksToIndex: changedBooksToIndex.isNotEmpty
              ? changedBooksToIndex
              : null,
          booksToCheckForIndex: booksToCheckForIndex.isNotEmpty
              ? booksToCheckForIndex
              : null,
          // רענון שנכשל אינו מדווח requestIds — בקשת reindex לא תרוץ על קטלוג ישן.
          completedRefreshRequestIds: event.requestIds.isNotEmpty
              ? event.requestIds
              : null,
          userContentChanged: event.userContentChanged,
        ),
      );
      _repeatSearch(hadResults);
      _announceCatalogChanged();
    } catch (e, stackTrace) {
      try {
        ErrorLogFile.appendInBackground(
          title: 'כשל רענון הספרייה',
          error: e,
          stackTrace: stackTrace,
        );
      } catch (_) {}
      emit(
        state.copyWith(
          error: e.toString(),
          isLoading: false,
          failedRefreshRequestIds: event.requestIds.isNotEmpty
              ? event.requestIds
              : null,
        ),
      );
    }
  }

  Future<void> _pruneRemovedCustomFoldersIfNeeded() async {
    final sqliteProvider = SqliteDataProvider.instance;
    if (!sqliteProvider.isInitialized) {
      await sqliteProvider.initialize();
    }

    final repository = sqliteProvider.repository;
    if (repository == null) {
      return;
    }

    final customFoldersJson = Settings.getValue<String>(
      SettingsRepository.keyCustomFolders,
    );
    final customFolders = CustomFoldersManager.loadFolders(customFoldersJson);

    // התיקיות המותאמות אישית חיות ב-user_books.db. ה-FileSyncService
    // צריך גישה לשני ה-DBs (seforim לקריאה בלבד, user_books ל-prune).
    final userBooksDbPath = await UserBooksDatabaseHolder.resolveDbPath();
    if (!await File(userBooksDbPath).exists()) {
      return;
    }

    final userBooksRepository =
        await UserBooksDatabaseHolder.instance.repository;
    final syncService = await FileSyncService.getInstance(
      repository,
      userBooksRepository: userBooksRepository,
    );
    if (syncService == null) {
      return;
    }

    await syncService.refreshSourcesAndPruneRemovedCustomFolders(customFolders);
  }

  /// מחזיר את הנתיב של התיקייה הנוכחית
  List<String> _getCurrentCategoryPath(Category? category) {
    if (category == null) return [];

    final path = <String>[];
    Category? current = category;
    final visited = <Category>{}; // למניעת לולאות אינסופיות

    while (current != null &&
        current.parent != null &&
        current.parent != current) {
      // בדיקה שלא ביקרנו כבר בקטגוריה הזו (למניעת לולאה אינסופית)
      if (visited.contains(current)) {
        break;
      }
      visited.add(current);

      path.insert(0, current.pathSegment ?? current.title);
      current = current.parent;
    }

    return path;
  }

  /// מוצא תיקייה לפי נתיב
  Category? _findCategoryByPath(Category rootCategory, List<String> path) {
    if (path.isEmpty) return rootCategory;

    Category current = rootCategory;

    for (final segment in path) {
      final child = current.subCategories
          .where(
            (category) => (category.pathSegment ?? category.title) == segment,
          )
          .firstOrNull;
      if (child == null) break;
      current = child;
    }

    return current;
  }

  /// בדיקה וחילוץ קובץ ZIP אם קיים; false כשהחילוץ נכשל (השגיאה כבר במצב).
  Future<bool> _extractZipIfNeeded(
    String path,
    Emitter<LibraryState> emit,
  ) async {
    final extractionResult =
        await ZipExtractorService.checkAndExtractZipIfNeeded(path);
    if (!extractionResult.success) {
      emit(
        state.copyWith(
          error: extractionResult.errorMessage ?? 'שגיאה בחילוץ קובץ דחוס',
          isLoading: false,
        ),
      );
      return false;
    }
    // אם חולץ קובץ, נמתין רגע
    if (extractionResult.successfullyExtracted) {
      developer.log(
        'ZIP file extracted: ${extractionResult.extractedFileName}',
        name: 'LibraryBloc',
      );
      await Future.delayed(const Duration(milliseconds: 500));
    }
    return true;
  }

  Future<void> _onUpdateLibraryPath(
    UpdateLibraryPath event,
    Emitter<LibraryState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      if (!await _extractZipIfNeeded(event.path, emit)) return;

      await Settings.setValue<String>(
        SettingsRepository.keyLibraryPath,
        event.path,
      );
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        '',
      );
      // ניקוי override Android — DB החדש נמצא ישירות בספרייה
      await Settings.setValue<String>(
        SettingsRepository.keyDbEffectivePath,
        '',
      );
      // האינדקס יושב לצד הספרייה; בלי הצמדה מפורשת getIndexPath נופל ל-fallback
      // ה-legacy וממשיך לכתוב אינדקס במיקום הישן.
      await Settings.setValue<String>(
        SettingsRepository.keyIndexPath,
        p.join(p.dirname(event.path), 'index'),
      );

      FileSystemData.instance.libraryPath = event.path;
      DataRepository.instance.library = FileSystemData.instance.getLibrary();
      DataRepository.instance.invalidateExternalBooksCache();

      // פתיחה מחדש של אינדקס החיפוש
      try {
        await TantivyDataProvider.instance.reopenIndex();
      } catch (e) {
        developer.log(
          'Warning: Could not reopen search index',
          name: 'LibraryBloc',
          error: e,
        );
      }

      await _emitLibraryRoot(emit);
      _announceCatalogChanged();
    } catch (e) {
      emit(
        state.copyWith(
          error: e.toString(),
          isLoading: false,
        ),
      );
    }
  }

  Future<void> _onUpdateHebrewBooksPath(
    UpdateHebrewBooksPath event,
    Emitter<LibraryState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      if (!await _extractZipIfNeeded(event.path, emit)) return;

      await Settings.setValue<String>(
        SettingsRepository.keyHebrewBooksPath,
        event.path,
      );

      // רענון הספרייה כדי לטעון את הספרים החדשים
      DataRepository.instance.library = FileSystemData.instance.getLibrary();
      DataRepository.instance.invalidateExternalBooksCache();

      await _emitLibraryRoot(emit, changedHebrewBooksPath: event.path);
      _announceCatalogChanged();
    } catch (e) {
      emit(
        state.copyWith(
          error: e.toString(),
          isLoading: false,
        ),
      );
    }
  }

  /// הסרת מיקום ספרי היברובוקס
  Future<void> _onRemoveHebrewBooksPath(
    RemoveHebrewBooksPath event,
    Emitter<LibraryState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      // מחיקת הנתיב מההגדרות
      await Settings.setValue<String>(
        SettingsRepository.keyHebrewBooksPath,
        '',
      );

      // רענון הספרייה כדי להסיר את ספרי היברובוקס
      DataRepository.instance.library = FileSystemData.instance.getLibrary();
      DataRepository.instance.invalidateExternalBooksCache();

      await _emitLibraryRoot(emit, changedHebrewBooksPath: '');
      _announceCatalogChanged();

      developer.log(
        'Hebrew books path removed successfully',
        name: 'LibraryBloc',
      );
    } catch (e) {
      emit(
        state.copyWith(
          error: e.toString(),
          isLoading: false,
        ),
      );
    }
  }

  void _onNavigateToCategory(
    NavigateToCategory event,
    Emitter<LibraryState> emit,
  ) {
    final library = state.library;
    if (library == null) return;
    final category = _categoryByPath(library, event.category.path);
    if (category == null) return;

    _searchGeneration++;
    // גם "בית" בתיקייה שכבר פתוחה מחזיר את התצוגה המקדימה אליה (#4626).
    emit(
      state.copyWith(
        currentCategory: category,
        searchQuery: null,
        searchResults: null,
        clearAuthorFilter: true,
        searchScope: const LibrarySearchScope(),
        isSearching: false,
        selectedTopics: null,
        previewCategory: category,
      ),
    );
  }

  void _onTravelLibraryHistory(
    TravelLibraryHistory event,
    Emitter<LibraryState> emit,
  ) {
    final library = state.library;
    if (library == null || state.currentCategory == null) return;
    Category? category;
    String? author;
    bool exists(String key) {
      final place = parseLibraryPlaceKey(key);
      category = _historyCategoryAtPath(library, place.path);
      author = place.author;
      return category != null &&
          (author == null || _booksByAuthor(library, author!).isNotEmpty);
    }

    final key = event.forward
        ? navigationHistory.forward(isAvailable: exists)
        : navigationHistory.back(isAvailable: exists);
    if (key == null) return;
    if (author == null) {
      _onNavigateToCategory(NavigateToCategory(category!), emit);
      return;
    }
    _searchGeneration++;
    emit(_authorBooksState(library, author!, category: category));
  }

  Category? _historyCategoryAtPath(Library library, String path) {
    Category category = library;
    for (final segment in path.split('/').where((part) => part.isNotEmpty)) {
      final child = category.subCategories
          .where((sub) => (sub.pathSegment ?? sub.title) == segment)
          .firstOrNull;
      if (child == null) return null;
      category = child;
    }
    return category;
  }

  void _onNavigateUp(
    NavigateUp event,
    Emitter<LibraryState> emit,
  ) {
    final currentCategory = state.currentCategory;
    final parent = currentCategory?.parent;
    if (parent == null || identical(parent, currentCategory)) return;
    _searchGeneration++;

    emit(
      state.copyWith(
        currentCategory: parent,
        searchQuery: null,
        searchResults: null,
        clearAuthorFilter: true,
        searchScope: const LibrarySearchScope(),
        isSearching: false,
        selectedTopics: null,
        previewCategory: parent,
      ),
    );
  }

  void _onUpdateSearchQuery(
    UpdateSearchQuery event,
    Emitter<LibraryState> emit,
  ) {
    emit(
      state.copyWith(
        searchQuery: event.query,
        clearAuthorFilter: event.query.isNotEmpty,
        searchScope: event.query.trim().isEmpty
            ? const LibrarySearchScope()
            : null,
        selectedMatchFilters: event.query == state.searchQuery
            ? null
            : const {},
        searchResults: state.searchResults,
        searchCategoryResults: state.searchCategoryResults,
      ),
    );
  }

  Future<void> _onSearchBooks(
    SearchBooks event,
    Emitter<LibraryState> emit,
  ) async {
    // חיפוש שנשלח לפני שחזור המחבר לא יכול להחליף את התצוגה ששוחזרה.
    if (_activeAuthorFilter != null) return;
    _lastSearch = event;
    final searchGeneration = ++_searchGeneration;
    if (state.searchQuery == null || state.searchQuery!.length < 3) {
      emit(
        state.copyWith(
          searchResults: null,
          clearAuthorFilter: true,
          searchScope: (state.searchQuery?.trim().isEmpty ?? true)
              ? const LibrarySearchScope()
              : null,
          isSearching: false,
          previewCategory: state.searchResults == null
              ? null
              : state.currentCategory,
        ),
      );
      return;
    }

    final query = state.searchQuery!;
    final category = state.currentCategory;
    try {
      final includeOtzar = event.showOtzarHachochma ?? false;
      final includeHebrewBooks = event.showHebrewBooks ?? false;
      final includeLocalHebrewBooks =
          _localHebrewBooksPreference ?? event.showLocalHebrewBooks ?? true;

      emit(
        state.copyWith(
          isSearching: true,
          searchResults: state.searchResults,
          searchCategoryResults: state.searchCategoryResults,
          clearAuthorFilter: true,
        ),
      );

      // החיפוש מחזיר את כל ההתאמות; סינון הקטגוריות נעשה מקומית בתצוגה בלבד.
      final found = await _repository.findBooksAndCategories(
        query,
        category,
        includeOtzar: includeOtzar,
        includeHebrewBooks: includeHebrewBooks,
        includeLocalHebrewBooks: includeLocalHebrewBooks,
        extraBooks: event.extraBooks,
        extraBooksOnly: event.extraBooksOnly,
        hiddenHebrewBookIds: _hiddenHebrewBookIds,
        supersedeKey: this,
        reuseCatalog: true,
      );
      final results = found.books;

      if (searchGeneration != _searchGeneration ||
          state.searchQuery != query ||
          state.currentCategory != category) {
        // אם אין חיפוש חדש שעקף (אותה גנרציה), נאפס את דגל הטעינה
        // כדי שלא יישאר תקוע (למשל אחרי NavigateToCategory מבלי SearchBooks).
        if (searchGeneration == _searchGeneration) {
          emit(
            state.copyWith(
              isSearching: false,
              searchResults: state.searchResults,
              searchCategoryResults: state.searchCategoryResults,
            ),
          );
        }
        return;
      }

      final next = state.copyWith(
        searchResults: results,
        searchCategoryResults: found.categories,
        searchMatchKinds: found.bookMatchKinds,
        selectedMatchFilters: state.selectedMatchFilters.intersection(
          LibraryMatchFilter.present(
            found.bookMatchKinds.values,
            hasFolders: found.categories.isNotEmpty,
          ),
        ),
        isSearching: false,
      );
      _emitSearchPreview(emit, next, keepPreview: event.keepPreview);
    } on BookSearchSupersededException {
      // החיפוש החדש שהחליף אותו הוא שיעדכן את המצב.
    } catch (e, stackTrace) {
      // An outdated request must not clear a newer search, nor record a
      // misleading failure for a query the user is no longer viewing.
      if (searchGeneration != _searchGeneration ||
          state.searchQuery != query ||
          state.currentCategory != category) {
        if (searchGeneration == _searchGeneration) {
          emit(
            state.copyWith(
              isSearching: false,
              searchResults: state.searchResults,
              searchCategoryResults: state.searchCategoryResults,
            ),
          );
        }
        return;
      }
      // בלי רישום ליומן, כשל בחיפוש הספרייה (issue #1012) אינו משאיר
      // עקבות לאבחון — errors.txt נשאר ריק.
      try {
        ErrorLogFile.appendInBackground(
          title: 'כשל חיפוש בספרייה',
          error: e,
          stackTrace: stackTrace,
          details: {'query': query},
        );
      } catch (_) {}
      emit(
        state.copyWith(
          error: e.toString(),
          searchResults: null,
          isSearching: false,
        ),
      );
    }
  }

  void _onShowAuthorBooks(
    ShowAuthorBooks event,
    Emitter<LibraryState> emit,
  ) {
    final author = event.author?.trim() ?? '';
    final library = state.library;
    _searchGeneration++;
    if (author.isEmpty || library == null) {
      emit(
        state.copyWith(
          clearAuthorFilter: true,
          searchScope: const LibrarySearchScope(),
          isSearching: false,
        ),
      );
      return;
    }
    emit(_authorBooksState(library, author));
  }

  LibraryState _authorBooksState(
    Library library,
    String author, {
    Category? category,
  }) {
    final books = _booksByAuthor(library, author);
    return state.copyWith(
      currentCategory: category,
      searchQuery: '',
      searchResults: books,
      searchCategoryResults: const [],
      authorFilter: author,
      searchScope: const LibrarySearchScope(),
      selectedTopics: const [],
      selectedMatchFilters: const {},
      isSearching: false,
      previewBook: books.firstOrNull,
      clearPreviewBook: books.isEmpty,
    );
  }

  List<Book> _booksByAuthor(Library library, String author) => library
      .getAllBooks()
      .where(
        (book) => book.authors.any(
          (name) => name == author || name.trim() == author,
        ),
      )
      .toList();

  void _onSelectSearchAuthor(
    SelectSearchAuthor event,
    Emitter<LibraryState> emit,
  ) => _emitSearchScope(emit, state.searchScope.withAuthor(event.author));

  void _onSelectSearchCategory(
    SelectSearchCategory event,
    Emitter<LibraryState> emit,
  ) => _emitSearchScope(emit, state.searchScope.withCategory(event.category));

  void _emitSearchScope(
    Emitter<LibraryState> emit,
    LibrarySearchScope scope,
  ) => _emitSearchPreview(
    emit,
    state.copyWith(
      searchScope: scope,
      searchResults: state.searchResults,
      searchCategoryResults: state.searchCategoryResults,
    ),
    keepPreview: true,
  );

  void _onSelectTopics(
    SelectTopics event,
    Emitter<LibraryState> emit,
  ) => _emitFilteredPreview(
    emit,
    topics: event.topics,
    filters: state.selectedMatchFilters,
  );

  void _onSelectMatchFilters(
    SelectMatchFilters event,
    Emitter<LibraryState> emit,
  ) => _emitFilteredPreview(
    emit,
    topics: state.selectedTopics ?? const [],
    filters: event.filters,
  );

  void _emitFilteredPreview(
    Emitter<LibraryState> emit, {
    required List<String> topics,
    required Set<LibraryMatchFilter> filters,
  }) => _emitSearchPreview(
    emit,
    state.copyWith(
      selectedTopics: topics,
      selectedMatchFilters: filters,
      searchResults: state.searchResults,
      searchCategoryResults: state.searchCategoryResults,
    ),
  );

  void _emitSearchPreview(
    Emitter<LibraryState> emit,
    LibraryState next, {
    bool keepPreview = false,
  }) {
    final results = next.searchResults;
    final previous = next.previewBook;
    if (keepPreview &&
        previous != null &&
        next.matchesSearchBook(previous) &&
        (results?.contains(previous) ?? false)) {
      emit(next);
      return;
    }

    Book? preview;
    for (final book in results ?? const <Book>[]) {
      if (!next.matchesSearchBook(book)) continue;
      preview ??= book;
      if (book is TextBook) {
        preview = book;
        break;
      }
    }
    emit(
      next.copyWith(
        searchResults: results,
        searchCategoryResults: next.searchCategoryResults,
        previewBook: preview,
        clearPreviewBook:
            (results != null &&
                previous != null &&
                preview == null &&
                (next.searchScope.isActive ||
                    next.selectedMatchFilters.isNotEmpty ||
                    (next.selectedTopics?.isNotEmpty ?? false))) ||
            (preview == null &&
                next.previewCategory != null &&
                !next.searchScope.matchesCategory(next.previewCategory!)),
      ),
    );
  }

  void _onSelectBookForPreview(
    SelectBookForPreview event,
    Emitter<LibraryState> emit,
  ) {
    emit(
      state.copyWith(
        previewBook: event.book,
        searchResults: state.searchResults,
        searchCategoryResults: state.searchCategoryResults,
      ),
    );
  }

  void _onSelectCategoryForPreview(
    SelectCategoryForPreview event,
    Emitter<LibraryState> emit,
  ) {
    emit(
      state.copyWith(
        previewCategory: event.category,
        searchResults: state.searchResults,
        searchCategoryResults: state.searchCategoryResults,
      ),
    );
  }
}

@visibleForTesting
void launchBackgroundLibraryMaintenance(
  Future<void> Function() task, {
  void Function(Object error)? onError,
}) {
  unawaited(
    task().catchError((Object error) {
      onError?.call(error);
    }),
  );
}
