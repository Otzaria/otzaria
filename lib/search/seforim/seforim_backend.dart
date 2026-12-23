// The full-text search backend (KleiKodesh seforim_search): opens the library (seforim.db + its own index),
// builds the index on first run with progress, and maps the app's book
// identities and facets onto the engine's book ids.
import 'dart:async';
import 'dart:isolate';

import 'package:otzaria/search/utils/book_fingerprints.dart';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/indexing/utils/book_facet_metadata_cache.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/book_facet.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria_search/seforim_db.dart';
import 'package:otzaria_search/otzaria_search.dart'
    show
        IndexOptions,
        NoteLayout,
        SeforimIndex,
        TranslationLexicon,
        UpdateLock,
        isEngineBusy;

import 'package:otzaria_search/acronym_lexicon.dart';
import 'app_seforim_db.dart';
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
  final Library? library;

  HiddenLibrarySelection? _hiddenFor;
  Set<int> _hiddenIds = const {};

  /// The library books [hidden] keeps out of search (Otzaria drops them from
  /// its index; here the library index stays whole and the search skips them).
  Set<int> hiddenBookIds(HiddenLibrarySelection hidden) {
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

  static Future<BookCatalog> load() async {
    final library = await DataRepository.instance.library;
    await BookFacetMetadataCache.instance.warmUp();
    final out = <int, CatalogBook>{};
    final others = <String, CatalogBook>{};
    for (final book in library.getAllBooks()) {
      final id = book.id;
      final entry = _entry(book);
      if (id != null && book.source is OfficialBookSource) {
        out[id] = entry;
      } else {
        others[entry.key] = entry;
      }
    }
    return BookCatalog(out, others, library);
  }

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
        for (final book in library.getAllBooks())
          if (book.id == null || book.source is! OfficialBookSource)
            BookIdentity.indexedFilePath(book): _entry(book),
      });
  }

  /// Maps the user index's documents to the app's books by key.
  void attachUserDocuments(List<UserDocumentInfo> docs) {
    byUserBookId.clear();
    for (final d in docs) {
      if (byKey[d.key] case final b?) byUserBookId[d.bookId] = b;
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
  /// category facets are OR-ed; dimension facets (author / era / base)
  /// narrow them (OR within the dimensions). Notes books follow their book.
  /// Hidden library books ([hidden]) are left out, with their notes books.
  List<int>? booksFor(
    List<String> facets, {
    HiddenLibrarySelection hidden = const HiddenLibrarySelection(),
  }) {
    final cats = FacetHelper.categoryFacetsOf(facets);
    final dims = FacetHelper.dimensionFacetsOf(facets);
    final skip = hiddenBookIds(hidden);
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
      final dimOk = dims.isEmpty || dims.any((d) => f.any((x) => _under(x, d)));
      return catOk && dimOk;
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

/// The build position after each real book, in the build's catalog order
/// (footnote books count toward the book they follow).
List<int> _bookLineEnds(String dbPath) {
  final db = appSeforimOpener(dbPath)();
  try {
    final counts = db.bookLineCounts();
    final ends = <int>[];
    var position = 0;
    for (final id in db.catalogBookOrder()) {
      position += counts[id] ?? 0;
      if (isVirtualId(id)) {
        if (ends.isNotEmpty) ends.last = position;
      } else {
        ends.add(position);
      }
    }
    return ends;
  } finally {
    db.close();
  }
}

/// How many of [ends] lie at or before [position].
int _booksBefore(List<int> ends, int position) {
  var lo = 0, hi = ends.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (ends[mid] <= position) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

/// The open seforim-engine backend (one per app run).
class SeforimBackend {
  SeforimBackend._();
  static final instance = SeforimBackend._();

  /// The native engine's version, once the library was opened (a report
  /// never loads the engine).
  static String? get nativeVersionIfLoaded =>
      instance._opening == null ? null : SeforimIndex.nativeVersion;

  /// Index build / update progress for the UI (null when idle).
  final progress = ValueNotifier<IndexBuildProgress?>(null);

  /// Books done of a running full build (null until the book bounds are read).
  final bookProgress = ValueNotifier<({int done, int total})?>(null);

  Future<(SeforimLibrary, BookCatalog)>? _opening;

  /// The index options: positions (word distance, relevance) and the marks
  /// kept (Otzaria's nikud / te'amim matching runs as vocalized walks).
  /// Each line's footnotes are parts of the line, laid out at their place in
  /// it as Otzaria 7.6.2 does (rehydrate_inline_notes).
  static const indexOptions = IndexOptions(
    positions: true,
    keepMarks: true,
    textParts: true,
    noteLayout: NoteLayout.otzaria,
  );

  /// Otzaria's search lexicons (the app's own assets), loaded with the
  /// engine: Aramaic translation, acronyms, the magic dictionary.
  TranslationLexicon? translations;
  AcronymLexicon? acronyms;
  LexicalDictionary? magicDictionary;

  /// Each official book's generation order (Otzaria's generation sort).
  Map<int, int> generations = const {};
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

  /// False in the release index builder: its fresh index folder must never
  /// adopt a stray legacy index sitting beside it.
  static bool migrateLegacyIndexes = true;

  /// Moves the indexes of builds that kept them beside the index folder.
  static Future<void> _migrateLegacyIndexes() async {
    if (!migrateLegacyIndexes) return;
    await migrateLegacyIndexesIn(await AppPaths.getIndexPath());
  }

  /// [root]'s legacy siblings (`seforim_index`, `seforim_user_index`) move
  /// into it. When the new library folder already exists the legacy library
  /// index is a leftover (rebuildable from seforim.db) and is removed, so its
  /// GBs are not orphaned. The legacy user index holds the user's own
  /// documents: it replaces only an empty new user folder and is otherwise
  /// kept. A legacy name that is the index folder itself (or holds it) is
  /// never touched.
  @visibleForTesting
  static Future<void> migrateLegacyIndexesIn(String root) async {
    for (final (old, now, rebuildable) in [
      ('seforim_index', libraryIndexFolder, true),
      ('seforim_user_index', userIndexFolder, false),
    ]) {
      final from = Directory(p.join(p.dirname(root), old));
      final to = Directory(p.join(root, now));
      if (!from.existsSync() ||
          p.equals(from.path, root) ||
          p.isWithin(from.path, root)) {
        continue;
      }
      try {
        if (to.existsSync()) {
          if (rebuildable) {
            await from.delete(recursive: true);
            continue;
          }
          if (to.listSync().isNotEmpty) continue;
          await to.delete();
        }
        await to.parent.create(recursive: true);
        await from.rename(to.path);
      } catch (e) {
        debugPrint('seforim: index migration from ${from.path} failed: $e');
      }
    }
  }

  /// Removes original Otzaria's index from the index folder: otzaria_search_engine
  /// kept its Tantivy index at the folder's root, and an update from it to this
  /// build would leave it there unused (GBs). Ours lives only in
  /// [libraryIndexFolder] and [userIndexFolder], so a root Tantivy index
  /// (meta.json + .managed.json) is always the old engine's. Only the old
  /// index's own files go (Tantivy segment and meta files, its
  /// otzaria_index_meta.json and prebuilt marker); never a folder, never any
  /// other file, so a custom index folder that holds other things is safe.
  @visibleForTesting
  static Future<void> removeForeignIndex(String root) async {
    final dir = Directory(root);
    if (!File(p.join(root, 'meta.json')).existsSync() ||
        !File(p.join(root, '.managed.json')).existsSync()) {
      return;
    }
    final tantivyFile = RegExp(
      r'^([0-9a-f]{32}(\.[0-9]+)?\.(idx|pos|term|store|fast|fieldnorm|del)'
      r'|meta\.json|\.managed\.json|\.tantivy-[a-z-]+\.lock'
      r'|otzaria_index_meta\.json|\.otzaria_prebuilt_index)$',
    );
    for (final entry in dir.listSync(followLinks: false)) {
      if (entry is! File || !tantivyFile.hasMatch(p.basename(entry.path))) {
        continue;
      }
      try {
        await entry.delete();
      } catch (e) {
        debugPrint(
          'seforim: removing the old index file ${entry.path} failed: $e',
        );
      }
    }
  }

  /// The user's economy indexing choice (TantivyDataProvider sets it): the
  /// user index writer then runs one thread at background priority.
  bool economyIndexing = false;

  /// The indexing run's engine calls on this backend (user documents to the
  /// user index; official books stay with the library index).
  Future<SeforimIndexWriteEngine> indexWriter() async {
    final (_, catalog) = await (_opening ?? _start());
    return _writer ??= SeforimIndexWriteEngine(
      _UserIndexOfBackend(this),
      // the catalogue of the LATEST open: the writer outlives a reopen (a DB
      // change), and the indexed books read after it must be the new ones
      libraryKeys: () => [
        for (final b in (_catalog ?? catalog).byId.values) b.key,
      ],
      onLibraryBookChanged: () => _libraryChanged = true,
      onRollback: () => _libraryChanged = false,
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
  bool _libraryChanged = false;

  /// After an indexing commit: a changed official book (a library update)
  /// closes the library once the indexing run is over; reopening applies the
  /// per-book update (buildOrUpdateIndex by contentHash + background merge).
  /// Never mid-run: the run's later commits would wait for the update.
  void afterCommit() {
    if (!_libraryChanged) return;
    final indexing = TantivyDataProvider.instance.isIndexing;
    if (indexing.value) {
      void onDone() {
        if (indexing.value) return;
        indexing.removeListener(onDone);
        afterCommit();
      }

      indexing.addListener(onDone);
      return;
    }
    _libraryChanged = false;
    unawaited(_reopenAfterDbChange(closeFirst: true));
  }

  /// seforim.db is closed for an external write: nothing may open it.
  bool _held = false;

  /// Deletes every user document (the index's clear); the next open makes
  /// an empty user index.
  Future<void> clearUserIndex() async {
    await close();
    final d = Directory(await userIndexDir());
    if (d.existsSync()) await d.delete(recursive: true);
  }

  /// The app is about to close / replace seforim.db (library update, import,
  /// exit): release the engine and the app connection it reads.
  Future<void> holdForExternalWrite() {
    _held = true;
    _openBeforeHold |= _opening != null;
    return close();
  }

  /// Whether the library was open (in use) when the hold began.
  bool _openBeforeHold = false;

  /// seforim.db is open again: when the library was open before the hold, update the
  /// library index (per-book by contentHash + background merge) and reopen.
  /// [reopened] false: the app keeps the DB closed (a failed replace).
  void releaseExternalWriteHold({required bool reopened}) {
    _held = false;
    final wasOpen = _openBeforeHold;
    _openBeforeHold = false;
    if (!reopened || !wasOpen) return;
    unawaited(_reopenAfterDbChange());
  }

  /// Reopens after the app wrote seforim.db (per-book update).
  Future<void> _reopenAfterDbChange({bool closeFirst = false}) async {
    try {
      if (closeFirst) await close();
      await (_opening ?? _start());
    } catch (e) {
      debugPrint('seforim: reopen after a DB change failed: $e');
    }
  }

  /// The search operations on the seforim engine; opens (and on first run
  /// builds) the index.
  Future<SeforimSearchEngineOperations> operations() async {
    final (lib, catalog) = await (_opening ?? _start());
    await _followOtherProcess(lib);
    return SeforimSearchEngineOperations(lib, catalog, 'seforim:$_generation');
  }

  DateTime _reloadCheckedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Follows another program's update of the shared index (Kitvei HaKodesh
  /// uses the same index): the engine reloads only when the index changed.
  /// Checked at most once a second.
  Future<void> _followOtherProcess(SeforimLibrary lib) async {
    final now = DateTime.now();
    if (now.difference(_reloadCheckedAt) < const Duration(seconds: 1)) return;
    _reloadCheckedAt = now;
    try {
      if (await lib.worker.reloadIfChanged()) _generation++;
    } catch (e) {
      debugPrint('seforim: reload after another program\'s update failed: $e');
    }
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

  /// The open library and its catalogue (opens, and on first run builds, the
  /// index): the semantic backend's engine.
  Future<(SeforimLibrary, BookCatalog)> library() => _opening ?? _start();

  /// One library line's text by its line id (null when it is gone).
  Future<String?> lineText(int lineId) async {
    final (lib, _) = await library();
    return (await lib.source.lineTexts([lineId]))[lineId];
  }

  /// Bumped whenever the library is reopened: sessions over an older one end.
  int get generation => _generation;

  /// True when the engine recreated the user index from an older layout in
  /// this run of the app (its documents are gone). Read once by the startup
  /// indexing decision ([takeUserIndexRebuilt]).
  bool _userIndexRebuilt = false;

  /// Returns whether the user index was recreated, and clears it: one
  /// re-feed per rebuild.
  bool takeUserIndexRebuilt() {
    final r = _userIndexRebuilt;
    _userIndexRebuilt = false;
    return r;
  }

  /// Bumped by [close]: an open still running when it closed discards its
  /// result instead of making the closer wait for it.
  int _openEpoch = 0;

  Future<(SeforimLibrary, BookCatalog)> _open() async {
    final epoch = _openEpoch;
    void check() {
      if (epoch != _openEpoch) {
        throw StateError('seforim: closed while opening');
      }
    }

    try {
      if (_held) throw StateError('seforim.db is held for an external write');
      final dbPath = DatabaseConstants.getDatabasePath();
      if (!File(dbPath).existsSync()) throw StateError('seforim.db not found');
      await _migrateLegacyIndexes();
      await removeForeignIndex(await AppPaths.getIndexPath());
      final dir = await indexDir();
      // the engine reports nothing while it prepares the build
      progress.value = const IndexBuildProgress(IndexBuildStage.indexing, 0, 0);
      List<int>? bookEnds;
      Future<void>? readingBookEnds;
      await for (final p in SeforimLibrary.buildOrUpdateIndex(
        appSeforimOpener(dbPath),
        dir,
        options: indexOptions,
      )) {
        progress.value = p;
        if (p.stage == IndexBuildStage.indexing && p.total > 0) {
          readingBookEnds ??= Isolate.run(() => _bookLineEnds(dbPath))
              .then<void>((ends) => bookEnds = ends)
              .catchError((Object e) => debugPrint('seforim: book bounds: $e'));
          final ends = bookEnds;
          if (ends != null) {
            bookProgress.value = (
              done: _booksBefore(ends, p.done),
              total: ends.length,
            );
          }
        }
        if (p.stage == IndexBuildStage.indexing && p.done % 500000 < 1000) {
          debugPrint('seforim index: $p');
        }
      }
      progress.value = null;
      bookProgress.value = null;
      check();
      _generation++;
      // searches read seforim.db through the app's own connection
      final source = await openAppSeforimDataSource();
      final userDir = await userIndexDir();
      final fresh =
          !await Directory(userDir).exists() ||
          await Directory(userDir).list().isEmpty;
      final SeforimLibrary lib;
      try {
        lib = await SeforimLibrary.open(
          dir,
          source: source,
          closeSource: true,
        );
      } catch (_) {
        source.close();
        rethrow;
      }
      // the user index is opened here (not through open()) to learn whether
      // the engine recreated it from an older layout: its documents are then
      // gone and the next indexing run must feed them again
      try {
        if (await lib.openUserIndex(userDir, create: fresh)) {
          _userIndexRebuilt = true;
        }
      } catch (_) {
        await lib.close();
        rethrow;
      }
      final BookCatalog catalog;
      try {
        await _applyAppOrder(lib, dir);
        await _loadLexicons();
        catalog = await BookCatalog.load();
        catalog.attachUserDocuments(await lib.documents());
      } catch (_) {
        // an open that fails half-way holds nothing (the index files stay free)
        await lib.close();
        rethrow;
      }
      if (epoch != _openEpoch) {
        await lib.close();
        check();
      }
      _catalog = catalog;
      return (lib, catalog);
    } catch (_) {
      progress.value = null;
      bookProgress.value = null;
      if (epoch == _openEpoch) _opening = null;
      rethrow;
    }
  }

  /// The app's own catalogue order (IndexingRepository.buildBookOrder, what
  /// the Rust engine gets through setBookOrder) differs from seforim.db's:
  /// the index is re-sorted into it once (one merge, stamped), so catalogue
  /// results come in the app's order. Also takes the generation order.
  Future<void> _applyAppOrder(SeforimLibrary lib, String dir) async {
    final entries = await IndexingRepository.buildBookOrder(
      await DataRepository.instance.library,
    );
    final byOrder = <(int, int)>[];
    final gens = <int, int>{};
    for (final e in entries) {
      if (!e.filePath.startsWith('id:')) continue;
      final id = int.tryParse(e.filePath.substring(3));
      if (id == null) continue;
      byOrder.add((e.catalogueOrder, id));
      gens[id] = e.generationOrder;
      gens[noteIdBase + id] = e.generationOrder;
    }
    byOrder.sort(
      (a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2),
    );
    generations = gens;
    final order = [
      for (final (_, id) in byOrder) ...[id, noteIdBase + id],
    ];
    final stamp = File(p.join(dir, 'app_order.stamp'));
    // Object.hashAll is seeded per run: a stamp of it never matched, so every
    // start re-sorted the whole index (minutes before the first search).
    final want =
        '${order.length}:${stableOrderHash(order)}:${lib.source.fingerprint()}';
    if (stamp.existsSync() && stamp.readAsStringSync() == want) return;
    progress.value = const IndexBuildProgress(
      IndexBuildStage.merging,
      0,
      0,
      message: 'app order',
    );
    await lib.resort(order);
    stamp.writeAsStringSync(want);
    progress.value = null;
  }

  Future<void> _loadLexicons() async {
    try {
      translations ??= TranslationLexicon.parse(
        await rootBundle.loadString('assets/dictionary.json'),
      );
    } catch (e) {
      debugPrint('seforim: translation lexicon unavailable: $e');
    }
    try {
      acronyms ??= AcronymLexicon.parse(
        await rootBundle.loadString('assets/search_acronyms.json'),
      );
    } catch (e) {
      debugPrint('seforim: acronym lexicon unavailable: $e');
    }
    try {
      magicDictionary ??= openAppLexicalDictionary(
        await AppPaths.getMagicDictionaryPath(),
      );
    } catch (e) {
      debugPrint('seforim: magic dictionary unavailable: $e');
    }
  }

  /// Releases the engine's caches (issue #40) when the library is open.
  Future<void> releaseMemoryIfOpen() async {
    final o = _opening;
    if (o == null) return;
    final ready = _ready[o];
    if (ready != null) await ready.$1.worker.releaseMemory();
  }

  /// Closes the engine (a DB change: the next search updates and reopens).
  Future<void> close() async {
    final o = _opening;
    _opening = null;
    _openEpoch++;
    if (o == null) return;
    // an open still running closes its own result (never waited for here:
    // it may be building the index, or waiting for seforim.db to reopen)
    final (SeforimLibrary, BookCatalog)? ready = _ready[o];
    if (ready != null) await ready.$1.close();
  }

  /// The catalogue of the last finished open (the index writer's library keys).
  BookCatalog? _catalog;

  /// Opens that finished, by their future (what [close] may close now).
  final _ready = Expando<(SeforimLibrary, BookCatalog)>();

  Future<(SeforimLibrary, BookCatalog)> _start() {
    final f = _open();
    _opening = f;
    f.then<void>((v) {
      _ready[f] = v;
    }, onError: (Object _) {});
    return f;
  }
}

/// The user index of the backend's open library; a commit also refreshes
/// the result catalogue's document map.
class _UserIndexOfBackend implements UserIndexStore {
  _UserIndexOfBackend(this._backend);
  final SeforimBackend _backend;

  Future<(SeforimLibrary, BookCatalog)> get _lib =>
      _backend._opening ?? _backend._start();

  @override
  Future<List<UserDocumentInfo>> documents() async =>
      (await _lib).$1.documents();

  @override
  Future<int> updateUserDocuments({
    List<UserDocument> put = const [],
    List<String> delete = const [],
    bool merge = true,
    bool economy = false,
  }) async {
    final (lib, catalog) = await _lib;
    final n = await lib.updateUserDocuments(
      put: put,
      delete: delete,
      merge: merge,
      threads: economy ? economyIndexingThreads : 0,
      lowPriority: economy,
    );
    try {
      await catalog.refreshUserBooks();
    } catch (e) {
      // the commit already landed: keep the old map and still attach
      debugPrint('seforim: refreshing the user books failed: $e');
    }
    catalog.attachUserDocuments(await lib.documents());
    _backend.afterCommit();
    return n;
  }
}

/// FNV-1a over [ids] (64-bit, wrapping): the same value in every run, unlike
/// [Object.hashAll], so a stamp made of it survives a restart.
@visibleForTesting
String stableOrderHash(List<int> ids) {
  var h = 0xcbf29ce484222325;
  for (final id in ids) {
    var v = id;
    for (var i = 0; i < 8; i++) {
      h ^= v & 0xff;
      h *= 0x100000001b3;
      v >>= 8;
    }
  }
  String hex32(int x) => x.toRadixString(16).padLeft(8, '0');
  return hex32(h >>> 32) + hex32(h & 0xffffffff);
}
