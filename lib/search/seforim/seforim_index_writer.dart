// The indexing run's engine calls (IndexWriteEngine) on the seforim engine:
// every document outside the official library (user text books, PDFs,
// attached / external libraries, user_books.db books) goes to the engine's
// USER index, one document per book key (the app's indexed file path). The
// library index is built from seforim.db by the backend itself
// (buildOrUpdateIndex) and is never written here: an official book ('id:N')
// is reported as indexed, and a changed one schedules the library update.
//
// The stamp of a user document carries the app's change markers
// (metadataHash / sourceHash / textHash), so getBookStamps gives the change
// detector exactly what the old engine stored.
import 'dart:convert';

import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/utils/book_fingerprints.dart';

import 'dart:typed_data';

import 'package:otzaria/indexing/repository/index_write_engine.dart';
import 'package:otzaria_search/seforim_db.dart' as sdb;

/// The app's change markers in a user document's stamp.
class SeforimStamp {
  const SeforimStamp(this.metadataHash, this.sourceHash, this.textHash);
  final BigInt metadataHash, sourceHash, textHash;

  static const _prefix = 'otz1';

  String encode() =>
      '$_prefix;m=${metadataHash.toRadixString(16)};s=${sourceHash.toRadixString(16)};t=${textHash.toRadixString(16)}';

  /// Null for a stamp this app did not write.
  static SeforimStamp? decode(String stamp) {
    final parts = stamp.split(';');
    if (parts.isEmpty || parts.first != _prefix) return null;
    final v = <String, BigInt>{};
    for (final p in parts.skip(1)) {
      final eq = p.indexOf('=');
      if (eq <= 0) return null;
      final n = BigInt.tryParse(p.substring(eq + 1), radix: 16);
      if (n == null) return null;
      v[p.substring(0, eq)] = n;
    }
    return SeforimStamp(
      v['m'] ?? BigInt.zero,
      v['s'] ?? BigInt.zero,
      v['t'] ?? BigInt.zero,
    );
  }
}

/// The few user-index calls the writer makes (SeforimLibrary has them).
abstract interface class UserIndexStore {
  Future<List<sdb.UserDocumentInfo>> documents();
  Future<int> updateUserDocuments({
    List<sdb.UserDocument> put,
    List<String> delete,
    bool merge,
    bool economy,
  });
}

/// Writer settings of economy indexing: one indexing thread at background
/// priority (the user's "economy" toggle; off = the engine's defaults).
const economyIndexingThreads = 1;

class LibraryUserIndexStore implements UserIndexStore {
  LibraryUserIndexStore(this.lib);
  final sdb.SeforimLibrary lib;
  @override
  Future<List<sdb.UserDocumentInfo>> documents() => lib.documents();
  @override
  Future<int> updateUserDocuments({
    List<sdb.UserDocument> put = const [],
    List<String> delete = const [],
    bool merge = true,
    bool economy = false,
  }) => lib.updateUserDocuments(
    put: put,
    delete: delete,
    merge: merge,
    threads: economy ? economyIndexingThreads : 0,
    lowPriority: economy,
  );
}

class SeforimIndexWriteEngine implements IndexWriteEngine {
  SeforimIndexWriteEngine(
    this._store, {
    required this._libraryKeys,
    required this._onLibraryBookChanged,
    this._onRollback,
    bool Function()? economy,
    BigInt Function({
      required String title,
      required String topics,
      List<String>? extraFacets,
    })?
    metadataFingerprint,
    Future<BigInt> Function({required List<int> text})? textFingerprint,
    Future<BigInt?> Function(LibraryBookInput book)? libraryTextFingerprint,
  }) : _economy = economy ?? _off,
       _metadata = metadataFingerprint ?? computeBookMetadataFingerprint,
       _text = textFingerprint ?? computeContentFingerprintBytes,
       _libraryText = libraryTextFingerprint;

  final UserIndexStore _store;
  final Iterable<String> Function() _libraryKeys;
  final void Function() _onLibraryBookChanged;
  final void Function()? _onRollback;
  final bool Function() _economy;
  static bool _off() => false;
  final BigInt Function({
    required String title,
    required String topics,
    List<String>? extraFacets,
  })
  _metadata;
  final Future<BigInt> Function({required List<int> text}) _text;
  final Future<BigInt?> Function(LibraryBookInput book)? _libraryText;

  /// Writes since the last [commit] (the old engine's writer buffer).
  final _puts = <String, sdb.UserDocument>{};
  final _deletes = <String>{};

  /// textHash of a DB book (user_books / attached) as the change detector
  /// reads it (the app's libraryFingerprint), taken when the batch path
  /// hands the book to the per-book path.
  final _dbTextHash = <String, BigInt>{};

  /// An official seforim.db book: in the library index, not here.
  static bool isLibraryKey(String key) => key.startsWith('id:');

  @override
  Future<List<String>> getIndexedFilePaths() async => [
    ..._libraryKeys(),
    for (final d in await _store.documents()) d.key,
  ];

  @override
  Future<List<BookStamps>> getBookStamps() async => [
    for (final d in await _store.documents())
      if (SeforimStamp.decode(d.stamp) case final s?)
        BookStamps(
          filePath: d.key,
          bookNumber: 0,
          documents: d.lines,
          contentHash: BigInt.zero,
          textHash: s.textHash,
          metadataHash: s.metadataHash,
          sourceHash: s.sourceHash,
        ),
  ];

  @override
  Future<void> deleteDocumentsByFilePaths({
    required List<String> filePaths,
  }) async {
    for (final key in filePaths) {
      if (isLibraryKey(key)) {
        continue; // the library index updates from seforim.db
      }
      _puts.remove(key);
      _deletes.add(key);
    }
  }

  @override
  Future<int> addTextBookBytes({
    required String title,
    required String topics,
    required String filePath,
    required List<int> text,
    List<String>? extraFacets,
    required TextStorage textStorage,
    Uint32List? storedLines,
    BigInt? sourceHash,
  }) async {
    if (isLibraryKey(filePath)) {
      _onLibraryBookChanged();
      return 1;
    }
    final bytes = text is Uint8List ? text : Uint8List.fromList(text);
    final textHash = _dbTextHash.remove(filePath) ?? await _text(text: bytes);
    final stamp = SeforimStamp(
      _metadata(title: title, topics: topics, extraFacets: extraFacets),
      sourceHash ?? BigInt.zero,
      textHash,
    );
    final doc = sdb.UserDocuments.fromBytes(
      filePath,
      bytes,
      stamp: stamp.encode(),
    );
    _puts[filePath] = doc;
    return doc.lines.length;
  }

  @override
  Future<int> addPdfBookBytes({
    required String title,
    required String topics,
    required String filePath,
    required List<int> bytes,
    required List<int> ends,
    required List<int> pageIndexes,
    List<String>? extraFacets,
  }) async {
    final pages = unpackPdfPages(bytes, ends, pageIndexes);
    final stamp = SeforimStamp(
      _metadata(title: title, topics: topics, extraFacets: extraFacets),
      BigInt.zero,
      BigInt.zero,
    );
    final doc = sdb.UserDocuments.fromPdfPages(filePath, stamp.encode(), pages);
    if (doc.isEmpty) return 0; // no usable text: the app tries the sidecar, then marks it empty
    _puts[filePath] = doc;
    return doc.lines.length;
  }

  /// IndexingRepository.packPdfPages reversed: per page its reference and
  /// text, UTF-8 back to back; [ends] the end of each.
  static List<sdb.PdfPageText> unpackPdfPages(
    List<int> bytes,
    List<int> ends,
    List<int> pageIndexes,
  ) {
    final out = <sdb.PdfPageText>[];
    var at = 0;
    for (var i = 0; i < pageIndexes.length; i++) {
      final refEnd = ends[2 * i], textEnd = ends[2 * i + 1];
      out.add(
        sdb.PdfPageText(
          pageIndexes[i],
          utf8.decode(bytes.sublist(refEnd, textEnd), allowMalformed: true),
        ),
      );
      at = textEnd;
    }
    assert(at <= bytes.length);
    return out;
  }

  @override
  Future<void> openIndexWriter() async {}

  /// Official books: indexed (the library index has them; a changed one
  /// schedules its update). Other DB books: handed to the per-book path,
  /// which reads the text through the app ([addTextBookBytes]).
  @override
  Future<List<LibraryBookResult>> addLibraryBooks({
    required List<LibraryBookInput> books,
    required IndexingCancellationToken cancel,
  }) async {
    final out = <LibraryBookResult>[];
    for (final b in books) {
      final official =
          b.source == LibraryBookSource.library_ && isLibraryKey(b.filePath);
      if (official) _onLibraryBookChanged();
      if (!official && _libraryText != null) {
        try {
          final h = await _libraryText(b);
          if (h != null) _dbTextHash[b.filePath] = h;
        } catch (_) {}
      }
      out.add(
        LibraryBookResult(
          bookId: b.bookId,
          status: official
              ? LibraryBookStatus.indexed
              : LibraryBookStatus.unavailable,
          docs: official ? 1 : 0,
          textStorage: b.textStorage,
          bookNumber: 0,
          contentHash: BigInt.zero,
          textHash: BigInt.zero,
          metadataHash: BigInt.zero,
          sourceHash: BigInt.zero,
        ),
      );
    }
    return out;
  }

  /// The empty-book marker (and any raw documents): one user document per
  /// file path, its lines the non-empty texts.
  @override
  Future<void> addDocumentsBatch({required List<DocumentInput> docs}) async {
    final byKey = <String, List<DocumentInput>>{};
    for (final d in docs) {
      (byKey[d.filePath] ??= []).add(d);
    }
    for (final MapEntry(:key, :value) in byKey.entries) {
      if (isLibraryKey(key)) continue;
      value.sort((a, b) => a.ordinal.compareTo(b.ordinal));
      final first = value.first;
      final stamp = SeforimStamp(
        _metadata(
          title: first.title,
          topics: first.topics,
          extraFacets: first.extraFacets,
        ),
        first.sourceHash ?? BigInt.zero,
        first.textHash ?? BigInt.zero,
      );
      _puts[key] = sdb.UserDocument(key, stamp.encode(), [
        for (final d in value)
          if (d.text.isNotEmpty)
            sdb.UserDocumentLine(d.text, locator: d.segment.toInt()),
      ]);
    }
  }

  @override
  Future<void> commit() async {
    if (_puts.isEmpty && _deletes.isEmpty) return;
    final put = _puts.values.toList();
    final delete = _deletes.toList();
    await _store.updateUserDocuments(
      put: put,
      delete: delete,
      merge: true,
      economy: _economy(),
    );
    _puts.clear();
    _deletes.clear();
  }

  @override
  Future<void> rollback() async {
    _puts.clear();
    _deletes.clear();
    _dbTextHash.clear();
    _onRollback?.call();
  }

  /// Merged at every commit already.
  @override
  Future<void> optimize() async {}

  /// The app order reaches the library index by a re-sort at open
  /// (SeforimBackend); user documents sort after the library.
  @override
  Future<BigInt> setBookOrder({required List<BookOrderEntry> entries}) async =>
      BigInt.zero;
}
