// The full-text search backend (KleiKodesh seforim_search): opens the library
// (seforim.db + its own index), keeps the index at the database behind the
// searches, and maps the app's book identities and facets onto the engine's
// book ids.
import 'dart:async';
import 'dart:convert' show latin1;
import 'dart:io';
import 'dart:isolate';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/models/index_update_mode.dart';
import 'package:otzaria/indexing/models/indexing_resource_policy.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/indexing/services/indexing_diagnostics.dart';
import 'package:otzaria/indexing/services/indexing_resource_sampler.dart';
import 'package:otzaria/indexing/utils/book_facet_metadata_cache.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/book_facet.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/search/models/search_configuration.dart'
    show SearchMode;
import 'package:otzaria/search/utils/user_regex_query.dart';
import 'package:otzaria/search/search_engine_gateway.dart'
    show SearchEngineRequest;
import 'package:otzaria/search/models/search_engine_types.dart'
    show BookOrderEntry, ResultsOrder;
import 'package:otzaria/search/utils/book_fingerprints.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria_search/seforim_db.dart';
import 'package:otzaria_search/otzaria_search.dart'
    show
        IndexOptions,
        SeforimIndex,
        TranslationLexicon,
        UpdateLock,
        indexSchemaVersion,
        isEngineBusy;

import 'package:otzaria_search/acronym_lexicon.dart';
import 'package:otzaria_search/otzaria_query.dart' show OtzariaOption;

import 'app_seforim_db.dart';
import 'library_index_job.dart';
import 'noted_line.dart' show personalLineOf;
import 'seforim_index_writer.dart';

import 'seforim_search_engine_operations.dart';

/// One indexed book as the app knows it.
class CatalogBook {
  CatalogBook(this.book, this.key, this.facets);
  final Book book;

  /// The app's indexed file path (`BookIdentity.indexedFilePath`): the key
  /// results and per-book counts carry.
  final String key;

  /// Its category facet path and dimension facets (author / era / base).
  final List<String> facets;
}

/// The app's official DB books by seforim.db book id, and facet -> books.
class BookCatalog {
  BookCatalog(this.byId, [Map<String, CatalogBook>? byKey, this.library])
    : byKey = byKey ?? {};
  final Map<int, CatalogBook> byId;

  /// The app's full library tree (hidden categories resolve their books on it).
  Library? library;

  HiddenLibrarySelection? _hiddenFor;
  Set<int> _hiddenIds = const {};

  /// Library books whose indexed lines are not their lines in seforim.db: a
  /// hit in one could open another line, so no search reads them.
  Set<int> staleBooks = const {};

  /// The books seforim.db marks as base books, once a search by relevance
  /// read them.
  Set<int>? baseBooks;

  /// The library books a search skips: [staleBooks], and those [hidden] keeps
  /// out (Otzaria drops them from its index; here the index stays whole).
  Set<int> hiddenBookIds(HiddenLibrarySelection hidden) => staleBooks.isEmpty
      ? _hiddenBookIds(hidden)
      : {..._hiddenBookIds(hidden), ...staleBooks};

  /// The books the library keeps out of the search (`book.unlisted`).
  List<int> get _unsearchableBooks => _unsearchable ??= [
    for (final e in byId.entries)
      if (!e.value.book.listing.isSearchable) e.key,
  ];
  List<int>? _unsearchable;

  Set<int> _hiddenBookIds(HiddenLibrarySelection hidden) {
    if (hidden.isEmpty) return const {};
    if (hidden == _hiddenFor) return _hiddenIds;
    final byCategory = library == null
        ? const <Book>{}
        : hidden.booksHiddenByCategory(library!);
    _hiddenIds = {
      for (final e in byId.entries)
        if (hidden.excludesFromIndex(
          e.value.book,
          categoryHiddenBooks: byCategory,
        ))
          e.key,
    };
    _hiddenFor = hidden;
    return _hiddenIds;
  }

  /// Every indexable book outside the official library by its indexed file
  /// path (user documents: text books, PDFs, attached libraries).
  final Map<String, CatalogBook> byKey;

  /// The app's books by user-index book id (set when the library opens and
  /// after each user-index commit).
  final Map<int, CatalogBook> byUserBookId = {};

  /// The app's order of all its books ([IndexingRepository.buildBookOrder]).
  List<BookOrderEntry> _order = const [];
  final _ranks = <ResultsOrder, Map<int, int>>{};

  /// Takes the app's [order]; the library's book ids in it, in catalogue order.
  List<int> setOrder(List<BookOrderEntry> order) {
    _order = [...order]..sort(_byCatalogue);
    _ranks.clear();
    return [for (final e in _order) ?_libraryId(e.filePath)];
  }

  /// The library's book ids in the app's catalogue order: the order the
  /// index is built in (empty before [setOrder]).
  List<int> get catalogueIds => [
    for (final e in _order) ?_libraryId(e.filePath),
  ];

  static int _byCatalogue(BookOrderEntry a, BookOrderEntry b) =>
      a.catalogueOrder.compareTo(b.catalogueOrder);

  static int? _libraryId(String key) =>
      key.startsWith('id:') ? int.tryParse(key.substring('id:'.length)) : null;

  /// The place of each book in [order], for the engine's order by book. The
  /// library index is in catalogue order, so library books in a row share a
  /// place; the engine numbers user documents as they are written, so each of
  /// them has its own.
  Map<int, int> ranks(ResultsOrder order) => _ranks[order] ??= () {
    final byGeneration = order == ResultsOrder.generation;
    final entries = byGeneration
        ? _order.sorted((a, b) {
            final c = a.generationOrder.compareTo(b.generationOrder);
            return c != 0 ? c : _byCatalogue(a, b);
          })
        : _order;
    final users = {
      for (final MapEntry(:key, :value) in byUserBookId.entries) value.key: key,
    };
    final ranks = <int, int>{};
    var rank = 0;
    int? row;
    for (final e in entries) {
      final library = _libraryId(e.filePath);
      final id = library ?? users[e.filePath];
      if (id == null) continue;
      final next = library == null
          ? null
          : byGeneration
          ? e.generationOrder
          : 0;
      if (next == null || next != row) rank++;
      row = next;
      ranks[id] = rank;
    }
    return ranks;
  }();

  static Future<BookCatalog> load() async {
    final catalog = BookCatalog({});
    await catalog.refresh(await DataRepository.instance.library);
    return catalog;
  }

  /// Takes the books of [library], the app's library as it is now.
  Future<void> refresh(Library library) async {
    await BookFacetMetadataCache.instance.warmUp();
    final official = <int, CatalogBook>{};
    final others = <String, CatalogBook>{};
    for (final book in library.getIndexableBooks()) {
      final entry = _entry(book);
      if (_isOfficial(book)) {
        official[book.id!] = entry;
      } else {
        others[entry.key] = entry;
      }
    }
    byId
      ..clear()
      ..addAll(official);
    byKey
      ..clear()
      ..addAll(others);
    this.library = library;
    _hiddenFor = null;
    _unsearchable = null;
  }

  /// A book of seforim.db. A PDF is a file, and its id may be that of the text
  /// book beside it.
  static bool _isOfficial(Book book) =>
      book.id != null && book.source is OfficialBookSource && book is! PdfBook;

  static CatalogBook _entry(Book book) => CatalogBook(
    book,
    BookIdentity.indexedFilePath(book),
    <String>[
      BookFacet.buildFacetPath(
        title: book.title,
        topics: book.topics,
        externalLibraryId: book.externalLibraryId,
        bookId: book.id,
        source: book.source,
        categoryPath: book.category?.path ?? book.categoryPath,
        fileType: book.fileType,
        filePath: book is FileBook ? book.path : book.filePath,
      ),
      ...BookFacetMetadataCache.instance.extraFacetsForBook(
        book,
        isFoundational:
            // ignore: invalid_use_of_visible_for_testing_member
            IndexingRepository.foundationalTierForBook(book) != null,
      ),
    ],
  );

  /// Re-reads the books outside the official library from the app's current
  /// library: a folder of user documents added after the library opened has
  /// books [byKey] did not hold, so their hits found no book (a PDF hit then
  /// opened as text).
  Future<void> refreshUserBooks() async {
    final library = await DataRepository.instance.library;
    byKey
      ..clear()
      ..addAll({
        for (final book in library.getIndexableBooks())
          if (!_isOfficial(book))
            BookIdentity.indexedFilePath(book): _entry(book),
      });
  }

  /// Maps the user index's documents to the app's books by key.
  void attachUserDocuments(List<UserDocumentInfo> docs) {
    byUserBookId.clear();
    _ranks.clear();
    for (final d in docs) {
      if (byKey[appUserKey(d.key)] case final b?) byUserBookId[d.bookId] = b;
    }
  }

  /// The real book behind an engine book id (a notes book: its book; a user
  /// document: the app's book of that key).
  CatalogBook? of(int bookId) =>
      byUserBookId[bookId] ??
      byId[isVirtualId(bookId) ? bookId - noteIdBase : bookId];

  static bool _under(String facet, String filter) {
    if (filter == '/' || filter.isEmpty) return true;
    final f = filter.endsWith('/')
        ? filter.substring(0, filter.length - 1)
        : filter;
    return facet == f || facet.startsWith('$f/');
  }

  /// The engine book filter for the app's facets: null = every book. The
  /// category facets are OR-ed; each dimension (author / era / base) narrows
  /// them: OR inside a dimension, AND between them. Notes books follow their book.
  /// Hidden library books ([hidden]) and [_unsearchableBooks] are left out, with
  /// their notes books, also when [facets] name them (a saved scope may).
  /// [hidden] null: a search inside an open book, which reads both.
  List<int>? booksFor(
    List<String> facets, {
    HiddenLibrarySelection? hidden = const HiddenLibrarySelection(),
  }) {
    final cats = FacetHelper.categoryFacetsOf(facets);
    final dims = FacetHelper.dimensionFacetsOf(facets);
    // `/era/x` -> era, `/author/x` -> author, `/base` -> base
    final dimensions = groupBy(dims, (d) => d.split('/')[1]).values;
    final skip = hidden == null
        ? staleBooks
        : {...hiddenBookIds(hidden), ..._unsearchableBooks};
    final all =
        dims.isEmpty &&
        (cats.isEmpty || cats.any((c) => c == '/' || c.isEmpty));
    if (all && skip.isEmpty) return null;
    final ids = <int>[];
    bool matches(List<String> f) {
      if (all) return true;
      final catOk =
          cats.isEmpty ||
          cats.any(
            (c) =>
                f.any((x) => !FacetHelper.isDimensionFacet(x) && _under(x, c)),
          );
      return catOk &&
          dimensions.every(
            (values) => values.any((d) => f.any((x) => _under(x, d))),
          );
    }

    for (final e in byId.entries) {
      if (skip.contains(e.key)) continue;
      if (matches(e.value.facets)) {
        ids
          ..add(e.key)
          ..add(noteIdBase + e.key);
      }
    }
    // user documents: the same facets as the old engine indexed with them
    for (final e in byUserBookId.entries) {
      if (matches(e.value.facets)) ids.add(e.key);
    }
    return ids;
  }
}

/// An open library: the engine's side, the app's side and what its index
/// still needs.
class _OpenIndex {
  _OpenIndex(
    this.lib,
    this.catalog, {
    required this.dbPath,
    required this.dir,
    required this.order,
    required this.needs,
  });

  final SeforimLibrary lib;
  final BookCatalog catalog;
  final String dbPath;
  final String dir;

  /// The app's order of the library's books.
  List<int> order;
  LibraryIndexNeeds needs;
  bool closedForExternalWrite = false;
}

/// The open seforim-engine backend (one per app run).
class SeforimBackend {
  SeforimBackend._();
  static final instance = SeforimBackend._();

  /// The native engine's build, once the library was opened (a report never
  /// loads the engine).
  static Map<String, Object?>? get nativeBuildIfLoaded =>
      instance._ready == null ? null : SeforimIndex.nativeBuildInfo;

  /// The steps of the last open and how long each took.
  final _load = IndexLoadDiagnostics();

  /// What a report says of the library index; opens and reads nothing.
  Map<String, Object?> collectDiagnostics({bool includeActiveElapsed = true}) {
    final open = _ready;
    final work = progress.value;
    return {
      'library': open != null
          ? 'open'
          : _opening != null
          ? 'opening'
          : 'closed',
      if (_held) 'heldForWrite': true,
      if (open != null) ...{
        'libraryIndex': open.needs.build
            ? 'needsBuild'
            : open.needs.update
            ? 'needsUpdate'
            : 'current',
        'libraryBooks': open.catalog.byId.length,
        'booksToWrite': open.needs.toWrite.length,
        'staleBooks': open.needs.staleBooks.length,
        'userDocuments': open.catalog.byUserBookId.length,
        'translations': translations != null,
        'acronyms': acronyms != null,
        'morphology': magicDictionary != null,
      },
      if (_job != null) 'libraryJob': _jobBuilds ? 'build' : 'update',
      if (work != null)
        'libraryJobProgress': '${work.stage.name} ${work.done}/${work.total}',
      'load': _load.collect(includeActiveElapsed: includeActiveElapsed),
    };
  }

  /// Every open waits for it: main sets it to the reveal of the main window.
  static Future<void> Function() startupGate = () => Future.value();

  /// The update that runs behind the searches, in books (null when idle). A
  /// build reports its books to its caller instead ([buildLibraryIndex]).
  final progress = ValueNotifier<IndexBuildProgress?>(null);

  Future<_OpenIndex>? _opening;

  /// The library while it is open; null while it opens.
  _OpenIndex? _ready;

  /// The index options: positions (word distance, relevance) and the marks
  /// kept (Otzaria's nikud / te'amim matching runs as vocalized walks).
  /// Each line's footnotes are parts of the line, laid out at their place in
  /// it as Otzaria 7.6.2 does (rehydrate_inline_notes; the package's only
  /// layout for lines of parts).
  static const indexOptions = IndexOptions(
    positions: true,
    keepMarks: true,
    textParts: true,
  );

  /// Otzaria's search lexicons, loaded with the engine: Aramaic translation
  /// and acronyms (the app's own assets), and the magic dictionary (lexical.db).
  TranslationLexicon? translations;
  AcronymLexicon? acronyms;
  LexicalDictionary? magicDictionary;

  int _generation = 0;

  /// The library index, inside Otzaria's index folder ([AppPaths.getIndexPath]),
  /// so moving, resetting and the installers' prebuilt index act on it as on Otzaria's.
  static Future<String> indexDir() async =>
      p.join(await AppPaths.getIndexPath(), libraryIndexFolder);

  /// The user index (documents outside the official library), beside it.
  /// The library index is never written by user documents.
  static Future<String> userIndexDir() async =>
      p.join(await AppPaths.getIndexPath(), userIndexFolder);

  static const libraryIndexFolder = 'library';
  static const userIndexFolder = 'user';

  static const _foreignIndexMarks = {'meta.json', '.managed.json'};
  static const _foreignBookOrderFiles = [
    'otzaria_book_order.json',
    'otzaria_book_numbers.json',
    'otzaria_book_order.lock',
  ];

  /// The files of original Otzaria's index in the index folder [root]:
  /// otzaria_search_engine kept its Tantivy index at the folder's root, and an
  /// update from it to this build leaves it there unused (GBs). Ours lives only
  /// in [libraryIndexFolder] and [userIndexFolder], so a root Tantivy index
  /// (meta.json + .managed.json) is always the old engine's. Only the old
  /// index's own files are listed (Tantivy segment and meta files and its
  /// otzaria_index_meta.json); never a folder, never any other file, so a
  /// custom index folder that holds other things is safe. The marker of a
  /// prebuilt index stays: [AppPaths.getIndexPath] finds the folder by it.
  static List<File> _foreignIndexFiles(String root) {
    if (!_foreignIndexMarks.every(
      (name) => File(p.join(root, name)).existsSync(),
    )) {
      return const [];
    }
    final tantivyFile = RegExp(
      r'^([0-9a-f]{32}(\.[0-9]+)?\.(idx|pos|term|store|fast|fieldnorm|del)'
      r'|meta\.json|\.managed\.json|\.tantivy-[a-z-]+\.lock'
      r'|otzaria_index_meta\.json)$',
    );
    return [
      for (final entry in Directory(root).listSync(followLinks: false))
        if (entry is File && tantivyFile.hasMatch(p.basename(entry.path)))
          entry,
    ];
  }

  /// The folders beside [root] that original Otzaria moved a damaged index to,
  /// or opened in its place.
  static Future<List<Directory>> _quarantinedIndexes(String root) async {
    final name = RegExp(
      '^${RegExp.escape(p.basename(root))}_(corrupted|new)_[0-9]+\$',
    );
    try {
      return [
        await for (final entry in Directory(p.dirname(root)).list())
          if (entry is Directory && name.hasMatch(p.basename(entry.path)))
            entry,
      ];
    } on FileSystemException {
      return const [];
    }
  }

  /// Removes original Otzaria's index from the index folder, and the damaged
  /// ones it left beside it.
  @visibleForTesting
  static Future<void> removeForeignIndex(String root) async {
    Future<bool> remove(FileSystemEntity entry) async {
      try {
        await entry.delete(recursive: true);
        return true;
      } catch (e) {
        debugPrint('seforim: removing the old index ${entry.path} failed: $e');
        return false;
      }
    }

    bool isMark(File file) =>
        _foreignIndexMarks.contains(p.basename(file.path));
    final files = _foreignIndexFiles(root);
    var removed = true;
    for (final file in files.whereNot(isMark)) {
      removed &= await remove(file);
    }
    // a file that is left (held open) is known as that index only by its marks
    if (removed) await Future.wait(files.where(isMark).map(remove));
    // only the old engine wrote them, and they may outlive its index
    for (final name in _foreignBookOrderFiles) {
      final file = File(p.join(root, name));
      if (file.existsSync()) await remove(file);
    }
    for (final folder in await _quarantinedIndexes(root)) {
      await remove(folder);
    }
  }

  /// The disk space a build needs for its files and their last merge, by the
  /// size of seforim.db.
  static int libraryBuildBytes(int databaseBytes) => databaseBytes;

  /// Makes room for the library build on a disk with [freeBytes] free. The
  /// index of the previous engine is deleted only when the build then fits:
  /// otherwise it stays for the version that reads it, and this is false.
  Future<bool> makeRoomForLibraryBuild(int freeBytes) async {
    final root = await AppPaths.getIndexPath();
    var foreign = 0;
    for (final file in _foreignIndexFiles(root)) {
      foreign += await file.length();
    }
    var built = 0;
    await for (final entry in Directory(await indexDir()).list()) {
      // the engine may delete a file of its own meanwhile
      final stat = await entry.stat();
      if (stat.type == FileSystemEntityType.file) built += stat.size;
    }
    final database = await File(DatabaseConstants.getDatabasePath()).length();
    if (freeBytes >= 0 &&
        freeBytes + foreign + built < libraryBuildBytes(database)) {
      return false;
    }
    await removeForeignIndex(root);
    return true;
  }

  /// The user's economy indexing choice (TantivyDataProvider sets it): the
  /// index writers then work at background priority, with rests.
  bool get economyIndexing => _economyIndexing;
  bool _economyIndexing = false;
  set economyIndexing(bool value) {
    _economyIndexing = value;
    _job?.economy = value;
  }

  /// Holds the library index job between two books (the indexing run's pause).
  set libraryBuildPaused(bool value) {
    _paused = value;
    _job?.paused = value;
  }

  bool _paused = false;

  /// The indexing run's engine calls on this backend (user documents to the
  /// user index; official books stay with the library index).
  Future<SeforimIndexWriteEngine> indexWriter() async {
    await _current();
    return _writer ??= SeforimIndexWriteEngine(
      _UserIndexOfBackend(this),
      libraryKeys: () => _indexedLibraryKeys,
      onLibraryBookChanged: _updateAfterRun,
      economy: () => economyIndexing,
      // the text hash the change detector compares (IndexingRepository.libraryFingerprint)
      libraryTextFingerprint: (b) => libraryBookContentFingerprint(
        source: b.source,
        bookId: b.bookId,
        dbTitle: b.dbTitle,
        attachedSlug: b.attachedSlug,
      ),
    );
  }

  SeforimIndexWriteEngine? _writer;

  /// The keys of the library books that are in the index. Those an update
  /// writes right now count; those of a build, or that an update failed to
  /// write, do not.
  Iterable<String> get _indexedLibraryKeys {
    final open = _ready;
    if (open == null) return const [];
    final updating = _job != null && !_jobOfRun;
    final missing = updating ? const <int>{} : open.needs.toWrite;
    return [
      for (final MapEntry(:key, :value) in open.catalog.byId.entries)
        if (!missing.contains(key)) value.key,
    ];
  }

  bool _updateScheduled = false;

  /// An indexing run found a changed library book: its update is tried again,
  /// after the run (the run's own commits come first).
  void _updateAfterRun() {
    if (_updateScheduled) return;
    _updateScheduled = true;
    final indexing = TantivyDataProvider.instance.isIndexing;
    void update() {
      if (indexing.value) return;
      indexing.removeListener(update);
      if (!_updateScheduled) return;
      _updateScheduled = false;
      _updateAsked = true;
      final open = _ready;
      if (open != null) unawaited(_sync(open).catchError(_logUpdateError));
    }

    indexing.addListener(update);
    update();
  }

  /// seforim.db is closed for an external write: nothing may open it.
  bool _held = false;

  static const _deleteRetryDelays = [
    Duration(milliseconds: 100),
    Duration(milliseconds: 400),
    Duration(seconds: 1),
  ];

  static Future<void> _deleteFolder(String path) async {
    final dir = Directory(path);
    for (var attempt = 0; await dir.exists(); attempt++) {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        // Windows: a virus scanner may hold a file for a moment
        if (attempt == _deleteRetryDelays.length) rethrow;
        await Future<void>.delayed(_deleteRetryDelays[attempt]);
      }
    }
  }

  /// Deletes the library index, the user index and the previous engine's, also
  /// in the default folders that [AppPaths.getIndexPath] may choose later.
  Future<void> clearIndexes() => withIndexClosed(() async {
    final active = await AppPaths.getIndexPath();
    final unused = await AppPaths.getStaleDefaultIndexPaths();
    for (final root in [active, ...unused]) {
      await _deleteFolder(p.join(root, libraryIndexFolder));
      await _deleteFolder(p.join(root, userIndexFolder));
      await removeForeignIndex(root);
    }
    for (final root in unused) {
      final marker = File(p.join(root, AppPaths.prebuiltIndexMarkerFileName));
      if (await marker.exists()) await marker.delete();
    }
  });

  /// The app is about to close / replace seforim.db (library update, import):
  /// release the engine and the connections that read it, until
  /// [releaseExternalWriteHold].
  Future<void> holdForExternalWrite() {
    _held = true;
    _openBeforeHold |= _opening != null;
    if (_ready case final open?) open.closedForExternalWrite = true;
    return close();
  }

  /// Whether the library was open (in use) when the hold began.
  bool _openBeforeHold = false;

  /// seforim.db is open again: a library that was open before the hold opens
  /// again, and its index follows the database behind it.
  /// [reopened] false: the app keeps the DB closed (a failed replace).
  void releaseExternalWriteHold({required bool reopened}) {
    _held = false;
    final wasOpen = _openBeforeHold;
    _openBeforeHold = false;
    if (!reopened || !wasOpen) return;
    unawaited(
      (_opening ?? _start()).then<void>(
        (_) {},
        onError: (Object e) =>
            debugPrint('seforim: reopen after a DB change failed: $e'),
      ),
    );
  }

  /// The search operations on the seforim engine. A library whose index is
  /// not built yet opens with what there is of it ([needsLibraryBuild]).
  Future<SeforimSearchEngineOperations> operations() async {
    final open = await _current();
    return SeforimSearchEngineOperations(
      open.lib,
      open.catalog,
      'seforim:$_generation',
    );
  }

  /// The open library, brought to the app's library and to the index files as
  /// they are now.
  Future<_OpenIndex> _current() async {
    final _OpenIndex open;
    try {
      open = await (_opening ?? _start());
    } on _ClosedWhileOpening {
      return _current();
    }
    if (open.dbPath != DatabaseConstants.getDatabasePath()) {
      // the library moved; another caller may have closed this one already
      if (identical(open, _ready)) await close();
      return _current();
    }
    try {
      await (_following ??= _follow(
        open,
      ).whenComplete(() => _following = null));
    } catch (_) {
      if (identical(open, _ready)) rethrow;
    }
    // closed meanwhile: the library is opened again, or says why it cannot be
    return identical(open, _ready) ? open : _current();
  }

  Future<void>? _following;
  DateTime _followedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Follows what changed since the open: the app's library, seforim.db (an
  /// update another process made) and, once a second at most, the index
  /// (Kitvei HaKodesh uses the same one).
  Future<void> _follow(_OpenIndex open) async {
    final library = DataRepository.instance.lastSuccessfulLibrary;
    final libraryChanged =
        library != null && !identical(library, open.catalog.library);
    if (libraryChanged) {
      await open.catalog.refresh(library);
      open.catalog.attachUserDocuments(await open.lib.documents());
      open.order = await _appOrder(open.catalog);
    }
    var indexChanged = false;
    final now = DateTime.now();
    if (now.difference(_followedAt) >= const Duration(seconds: 1)) {
      _followedAt = now;
      try {
        indexChanged = await open.lib.reloadIfChanged();
        if (indexChanged) _generation++;
      } catch (e) {
        debugPrint('seforim: following the index failed: $e');
      }
    }
    if (libraryChanged ||
        (indexChanged && _job == null) ||
        libraryFingerprint(open.dbPath) != open.needs.fingerprint) {
      await _sync(open);
    }
  }

  /// Reads what the index needs for the database as it is now, takes the
  /// books it is behind on out of the searches, and updates them.
  Future<void> _sync(_OpenIndex open, {bool update = true}) =>
      // one at a time, so that the last one to end read the newest state
      _synced = _synced
          .catchError((_) {})
          .then((_) => _syncNow(open, update: update));

  Future<void> _synced = Future.value();

  Future<void> _syncNow(_OpenIndex open, {required bool update}) async {
    if (!identical(open, _ready)) return;
    await open.lib.reload();
    _generation++;
    if (!identical(open, _ready)) return;
    final info = await open.lib.info();
    final needs = await _holdingFiles(
      () => openLibraryIndexNeeds(open.dbPath, info, indexOptions, open.order),
    );
    if (!identical(open, _ready)) return;
    // the next open makes an index of ours in its place
    if (needs == null) return close();
    open
      ..needs = needs
      ..catalog.staleBooks = needs.staleBooks
      ..catalog.baseBooks = null;
    _generation++;
    if (update) _updateIfDue(open);
  }

  /// An indexing run asked for an update after it, which runs also when the
  /// user turned the automatic updates off.
  bool _updateAsked = false;

  void _updateIfDue(_OpenIndex open) {
    if (!open.needs.update) {
      if (!open.needs.build) _updateAsked = false;
    } else if (_updateAsked || IndexUpdateMode.readStored().isAutomatic) {
      _startUpdate(open);
    }
  }

  /// Whether the index waits for the user to update it: the automatic updates
  /// are off, or the last one failed.
  bool get needsLibraryUpdate =>
      _updating == null && (_ready?.needs.update ?? false);

  /// The database version of which searches leave some books out until the user
  /// updates the index; null when they read all of them, or none is indexed.
  String? get leavesOutBooksOf {
    final open = _ready;
    if (open == null || _job != null) return null;
    final needs = open.needs;
    final waits =
        needsLibraryUpdate ||
        needs.build && !IndexUpdateMode.readStored().isAutomatic;
    return waits &&
            (needs.staleBooks.isNotEmpty || needs.toWrite.isNotEmpty) &&
            needs.toWrite.length < open.catalog.byId.length
        ? needs.fingerprint
        : null;
  }

  void _startUpdate(_OpenIndex open) {
    if (_job case final running?) {
      // it ends at the same index, unless the order changed meanwhile
      if (listEquals(_jobOrder, open.order)) return;
      running.cancel();
    }
    unawaited(_applyStoredEconomy());
    final update = _update = _updating = _runJob(
      open,
      build: false,
      ofRun: false,
    ).catchError(_logUpdateError);
    update.whenComplete(() {
      if (identical(_updating, update)) _updating = null;
    });
  }

  /// An indexing run applies the setting itself; the update has none.
  Future<void> _applyStoredEconomy() async {
    final resources = await IndexingResourceSampler.sample();
    economyIndexing = resources.useEconomy(IndexingResourceMode.readStored());
  }

  /// The update that runs behind the searches, until its books are in them.
  Future<void>? _updating;

  static void _logUpdateError(Object e, StackTrace stack) {
    if (e is IndexBuildCancelled) return;
    debugPrint('seforim: the library index update failed: $e');
    if (kDebugMode) return;
    ErrorLogFile.appendInBackground(
      title: 'Search Index Update Failure',
      error: e,
      stackTrace: stack,
      details: {'Phase': 'update library index'},
    );
  }

  /// The build or update that runs, and the order it writes in.
  LibraryIndexJob? _job;
  List<int>? _jobOrder;
  bool _jobBuilds = false;

  /// An indexing run waits for the job, and shows and stops it.
  bool _jobOfRun = false;

  /// Ends when the last build or update is in the searches, or failed.
  Future<void> _update = Future.value();

  /// The end of the job that writes to the index folder, null when none does:
  /// a job that [close] stopped is no longer [_job], but still ends.
  Future<void>? _jobEnded;

  Future<void> _runJob(
    _OpenIndex open, {
    required bool build,
    required bool ofRun,
    void Function(IndexBuildProgress progress)? onProgress,
    void Function()? onBooksWritten,
    void Function()? onSearchable,
  }) async {
    _updateAsked = false;
    for (var ended = _jobEnded; ended != null; ended = _jobEnded) {
      await ended;
    }
    if (!identical(open, _ready)) throw const IndexBuildCancelled();
    final ended = Completer<void>();
    _jobEnded = ended.future;
    void report(IndexBuildProgress p) {
      final counts = p.stage != IndexBuildStage.merging && p.total > 0;
      progress.value = ofRun && counts ? null : p;
      onProgress?.call(p);
    }

    _jobBuilds = build;
    _jobOfRun = ofRun;
    Future<void>? committed;
    final job = _job = LibraryIndexJob.start(
      dbPath: open.dbPath,
      dir: open.dir,
      options: indexOptions,
      order: _jobOrder = open.order,
      build: build,
      economy: economyIndexing,
      onProgress: report,
      onBooksWritten: () => _sync(open, update: false).then((_) {
        // a caller's read would open again a library that was closed
        if (identical(open, _ready)) onBooksWritten?.call();
      }).ignore(),
      onCommitted: () =>
          committed = _sync(open).then((_) => onSearchable?.call())..ignore(),
    );
    job.paused = _paused;
    var databaseChanged = false, stopped = false;
    try {
      await job.done;
    } on LibraryDatabaseChanged {
      databaseChanged = true;
    } on IndexBuildCancelled {
      stopped = true;
    } catch (e) {
      // the books are in; the merge is taken up again by the next open
      if (committed == null) rethrow;
      debugPrint('seforim: merging the library index failed: $e');
    } finally {
      if (identical(_job, job)) {
        _job = null;
        progress.value = null;
      }
      _jobEnded = null;
      ended.complete();
    }
    await committed;
    if (!identical(open, _ready)) {
      if (stopped) throw const IndexBuildCancelled();
      return;
    }
    // read again also after a stopped build, which wrote some books, and a job
    // that wrote nothing: another program brought the index to its end
    final again =
        databaseChanged ||
        (stopped ? build : committed == null) ||
        open.needs.update;
    if (again) await _sync(open, update: !stopped);
    if (stopped) throw const IndexBuildCancelled();
    if (again) return;
    // the merged files, in the app's order
    await open.lib.reload();
    _generation++;
  }

  /// Whether the library index has to be built, or built to its end: long
  /// work that the indexing run does ([buildLibraryIndex]), not an open.
  bool get needsLibraryBuild => _ready?.needs.build ?? false;

  /// Whether [needsLibraryBuild] is after an update of the app: the user had an
  /// index, of the previous engine or of another format, and it is not read.
  Future<bool> lostLibraryIndex() async {
    final needs = _ready?.needs;
    if (needs == null || !needs.build) return false;
    return needs.lost ||
        _foreignIndexFiles(await AppPaths.getIndexPath()).isNotEmpty;
  }

  /// Brings the library index to its end: builds what is missing of it, does
  /// the update that waits ([needsLibraryUpdate]), or waits for the job that
  /// runs. [onProgress] counts books. [onBooksWritten]: more books of a build
  /// are in the searches. [onSearchable]: every book is in the searches, and
  /// only the merge of the files is left.
  /// [IndexBuildCancelled] after [cancelLibraryBuild] or [close], or
  /// [HeldForExternalWrite] when an external write closes the library.
  Future<void> buildLibraryIndex({
    void Function(IndexBuildProgress progress)? onProgress,
    void Function()? onBooksWritten,
    void Function()? onSearchable,
  }) async {
    // the same library to the end: one that was closed is opened by its next
    // user, as its files may be copied or replaced now
    final open = await _current();
    // again when the database changed under the build
    while (open.needs.build || _updating == null && open.needs.update) {
      _job?.cancel();
      final run = _runJob(
        open,
        build: open.needs.build,
        ofRun: true,
        onProgress: onProgress,
        onBooksWritten: onBooksWritten,
        onSearchable: onSearchable,
      );
      _update = run.catchError((_) {});
      try {
        await run;
      } on IndexBuildCancelled {
        if (open.closedForExternalWrite) throw HeldForExternalWrite();
        rethrow;
      }
    }
    for (Future<void>? waited; !identical(waited, _update);) {
      await (waited = _update);
    }
  }

  /// Stops the job that [buildLibraryIndex] runs; the next one goes on from
  /// the books it wrote.
  void cancelLibraryBuild() {
    if (_jobOfRun) _job?.cancel();
  }

  /// Stops also the update behind the searches: the user stopped all of the
  /// indexing. It waits as [needsLibraryUpdate].
  void stopLibraryUpdate() {
    _updateScheduled = false;
    _job?.cancel();
  }

  /// Holds the index's cross-program update lock for a whole multi-step
  /// update, so Kitvei HaKodesh does not update the same index meanwhile.
  /// Throws a [SeforimEngineException] that [isEngineBusy] recognizes when
  /// another program holds it.
  /// Null when there is no library index yet (nothing to protect; its first
  /// build takes the lock itself).
  static Future<UpdateLock?> takeUpdateLock() async {
    final dir = await indexDir();
    if (!Directory(dir).existsSync()) return null;
    try {
      return UpdateLock.take(dir, owner: 'Otzaria');
    } catch (e) {
      if (!isEngineBusy(e)) rethrow;
      throw StateError(
        'תוכנה אחרת (כמו כתבי הקודש) מעדכנת כעת את אינדקס החיפוש. '
        'נסו שוב בעוד כמה דקות.',
      );
    }
  }

  /// The open library and its catalogue: the semantic backend's engine.
  Future<(SeforimLibrary, BookCatalog)> library() async {
    final open = await _current();
    return (open.lib, open.catalog);
  }

  /// One line's text by its line id, of the library or of the user's
  /// documents. Null when it is gone, or when the library was replaced and the
  /// id is a line of another book than [filePath] now.
  Future<String?> lineText(int lineId, {required String filePath}) async {
    final (lib, catalog) = await library();
    if (isUserId(lineId)) {
      final key = catalog.of(userBookOf(lineId))?.key;
      if (key != null && key != filePath) return null;
      final text = (await lib.userLineTexts([lineId])).single;
      return text == null ? null : personalLineOf(text);
    }
    final at = (await lib.source.lineLocations([lineId]))[lineId];
    if (at == null) return null;
    if ((catalog.of(at.bookId)?.key ?? 'id:${at.bookId}') != filePath) {
      return null;
    }
    return (await lib.source.lineTexts([lineId]))[lineId];
  }

  /// Bumped whenever the library is reopened or its index changed: sessions
  /// over an older one end.
  int get generation => _generation;

  /// True when the user index was made anew, from an older layout or a damaged
  /// one (its documents are gone), and they were not all fed again yet. Read
  /// once by the startup indexing decision ([takeUserIndexRebuilt]).
  bool _userIndexRebuilt = false;

  /// Returns whether the user index was recreated, and clears it: one
  /// re-feed per rebuild.
  bool takeUserIndexRebuilt() {
    final r = _userIndexRebuilt;
    _userIndexRebuilt = false;
    return r;
  }

  /// Whether documents that a user index lost when it was made anew may still
  /// be missing, also since an earlier run of the app ([endUserRefeed]).
  bool get userRefeedPending => _userRefeedPending;
  bool _userRefeedPending = false;

  static Future<File> _userRefeedMark() async =>
      File(p.join(await userIndexDir(), 'otzaria_refeed'));

  /// The user's documents are in the user index again.
  Future<void> endUserRefeed() async {
    if (!_userRefeedPending) return;
    _userRefeedPending = false;
    try {
      await (await _userRefeedMark()).delete();
    } on FileSystemException catch (e) {
      debugPrint('seforim: the next start feeds the user index again: $e');
    }
  }

  /// Bumped by [close]: an open still running when it closed discards its
  /// result.
  int _openEpoch = 0;

  /// The reads of seforim.db and the index files that run besides the open
  /// library and its job; [close] waits for them.
  final Set<Future<void>> _fileHolders = {};

  Future<T> _holdingFiles<T>(Future<T> Function() read) {
    final released = Completer<void>();
    _fileHolders.add(released.future);
    return read().whenComplete(() {
      _fileHolders.remove(released.future);
      released.complete();
    });
  }

  Future<void> _filesReleased() => Future.wait(_fileHolders.toList());

  /// The marks of the opens that run now ([_guardedOpen]).
  final _openMarks = <File>{};

  static Future<void> _removeMark(File mark) async {
    try {
      await mark.delete();
    } on FileSystemException {
      // it could not be written, or the exit removed it
    }
  }

  /// Runs [open] with a mark that only a crash (or a kill) leaves beside [dir];
  /// after two in a row the index is deleted first, and [open] gets true.
  Future<T> _guardedOpen<T>(
    String dir,
    Future<T> Function(bool deleted) open,
  ) async {
    final mark = File('$dir.opening');
    var crashes = 0;
    try {
      if (await mark.exists()) {
        crashes = int.tryParse(await mark.readAsString()) ?? 1;
      }
    } on FileSystemException catch (e) {
      debugPrint('seforim: reading ${mark.path} failed: $e');
    }
    final delete = crashes >= 2;
    if (delete) {
      debugPrint('seforim: opening $dir crashed twice, it is made anew');
      await _deleteFolder(dir);
      crashes = 0;
    }
    _openMarks.add(mark);
    try {
      await mark.writeAsString('${crashes + 1}');
    } on FileSystemException {
      // a first open has no index folder yet, and nothing to guard
    }
    try {
      return await open(delete);
    } finally {
      _openMarks.remove(mark);
      await _removeMark(mark);
    }
  }

  Future<_OpenIndex> _open() => _load.run(_openNow);

  Future<_OpenIndex> _openNow() async {
    final epoch = _openEpoch;
    void check() {
      if (epoch != _openEpoch) throw _ClosedWhileOpening();
    }

    await _load.phase('startupGate', startupGate);
    if (_indexClosed != null) {
      await _load.phase('indexReplace', _indexReplaced);
    }
    check();
    if (_held) throw HeldForExternalWrite();
    final dbPath = DatabaseConstants.getDatabasePath();
    if (!File(dbPath).existsSync()) throw StateError('seforim.db not found');
    final dir = await indexDir();
    final lexicons = _load.phase(
      'lexicons',
      () => _onDictionaryFile(() => _openMagicDictionary(epoch)),
    );
    final catalog = await _load.phase('catalogue', BookCatalog.load);
    final order = await _load.phase(
      'bookOrder',
      () => _appOrder(catalog),
    );
    await lexicons;
    await _filesReleased();
    check();
    // [close] waits for this part, so it must not wait for the app to open
    // the database again after an external write
    if (SqliteDataProvider.instance.isClosedForExternalWrite) {
      throw HeldForExternalWrite();
    }
    return _holdingFiles(() async {
      final (needs, lib) = await _guardedOpen(dir, (_) async {
        final needs = await _load.phase(
          'checkIndex',
          () => prepareLibraryIndex(dbPath, dir, indexOptions, order),
        );
        check();
        return (
          needs,
          await _load.phase('openIndex', () => _openLibrary(dir, dbPath)),
        );
      });
      try {
        check();
        await _guardedOpen(
          await userIndexDir(),
          (deleted) => _load.phase(
            'openUserIndex',
            () => _openUserIndex(lib, deleted: deleted),
          ),
        );
        catalog.attachUserDocuments(await lib.documents());
        check();
      } catch (_) {
        // an open that fails half-way holds nothing
        await lib.close();
        rethrow;
      }
      catalog.staleBooks = needs.staleBooks;
      _generation++;
      _followedAt = DateTime.now();
      final open = _ready = _OpenIndex(
        lib,
        catalog,
        dbPath: dbPath,
        dir: dir,
        order: order,
        needs: needs,
      );
      _updateIfDue(open);
      if (!needs.build) unawaited(_holdingFiles(_retireForeignIndex));
      return open;
    });
  }

  /// Ours is ready: nothing reads the previous engine's index any more.
  static Future<void> _retireForeignIndex() async {
    try {
      await removeForeignIndex(await AppPaths.getIndexPath());
    } catch (e) {
      debugPrint('seforim: removing the old index failed: $e');
    }
  }

  static Future<SeforimLibrary> _openLibrary(String dir, String dbPath) async {
    // searches read seforim.db through the app's own connection
    final source = await openAppSeforimDataSource();
    try {
      return await SeforimLibrary.open(
        dir,
        source: source,
        opener: appSeforimOpener(dbPath),
        closeSource: true,
      );
    } catch (_) {
      source.close();
      rethrow;
    }
  }

  /// What the documents of the user index were written as: the engine's format
  /// and this app's own layout of them (raise the number when it changes).
  static const _userIndexLayout = '$indexSchemaVersion/1';

  /// A user index of another layout, or that the engine cannot read, is made
  /// anew: its documents are fed again from the app's own files
  /// ([takeUserIndexRebuilt]). So is one that was [deleted] just now.
  Future<void> _openUserIndex(
    SeforimLibrary lib, {
    required bool deleted,
  }) async {
    final path = await userIndexDir();
    final dir = Directory(path);
    final layout = File(p.join(path, 'otzaria_layout'));
    final empty = !await dir.exists() || await dir.list().isEmpty;
    var rebuilt =
        deleted ||
        !empty &&
            (!await layout.exists() ||
                await layout.readAsString(encoding: latin1) !=
                    _userIndexLayout);
    try {
      rebuilt |= await lib.openUserIndex(path, create: empty || rebuilt);
    } catch (e) {
      if (!isUnusableIndexError(e)) rethrow;
      debugPrint('seforim: the user index is unreadable, made anew: $e');
      await lib.openUserIndex(path, create: true);
      rebuilt = true;
    }
    final refeed = await _userRefeedMark();
    if (rebuilt) await refeed.create();
    if (empty || rebuilt) await layout.writeAsString(_userIndexLayout);
    _userRefeedPending = rebuilt || await refeed.exists();
    _userIndexRebuilt |= _userRefeedPending;
  }

  /// The library's books in the app's own catalogue order
  /// (IndexingRepository.buildBookOrder), which differs from seforim.db's.
  static Future<List<int>> _appOrder(BookCatalog catalog) async =>
      catalog.setOrder(
        await IndexingRepository.buildBookOrder(catalog.library!),
      );

  /// Loads the lexicons of [request]'s advanced word options, and only
  /// them: no other search reads them (1.6 MB of JSON, ~0.4 s of CPU).
  Future<void>? lexiconsFor(SearchEngineRequest request) {
    if (request.searchMode != SearchMode.advanced ||
        (translations != null && acronyms != null) ||
        (request.searchOptions.isEmpty &&
            request.negativeSearchOptions.isEmpty) ||
        UserRegexQuery.isValid(request.query)) {
      return null;
    }
    bool asks(String option) =>
        request.searchOptions.values.any((word) => word[option] == true) ||
        (request.negativeQuery.isNotEmpty &&
            request.negativeSearchOptions.values.any(
              (word) => word[option] == true,
            ));

    // decoding one takes long enough to drop frames
    Future<T?> decode<T>(String asset, T Function(String json) parse) async {
      try {
        final json = await rootBundle.loadString(asset, cache: false);
        return await compute(parse, json);
      } catch (e) {
        debugPrint('seforim: the lexicon $asset is unavailable: $e');
        return null;
      }
    }

    final pending = [
      if (translations == null && asks(OtzariaOption.aramaicTranslation))
        _translations ??=
            decode(
                  'assets/dictionary.json',
                  TranslationLexicon.parse,
                )
                .then((v) => translations = v)
                .whenComplete(() => _translations = null),
      if (acronyms == null && asks(OtzariaOption.acronyms))
        _acronyms ??= decode(
          'assets/search_acronyms.json',
          AcronymLexicon.parse,
        ).then((v) => acronyms = v).whenComplete(() => _acronyms = null),
    ];
    return switch (pending.length) {
      0 => null,
      1 => pending.single,
      _ => Future.wait(pending),
    };
  }

  Future<void>? _translations, _acronyms;

  /// The end of the last use of the lexical.db file, null when none runs.
  Future<void>? _dictionaryFile;

  /// Runs [use] after the uses of the lexical.db file before it.
  Future<void> _onDictionaryFile(Future<void> Function() use) async {
    final before = _dictionaryFile;
    final ended = Completer<void>();
    _dictionaryFile = ended.future;
    try {
      if (before != null) await before;
      await use();
    } finally {
      if (identical(_dictionaryFile, ended.future)) _dictionaryFile = null;
      ended.complete();
    }
  }

  Future<void> _openMagicDictionary(int epoch) async {
    if (magicDictionary != null || epoch != _openEpoch) return;
    try {
      final path = await AppPaths.getMagicDictionaryPath();
      // a download that could not replace the file while it was open
      await MagicDictionaryDownloader.installStagedBeforeAttach(path);
      if (epoch != _openEpoch) return;
      magicDictionary = openAppLexicalDictionary(path);
    } catch (e) {
      debugPrint('seforim: magic dictionary unavailable: $e');
    }
  }

  void _closeMagicDictionary() {
    magicDictionary?.close();
    magicDictionary = null;
  }

  /// Runs [replace] while lexical.db is closed (Windows locks an open file);
  /// the searches after it use the new one.
  Future<void> replaceMagicDictionary(Future<void> Function() replace) =>
      _onDictionaryFile(() async {
        _closeMagicDictionary();
        try {
          await replace();
        } finally {
          if (_opening != null) await _openMagicDictionary(_openEpoch);
          _generation++;
        }
      });

  /// Releases the engine's caches (issue #40) when the library is open.
  Future<void> releaseMemoryIfOpen() async => _ready?.lib.releaseMemory();

  /// Closes a library that is open on other paths than the settings name now.
  /// One that is open where it should be stays: it follows the changes itself,
  /// and closing it would stop its build.
  Future<void> closeIfMoved() async {
    final opening = _opening;
    if (opening == null) return;
    try {
      final open = await opening;
      if (open.dbPath == DatabaseConstants.getDatabasePath() &&
          open.dir == await indexDir()) {
        return;
      }
    } catch (_) {
      return; // it is not open
    }
    if (identical(opening, _opening)) await close();
  }

  /// The wait of a write for the merge of the user index: it has the index
  /// open for itself.
  Future<void>? _mergeEnd;

  /// The end of the [withIndexClosed] that runs, null when none does.
  Future<void>? _indexClosed;

  Future<void> _indexReplaced() async {
    for (var ended = _indexClosed; ended != null; ended = _indexClosed) {
      await ended;
    }
  }

  /// Runs [use], which may delete, copy or replace the index folder: nothing
  /// here reads or writes it, and an open waits for the end. [use] must not
  /// need the open library.
  Future<T> withIndexClosed<T>(Future<T> Function() use) async {
    for (var ended = _indexClosed; ended != null; ended = _indexClosed) {
      await ended;
    }
    final ended = Completer<void>();
    _indexClosed = ended.future;
    try {
      await close();
      if (_mergeEnd case final running?) await running;
      // a job that was stopped still writes its last file
      if (_jobEnded case final running?) await running;
      return await use();
    } finally {
      _indexClosed = null;
      ended.complete();
    }
  }

  /// Closes the library, with the last write of a job that was stopped.
  Future<void> closeForIndexReplace() => withIndexClosed(() async {});

  /// Closes the library as [withIndexClosed] does, until the function that
  /// this returns is called.
  Future<void Function()> holdIndexClosed() async {
    final held = Completer<void>(), end = Completer<void>();
    unawaited(
      withIndexClosed(() {
        held.complete();
        return end.future;
      }).catchError(held.completeError),
    );
    await held.future;
    return end.complete;
  }

  /// Closes the engine; the next search opens it again. When this completes
  /// nothing here reads the library's files.
  Future<void> close() async {
    _openEpoch++;
    _opening = null;
    final open = _ready;
    _ready = null;
    final job = _job;
    _job = null;
    progress.value = null;
    _closeMagicDictionary();
    job?.cancel();
    await job?.databaseReleased;
    await open?.lib.close();
    await _filesReleased();
    if (_dictionaryFile case final running?) await running;
  }

  /// [close] of a process that ends now: does not wait for what still runs,
  /// and nothing opens the library again.
  void closeForAppExit() {
    _held = true;
    close().ignore();
    // an open that the exit cuts is not a crash
    for (final mark in _openMarks) {
      unawaited(_removeMark(mark));
    }
  }

  Future<_OpenIndex> _start() {
    final opening = _opening = _open();
    opening.then<void>(
      (_) {},
      onError: (Object _) {
        // a failed open is tried again by the next search
        if (identical(_opening, opening)) _opening = null;
      },
    );
    return opening;
  }
}

/// The library is not opened while the app writes seforim.db (library update,
/// import); it opens when the write is done.
class HeldForExternalWrite extends StateError {
  HeldForExternalWrite() : super('seforim.db is held for an external write');
}

class _ClosedWhileOpening extends StateError {
  _ClosedWhileOpening() : super('seforim: closed while opening');
}

/// The user index of the backend's open library; a commit also refreshes
/// the result catalogue's document map.
class _UserIndexOfBackend implements UserIndexStore {
  _UserIndexOfBackend(this._backend);
  final SeforimBackend _backend;

  Future<_OpenIndex> get _open => _backend._opening ?? _backend._start();

  @override
  Future<List<UserDocumentInfo>> documents() async =>
      (await _open).lib.documents();

  @override
  Future<int> updateUserDocuments({
    List<UserDocument> put = const [],
    List<String> delete = const [],
    bool merge = true,
    bool economy = false,
  }) async {
    await _open;
    await (_backend._mergeEnd ??= _mergeEnded().whenComplete(
      () => _backend._mergeEnd = null,
    ));
    final open = await _open;
    final (lib, catalog) = (open.lib, open.catalog);
    // a search that starts during the commit is of neither state: a page that
    // follows one of before it, or of during it, is searched anew
    _backend._generation++;
    final int n;
    try {
      n = await lib.updateUserDocuments(
        put: put,
        delete: delete,
        merge: merge,
        threads: userIndexThreads,
        lowPriority: economy,
      );
    } finally {
      _backend._generation++;
    }
    try {
      await catalog.refreshUserBooks();
    } catch (e) {
      // the commit already landed: keep the old map and still attach
      debugPrint('seforim: refreshing the user books failed: $e');
    }
    catalog.attachUserDocuments(await lib.documents());
    return n;
  }

  /// The engine merges an index of several segments when it is opened. A
  /// search that starts during the open waits for it.
  @override
  Future<void> startMerge() async {
    final dir = await SeforimBackend.userIndexDir();
    await _filesSettled(dir);
    await updateUserDocuments(merge: false);
    await _filesSettled(dir);
    final open = await _open;
    final reopened = _backend._opening = () async {
      await _backend._openUserIndex(open.lib, deleted: false);
      return open;
    }();
    try {
      await reopened;
    } catch (_) {
      if (identical(open, _backend._ready)) await _backend.close();
      rethrow;
    }
  }

  /// The engine goes on merging for a moment after a commit. A write deletes
  /// only the files no merge reads, and an open sees only those there by then.
  /// Files that never stop changing are not waited for longer than a minute.
  static Future<void> _filesSettled(String path) => Isolate.run(() async {
    Map<String, int> sizes() => {
      for (final file in Directory(path).listSync())
        file.path: file.statSync().size,
    };
    final waited = Stopwatch()..start();
    for (
      var before = const <String, int>{}, now = sizes();
      !mapEquals(before, now) && waited.elapsed < const Duration(minutes: 1);
      now = sizes()
    ) {
      before = now;
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  });

  /// Waited for here, not by the write itself: there the searches would wait.
  static Future<void> _mergeEnded() async {
    final dir = await SeforimBackend.userIndexDir();
    await Isolate.run(() async {
      final index = SeforimIndex.openReadOnly(dir);
      try {
        while (index.backgroundMergeRunning) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      } finally {
        index.closeAndWait();
      }
    });
  }
}
