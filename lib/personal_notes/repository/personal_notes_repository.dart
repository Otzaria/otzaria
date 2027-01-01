import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, listEquals;
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/book_common/text_anchor/paragraph_evidence.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/book_locator.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/data/data_providers/book_database_resolver.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart' as migration;
import 'package:otzaria/personal_notes/models/notes_book_text.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/utils/file/document_converter.dart';
import 'package:otzaria/utils/file/document_format.dart';

typedef PersonalNotesLoader = Future<List<PersonalNote>> Function(
  String bookId, {
  int? categoryId,
});

/// טוען הערות שמורות ללא קריאת תוכן הספר ויישוב מחדש של המיקומים.
Future<List<PersonalNote>> loadStoredPersonalNotes(
  String bookId, {
  int? categoryId,
}) => PersonalNotesDatabase.instance.loadNotes(bookId);

typedef _BookTextKey = ({
  int bookId,
  String title,
  int categoryId,
  String fileType,
  Object version,
});

class PersonalNotesRepository {
  final FileSystemData _fileSystem;
  final PersonalNotesService _service;
  final PersonalNotesDatabase _database;

  // רשומה יחידה לכל החלוניות. קבצים ומסדים אישיים/מצורפים יכולים להשתנות בין
  // פעולות ולכן אינם נשמרים.
  static ({_BookTextKey key, NotesBookText text})? _lastContent;

  PersonalNotesRepository({
    FileSystemData? fileSystemData,
    PersonalNotesService? service,
    PersonalNotesDatabase? database,
  }) : _fileSystem = fileSystemData ?? FileSystemData.instance,
       _service = service ?? PersonalNotesService(),
       _database = database ?? PersonalNotesDatabase.instance;

  /// לקוח נפרד לכל תצוגה, כדי שביטול במנהל לא יבטל חיפוש בחלונית אחרת.
  PersonalNotesSearch createSearch() =>
      PersonalNotesSearch(database: _database);

  int? get localSearchRevision => _database.localSearchRevision;

  Future<List<PersonalNote>> loadNotes(String bookId, {int? categoryId}) =>
      _placedNotes(bookId, categoryId: categoryId, refresh: true);

  Future<List<PersonalNote>> _placedNotes(
    String bookId, {
    int? categoryId,
    bool refresh = false,
  }) => _service.loadNotes(
    bookId: bookId,
    loadBook: () =>
        _loadBookText(bookId, categoryId: categoryId, refresh: refresh),
    sharesKey: () => _sharesNotesKey(bookId),
  );

  /// שני ספרים אישיים בעלי אותה כותרת, בתיקיות שונות, חולקים מפתח הערות.
  /// מהדורת PDF אינה ספר נוסף: ההערות עליה הן נקודות במסמך שלה.
  Future<bool> _sharesNotesKey(String bookId) async {
    final (:title, :source) = parsePersonalNotesBookKey(bookId);
    if (source == null) return false;
    try {
      final record = await BookDatabaseResolver.resolveBook(
        title: title,
        preferSource: source,
      );
      if (record == null || record.source != source) return false;
      return (await _textEditions(record)).length > 1;
    } catch (e) {
      // בלי תשובה אין כתיבה: מיקום שלא נשמר יחושב שוב בפתיחה הבאה.
      debugPrint('[PersonalNotes] key check failed: $e');
      return true;
    }
  }

  /// ספרי הטקסט שכותרתם ככותרת [record], באותו מסד. במסד מצורף ישן אין
  /// `fileType`, ולפעמים גם לא קטגוריות.
  ///
  /// `identity` מזהה את הספר לראיות של הערה ([ParagraphEvidence.isOf]). המקום
  /// נרשם רק כשאין בו עוד ספר בכותרת הזו, ולכן הוא מזהה ספר שיובא שוב ב-id אחר.
  static Future<List<({int id, int? category, String identity})>> _textEditions(
    ResolvedDbBookRecord record,
  ) async {
    final repository = record.repository, title = record.book.title;
    final database = repository.database;
    final columns = await database.capabilities;
    final rows = (await database.database).select(
      'SELECT id, ${columns.column('book', 'fileType')}, '
      '${columns.column('book', 'categoryId')} FROM book WHERE title = ?',
      [title],
    );
    final editions = <({int id, int? category, String place})>[];
    for (final row in rows) {
      final fileType = row['fileType'] as String?;
      if (_hasNoText(fileType)) continue;
      final category = row['categoryId'] as int?;
      final path = category == null
          ? ''
          : await repository.getCategoryPath(category);
      editions.add((
        id: row['id'] as int,
        category: category,
        place: path.isEmpty ? '' : paragraphPrint('$path|${fileType ?? ''}'),
      ));
    }
    return [
      for (final (:id, :category, :place) in editions)
        (
          id: id,
          category: category,
          identity:
              place.isEmpty ||
                  editions.where((book) => book.place == place).length > 1
              ? _keyOf(record, id)
              : '${_keyOf(record, id)}@$place',
        ),
    ];
  }

  static String _keyOf(ResolvedDbBookRecord record, int id) =>
      BookIdentity.fromParts(
        title: record.book.title,
        bookId: id,
        source: record.source,
      );

  static Future<String> _identityOf(ResolvedDbBookRecord record) async =>
      (await _textEditions(record))
          .where((book) => book.id == record.book.id)
          .firstOrNull
          ?.identity ??
      _keyOf(record, record.book.id);

  /// ספר שנמסר במזהה נבדק מול זהות המהדורה שנשמרה בהערה. מפתח משותף
  /// מאפשר גישה גם להערה של ספר שהוסר.
  Future<NoteOwnership> _ownership(String bookId, int? ownerBookDbId) async {
    final (:title, :source) = parsePersonalNotesBookKey(bookId);
    final record = source == null || ownerBookDbId == null
        ? null
        : await BookDatabaseResolver.resolveBookById(
            ownerBookDbId,
            source: source,
          );
    final identity = record == null || record.book.title != title
        ? null
        : await _identityOf(record);
    return (note) {
      if (note.bookId != bookId) return false;
      final evidence = note.evidence;
      if (source == null ||
          ownerBookDbId == null ||
          evidence == null ||
          evidence.source.isEmpty) {
        return true;
      }
      return identity != null && evidence.isOf(identity, shared: true);
    };
  }

  /// ההערות כפי שנשמרו, בלי לקרוא את תוכן הספר ובלי ליישב מחדש את מיקומן.
  Future<List<PersonalNote>> loadStoredNotes(String bookId) =>
      _database.loadNotes(bookId);

  Future<PersonalNote?> loadStoredNote(String noteId) =>
      _database.getNote(noteId);

  Future<List<PersonalNote>> addNote({
    required String bookId,
    required int? lineNumber,
    required String content,
    required String contentPlain,
    required PersonalNoteContentFormat contentFormat,
    List<String> tags = const [],
    String? selectedText,
    int? selectionColumn,
    String? sourceSelectedText,
    int? sourceSelectionOffset,
    bool punctuationHidden = false,
    PdfNoteAnchor? pdfAnchor,
    int? categoryId,
    int? occurrenceIndex,
    bool requireWordAnchor = false,
    int? endLineNumber,
  }) async {
    final book = lineNumber == null
        ? const NotesBookText('')
        : await _bookForPlace(bookId, categoryId, pdfAnchor: pdfAnchor);
    return _service.addNote(
      bookId: bookId,
      bookContent: book.content,
      source: book.source,
      lineNumber: lineNumber,
      content: content,
      contentPlain: contentPlain,
      contentFormat: contentFormat,
      tags: tags,
      selectedText: selectedText,
      selectionColumn: selectionColumn,
      sourceSelectedText: sourceSelectedText,
      sourceSelectionOffset: sourceSelectionOffset,
      punctuationHidden: punctuationHidden,
      pdfAnchor: pdfAnchor,
      occurrenceIndex: occurrenceIndex,
      requireWordAnchor: requireWordAnchor,
      endLineNumber: endLineNumber,
    );
  }

  /// מסיים אחרי הכתיבה; המאזינים ל-PersonalNotesChanges מרעננים בנפרד.
  Future<PersonalNote> createNote({
    required String bookId,
    required int? lineNumber,
    required String content,
    required String contentPlain,
    required PersonalNoteContentFormat contentFormat,
    List<String> tags = const [],
    String? selectedText,
    int? selectionColumn,
    String? sourceSelectedText,
    int? sourceSelectionOffset,
    bool punctuationHidden = false,
    PdfNoteAnchor? pdfAnchor,
    int? categoryId,
    int? endLineNumber,
    int? occurrenceIndex,
    bool requireWordAnchor = false,
  }) async {
    final book = lineNumber == null
        ? const NotesBookText('')
        : await _bookForPlace(bookId, categoryId, pdfAnchor: pdfAnchor);
    return _service.createNote(
      bookId: bookId,
      bookContent: book.content,
      source: book.source,
      lineNumber: lineNumber,
      content: content,
      contentPlain: contentPlain,
      contentFormat: contentFormat,
      tags: tags,
      selectedText: selectedText,
      selectionColumn: selectionColumn,
      sourceSelectedText: sourceSelectedText,
      sourceSelectionOffset: sourceSelectionOffset,
      punctuationHidden: punctuationHidden,
      pdfAnchor: pdfAnchor,
      endLineNumber: endLineNumber,
      occurrenceIndex: occurrenceIndex,
      requireWordAnchor: requireWordAnchor,
    );
  }

  Future<List<PersonalNote>> updateNote({
    required String bookId,
    required String noteId,
    required String content,
    required String contentPlain,
    required PersonalNoteContentFormat contentFormat,
    List<String>? tags,
    int? categoryId,
    bool requireOwner = false,
    int? ownerBookDbId,
  }) async {
    await _service.persistNote(
      bookId: bookId,
      noteId: noteId,
      content: content,
      contentPlain: contentPlain,
      contentFormat: contentFormat,
      tags: tags,
      owns: requireOwner ? await _ownership(bookId, ownerBookDbId) : null,
    );
    return _placedNotes(bookId, categoryId: categoryId);
  }

  /// בהינתן [originalNote], מוסרים תגיות שנערכו מאז פתיחת העורך.
  Future<PersonalNote> persistNote({
    required String bookId,
    required String noteId,
    required String content,
    required String contentPlain,
    required PersonalNoteContentFormat contentFormat,
    List<String>? tags,
    PersonalNote? originalNote,
    int? categoryId,
  }) async {
    final changedTags =
        originalNote != null && listEquals(tags, originalNote.tags)
        ? null
        : tags;
    final tagsOnly =
        changedTags != null &&
        originalNote != null &&
        content == originalNote.content &&
        contentPlain == originalNote.contentPlain &&
        contentFormat == originalNote.contentFormat;
    return _service.persistNote(
      bookId: bookId,
      noteId: noteId,
      content: tagsOnly ? null : content,
      contentPlain: tagsOnly ? null : contentPlain,
      contentFormat: tagsOnly ? null : contentFormat,
      tags: changedTags,
    );
  }

  /// [requireOwner] — כאן וב-[updateNote] וב-[setNoteLocation] — דוחה הערה של
  /// ספר אחר ([StateError]). באפליקציה המשתמש בוחר בהערה שלפניו, ורשאי גם לשייך
  /// אותה לספר הזה.
  Future<List<PersonalNote>> deleteNote({
    required String bookId,
    required String noteId,
    int? categoryId,
    bool requireOwner = false,
    int? ownerBookDbId,
  }) async => _service.deleteNote(
    bookId: bookId,
    noteId: noteId,
    owns: requireOwner ? await _ownership(bookId, ownerBookDbId) : null,
  );

  /// מסיים לאחר המחיקה; המאזינים לשינויים מרעננים בנפרד.
  Future<void> removeNote({required String noteId}) =>
      _service.removeNote(noteId: noteId);

  Future<List<PersonalNote>> repositionNote({
    required String bookId,
    required String noteId,
    required int lineNumber,
    PdfNoteAnchor? pdfAnchor,
    int? categoryId,
  }) async {
    final book = await _bookForPlace(
      bookId,
      categoryId,
      pdfAnchor: pdfAnchor,
      noteId: noteId,
    );
    return _service.repositionNote(
      bookId: bookId,
      bookContent: book.content,
      source: book.source,
      noteId: noteId,
      lineNumber: lineNumber,
      pdfAnchor: pdfAnchor,
    );
  }

  Future<PersonalNote> moveNote({
    required String bookId,
    required String noteId,
    required int lineNumber,
    PdfNoteAnchor? pdfAnchor,
    int? categoryId,
  }) async {
    final book = await _bookForPlace(
      bookId,
      categoryId,
      pdfAnchor: pdfAnchor,
      noteId: noteId,
    );
    return _service.moveNote(
      bookId: bookId,
      bookContent: book.content,
      source: book.source,
      noteId: noteId,
      lineNumber: lineNumber,
      pdfAnchor: pdfAnchor,
    );
  }

  Future<PersonalNote> setNoteLocation({
    required String bookId,
    required String noteId,
    required PersonalNoteScope scope,
    int? lineNumber,
    int? endLineNumber,
    String? sourceText,
    int? sourceOffset,
    int? occurrenceIndex,
    int? categoryId,
    bool requireOwner = false,
    int? ownerBookDbId,
  }) async {
    final owns = requireOwner ? await _ownership(bookId, ownerBookDbId) : null;
    final book = scope == PersonalNoteScope.book
        ? const NotesBookText('')
        : await _bookForPlace(bookId, categoryId);
    return _service.setNoteLocation(
      bookId: bookId,
      bookContent: book.content,
      source: book.source,
      noteId: noteId,
      scope: scope,
      lineNumber: lineNumber,
      endLineNumber: endLineNumber,
      sourceText: sourceText,
      sourceOffset: sourceOffset,
      occurrenceIndex: occurrenceIndex,
      owns: owns,
    );
  }

  /// תוכן הספר של מפתח ההערות [bookId], כפי שההערות מעוגנות אליו.
  Future<String> loadBookContent(String bookId, {int? categoryId}) async =>
      (await _loadBookText(
        bookId,
        categoryId: categoryId,
        refresh: true,
      )).content;

  Future<List<BookNotesInfo>> listBooksWithNotes() {
    return _database.listBooksWithNotes();
  }

  /// הטקסט לקביעת מיקום של הערה. כשהוא לא נקרא, או שהספר אינו זמין, מספר
  /// השורה לבדו אינו מיקום, וההערה נשארת בעורך עם המיקום השמור שלה.
  Future<NotesBookText> _bookForPlace(
    String bookId,
    int? categoryId, {
    PdfNoteAnchor? pdfAnchor,
    String? noteId,
  }) async {
    final evidence =
        noteId == null ||
            pdfAnchor != null ||
            parsePersonalNotesBookKey(bookId).source == null
        ? null
        : (await _database.getNote(noteId))?.evidence;
    final book = await _loadBookText(
      bookId,
      categoryId: categoryId,
      evidence: evidence,
    );
    if (book.missing != null && pdfAnchor == null) {
      throw StateError(NotesMessages.bookTextUnavailable);
    }
    return book;
  }

  Future<NotesBookText> _loadBookText(
    String bookId, {
    int? categoryId,
    bool refresh = false,
    ParagraphEvidence? evidence,
  }) async {
    if (bookId == PersonalNote.generalBookId) return const NotesBookText('');
    final parsed = parsePersonalNotesBookKey(bookId);
    if (parsed.source case final source?) {
      _lastContent = null;
      return _loadSourceBookText(
        parsed.title,
        source,
        categoryId,
        evidence: evidence,
      );
    }
    BookLocation? location;
    try {
      location = await BookLocator.locateBook(bookId, categoryId: categoryId);
      final book = location?.book;
      final repository = location?.repository;
      if (location != null && book != null && repository != null) {
        if (_hasNoText(book.fileType)) {
          _lastContent = null;
          return const NotesBookText('');
        }
        if (await _storedText(
              bookId,
              location: location,
              book: book,
              repository: repository,
              refresh: refresh,
            )
            case final text?) {
          return text;
        }
      } else if (location?.filePath case final path?) {
        _lastContent = null;
        if (await File(path).exists()) {
          return await _fileText(path, null, bookId);
        }
      }
      _lastContent = null;
      return NotesBookText(await _fileSystem.getBookText(bookId));
    } catch (e) {
      _lastContent = null;
      debugPrint('[PersonalNotes] book content load failed for "$bookId": $e');
      return NotesBookText.missing(
        location == null
            ? NoteWithheld.bookUnavailable
            : NoteWithheld.loadFailed,
      );
    }
  }

  /// טקסט של ספר מהמסד הרשמי, מהזיכרון כשהוא עדיין עדכני.
  Future<NotesBookText?> _storedText(
    String title, {
    required BookLocation location,
    required migration.Book book,
    required SeforimRepository repository,
    required bool refresh,
  }) async {
    if (book.isFileBacked && book.filePath != null) {
      _lastContent = null;
      final path = book.filePath!;
      return await File(path).exists()
          ? _fileText(path, book.fileType, title, repository: repository)
          : null;
    }
    final fileType = book.fileType ?? 'txt';
    final cacheable =
        location.source.isOfficial &&
        !book.isFileBacked &&
        identical(repository, SqliteDataProvider.instance.repository);
    final version = await _versionOf(repository: repository);
    final key = (
      bookId: book.id,
      title: title,
      categoryId: book.categoryId,
      fileType: fileType,
      version: version,
    );
    bool isCurrent(Object now) =>
        now == version &&
        (!cacheable ||
            identical(repository, SqliteDataProvider.instance.repository));
    final last = _lastContent;
    if (!refresh && cacheable && last?.key == key) return last!.text;
    _lastContent = null;
    final content = await SqliteDataProvider.instance.getBookTextFromDb(
      title,
      location.categoryId,
      fileType,
    );
    if (content == null) return null;
    final text = NotesBookText(
      content,
      isCurrent: () async =>
          isCurrent(await _versionOf(repository: repository)),
    );
    if (cacheable &&
        content.isNotEmpty &&
        isCurrent(await _versionOf(repository: repository))) {
      _lastContent = (key: key, text: text);
    }
    return text;
  }

  /// תוכן ספר אישי או ממסד מצורף — רק מאותו מסד, לעולם לא ספר רשמי באותה כותרת.
  Future<NotesBookText> _loadSourceBookText(
    String title,
    BookSource source,
    int? categoryId, {
    ParagraphEvidence? evidence,
  }) async {
    const unavailable = NotesBookText.missing(NoteWithheld.bookUnavailable);
    try {
      var record = await BookDatabaseResolver.resolveBook(
        title: title,
        categoryId: categoryId,
        preferSource: source,
      );
      if (record == null || record.source != source) return unavailable;
      String? identity;
      if (evidence != null && evidence.source.isNotEmpty) {
        final editions = await _textEditions(record);
        final match = editions
            .where(
              (edition) => evidence.isOf(edition.identity, shared: true),
            )
            .firstOrNull;
        if (match == null) return unavailable;
        identity = match.identity;
        record = await BookDatabaseResolver.resolveBookById(
          match.id,
          source: source,
        );
        if (record == null) return unavailable;
      }
      final book = record.book, repository = record.repository;
      if (_hasNoText(book.fileType)) return const NotesBookText('');
      identity ??= await _identityOf(record);
      if (book.isFileBacked) {
        final path = book.filePath;
        return path == null || !await File(path).exists()
            ? unavailable
            : await _fileText(
                path,
                book.fileType,
                title,
                repository: repository,
                source: identity,
              );
      }
      final version = await _versionOf(repository: repository);
      final content = evidence != null && evidence.source.isNotEmpty
          ? await DatabaseLibraryProvider.instance.readResolvedBookText(record)
          : await DatabaseLibraryProvider.instance.getBookText(
              title,
              book.categoryId,
              book.fileType ?? 'txt',
              preferSource: source,
            );
      return content == null
          ? unavailable
          : NotesBookText(
              content,
              source: identity,
              isCurrent: () async =>
                  await _versionOf(repository: repository) == version,
            );
    } catch (e) {
      debugPrint(
        '[PersonalNotes] ${source.wireKey} content load failed for "$title": $e',
      );
      return const NotesBookText.missing(NoteWithheld.loadFailed);
    }
  }

  Future<NotesBookText> _fileText(
    String path,
    String? fileType,
    String title, {
    SeforimRepository? repository,
    String source = '',
  }) async {
    final version = await _versionOf(repository: repository, path: path);
    // PDF מחזיר null: העיגון בו הוא לפי עמוד.
    final content = await readFileBackedBookText(File(path), fileType, title);
    return NotesBookText(
      content ?? '',
      source: source,
      isCurrent: () async =>
          await _versionOf(repository: repository, path: path) == version,
    );
  }

  static bool _hasNoText(String? fileType) =>
      fileType != null &&
      !(documentFormatOf(fileType: fileType)?.isTextual ?? false);

  /// מה שמשתנה כשהספר מוחלף: המסד, גם בעדכון מחלון אחר, או הקובץ. מסד שנסגר
  /// להחלפה הוא גרסה אחרת.
  static Future<Object> _versionOf({
    SeforimRepository? repository,
    String? path,
  }) async {
    List<Object?>? changes;
    try {
      final db = await repository?.database.database;
      changes = db
          ?.select(
            'SELECT data_version, total_changes() FROM pragma_data_version',
          )
          .first
          .values;
    } on Object {
      return Object();
    }
    final stat = path == null ? null : await FileStat.stat(path);
    return (
      repository: repository,
      generation: BooksCache.instance.generation,
      external: changes?.first,
      own: changes?.last,
      modified: stat?.modified,
      size: stat?.size,
    );
  }
}
