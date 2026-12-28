import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:otzaria/book_aliases/book_aliases.dart';
import 'package:otzaria/book_common/utils/category_settings_utils.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/cache/generation_cache.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/book_search_worker.dart';
import 'package:otzaria/data/repository/book_title_search_diagnostics.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/find_ref/book_name_match.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/library/models/library.dart';

/// מרכז את הגישה לנתוני הספרייה ממסד הנתונים וממערכת הקבצים.
class DataRepository {
  /// Handles file system operations like reading book texts and metadata
  final FileSystemData _fileSystemData;

  /// Singleton instance of the DataRepository
  static DataRepository? _singleton;

  /// Provides access to the singleton instance
  static DataRepository get instance => _singleton ??= DataRepository();

  /// ההעברה שממתינה לקטלוג הפעיל, בלי לאתחל את המאגר או להתחיל טעינה.
  static Future<void>? get activeCategorySettingsMigration =>
      _singleton?._categorySettingsMigration;

  /// כמה חיפוש בספרייה ממתין לכינויי המסדים המצורפים לפני שהוא ממשיך בלעדיהם.
  @visibleForTesting
  static Duration attachedAcronymsWait = const Duration(milliseconds: 300);

  Future<Library>? _libraryFuture;
  Library? _lastSuccessfulLibrary;
  Future<void>? _categorySettingsMigration;

  @visibleForTesting
  Future<Library>? get cachedLibraryFutureForTesting => _libraryFuture;

  /// מזהה את טעינת הקטלוג הנוכחית בלי להתחיל טעינה.
  Object? get libraryCacheIdentity => _libraryFuture;

  /// הקטלוג האחרון שהושלם בהצלחה, גם אם בנייה חדשה יותר נכשלה.
  Library? get lastSuccessfulLibrary => _lastSuccessfulLibrary;
  Future<Library> get library =>
      _libraryFuture ??= _trackLibraryFuture(_getLibrary());
  set library(Future<Library> value) {
    _bookSearchCatalog = null;
    _libraryFuture = _trackLibraryFuture(value);
  }

  /// ממתין לבנייה פעילה, או מחזיר את הקטלוג האחרון שהצליח אחרי כשל.
  Future<Library?> librarySnapshotForRefresh() async {
    final current = _libraryFuture;
    if (current == null) return _lastSuccessfulLibrary;
    try {
      return await current;
    } on Object {
      return _lastSuccessfulLibrary;
    }
  }

  Future<Library> _trackLibraryFuture(Future<Library> future) {
    late final Future<Library> tracked;
    tracked = future.then<Library>(
      (library) {
        if (identical(_libraryFuture, tracked)) {
          _lastSuccessfulLibrary = library;
        }
        return library;
      },
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_libraryFuture, tracked)) _libraryFuture = null;
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
    late final Future<void> migration;
    migration = tracked
        .then<void>((library) async {
          if (identical(_libraryFuture, tracked)) {
            await migrateNameOnlyCategorySettings(library);
          }
        }, onError: (Object _, StackTrace _) {})
        .whenComplete(() {
          if (identical(_categorySettingsMigration, migration)) {
            _categorySettingsMigration = null;
          }
        });
    _categorySettingsMigration = migration;
    return tracked;
  }

  /// לאחר החלפת נתיב ספרייה, הקריאה הבאה חייבת לבנות את העץ מהנתיב החדש.
  void invalidateLibraryCache() {
    _libraryFuture = null;
    _lastSuccessfulLibrary = null;
    _categorySettingsMigration = null;
    _bookSearchCatalog = null;
    _bookSearchWorker.dispose();
  }

  final BookSearchWorker _bookSearchWorker = BookSearchWorker();
  _BookSearchCatalog? _bookSearchCatalog;
  final Map<Object, Object> _pendingBookSearches = {};

  @visibleForTesting
  BookSearchWorker get bookSearchWorkerForTesting => _bookSearchWorker;

  // הקטלוגים החיצוניים נטענים רק בחיפוש כדי שלא יעכבו את העלייה.
  Future<List<Book>>? _hebrewBooksFuture;
  Future<List<Book>>? _localHebrewBooksFuture;
  Future<List<ExternalLibraryBook>>? _otzarBooksFuture;
  Future<List<Book>> get hebrewBooks => _hebrewBooksFuture ??= getHebrewBooks();

  /// ספרי היברובוקס שקיים להם PDF מקומי (כ-[PdfBook]). נחשבים מקומיים
  /// ומוצגים בחיפוש גם כשהצגת ספרים חיצוניים כבויה.
  Future<List<Book>> get localHebrewBooks =>
      _localHebrewBooksFuture ??= _localHebrewBooksScan.then((s) => s.books);

  Future<LocalHebrewBooksForTree>? _localHebrewBooksForTree;

  /// כל החלונות משתמשים באותה סריקה ובאותה שאילתת מיפוי.
  Future<LocalHebrewBooksForTree> get localHebrewBooksForTree =>
      _localHebrewBooksForTree ??= localHebrewBooks.then((result) async {
        final books = result.whereType<PdfBook>().toList();
        final mapping = await ExternalCatalogRepository.instance
            .getOtzariaMappingsForHebrewBookIds(
              books.map((book) => book.id).nonNulls,
            );
        return (books: books, mapping: mapping);
      });

  static final _hebrewBooksChanges =
      StreamController<DataRepository>.broadcast();
  static Stream<DataRepository> get hebrewBooksChanges =>
      _hebrewBooksChanges.stream;

  /// שינוי בתיקייה המקומית או בקטלוג שצריך להשתקף בכל חלונות הספרייה.
  void notifyHebrewBooksChanged({bool catalogUpdated = false}) {
    if (catalogUpdated) {
      invalidateExternalBooksCache();
    } else {
      invalidateHebrewBooksCache();
    }
    _hebrewBooksChanges.add(this);
  }

  /// קובצי PDF בתיקיית היברובוקס שלא זוהו — מאותה סריקה של [localHebrewBooks].
  Future<int> get unrecognizedHebrewBooksPdfCount =>
      _localHebrewBooksScan.then((s) => s.unrecognizedPdfCount);

  Future<LocalHebrewBooksScan>? _localHebrewBooksScanFuture;
  Future<LocalHebrewBooksScan> get _localHebrewBooksScan =>
      _localHebrewBooksScanFuture ??= FileSystemData.scanLocalHebrewBooks();

  @visibleForTesting
  set localHebrewBooksScan(Future<LocalHebrewBooksScan> value) =>
      _localHebrewBooksScanFuture = value;

  @visibleForTesting
  set localHebrewBooks(Future<List<Book>> value) {
    _localHebrewBooksFuture = value;
    _localHebrewBooksForTree = null;
  }

  Future<List<ExternalLibraryBook>> get otzarBooks =>
      _otzarBooksFuture ??= getOtzarBooks();

  /// Invalidates cached external books so they are re-fetched on next access.
  /// Call this when the library is refreshed.
  void invalidateExternalBooksCache() {
    invalidateHebrewBooksCache();
    _otzarBooksFuture = null;
  }

  /// סריקה מחדש של קובצי היברובוקס המקומיים בלבד (למשל אחרי הורדה).
  void invalidateHebrewBooksCache() {
    _hebrewBooksFuture = null;
    _localHebrewBooksFuture = null;
    _localHebrewBooksScanFuture = null;
    _localHebrewBooksForTree = null;
    _bookSearchCatalog = null;
  }

  DataRepository({FileSystemData? fileSystemData})
    : _fileSystemData = fileSystemData ?? FileSystemData.instance;

  /// בונה מחדש את הקטלוג ומעדכן את ה-Future המשותף.
  Future<Library> reloadLibrary() {
    library = _fileSystemData.getLibrary();
    return library;
  }

  /// Retrieves the complete library metadata including all available books
  ///
  /// Returns a [Future] that completes with a [Library] object containing
  /// the full library structure and metadata
  Future<Library> _getLibrary() async {
    return _fileSystemData.getLibrary(sharePendingReaderMetadata: true);
  }

  /// Retrieves the list of books from the Otzar HaHochma project
  ///
  /// Returns a [Future] that completes with a list of [ExternalLibraryBook] objects
  /// representing books from the Otzar HaHochma collection
  Future<List<ExternalLibraryBook>> getOtzarBooks() {
    return FileSystemData.getOtzarBooks();
  }

  /// Retrieves the list of books from the Hebrew Books project
  ///
  /// Returns a [Future] that completes with a list of [Book] objects
  /// representing books from the Hebrew Books collection
  Future<List<Book>> getHebrewBooks() {
    return FileSystemData.getHebrewBooks();
  }

  /// Retrieves the full text content of a specific book
  ///
  /// Parameters:
  ///   - [title]: The title of the book to retrieve
  ///
  /// Returns a [Future] that completes with the book's text content as a [String]
  Future<String> getBookText(
    String title, {
    int? categoryId,
    String? fileType,
  }) async {
    return _fileSystemData.getBookText(
      title,
      categoryId: categoryId,
      fileType: fileType,
    );
  }

  /// Searches for books based on query text and optional filters
  ///
  /// Parameters:
  ///   - [query]: The search text to match against book titles
  ///   - [category]: Optional category to filter results
  ///   - [topics]: Optional list of topics to filter results
  ///   - [includeOtzar]: Whether to include Otzar HaChochma books
  ///   - [includeHebrewBooks]: Whether to include HebrewBooks.org books
  ///   - [includeLocalHebrewBooks]: Whether to include HebrewBooks titles that
  ///     have a local PDF, when the external catalog itself is excluded
  ///
  /// Returns a [Future] that completes with a list of [Book] objects matching the criteria
  Future<List<Book>> findBooks(
    String query,
    Category? category, {
    List<String>? topics,
    bool includeOtzar = false,
    bool includeHebrewBooks = false,
    bool includeLocalHebrewBooks = true,
    bool sortByRatio = true,
  }) async => (await findBooksAndCategories(
    query,
    category,
    topics: topics,
    includeOtzar: includeOtzar,
    includeHebrewBooks: includeHebrewBooks,
    includeLocalHebrewBooks: includeLocalHebrewBooks,
    sortByRatio: sortByRatio,
  )).books;

  /// כמו [findBooks], ובנוסף מחזיר את הקטגוריות שכותרתן תואמת לשאילתה —
  /// לתצוגת קבוצת "תיקיות" אחרי הספרים בתוצאות האיתור (issue #956).
  /// חיפוש חדש עם אותו [supersedeKey] מבטל את הקודם ב-[BookSearchSupersededException].
  /// [extraBooksOnly] מחפש רק ב-[extraBooks]: בלי ספרי הספרייה, הקטלוגים
  /// החיצוניים והתיקיות.
  /// [reuseCatalog] מיועד לקוראים שמחליפים את [category] ו-[extraBooks]
  /// כאשר תוכנם מתעדכן, במקום לשנות את האובייקטים שפורסמו לחיפוש.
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
    final request = Object();
    if (supersedeKey != null) _pendingBookSearches[supersedeKey] = request;
    TrackedBookTitleSearch? tracking;
    try {
      final BooksAndCategoriesSearch empty = (
        books: const <Book>[],
        categories: const <Category>[],
        bookMatchKinds: const <Book, int>{},
      );
      final searchQuery = BookSearchQuery.parse(
        query,
        topics: topics ?? const [],
        sortByRatio: sortByRatio,
      );
      final tracked = tracking = BookTitleSearchDiagnostics.instance.start(
        words: searchQuery.queryWords.length,
        wholeLibrary:
            !extraBooksOnly && (category == null || category is Library),
        repositoryState: describeBookSearchState,
      );
      if (searchQuery.queryWords.isEmpty) {
        return empty;
      }

      tracked.enter(BookTitleSearchStage.library);
      final scope = extraBooksOnly ? null : category ?? await library;
      tracked.enter(BookTitleSearchStage.externalCatalogs);
      final otzar = !extraBooksOnly && includeOtzar
          ? await otzarBooks
          : const <Book>[];
      // עותקים מקומיים מוצגים גם כשהקטלוג החיצוני כבוי.
      final hebrew = !extraBooksOnly && includeHebrewBooks
          ? await hebrewBooks
          : !extraBooksOnly && includeLocalHebrewBooks
          ? await localHebrewBooks
          : const <Book>[];

      final acronyms = AcronymsCache.instance;
      final generations = GenerationCache.instance;
      tracked.enter(BookTitleSearchStage.acronyms);
      await acronyms.warmUp();
      tracked.enter(BookTitleSearchStage.attachedAcronyms);
      // מסד מצורף איטי (כונן רשת) אינו מעכב את החיפוש — הקריאה נמשכת ב-isolate.
      await acronyms.warmUpAttached().timeout(
        attachedAcronymsWait,
        onTimeout: () {},
      );
      tracked.enter(BookTitleSearchStage.generations);
      await generations.warmUp();

      if (supersedeKey != null &&
          !identical(_pendingBookSearches[supersedeKey], request)) {
        throw const BookSearchSupersededException();
      }
      final key = (
        scope: scope,
        otzar: otzar,
        hebrew: hebrew,
        extras: extraBooks,
        includeLocalHebrewBooks: includeLocalHebrewBooks,
        hiddenHebrewBookIds: hiddenHebrewBookIds,
        acronymsRevision: acronyms.revision,
        generationsRevision: generations.revision,
      );
      tracked.enter(BookTitleSearchStage.catalog);
      final cached = reuseCatalog ? _bookSearchCatalog : null;
      final catalog = cached != null && cached.matches(key)
          ? cached
          : _BookSearchCatalog.build(key, acronyms, generations);
      tracked
        ..catalogBuilt(catalog.books.length)
        ..enter(BookTitleSearchStage.worker);

      if (supersedeKey != null &&
          !identical(_pendingBookSearches[supersedeKey], request)) {
        throw const BookSearchSupersededException();
      }
      if (reuseCatalog) _bookSearchCatalog = catalog;
      final matches = await _bookSearchWorker.search(
        catalog.entries,
        searchQuery,
        supersedeKey: supersedeKey,
      );

      final books = <Book>[];
      final categories = <Category>[];
      final bookMatchKinds = Map<Book, int>.identity();
      for (var i = 0; i < matches.indices.length; i++) {
        final index = matches.indices[i];
        if (index < catalog.books.length) {
          final book = catalog.books[index];
          books.add(book);
          bookMatchKinds[book] = matches.kinds[i];
        } else {
          categories.add(catalog.categories[index - catalog.books.length]);
        }
      }
      tracked.found(books: books.length, categories: categories.length);
      // סינון נושאים פעיל מסתיר את קבוצת התיקיות — לקטגוריה אין נושאים.
      return (
        books: books,
        categories: (topics?.isNotEmpty ?? false)
            ? const <Category>[]
            : categories,
        bookMatchKinds: bookMatchKinds,
      );
    } catch (error) {
      tracking?.finish(error);
      rethrow;
    } finally {
      tracking?.finish();
      if (identical(_pendingBookSearches[supersedeKey], request)) {
        _pendingBookSearches.remove(supersedeKey);
      }
    }
  }

  /// מצב ה-worker והמטמונים שחיפוש שמות הספרים ממתין להם, לדוח האבחון.
  Map<String, Object?> describeBookSearchState() => {
    'libraryLoaded': _lastSuccessfulLibrary != null,
    'libraryFutureCached': _libraryFuture != null,
    'catalogBooks': _bookSearchCatalog?.books.length,
    'acronymsLoaded': AcronymsCache.instance.isLoaded,
    'generationsLoaded': GenerationCache.instance.isLoaded,
    'worker': _bookSearchWorker.describe(),
  };
}

/// [bookMatchKinds] ממפה כל ספר בתוצאות (לפי זהות) למסכת [BookMatchKind].
typedef BooksAndCategoriesSearch = ({
  List<Book> books,
  List<Category> categories,
  Map<Book, int> bookMatchKinds,
});

typedef LocalHebrewBooksForTree = ({
  List<PdfBook> books,
  Map<int, List<int>> mapping,
});

typedef _BookSearchCatalogKey = ({
  Category? scope,
  List<Book> otzar,
  List<Book> hebrew,
  List<Book> extras,
  bool includeLocalHebrewBooks,
  Set<String> hiddenHebrewBookIds,
  int acronymsRevision,
  int generationsRevision,
});

class _BookSearchCatalog {
  const _BookSearchCatalog(this.key, this.books, this.categories, this.entries);

  final _BookSearchCatalogKey key;
  final List<Book> books;
  final List<Category> categories;
  final List<BookSearchEntry> entries;

  bool matches(_BookSearchCatalogKey other) =>
      identical(key.scope, other.scope) &&
      identical(key.otzar, other.otzar) &&
      identical(key.hebrew, other.hebrew) &&
      identical(key.extras, other.extras) &&
      key.includeLocalHebrewBooks == other.includeLocalHebrewBooks &&
      identical(key.hiddenHebrewBookIds, other.hiddenHebrewBookIds) &&
      key.acronymsRevision == other.acronymsRevision &&
      key.generationsRevision == other.generationsRevision;

  factory _BookSearchCatalog.build(
    _BookSearchCatalogKey key,
    AcronymsCache acronyms,
    GenerationCache generations,
  ) {
    final hebrewIds = <String>{};
    bool include(Book book) {
      final id = book.externalLibraryId;
      if (id == null || !id.startsWith('hb:')) return true;
      return !key.hiddenHebrewBookIds.contains(id) && hebrewIds.add(id);
    }

    final books = <Book>[
      for (final book in key.scope?.getAllBooks() ?? const <Book>[])
        if ((key.includeLocalHebrewBooks ||
                book is! PdfBook ||
                !(book.externalLibraryId?.startsWith('hb:') ?? false)) &&
            include(book))
          book,
      ...key.otzar,
      ...key.hebrew.where(include),
      ...key.extras,
    ];
    final categories = key.scope?.getAllCategories() ?? const <Category>[];
    return _BookSearchCatalog(key, books, categories, [
      for (var i = 0; i < books.length; i++)
        buildBookSearchEntry(
          i,
          books[i],
          acronymsFor: acronyms.acronymsFor,
          aliasRules: acronyms.aliasRules,
          eraOrderForId: generations.getOrderForBook,
        ),
      for (var i = 0; i < categories.length; i++)
        BookSearchEntry(
          index: books.length + i,
          title: categories[i].title,
          author: '',
          topics: '',
        ),
    ]);
  }
}

/// בונה רשומת חיפוש; כינויים מילוליים ודור נקראים רק במרחב המזהים של מסד הספר,
/// והכינויים הנגזרים מהכותרת ([bookAliasesOf]) חלים על כל ספר שאינו מקטלוג חיצוני.
@visibleForTesting
BookSearchEntry buildBookSearchEntry(
  int index,
  Book book, {
  required List<String>? Function(BookSource source, int bookId) acronymsFor,
  BookAliasRules aliasRules = BookAliasRules.empty,
  required int Function(int? bookId, BookSource source) eraOrderForId,
}) {
  final isExternalCatalog =
      book is ExternalLibraryBook ||
      (book.source.isOfficial && !book.isOfficialLibraryBook);
  // PDF מקומי מקטלוג חיצוני שומר את מזהה הקטלוג, לא מזהה במסד אוצריא.
  final id = isExternalCatalog ? null : book.id;
  return BookSearchEntry(
    index: index,
    title: book.title,
    catalogTitle:
        book is ExternalLibraryBook &&
            book.volume != null &&
            book.volume != book.catalogTitle
        ? book.catalogTitle
        : null,
    author: book.author ?? '',
    topics: book.topics,
    acronyms: isExternalCatalog
        ? const []
        : bookAliasesForTitle(
            id == null ? null : acronymsFor(book.source, id),
            book.title,
            aliasRules,
          ),
    eraOrder: eraOrderForId(id, book.source),
    source: book.source,
    isExternalCatalog: isExternalCatalog,
    categoryPath: book.categoryPath ?? '',
  );
}

/// רשומת חיפוש של ספר או תיקייה, בצורה שאפשר לשלוח ל-isolate.
class BookSearchEntry {
  final int index;
  final String title;

  /// שם הקטלוג המקורי, כאשר בסוף [title] נוסף שם הכרך.
  final String? catalogTitle;
  final String author;
  final String topics;

  /// כינויים מנורמלים מראש: מטבלת book_acronym ([AcronymsCache]) ומהכותרת
  /// ([bookAliasesOf]).
  final List<String> acronyms;

  /// סדר הדור של הספר (נמוך = מוקדם). ראה [GenerationCache]; ברירת מחדל = סוף.
  final int eraOrder;

  /// מקור הספר — בתוך תת-המיון של הדורות, רשמי לפני אישי לפני מצורף.
  final BookSource source;
  final bool isExternalCatalog;

  /// נתיב הקטגוריות של הספר. בספרים אישיים שם הספר מופיע לעיתים רק על
  /// התיקייה ('חלק א' בתוך תיקייה בשם הספר), ולכן הוא חלק ממרחב החיפוש.
  final String categoryPath;

  const BookSearchEntry({
    required this.index,
    required this.title,
    this.catalogTitle,
    required this.author,
    required this.topics,
    this.acronyms = const [],
    this.eraOrder = 5,
    this.source = BookSource.official,
    this.isExternalCatalog = false,
    this.categoryPath = '',
  });

  /// השוואת תוכן — כך מזוהה שאינדקס ה-worker כבר מעודכן.
  bool sameAs(BookSearchEntry other) =>
      index == other.index &&
      eraOrder == other.eraOrder &&
      isExternalCatalog == other.isExternalCatalog &&
      title == other.title &&
      catalogTitle == other.catalogTitle &&
      author == other.author &&
      topics == other.topics &&
      categoryPath == other.categoryPath &&
      source == other.source &&
      (identical(acronyms, other.acronyms) ||
          listEquals(acronyms, other.acronyms));
}

/// השאילתה המנורמלת של חיפוש הספרייה; נשלחת כהודעה ל-[BookSearchWorker].
class BookSearchQuery {
  final List<String> queryWords;
  final List<String> topics;
  final bool sortByRatio;
  final String normalizedQuery;

  const BookSearchQuery({
    required this.queryWords,
    required this.topics,
    required this.sortByRatio,
    required this.normalizedQuery,
  });

  /// שאילתה מטקסט גולמי, באותו נרמול של חיפוש הספרייה. ללא מילים — [queryWords] ריק.
  factory BookSearchQuery.parse(
    String raw, {
    List<String> topics = const [],
    bool sortByRatio = true,
  }) {
    final normalized = _normalizeBookSearchText(raw);
    return BookSearchQuery(
      queryWords: [
        for (final word in normalized.split(' '))
          if (word.isNotEmpty) word,
      ],
      topics: topics,
      sortByRatio: sortByRatio,
      normalizedQuery: normalized,
    );
  }
}

/// במה ספר תאם לחיפוש הספרייה. לספר יכולים להיות כמה סוגים; נשמרים כמסכת ביטים.
enum BookMatchKind {
  title,
  author,
  acronym,

  /// רק נתיב התיקיות של הספר תאם, לא הספר עצמו.
  folder,

  /// לפחות מילה אחת תאמה רק בכתיב דומה (מרחק עריכה, כתיב מלא/חסר).
  spelling;

  int get bit => 1 << index;
}

/// אינדקסי ההתאמות בסדר התצוגה, ולצד כל אחד מסכת [BookMatchKind] שלו.
typedef BookSearchMatches = ({List<int> indices, List<int> kinds});

@visibleForTesting
List<int> filterBookSearchEntries({
  required List<BookSearchEntry> entries,
  required List<String> queryWords,
  required List<String> topics,
  required bool sortByRatio,
  required String normalizedQuery,
}) => PreparedBookSearchIndex(entries)
    .search(
      BookSearchQuery(
        queryWords: queryWords,
        topics: topics,
        sortByRatio: sortByRatio,
        normalizedQuery: normalizedQuery,
      ),
    )
    .indices;

/// רשומות החיפוש אחרי נרמול. נבנה פעם אחת לכל גרסת ספרייה ומשרת כל הקלדה.
class PreparedBookSearchIndex {
  PreparedBookSearchIndex(List<BookSearchEntry> entries)
    : _entries = _prepareBookSearchEntries(entries);

  final List<_PreparedBookSearchEntry> _entries;

  BookSearchMatches search(BookSearchQuery query) => _searchPreparedEntries(
    _entries,
    queryWords: query.queryWords,
    topics: query.topics,
    sortByRatio: query.sortByRatio,
    normalizedQuery: query.normalizedQuery,
  );
}

List<_PreparedBookSearchEntry> _prepareBookSearchEntries(
  List<BookSearchEntry> entries,
) {
  // כל הספרים בקטגוריה חולקים נתיב — נרמול פר-ספר הוסיף ~25ms לחיפוש.
  final categoryWordsByPath = <String, Set<String>>{};

  return [
    for (final entry in entries) _prepareEntry(entry, categoryWordsByPath),
  ];
}

_PreparedBookSearchEntry _prepareEntry(
  BookSearchEntry entry,
  Map<String, Set<String>> categoryWordsByPath,
) {
  final normalizedTitle = _normalizeBookSearchText(entry.title);
  final normalizedAuthor = _normalizeBookSearchText(entry.author);

  // כל המילים שמולן נבדקת השאילתה — כותרת, מחבר וכינויים יחד
  final searchWords = <String>{
    ...normalizedTitle.split(' '),
    if (normalizedAuthor.isNotEmpty) ...normalizedAuthor.split(' '),
    for (final acronym in entry.acronyms) ...acronym.split(' '),
  }..remove('');

  final categoryWords = entry.categoryPath.isEmpty
      ? const <String>{}
      : categoryWordsByPath.putIfAbsent(
          entry.categoryPath,
          () => <String>{
            ..._normalizeBookSearchText(entry.categoryPath).split(' '),
          }..remove(''),
        );

  return _PreparedBookSearchEntry(
    index: entry.index,
    normalizedTitle: normalizedTitle,
    normalizedCatalogTitleLength: switch (entry.catalogTitle) {
      final title? => _normalizeBookSearchText(title).length,
      null => null,
    },
    normalizedAuthor: normalizedAuthor,
    searchWords: searchWords,
    categoryWords: categoryWords,
    rawTopics: entry.topics,
    acronyms: entry.acronyms,
    eraOrder: entry.eraOrder,
    source: entry.source,
    isExternalCatalog: entry.isExternalCatalog,
  );
}

BookSearchMatches _searchPreparedEntries(
  List<_PreparedBookSearchEntry> preparedEntries, {
  required List<String> queryWords,
  required List<String> topics,
  required bool sortByRatio,
  required String normalizedQuery,
}) {
  // מטמון לזוגות (מילת שאילתה, מילת טקסט) — מילים נפוצות ('מסכת', 'על')
  // חוזרות באלפי ספרים ומחושבות פעם אחת בלבד.
  final pairMemo = [for (final _ in queryWords) <String, bool>{}];
  bool wordMatchesEntry(
    String queryWord,
    Set<String> searchWords,
    Map<String, bool> memo,
  ) {
    for (final textWord in searchWords) {
      if (memo[textWord] ??= _wordPairMatches(queryWord, textWord)) {
        return true;
      }
    }
    return false;
  }

  final sameSingleWord =
      queryWords.length == 1 && queryWords.single == normalizedQuery;
  final indices = <int>[];
  final matchKinds = <int>[];
  final scored = <_ScoredBookSearchEntry>[];
  final matchedBookFields = List<bool>.filled(queryWords.length, false);
  for (final entry in preparedEntries) {
    if (topics.isNotEmpty &&
        !topics.every((topic) => entry.topics.contains(topic))) {
      continue;
    }
    // מעבר יחיד: מילות הספר קודם, ומילות הנתיב רק למילה שנכשלה בהן. בדיקה
    // בשני מעברים נפרדים הכפילה את זמן החיפוש (~+30%).
    // עוברים לנתיב רק למילה שלא התאימה בספר. שומרים את הבחירה לסיווג.
    var matches = true;
    var viaCategoryOnly = false;
    for (var i = 0; i < queryWords.length; i++) {
      final word = queryWords[i];
      final matchesBook = wordMatchesEntry(
        word,
        entry.searchWords,
        pairMemo[i],
      );
      matchedBookFields[i] = matchesBook;
      if (matchesBook) {
        continue;
      }
      if (entry.categoryWords.isNotEmpty &&
          wordMatchesEntry(word, entry.categoryWords, pairMemo[i])) {
        viaCategoryOnly = true;
        continue;
      }
      matches = false;
      break;
    }
    if (!matches) continue;
    final kinds = _bookMatchKinds(entry, queryWords, matchedBookFields);
    if (!sortByRatio) {
      indices.add(entry.index);
      matchKinds.add(kinds);
      continue;
    }
    // התאמה שנמצאת כולה בשם הספר שומרת על הדירוג שלה גם כשמוצג כרך.
    final catalogTitleLength = entry.normalizedCatalogTitleLength;
    final rankedTitle =
        catalogTitleLength != null &&
            catalogTitleLength >= normalizedQuery.length &&
            entry.normalizedTitle.lastIndexOf(
                  normalizedQuery,
                  catalogTitleLength - normalizedQuery.length,
                ) >=
                0
        ? entry.normalizedTitle.substring(0, catalogTitleLength)
        : entry.normalizedTitle;
    scored.add(
      _ScoredBookSearchEntry(
        index: entry.index,
        kinds: kinds,
        // כותרת מדויקת > מכילה > מילים לפי הסדר > כינוי > מילולי > fuzzy > נתיב.
        // בתוך כל שכבה: דור ואז ratio, כדי שספר יסוד לא ייקבר תחת פירושים.
        tier: viaCategoryOnly
            ? -2
            : rankedTitle == normalizedQuery
            ? 4
            : (sameSingleWord
                  ? kinds & BookMatchKind.title.bit != 0
                  : entry.normalizedTitle.contains(normalizedQuery))
            ? 3
            : !sameSingleWord &&
                  _titleHasQueryWordsInOrder(entry.normalizedTitle, queryWords)
            ? 2
            : (sameSingleWord
                  ? kinds & BookMatchKind.acronym.bit != 0
                  : entry.acronyms.any((a) => a.contains(normalizedQuery)))
            ? 1
            : kinds & BookMatchKind.spelling.bit == 0
            ? 0
            : -1,
        eraOrder: entry.eraOrder,
        source: entry.source,
        isExternalCatalog: entry.isExternalCatalog,
        normalizedQuery: normalizedQuery,
        normalizedTitle: rankedTitle,
      ),
    );
  }

  if (!sortByRatio) return (indices: indices, kinds: matchKinds);
  scored.sort((a, b) {
    if (a.isExternalCatalog != b.isExternalCatalog) {
      return a.isExternalCatalog ? 1 : -1;
    }
    if (a.tier != b.tier) return b.tier.compareTo(a.tier);
    if (a.eraOrder != b.eraOrder) return a.eraOrder.compareTo(b.eraOrder);
    // בתוך אותו דור — רשמי, אחריו אישי, ואחריו מסד מצורף.
    if (a.source.rank != b.source.rank) {
      return a.source.rank.compareTo(b.source.rank);
    }
    if (a.ratio != b.ratio) return b.ratio.compareTo(a.ratio);
    return a.index.compareTo(b.index);
  });
  return (
    indices: [for (final entry in scored) entry.index],
    kinds: [for (final entry in scored) entry.kinds],
  );
}

/// התאמה מילולית לכל שדה, תוך שימוש בהתאמה שכבר חושבה לספר ולנתיב.
int _bookMatchKinds(
  _PreparedBookSearchEntry entry,
  List<String> queryWords,
  List<bool> matchedBookFields,
) {
  var kinds = 0;
  for (var i = 0; i < queryWords.length; i++) {
    if (!matchedBookFields[i]) {
      kinds |= BookMatchKind.folder.bit;
      continue;
    }
    final word = queryWords[i];
    var literal = 0;
    if (entry.normalizedTitle.contains(word)) {
      literal |= BookMatchKind.title.bit;
    }
    if (entry.normalizedAuthor.contains(word)) {
      literal |= BookMatchKind.author.bit;
    }
    for (final acronym in entry.acronyms) {
      if (acronym.contains(word)) {
        literal |= BookMatchKind.acronym.bit;
        break;
      }
    }
    kinds |= literal == 0 ? BookMatchKind.spelling.bit : literal;
  }
  return kinds;
}

/// האם כל מילות השאילתה מופיעות כמילים שלמות בכותרת, לפי סדרן.
/// שוויון מדויק בכוונה — התאמה סלחנית מקדמת 'הרמבם' עבור שאילתת 'רמבם'.
bool _titleHasQueryWordsInOrder(
  String normalizedTitle,
  List<String> queryWords,
) {
  if (queryWords.isEmpty) return false;
  var i = 0;
  for (final titleWord in normalizedTitle.split(' ')) {
    if (titleWord == queryWords[i] && ++i == queryWords.length) return true;
  }
  return false;
}

class _PreparedBookSearchEntry {
  final int index;
  final String normalizedTitle;
  final int? normalizedCatalogTitleLength;
  final String normalizedAuthor;

  /// כל המילים המנורמלות של הכותרת, המחבר והכינויים — מאוחדות לבדיקה אחת.
  final Set<String> searchWords;

  /// מילות נתיב התיקיות שאינן מופיעות כבר ב-[searchWords].
  final Set<String> categoryWords;
  final String rawTopics;

  /// נבנה רק כשמסננים לפי נושא — בדרך כלל הסינון כבוי.
  late final Set<String> topics = rawTopics
      .split(',')
      .map((topic) => topic.trim())
      .where((topic) => topic.isNotEmpty)
      .toSet();
  final List<String> acronyms;
  final int eraOrder;
  final BookSource source;
  final bool isExternalCatalog;

  _PreparedBookSearchEntry({
    required this.index,
    required this.normalizedTitle,
    required this.normalizedCatalogTitleLength,
    required this.normalizedAuthor,
    required this.searchWords,
    required this.categoryWords,
    required this.rawTopics,
    required this.acronyms,
    required this.eraOrder,
    required this.source,
    required this.isExternalCatalog,
  });
}

class _ScoredBookSearchEntry {
  final int index;
  final int kinds;
  final int tier;
  final int eraOrder;
  final BookSource source;
  final bool isExternalCatalog;
  final String normalizedQuery;
  final String normalizedTitle;
  late final int ratio = bookSearchRatio(normalizedQuery, normalizedTitle);

  _ScoredBookSearchEntry({
    required this.index,
    required this.kinds,
    required this.tier,
    required this.eraOrder,
    required this.source,
    required this.isExternalCatalog,
    required this.normalizedQuery,
    required this.normalizedTitle,
  });
}

// כשמותר תיקון אחד, אי-התאמה ראשונה קובעת את נקודת העריכה.
bool _oneEditAtMost(String shorter, String longer) {
  final length = shorter.length;
  var index = 0;
  while (index < length &&
      shorter.codeUnitAt(index) == longer.codeUnitAt(index)) {
    index++;
  }
  if (index == length) return true;

  final offset = longer.length - length;
  if (offset == 0) {
    final next = index + 1;
    if (next < length &&
        shorter.codeUnitAt(index) == longer.codeUnitAt(next) &&
        shorter.codeUnitAt(next) == longer.codeUnitAt(index)) {
      index += 2;
    } else {
      index++;
    }
  }

  for (; index < length; index++) {
    if (shorter.codeUnitAt(index) != longer.codeUnitAt(index + offset)) {
      return false;
    }
  }
  return true;
}

// Damerau-Levenshtein (OSA) הבודק רק האם המרחק ≤ k, עם שורות מתגלגלות
// ויציאה מוקדמת. הנרמול משאיר תווי BMP בלבד, לכן codeUnit == תו.
bool _editDistanceAtMost(String a, String b, int k) {
  final la = a.length;
  final lb = b.length;
  if (k == 1) return la <= lb ? _oneEditAtMost(a, b) : _oneEditAtMost(b, a);

  final outsideBand = k + 1;
  var prev2 = List<int>.filled(lb + 1, outsideBand);
  var prev = List<int>.generate(lb + 1, (j) => j <= k ? j : outsideBand);
  var curr = List<int>.filled(lb + 1, outsideBand);
  var prevMin = 0;
  for (var i = 1; i <= la; i++) {
    final first = i > k ? i - k : 1;
    final last = i + k < lb ? i + k : lb;
    curr[0] = i <= k ? i : outsideBand;
    // שורות ממוחזרות: תאים מחוץ לפס חייבים להישאר בלתי נגישים.
    if (first > 1) curr[first - 1] = outsideBand;
    if (last < lb) curr[last + 1] = outsideBand;
    var rowMin = curr[0];
    final ca = a.codeUnitAt(i - 1);
    for (var j = first; j <= last; j++) {
      final cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
      var best = prev[j - 1] + cost; // substitution
      final deletion = prev[j] + 1;
      if (deletion < best) best = deletion;
      final insertion = curr[j - 1] + 1;
      if (insertion < best) best = insertion;
      // transposition of two adjacent characters
      // e.g. אבועלפיה → אבולעפיה counts as 1 edit, not 2
      if (i > 1 &&
          j > 1 &&
          ca == b.codeUnitAt(j - 2) &&
          a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
        final transposition = prev2[j - 2] + cost;
        if (transposition < best) best = transposition;
      }
      curr[j] = best;
      if (best < rowMin) rowMin = best;
    }
    // ערכים עתידיים נגזרים משתי השורות האחרונות בתוספת עלות לא-שלילית,
    // ולכן כשהמינימום בשתיהן חצה את k המרחק כבר לא ירד חזרה
    if (rowMin > k && prevMin > k) return false;
    final recycled = prev2;
    prev2 = prev;
    prev = curr;
    curr = recycled;
    prevMin = rowMin;
  }
  return prev[lb] <= k;
}

/// דמיון 0–100 בין שתי מחרוזות: 2·LCS / (אורך כולל), מעוגל. שובר-השוויון
/// האחרון במיון; שינוי בחישוב או בעיגול משנה את סדר התוצאות.
@visibleForTesting
int bookSearchRatio(String a, String b) {
  final lengthSum = a.length + b.length;
  if (lengthSum == 0) return 0;
  return ((2 * _commonSubsequenceLength(a, b)) / lengthSum * 100).round();
}

/// אורך תת-הסדרה המשותפת הארוכה ביותר, לפי code units.
int _commonSubsequenceLength(String a, String b) {
  var start = 0;
  var endA = a.length;
  var endB = b.length;
  while (start < endA &&
      start < endB &&
      a.codeUnitAt(start) == b.codeUnitAt(start)) {
    start++;
  }
  while (endA > start &&
      endB > start &&
      a.codeUnitAt(endA - 1) == b.codeUnitAt(endB - 1)) {
    endA--;
    endB--;
  }
  final shared = start + (a.length - endA);
  final lengthB = endB - start;
  if (endA == start || lengthB == 0) return shared;

  final row = Int32List(lengthB + 1);
  for (var i = start; i < endA; i++) {
    final ca = a.codeUnitAt(i);
    var diagonal = 0;
    for (var j = 1; j <= lengthB; j++) {
      final above = row[j];
      if (ca == b.codeUnitAt(start + j - 1)) {
        row[j] = diagonal + 1;
      } else if (row[j - 1] > above) {
        row[j] = row[j - 1];
      }
      diagonal = above;
    }
  }
  return shared + row[lengthB];
}

// Allowed edit distance by word length:
// 1-4  chars → 0 (exact)
// 4-8  chars → 1 typo
// 8-12 chars → 2 typos
// 12-16 chars → 3 typos
// 16+  chars → 4 typos
int _maxAllowedEdits(int len) {
  if (len <= 4) return 0;
  if (len <= 8) return 1;
  if (len <= 12) return 2;
  if (len <= 16) return 3;
  return 4;
}

/// התאמת זוג מילים בודדות: הכלה, או מרחק עריכה שסיפו נגזר מהארוכה
/// מבין השתיים — כך ההתאמה הדדית (מדות↔מידות).
bool _wordPairMatches(
  String queryWord,
  String textWord, {
  bool matchBookTitleSpellingVariants = true,
}) {
  if (textWord.contains(queryWord)) return true;
  if (queryWord.length < 3) return false;
  if (_hasDoubledVavYod(queryWord) || _hasDoubledVavYod(textWord)) {
    final collapsedQuery = _collapseDoubledVavYod(queryWord);
    if (_collapseDoubledVavYod(textWord).contains(collapsedQuery)) return true;
  }
  if (matchBookTitleSpellingVariants &&
      startsWithBookTitleSpellingVariant(textWord, queryWord)) {
    return true;
  }

  final allowed = _maxAllowedEdits(
    queryWord.length > textWord.length ? queryWord.length : textWord.length,
  );
  // שוויון מלא כבר כוסה ע"י contains
  if (allowed == 0) return false;
  // הפרש האורכים הוא חסם תחתון למרחק העריכה
  if ((textWord.length - queryWord.length).abs() > allowed) return false;
  return _editDistanceAtMost(queryWord, textWord, allowed);
}

bool _hasDoubledVavYod(String word) =>
    word.contains('וו') || word.contains('יי');

// Plene spelling doubles a consonantal vav/yod (חוות, מצוות, עיין). A vowel
// vav/yod is not bridged here: שבת and שבות are different words.
String _collapseDoubledVavYod(String word) =>
    word.replaceAll('וו', 'ו').replaceAll('יי', 'י');

/// האם כל מילה בשאילתה תואמת מילה ב-[title] כמו בחיפוש הספרייה, אבל לא
/// כרצף שבאמצע המילה: 'פלא' פותח את 'פלא יועץ' אך לא את 'ספר הפלאה'
/// (issue #8277), ו'זוהר' תואם את 'זהר' בכתיב אחר.
bool bookSearchTitleStartsQueryWords(String title, String query) {
  final titleWords = _normalizeBookSearchText(title).split(' ');
  return BookSearchQuery.parse(query).queryWords.every(
    (queryWord) => titleWords.any(
      (word) =>
          word.startsWith(queryWord) ||
          (queryWord.length >= 3 &&
              (_hasDoubledVavYod(word) || _hasDoubledVavYod(queryWord)) &&
              _collapseDoubledVavYod(word).startsWith(
                _collapseDoubledVavYod(queryWord),
              )) ||
          startsWithBookTitleSpellingVariant(
            word,
            queryWord,
            allowPrefix: false,
          ),
    ),
  );
}

/// [bookSearchWordMatchesFuzzy] על מילה בודדת. מסננת אוצר-המילים של איתור
/// מקורות היא קבוצת-על רק כל עוד ההתאמה כאן נשארת בין מילה למילה.
bool bookSearchWordPairMatches(String queryWord, String textWord) =>
    _wordPairMatches(queryWord, textWord);

/// התאמת מילת שאילתה לטקסט שלם (כותרת/מחבר מנורמלים) עם סלחנות לשגיאות כתיב.
/// תחביר `@` מכבה את כלל כתיב שמות הספרים כדי לשמר את תחום החיפוש.
bool bookSearchWordMatchesFuzzy(
  String queryWord,
  String text, {
  bool matchBookTitleSpellingVariants = true,
}) {
  for (final textWord in text.split(' ')) {
    if (textWord.isEmpty) continue;
    if (_wordPairMatches(
      queryWord,
      textWord,
      matchBookTitleSpellingVariants: matchBookTitleSpellingVariants,
    )) {
      return true;
    }
  }
  return false;
}

/// חשיפה לבדיקת השקילות בלבד — ראה
/// test/data/repository/book_search_normalization_test.dart
@visibleForTesting
String normalizeBookSearchTextForTesting(String input) =>
    _normalizeBookSearchText(input);

/// מסיר ניקוד, טעמים וגרשיים, ומחליף כל תו שאינו אות או ספרה ברווח.
/// מעבר יחיד בבניית אינדקס הכותרות ובנרמול השאילתה.
/// שינוי כאן חייב לעבור את בדיקת השקילות למימוש הקודם ב-
/// test/data/repository/book_search_normalization_test.dart
String _normalizeBookSearchText(String input) {
  if (input.isEmpty) return '';

  final out = StringBuffer();
  var pendingSpace = false;

  for (var i = 0; i < input.length; i++) {
    final c = input.codeUnitAt(i);

    // ניקוד וטעמים נמחקים; מקף-חיבור ופסק הופכים לרווח
    if (c >= 0x0591 && c <= 0x05C7) {
      if (c == 0x05BE || c == 0x05C0) pendingSpace = true;
      continue;
    }

    // גרשיים נמחקים בלי להשאיר רווח, כדי שרמב"ם ייקרא רמבם
    if (c == 0x22 || c == 0x27 || c == 0x05F3 || c == 0x05F4) continue;

    final int kept;
    if (c >= 0x61 && c <= 0x7A) {
      kept = c;
    } else if (c >= 0x41 && c <= 0x5A) {
      kept = c + 0x20;
    } else if (c >= 0x30 && c <= 0x39) {
      kept = c;
    } else if (c >= 0x0590 && c <= 0x05FF) {
      kept = c;
    } else {
      pendingSpace = true;
      continue;
    }

    if (pendingSpace) {
      pendingSpace = false;
      if (out.isNotEmpty) out.writeCharCode(0x20);
    }
    out.writeCharCode(kept);
  }

  return out.toString();
}
