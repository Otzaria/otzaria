/// Where a document's display text is kept.
///
/// - `InIndex` — in the index's doc store (PDF, file-backed and personal books,
///   attached databases, empty-book markers). The default everywhere. (Not
///   `Index`: Dart enums already have an `index` member.)
/// - `LibraryDb` — only in the inverted index; the display text is read from the
///   library database configured with [`configure_line_source`] when a result is
///   built. Only for an official book whose text came from that database's rows,
///   through [`SearchEngine::add_text_book`]: `file_path` must be `id:<bookId>`, and
///   a document's `segment` is the 0-based position of its row among the book's
///   rows ordered by `lineIndex`. Each line keeps a check of its exact text
///   (`lineCheck`), which the row read back must match. The lines the call lists in
///   `stored_lines` are stored as for `InIndex` instead. A personal book
///   (`uid:<bookId>`) is read the same way from the user-books database configured
///   with [`configure_user_books_line_source`], and a book of an attached database
///   (`db:<slug>:<bookId>`) from the one configured with
///   [`configure_attached_line_source`].
enum TextStorage { libraryDb, inIndex }

/// What the index records about one book: [`SearchEngine::get_book_stamps`]. A stamp is 0
/// when the book was written without it, or when its documents disagree on it (a partial
/// rewrite): either way it proves nothing.
class BookStamps {
  final String filePath;

  /// The high half of the book's document ids, assigned by the engine.
  final int bookNumber;

  /// Live documents of the book.
  final int documents;

  /// [`compute_book_fingerprint`]: text and metadata.
  final BigInt contentHash;

  /// [`compute_content_fingerprint`] of the book's raw text.
  final BigInt textHash;

  /// [`compute_book_metadata_fingerprint`].
  final BigInt metadataHash;

  /// The caller's `source_hash`, stored as given.
  final BigInt sourceHash;

  const BookStamps({
    required this.filePath,
    required this.bookNumber,
    required this.documents,
    required this.contentHash,
    required this.textHash,
    required this.metadataHash,
    required this.sourceHash,
  });

  @override
  int get hashCode =>
      filePath.hashCode ^
      bookNumber.hashCode ^
      documents.hashCode ^
      contentHash.hashCode ^
      textHash.hashCode ^
      metadataHash.hashCode ^
      sourceHash.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BookStamps &&
          runtimeType == other.runtimeType &&
          filePath == other.filePath &&
          bookNumber == other.bookNumber &&
          documents == other.documents &&
          contentHash == other.contentHash &&
          textHash == other.textHash &&
          metadataHash == other.metadataHash &&
          sourceHash == other.sourceHash;
}

/// One book of `addLibraryBooks`: where its rows are, and everything the
/// index records about it, exactly as `addTextBookBytes` takes it.
class LibraryBookInput {
  final LibraryBookSource source;

  /// The attached database's slug: given exactly when `source` is `Attached`.
  final String? attachedSlug;

  /// The book's `book.id` in that database.
  final int bookId;

  /// When given, the rows are read only if `book.title` is still this (the app's guard
  /// against a book id reused by a library update); otherwise the book is `Missing`.
  final String? dbTitle;
  final String title;
  final String topics;
  final String filePath;
  final List<String>? extraFacets;

  /// The book's `sourceHash` (the database's `book.contentHash`), stored as given;
  /// `None`/0 for none.
  final BigInt? sourceHash;

  /// As for `add_text_book_bytes`. `LibraryDb` is kept only when every row is one line
  /// (no row holds `\n`) and, in the library, the book has no `line_note` rows (their
  /// bodies are indexed back in their lines, as the app does); `file_path` must then be `id:<bookId>` (library),
  /// `uid:<bookId>` (user books) or `db:<slug>:<bookId>` (attached) of this very book.
  final TextStorage textStorage;

  const LibraryBookInput({
    required this.source,
    this.attachedSlug,
    required this.bookId,
    this.dbTitle,
    required this.title,
    required this.topics,
    required this.filePath,
    this.extraFacets,
    this.sourceHash,
    required this.textStorage,
  });

  @override
  int get hashCode =>
      source.hashCode ^
      attachedSlug.hashCode ^
      bookId.hashCode ^
      dbTitle.hashCode ^
      title.hashCode ^
      topics.hashCode ^
      filePath.hashCode ^
      extraFacets.hashCode ^
      sourceHash.hashCode ^
      textStorage.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LibraryBookInput &&
          runtimeType == other.runtimeType &&
          source == other.source &&
          attachedSlug == other.attachedSlug &&
          bookId == other.bookId &&
          dbTitle == other.dbTitle &&
          title == other.title &&
          topics == other.topics &&
          filePath == other.filePath &&
          extraFacets == other.extraFacets &&
          sourceHash == other.sourceHash &&
          textStorage == other.textStorage;
}

/// The outcome for one input book, in input order.
class LibraryBookResult {
  final int bookId;
  final LibraryBookStatus status;

  /// Documents added (0 unless `Indexed`).
  final int docs;

  /// The storage the book was indexed with (`InIndex` when `LibraryDb` was refused).
  final TextStorage textStorage;

  /// The number the engine gave the book (0 unless `Indexed`).
  final int bookNumber;

  /// The book's `contentHash`, as `compute_book_fingerprint` gives it (0 unless `Indexed`).
  final BigInt contentHash;

  /// The book's `textHash`, as `compute_content_fingerprint_bytes` gives it (0 unless
  /// `Indexed`).
  final BigInt textHash;

  /// The book's `metadataHash`, as `compute_book_metadata_fingerprint` gives it (0 unless
  /// `Indexed`).
  final BigInt metadataHash;

  /// The `source_hash` it was given (0 unless `Indexed`).
  final BigInt sourceHash;
  final String? error;

  const LibraryBookResult({
    required this.bookId,
    required this.status,
    required this.docs,
    required this.textStorage,
    required this.bookNumber,
    required this.contentHash,
    required this.textHash,
    required this.metadataHash,
    required this.sourceHash,
    this.error,
  });

  @override
  int get hashCode =>
      bookId.hashCode ^
      status.hashCode ^
      docs.hashCode ^
      textStorage.hashCode ^
      bookNumber.hashCode ^
      contentHash.hashCode ^
      textHash.hashCode ^
      metadataHash.hashCode ^
      sourceHash.hashCode ^
      error.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LibraryBookResult &&
          runtimeType == other.runtimeType &&
          bookId == other.bookId &&
          status == other.status &&
          docs == other.docs &&
          textStorage == other.textStorage &&
          bookNumber == other.bookNumber &&
          contentHash == other.contentHash &&
          textHash == other.textHash &&
          metadataHash == other.metadataHash &&
          sourceHash == other.sourceHash &&
          error == other.error;
}

/// The database a book's rows are read from.
enum LibraryBookSource {
  /// The library database configured with `configure_line_source` (`seforim.db`).
  library_,

  /// The user-books database configured with `configure_user_books_line_source`.
  userBooks,

  /// The attached database named by `attached_slug`, configured with
  /// `configure_attached_line_source`.
  attached,
}

/// What became of one book.
enum LibraryBookStatus {
  /// Its documents were added (`docs` of them).
  indexed,

  /// The book has no rows, its title did not match `db_title`, or its text is empty: the
  /// app's read finds nothing either, and falls back to the book's file.
  missing,

  /// The database could not be read now (unconfigured, suspended, missing, busy).
  unavailable,

  /// Reading or preparing the book failed; `error` says why. Nothing was added.
  failed,

  /// The token was cancelled before the book was added. Nothing was added.
  cancelled,
}

class DocumentInput {
  /// The 0-based position of the line in its book. The engine composes the document id
  /// from it and the book's number: `(bookNumber << 32) + ordinal + 1`.
  final int ordinal;
  final String title;
  final String reference;
  final String topics;
  final String text;
  final BigInt segment;
  final bool isPdf;
  final String filePath;

  /// Book-level **canonical** fingerprint for the `contentHash` column —
  /// [`compute_book_fingerprint`]: the raw text *plus* the metadata baked
  /// into the index (title, topics, extra facets). Recorded once for the book,
  /// so [`SearchEngine::get_book_fingerprints`] can compare an index
  /// against the current library source, including metadata-only changes.
  /// Never compare it against [`compute_content_fingerprint`] (text only) —
  /// that is `text_hash` below. `None`/`0` means "no fingerprint recorded"
  /// (e.g. PDF books).
  final BigInt? contentHash;

  /// Text-only fingerprint ([`compute_content_fingerprint`] over the raw
  /// book text) for the `textHash` column — unlike `content_hash` it does
  /// not shift when metadata changes, so
  /// [`SearchEngine::get_book_text_fingerprints`] detects content drift
  /// only. `None`/`0` means "no fingerprint recorded".
  final BigInt? textHash;

  /// An opaque hash of the book's source (the library database's `book.contentHash`),
  /// stored as given for [`SearchEngine::get_book_stamps`]. `None`/`0`: none.
  final BigInt? sourceHash;

  /// הטקסט המנוקד של השורה (נרמול [`normalize_vocalized_text_for_indexing`])
  /// עבור השדה `textVocalized`. `None` לשורה ללא ניקוד/טעמים — השורה
  /// פשוט לא תשתתף בחיפוש מנוקד. מסלול [`SearchEngine::add_text_book`]
  /// מחשב זאת בעצמו; השדה קיים לצינורות שמוסיפים מסמכים מוכנים.
  final String? textVocalized;

  /// The section (heading block) of the line, as the 0-based ordinal of the line that
  /// opens it. `None`: the line is a section of its own, so "under the same heading"
  /// behaves as "in the same line" for documents given no section.
  final int? sectionOrdinal;

  /// נתיבי facet נוספים לצד `topics` — ממדי סינון (מחבר/תקופה/ספר-יסוד),
  /// למשל `"/author/רש\"י"`, `"/era/ראשונים"`, `"/base"`. ראו
  /// [`FACET_DIMENSION_ROOTS`] לסמנטיקת הסינון (OR בתוך ממד, AND בין
  /// ממדים). `None` = אין.
  final List<String>? extraFacets;

  /// Where the display text is kept: `None` or [`TextStorage::InIndex`].
  /// `LibraryDb` is refused here — only [`SearchEngine::add_text_book`] can tie a
  /// line to its library row.
  final TextStorage? textStorage;

  const DocumentInput({
    required this.ordinal,
    required this.title,
    required this.reference,
    required this.topics,
    required this.text,
    required this.segment,
    required this.isPdf,
    required this.filePath,
    this.contentHash,
    this.textHash,
    this.sourceHash,
    this.textVocalized,
    this.sectionOrdinal,
    this.extraFacets,
    this.textStorage,
  });

  @override
  int get hashCode =>
      ordinal.hashCode ^
      title.hashCode ^
      reference.hashCode ^
      topics.hashCode ^
      text.hashCode ^
      segment.hashCode ^
      isPdf.hashCode ^
      filePath.hashCode ^
      contentHash.hashCode ^
      textHash.hashCode ^
      sourceHash.hashCode ^
      textVocalized.hashCode ^
      sectionOrdinal.hashCode ^
      extraFacets.hashCode ^
      textStorage.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DocumentInput &&
          runtimeType == other.runtimeType &&
          ordinal == other.ordinal &&
          title == other.title &&
          reference == other.reference &&
          topics == other.topics &&
          text == other.text &&
          segment == other.segment &&
          isPdf == other.isPdf &&
          filePath == other.filePath &&
          contentHash == other.contentHash &&
          textHash == other.textHash &&
          sourceHash == other.sourceHash &&
          textVocalized == other.textVocalized &&
          sectionOrdinal == other.sectionOrdinal &&
          extraFacets == other.extraFacets &&
          textStorage == other.textStorage;
}

/// One book's place for [`SearchEngine::set_book_order`]: by `catalogue_order`, and by
/// `generation_order` then `catalogue_order` (low first).
class BookOrderEntry {
  final String filePath;
  final int catalogueOrder;
  final int generationOrder;

  const BookOrderEntry({
    required this.filePath,
    required this.catalogueOrder,
    required this.generationOrder,
  });

  @override
  int get hashCode =>
      filePath.hashCode ^ catalogueOrder.hashCode ^ generationOrder.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BookOrderEntry &&
          runtimeType == other.runtimeType &&
          filePath == other.filePath &&
          catalogueOrder == other.catalogueOrder &&
          generationOrder == other.generationOrder;
}

/// Cancels an indexing batch: returns at once; the batch stops before its
/// next book (the app's own flag, checked by the indexing run's writer).
class IndexingCancellationToken {
  bool _cancelled = false;

  void cancel() => _cancelled = true;

  bool get isCancelled => _cancelled;
}
