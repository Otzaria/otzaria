import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/file_system_library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/official_book_title_renames.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:path/path.dart' as p;

/// Manages multiple library providers and coordinates book loading.
///
/// This class is responsible for:
/// - Initializing all providers
/// - Loading books from all providers
/// - Resolving conflicts (same book in multiple providers)
/// - Providing unified access to book content
class LibraryProviderManager {
  final List<LibraryProvider> _providers = [];
  final Map<BookCompositeKey, LibraryProvider> _bookToProvider = {};

  /// מפתחות לפי כותרת בסדר ההכנסה — לאיתור ספרים ויעדי קישורים.
  final Map<String, List<BookCompositeKey>> _keysByTitle = {};

  final Map<String, BookCompositeKey> _legacyOfficialKeys = {};

  bool _isInitialized = false;
  Future<void>? _initializationFuture;

  void _mapBook(BookCompositeKey key, LibraryProvider provider) {
    if (!_bookToProvider.containsKey(key)) {
      (_keysByTitle[key.title] ??= []).add(key);
    }
    _bookToProvider[key] = provider;
  }

  void _clearBookMapping() {
    _bookToProvider.clear();
    _keysByTitle.clear();
    _legacyOfficialKeys.clear();
  }

  /// Singleton instance
  static LibraryProviderManager? _instance;

  LibraryProviderManager._();

  static LibraryProviderManager get instance {
    _instance ??= LibraryProviderManager._();
    return _instance!;
  }

  bool get isInitialized => _isInitialized;

  /// Gets all registered providers
  List<LibraryProvider> get providers => List.unmodifiable(_providers);

  /// Gets the file system provider
  FileSystemLibraryProvider get fileSystemProvider =>
      FileSystemLibraryProvider.instance;

  /// Gets the database provider
  DatabaseLibraryProvider get databaseProvider =>
      DatabaseLibraryProvider.instance;

  /// Initializes all providers
  Future<void> initialize() async {
    if (_isInitialized) {
      return;
    }

    // If initialization is already in progress, wait for it
    if (_initializationFuture != null) {
      return _initializationFuture;
    }

    _initializationFuture = _doInitialize();
    return _initializationFuture;
  }

  Future<void> _doInitialize() async {
    // Register providers in priority order
    _providers.clear();
    _providers.add(DatabaseLibraryProvider.instance);
    _providers.add(FileSystemLibraryProvider.instance);

    // Sort by priority (lower = higher priority)
    _providers.sort((a, b) => a.priority.compareTo(b.priority));

    // Initialize all providers
    for (final provider in _providers) {
      try {
        await provider.initialize();
        debugPrint('✅ Initialized provider: ${provider.displayName}');
      } catch (e) {
        debugPrint(
          '⚠️ Failed to initialize provider ${provider.displayName}: $e',
        );
      }
    }

    _isInitialized = true;
    debugPrint(
      '📚 LibraryProviderManager initialized with ${_providers.length} providers',
    );
  }

  BookCompositeKey? _resolveBookKey(
    String title, {
    int? categoryId,
    String? fileType,
    BookSource preferSource = BookSource.official,
  }) {
    final exact = _resolveMappedBookKey(
      title,
      categoryId: categoryId,
      fileType: fileType,
      preferSource: preferSource,
    );
    if (exact != null ||
        preferSource.isAttached ||
        BookCompositeKey.normalizeFileType(fileType) != 'txt') {
      return exact;
    }
    return _legacyOfficialKeys[title];
  }

  /// הכותרת הרשמית החדשה של ספר שמור, אם הספר כבר נטען בקטלוג.
  String? catalogTitleFor(
    String title, {
    required BookSource source,
    int? bookId,
  }) {
    if (!source.isOfficial) return null;
    final exact = _keysByTitle[title];
    if (exact != null) {
      if (bookId == null || exact.any((key) => key.source.isOfficial)) {
        return null;
      }
    }
    final rename = officialBookTitleRenames[title];
    if (rename == null || (bookId != null && bookId != rename.id)) return null;
    return _legacyOfficialKeys[title]?.title;
  }

  void _mapLegacyOfficialKey(BookCompositeKey key, int bookId) {
    if (!key.source.isOfficial || key.fileType != 'txt') return;
    for (final oldTitle
        in officialBookOldTitlesById[bookId] ?? const <String>[]) {
      if (isOfficialBookTitleRename(
        oldTitle: oldTitle,
        bookId: bookId,
        currentTitle: key.title,
      )) {
        _legacyOfficialKeys[oldTitle] = key;
      }
    }
  }

  BookCompositeKey? _resolveMappedBookKey(
    String title, {
    int? categoryId,
    String? fileType,
    BookSource preferSource = BookSource.official,
  }) {
    final normalizedFileType = BookCompositeKey.normalizeFileType(fileType);

    if (categoryId != null) {
      // categoryId לבדו אינו חד-משמעי — אותו מספר יכול להופיע בכמה מסדים.
      // המקור המועדף נבדק ראשון, ואחריו שאר המקורות.
      for (final source in _sourceOrder(preferSource)) {
        final exactKey = BookCompositeKey.create(
          title: title,
          categoryId: categoryId,
          fileType: normalizedFileType,
          source: source,
        );
        if (_bookToProvider.containsKey(exactKey)) {
          return exactKey;
        }
      }
    }

    final candidates = _keysByTitle[title];
    if (candidates == null) return null;

    // שני מעברים: התאמה מלאה (כולל fileType), ואז לפי כותרת בלבד.
    // `accept` מאפשר לחפש קודם רק במקור המועדף, ואז בכל השאר.
    BookCompositeKey? findIn(bool Function(BookCompositeKey) accept) {
      for (final key in candidates) {
        if (!accept(key)) continue;
        if (key.matches(title, otherFileType: normalizedFileType)) return key;
      }
      for (final key in candidates) {
        if (!accept(key)) continue;
        if (key.matchesTitle(title)) return key;
      }
      return null;
    }

    if (!preferSource.isOfficial) {
      final fromPreferred = findIn((k) => k.source == preferSource);
      if (fromPreferred != null || preferSource.isAttached) {
        return fromPreferred;
      }
      return findIn((k) => k.source != preferSource);
    }

    return findIn((_) => true);
  }

  /// [preferred] ואחריו רשמי ואישי. מסד מצורף אינו נופל לשאר המקורות —
  /// ספר בשם זהה שם הוא ספר אחר.
  static Iterable<BookSource> _sourceOrder(BookSource preferred) =>
      preferred.isAttached
      ? [preferred]
      : {preferred, BookSource.official, BookSource.user};

  Future<BookCompositeKey?> _findKeyInProvider(
    LibraryProvider provider,
    String title, {
    String? fileType,
    BookSource preferSource = BookSource.official,
  }) async {
    final normalizedFileType = BookCompositeKey.normalizeFileType(fileType);
    final rawKeys = await provider.getAvailableBookTitles();

    if (!preferSource.isOfficial) {
      for (final rawKey in rawKeys) {
        final parsed = BookCompositeKey.tryParse(rawKey);
        if (parsed == null || parsed.source != preferSource) {
          continue;
        }
        if (parsed.matches(title, otherFileType: normalizedFileType)) {
          return parsed;
        }
      }
      if (preferSource.isAttached) return null;
    }

    for (final rawKey in rawKeys) {
      final parsed = BookCompositeKey.tryParse(rawKey);
      if (parsed == null) continue;
      if (parsed.matches(title, otherFileType: normalizedFileType)) {
        return parsed;
      }
    }

    for (final rawKey in rawKeys) {
      final parsed = BookCompositeKey.tryParse(rawKey);
      if (parsed == null) continue;
      if (parsed.matchesTitle(title)) {
        return parsed;
      }
    }

    return null;
  }

  Future<({BookCompositeKey key, LibraryProvider provider})?>
  _locateBookInProviders(
    String title, {
    int? categoryId,
    String? fileType,
    BookSource preferSource = BookSource.official,
  }) async {
    final normalizedFileType = BookCompositeKey.normalizeFileType(fileType);

    for (final provider in _providers) {
      if (!provider.isInitialized) continue;

      if (categoryId != null) {
        final exists = await provider.hasBook(
          title,
          categoryId,
          normalizedFileType,
        );
        if (exists) {
          return (
            key: BookCompositeKey.create(
              title: title,
              categoryId: categoryId,
              fileType: normalizedFileType,
              // הינט בלבד — ה-provider לא מחזיר את המקור, ואנחנו
              // משתמשים בהעדפת הקורא להתאים את המפתח למה שב-cache.
              source: preferSource,
            ),
            provider: provider,
          );
        }
        continue;
      }

      final providerKey = await _findKeyInProvider(
        provider,
        title,
        fileType: normalizedFileType,
        preferSource: preferSource,
      );
      if (providerKey != null) {
        return (key: providerKey, provider: provider);
      }
    }

    return null;
  }

  /// Gets the provider that owns a specific book
  LibraryProvider? getProviderForBook(
    String title, {
    int? categoryId,
    String? fileType,
  }) {
    final key = _resolveBookKey(
      title,
      categoryId: categoryId,
      fileType: fileType,
    );
    if (key == null) return null;
    return _bookToProvider[key];
  }

  /// הספק שמגיש את הספר, גם לפני שמיפוי הקטלוג נבנה — אותו איתור כמו
  /// בטעינת התוכן ([getBookText]).
  Future<LibraryProvider?> resolveProviderForBook(
    String title, {
    int? categoryId,
    String? fileType,
    BookSource preferSource = BookSource.official,
  }) async {
    if (!_isInitialized) await initialize();
    final key = _resolveBookKey(
      title,
      categoryId: categoryId,
      fileType: fileType,
      preferSource: preferSource,
    );
    final mapped = key == null ? null : _bookToProvider[key];
    if (mapped != null) return mapped;
    final located = await _locateBookInProviders(
      title,
      categoryId: categoryId,
      fileType: fileType,
      preferSource: preferSource,
    );
    if (located == null) return null;
    _mapBook(located.key, located.provider);
    return located.provider;
  }

  /// Gets the data source indicator for a book
  Future<String> getBookDataSource(
    String title, {
    int? categoryId,
    String? fileType,
  }) async {
    if (!_isInitialized) await initialize();

    final provider = getProviderForBook(
      title,
      categoryId: categoryId,
      fileType: fileType,
    );
    if (provider != null) {
      return provider.sourceIndicator;
    }

    final located = await _locateBookInProviders(
      title,
      categoryId: categoryId,
      fileType: fileType,
    );
    if (located == null) return 'ק';

    _mapBook(located.key, located.provider);
    return located.provider.sourceIndicator;
  }

  /// מחזיר האם ספר משתמש הוא "עותק עצמאי" (תוכנו שמור בתוכנה).
  /// ראה [DatabaseLibraryProvider.isUserBookContentInDb].
  Future<bool> isUserBookContentInDb(
    String title,
    int categoryId,
    String fileType,
  ) async {
    if (!_isInitialized) await initialize();
    return databaseProvider.isUserBookContentInDb(title, categoryId, fileType);
  }

  /// Gets the text content of a book from the appropriate provider
  Future<String?> getBookText(
    String title, {
    int? categoryId,
    String? fileType,
    BookSource preferSource = BookSource.official,
  }) async {
    if (!_isInitialized) await initialize();

    final mappedKey = _resolveBookKey(
      title,
      categoryId: categoryId,
      fileType: fileType,
      preferSource: preferSource,
    );
    if (mappedKey != null) {
      final provider = _bookToProvider[mappedKey];
      if (provider != null) {
        return await provider.getBookText(
          mappedKey.title,
          mappedKey.categoryId,
          mappedKey.fileType,
          preferSource: mappedKey.title == title
              ? preferSource
              : mappedKey.source,
        );
      }
    }

    debugPrint('⚠️ Book "$title" not in cache, searching providers...');
    final located = await _locateBookInProviders(
      title,
      categoryId: categoryId,
      fileType: fileType,
      preferSource: preferSource,
    );
    if (located == null) {
      debugPrint('❌ Book "$title" not found in any provider');
      return null;
    }

    final text = await located.provider.getBookText(
      title,
      located.key.categoryId,
      located.key.fileType,
      preferSource: preferSource,
    );
    if (text != null) {
      _mapBook(located.key, located.provider);
    }
    return text;
  }

  /// Gets the table of contents for a book from the appropriate provider
  Future<List<TocEntry>?> getBookToc(
    String title, {
    int? categoryId,
    String? fileType,
    BookSource preferSource = BookSource.official,
  }) async {
    if (!_isInitialized) await initialize();
    final mappedKey = _resolveBookKey(
      title,
      categoryId: categoryId,
      fileType: fileType,
      preferSource: preferSource,
    );
    if (mappedKey != null) {
      final provider = _bookToProvider[mappedKey];
      if (provider != null) {
        return await provider.getBookToc(
          mappedKey.title,
          mappedKey.categoryId,
          mappedKey.fileType,
          preferSource: mappedKey.title == title
              ? preferSource
              : mappedKey.source,
        );
      }
    }

    final located = await _locateBookInProviders(
      title,
      categoryId: categoryId,
      fileType: fileType,
      preferSource: preferSource,
    );
    if (located == null) return null;

    final toc = await located.provider.getBookToc(
      title,
      located.key.categoryId,
      located.key.fileType,
      preferSource: preferSource,
    );
    if (toc != null) {
      _mapBook(located.key, located.provider);
    }
    return toc;
  }

  /// Clears all caches
  void clearCaches() {
    _clearBookMapping();
    databaseProvider.clearCache();
    debugPrint('🔄 All provider caches cleared');
  }

  /// Resets provider initialization so the active library can be reloaded.
  void resetRuntimeState() {
    _clearBookMapping();
    _providers.clear();
    databaseProvider.clearCache();
    fileSystemProvider.resetRuntimeState();
    _isInitialized = false;
    _initializationFuture = null;
    debugPrint('🔄 LibraryProviderManager runtime state reset');
  }

  @visibleForTesting
  void seedMappingsForTesting({
    required Map<BookCompositeKey, LibraryProvider> mapping,
    required List<LibraryProvider> providers,
    bool initialized = true,
    Map<BookCompositeKey, int> bookIds = const {},
  }) {
    _clearBookMapping();
    mapping.forEach(_mapBook);
    bookIds.forEach(_mapLegacyOfficialKey);
    _providers
      ..clear()
      ..addAll(providers);
    _isInitialized = initialized;
  }

  @visibleForTesting
  void mapBooksForTesting(Category category, Set<BookCompositeKey> dbKeys) {
    _mapBooksRecursiveWithCache(category, dbKeys);
  }

  @visibleForTesting
  LibraryProvider? providerForKeyForTesting(BookCompositeKey key) =>
      _bookToProvider[key];

  @visibleForTesting
  void resetForTesting() {
    _clearBookMapping();
    _providers.clear();
    _isInitialized = false;
    _initializationFuture = null;
  }

  /// Gets the content of a specific link from the appropriate provider
  Future<String> getLinkContent(Link link) => _getLinkContent(
    link,
    (provider) => provider.getLinkContent(link),
    (content) => content.isEmpty,
    (content) => content.startsWith('שגיאה'),
    'שגיאה: לא נמצא תוכן',
  );

  /// שומר גבולות שורות מקור עבור אופסטי שמות הקודש וההערות.
  Future<List<LinkContentLine>> getLinkContentLines(Link link) =>
      _getLinkContent(
        link,
        (provider) async => provider is LinkLinesProvider
            ? await (provider as LinkLinesProvider).getLinkContentLines(link)
            : await Future.wait([
                for (
                  var i = link.index2;
                  i <= (link.index2End ?? link.index2);
                  i++
                )
                  provider
                      .getLinkContent(link.withTargetRange(i, i))
                      .then((content) => (lineIndex: i - 1, content: content)),
              ]),
        (lines) => lines.isEmpty,
        (lines) => lines.any((line) => line.content.startsWith('שגיאה')),
        [(lineIndex: link.index2 - 1, content: 'שגיאה: לא נמצא תוכן')],
      );

  Future<T> _getLinkContent<T>(
    Link link,
    Future<T> Function(LibraryProvider) load,
    bool Function(T) isEmpty,
    bool Function(T) isError,
    T missing,
  ) async {
    if (!_isInitialized) await initialize();

    // הודעת הספק מסבירה את הכשל (למשל מסד פגום); "לא נמצא" רק כשאין כזו.
    T? failure;
    bool valid(T content) {
      if (isEmpty(content)) return false;
      if (!isError(content)) return true;
      failure ??= content;
      return false;
    }

    final targetName = link.path2.split('/').last;
    final targetExtension = p.extension(targetName).toLowerCase();
    final targetTitle =
        (targetExtension == '.txt' || targetExtension == '.text')
        ? targetName.substring(0, targetName.length - targetExtension.length)
        : targetName;

    final targetKey = _keysByTitle[targetTitle]?.firstOrNull;
    final provider = targetKey != null ? _bookToProvider[targetKey] : null;

    if (provider != null) {
      try {
        final content = await load(provider);
        if (valid(content)) {
          return content;
        }
      } on DbReadWorkerBusy {
        rethrow;
      } catch (e) {
        debugPrint(
          'LibraryProviderManager: provider failed for $targetTitle, continuing to fallback: $e',
        );
      }
    }

    // Fallback: try each provider
    for (final p in _providers) {
      try {
        final content = await load(p);
        if (valid(content)) {
          return content;
        }
      } on DbReadWorkerBusy {
        rethrow;
      } catch (_) {
        continue;
      }
    }

    return failure ?? missing;
  }

  /// Builds a unified library catalog from all providers.
  ///
  /// This method delegates to the highest priority provider that is initialized.
  /// The database provider builds from the database structure,
  /// while the file system provider builds from the folder hierarchy.
  ///
  /// [metadata] - Book metadata for enriching book information
  /// [rootPath] - The root path of the library (e.g., 'אוצריא' folder)
  Future<Library> buildLibraryCatalog(
    Map<String, Map<String, dynamic>> metadata,
    String rootPath,
  ) async {
    if (!_isInitialized) await initialize();

    // קטלוג הקבצים אינו כולל את כל הספרים האישיים ואינו תחליף למסד חסום.
    final schemaCheck = SqliteDataProvider.instance.checkUnsupportedDbSchema();
    if (schemaCheck is bool ? schemaCheck : await schemaCheck) {
      _clearBookMapping();
      return Library(categories: []);
    }

    // Use the highest priority provider that is initialized
    for (final provider in _providers) {
      if (provider.isInitialized) {
        debugPrint('📚 Building catalog from ${provider.displayName}');
        final library = await provider.buildLibraryCatalog(metadata, rootPath);

        // Update book to provider mapping
        await _updateBookToProviderMapping(library);

        debugPrint(
          '✅ Library catalog built with ${library.subCategories.length} top-level categories',
        );
        return library;
      }
    }

    debugPrint('⚠️ No initialized provider found, returning empty library');
    return Library(categories: []);
  }

  /// Updates the book to provider mapping from a library catalog.
  Future<void> _updateBookToProviderMapping(Library library) async {
    _clearBookMapping();
    await _mapBooksRecursive(library);
  }

  /// Recursively maps all books in a category to their provider.
  /// **שים לב:** שאילתת DB בכל קריאה; לקרוא רק מ-[_updateBookToProviderMapping].
  Future<void> _mapBooksRecursive(Category category) async {
    final dbKeys = await databaseProvider.getAvailableBookKeys();
    _mapBooksRecursiveWithCache(category, dbKeys);
  }

  /// Helper method that uses cached DB keys for efficient mapping
  void _mapBooksRecursiveWithCache(
    Category category,
    Set<BookCompositeKey> dbKeys,
  ) {
    for (final book in category.books) {
      final key = BookCompositeKey.fromBook(book);
      if (key == null) continue;

      // ספר שאינו רשמי חייב את ה-DB provider גם כשהוא קובץ (docx/epub) —
      // ה-FS provider מכיר רק את הספרייה הראשית ומחזיר null.
      if (book is FileBook && book.source.isOfficial) {
        _mapBook(key, fileSystemProvider);
      } else {
        if (dbKeys.contains(key)) {
          _mapBook(key, databaseProvider);
          final id = book.id;
          if (id != null && book is TextBook) _mapLegacyOfficialKey(key, id);
        } else {
          _mapBook(key, fileSystemProvider);
        }
      }
    }

    for (final subCat in category.subCategories) {
      _mapBooksRecursiveWithCache(subCat, dbKeys);
    }
  }
}
