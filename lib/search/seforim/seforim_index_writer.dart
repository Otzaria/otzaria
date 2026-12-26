// The indexing run's engine calls (IndexWriteEngine) on the seforim engine:
// every document outside the official library (user text books, PDFs,
// attached / external libraries, user_books.db books) goes to the engine's
// USER index, one document per book key (the app's indexed file path). The
// library index is written from seforim.db by the backend's own job and never
// here: an official book ('id:N') is reported as indexed, and a changed one
// schedules the library update.
//
// The stamp of a user document carries the app's change markers
// (metadataHash / sourceHash / textHash), so getBookStamps gives the change
// detector exactly what the old engine stored.
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:isolate';

import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/utils/book_fingerprints.dart';

import 'dart:typed_data';

import 'package:otzaria/indexing/repository/index_write_engine.dart';
import 'package:otzaria_search/otzaria_search.dart' show isEngineBusy;
import 'package:otzaria_search/seforim_db.dart' as sdb;

import 'noted_line.dart' show withNotesApart;
import 'user_headings.dart';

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

final _keyEscapes = RegExp(r'%|\\|^/|(?<=/)/|/$');
final _keyEscaped = RegExp('%(25|2F|5C)');
final _addedRoot = RegExp('^/');

/// The app's book key as the user index stores it. The package normalizes the
/// separators of a key (`/a/b` is kept as `a/b`), so they are escaped here.
String storedUserKey(String key) => key.replaceAllMapped(
  _keyEscapes,
  (m) => switch (m[0]) {
    '%' => '%25',
    '/' => '%2F',
    _ => '%5C',
  },
);

/// The app's book key of a stored one ([storedUserKey] reversed). A stored key
/// has no leading `/`; the package adds one when it lists keys outside Windows.
String appUserKey(String stored) => stored
    .replaceFirst(_addedRoot, '')
    .replaceAllMapped(
      _keyEscaped,
      (m) => switch (m[1]) {
        '25' => '%',
        '2F' => '/',
        _ => r'\',
      },
    );

/// The few user-index calls the writer makes (SeforimLibrary has them).
abstract interface class UserIndexStore {
  Future<List<sdb.UserDocumentInfo>> documents();
  Future<int> updateUserDocuments({
    List<sdb.UserDocument> put,
    List<String> delete,
    bool merge,
    bool economy,
  });

  /// Starts the merge of the index in the background; a later write waits for
  /// its end.
  Future<void> startMerge();
}

/// A thread writes a segment of its own: with one, the lines of a book stay
/// together, and a run leaves few segments to search and to merge.
const userIndexThreads = 1;

typedef _TextFingerprint = Future<BigInt> Function({required List<int> text});

class SeforimIndexWriteEngine implements IndexWriteEngine {
  SeforimIndexWriteEngine(
    this._store, {
    required this._libraryKeys,
    required this._onLibraryBookChanged,
    this._onRollback,
    bool Function()? economy,
    int? maxPendingBytes,
    BigInt Function({
      required String title,
      required String topics,
      List<String>? extraFacets,
    })?
    metadataFingerprint,
    Future<BigInt> Function({required List<int> text})? textFingerprint,
    Future<BigInt?> Function(LibraryBookInput book)? libraryTextFingerprint,
  }) : _economy = economy ?? _off,
       _maxPendingBytes = maxPendingBytes ?? _defaultPendingBytes,
       _metadata = metadataFingerprint ?? computeBookMetadataFingerprint,
       _text = textFingerprint ?? computeContentFingerprintBytes,
       _libraryText = libraryTextFingerprint;

  final UserIndexStore _store;
  final Iterable<String> Function() _libraryKeys;
  final void Function() _onLibraryBookChanged;
  final void Function()? _onRollback;
  final bool Function() _economy;
  static bool _off() => false;
  final int _maxPendingBytes;

  /// Text waiting for [commit] is held in memory: this much is committed at
  /// once, whatever the run's own save points are.
  static final _defaultPendingBytes =
      (Platform.isAndroid || Platform.isIOS ? 32 : 64) << 20;
  final BigInt Function({
    required String title,
    required String topics,
    List<String>? extraFacets,
  })
  _metadata;
  final _TextFingerprint _text;
  final Future<BigInt?> Function(LibraryBookInput book)? _libraryText;

  /// Writes since the last [commit] (the old engine's writer buffer).
  final _puts = <String, sdb.UserDocument>{};
  final _deletes = <String>{};
  int _pendingBytes = 0;

  Future<void> _put(sdb.UserDocument doc, int bytes) async {
    _puts[doc.key] = doc;
    _pendingBytes += bytes;
    if (_pendingBytes >= _maxPendingBytes) await commit();
  }

  /// textHash of a DB book (user_books / attached) as the change detector
  /// reads it (the app's libraryFingerprint), taken when the batch path
  /// hands the book to the per-book path.
  final _dbTextHash = <String, BigInt>{};

  /// An official seforim.db book: in the library index, not here.
  static bool isLibraryKey(String key) => key.startsWith('id:');

  @override
  Future<List<String>> getIndexedFilePaths() async {
    // first: it opens the library when it is closed
    final documents = await _store.documents();
    return [..._libraryKeys(), for (final d in documents) appUserKey(d.key)];
  }

  @override
  Future<List<BookStamps>> getBookStamps() async => [
    for (final d in await _store.documents())
      if (SeforimStamp.decode(d.stamp) case final s?)
        BookStamps(
          filePath: appUserKey(d.key),
          bookNumber: 0,
          documents: d.lines,
          contentHash: BigInt.zero,
          textHash: s.textHash,
          metadataHash: s.metadataHash,
          sourceHash: s.sourceHash,
        ),
  ];

  @override
  Future<BigInt?> getBookTextHash(String filePath) async {
    for (final d in await _store.documents()) {
      if (appUserKey(d.key) == filePath) {
        return SeforimStamp.decode(d.stamp)?.textHash;
      }
    }
    return null;
  }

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
    final doc = await _prepared(
      bytes.length,
      _textBook(
        filePath,
        bytes,
        metadataHash: _metadata(
          title: title,
          topics: topics,
          extraFacets: extraFacets,
        ),
        sourceHash: sourceHash ?? BigInt.zero,
        textHash: _dbTextHash.remove(filePath),
        fingerprint: _text,
      ),
    );
    await _put(doc, bytes.length);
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
    final doc = await _prepared(
      bytes.length,
      _pdfBook(
        filePath,
        title,
        bytes,
        ends,
        pageIndexes,
        metadataHash: _metadata(
          title: title,
          topics: topics,
          extraFacets: extraFacets,
        ),
        fingerprint: _text,
      ),
    );
    if (doc.isEmpty) return 0; // no usable text: the app tries the sidecar, then marks it empty
    await _put(doc, bytes.length);
    return doc.lines.length;
  }

  /// A book of more text than this is prepared on an isolate of its own.
  static const _preparedHere = 64 << 10;

  static Future<sdb.UserDocument> _prepared(
    int bytes,
    Future<sdb.UserDocument> Function() build,
  ) => bytes <= _preparedHere ? build() : Isolate.run(build);

  // static: the returned function goes to another isolate, without this object
  static Future<sdb.UserDocument> Function() _textBook(
    String key,
    Uint8List bytes, {
    required BigInt metadataHash,
    required BigInt sourceHash,
    required BigInt? textHash,
    required _TextFingerprint fingerprint,
  }) => () async {
    final stamp = SeforimStamp(
      metadataHash,
      sourceHash,
      textHash ?? await fingerprint(text: bytes),
    );
    return withHeadingLocators(
      withNotesApart(
        sdb.UserDocuments.fromBytes(key, bytes, stamp: stamp.encode()),
      ),
    );
  };

  static Future<sdb.UserDocument> Function() _pdfBook(
    String key,
    String title,
    List<int> bytes,
    List<int> ends,
    List<int> pageIndexes, {
    required BigInt metadataHash,
    required _TextFingerprint fingerprint,
  }) => () async {
    final stamp = SeforimStamp(
      metadataHash,
      BigInt.zero,
      await fingerprint(text: bytes), // zero: a PDF to be written again
    );
    final pages = unpackPdfPages(bytes, ends, pageIndexes);
    final doc = withNotesApart(
      withWholePages(
        sdb.UserDocuments.fromPdfPages(key, stamp.encode(), pages),
      ),
    );
    return withBookmarks(doc, title, bytes, ends, pageIndexes);
  };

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

  /// The writes run one after the other: an index has one writer at a time.
  Future<void> _last = Future.value();
  Future<void> _inTurn(Future<void> Function() write) {
    final run = _last.then((_) => write());
    _last = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// Leaves the merge to [optimize]: on the worker it would hold up every
  /// search, and the documents are found right after the commit either way.
  @override
  Future<void> commit() => _inTurn(_commitPending);

  Future<void> _commitPending() async {
    if (_puts.isEmpty && _deletes.isEmpty) return;
    _committedApart = true;
    await _write();
  }

  Future<void> _write() async {
    // taken now: what is added during the write waits for the next one
    final puts = {..._puts}, deletes = {..._deletes}, bytes = _pendingBytes;
    _clearPending();
    final documents = [
      for (final d in puts.values)
        sdb.UserDocument(storedUserKey(d.key), d.stamp, d.lines),
    ];
    try {
      await _whenFree(
        () => _store.updateUserDocuments(
          put: documents,
          delete: deletes.map(storedUserKey).toList(),
          merge: false,
          economy: _economy(),
        ),
      );
    } catch (_) {
      // the run counts these books as written: the next write has them, except
      // where a book was changed or deleted since
      puts.removeWhere((key, _) => _deletes.contains(key));
      puts.forEach((key, d) => _puts.putIfAbsent(key, () => d));
      _deletes.addAll(deletes);
      _pendingBytes += bytes;
      rethrow;
    }
  }

  void _clearPending() {
    _puts.clear();
    _deletes.clear();
    _pendingBytes = 0;
  }

  /// Another window of this program may be writing to the index.
  static Future<T> _whenFree<T>(Future<T> Function() write) async {
    final waited = Stopwatch()..start();
    while (true) {
      try {
        return await write();
      } catch (e) {
        if (!isEngineBusy(e) || waited.elapsed > _busyLimit) rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  static const _busyLimit = Duration(minutes: 2);

  @override
  Future<void> rollback() => _inTurn(() async {
    _clearPending();
    _dbTextHash.clear();
    _onRollback?.call();
  });

  bool _committedApart = false;

  /// The merge of what the commits left apart; a run that stopped before this
  /// leaves it to the next open of the index.
  @override
  Future<void> optimize() => _inTurn(() async {
    await _commitPending();
    if (!_committedApart) return;
    await _whenFree(_store.startMerge);
    _committedApart = false;
  });

  /// The backend follows the app's library, and its order, by itself
  /// (`BookCatalog.ranks`).
  @override
  Future<BigInt> setBookOrder({required List<BookOrderEntry> entries}) async =>
      BigInt.zero;
}
