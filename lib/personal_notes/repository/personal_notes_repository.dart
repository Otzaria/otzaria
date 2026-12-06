import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, listEquals;
import 'package:otzaria/data/book_locator.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/data/data_providers/book_database_resolver.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/utils/file/document_converter.dart';

typedef PersonalNotesLoader = Future<List<PersonalNote>> Function(
  String bookId, {
  int? categoryId,
});

/// טוען הערות שמורות ללא קריאת תוכן הספר ויישוב מחדש של המיקומים.
Future<List<PersonalNote>> loadStoredPersonalNotes(
  String bookId, {
  int? categoryId,
}) => PersonalNotesDatabase.instance.loadNotes(bookId);

typedef _BookContentCacheKey = ({
  SeforimRepository repository,
  int bookId,
  String title,
  int categoryId,
  String fileType,
  int generation,
  int dataVersion,
});

class PersonalNotesRepository {
  final FileSystemData _fileSystem;
  final PersonalNotesService _service;
  final PersonalNotesDatabase _database;

  // רשומה יחידה לכל החלוניות; data_version מזהה גם commit בזמן עדכון WAL.
  // קבצים ומסדים אישיים/מצורפים יכולים להשתנות בין פעולות ולכן אינם נשמרים.
  static ({_BookContentCacheKey key, String content})? _lastContent;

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
      _service.loadNotes(
        bookId: bookId,
        loadBookContent: () =>
            _loadBookContent(bookId, categoryId: categoryId, refresh: true),
      );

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
    final bookContent = lineNumber == null
        ? ''
        : await _loadBookContent(bookId, categoryId: categoryId);
    return _service.addNote(
      bookId: bookId,
      bookContent: bookContent,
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
    final bookContent = lineNumber == null
        ? ''
        : await _loadBookContent(bookId, categoryId: categoryId);
    return _service.createNote(
      bookId: bookId,
      bookContent: bookContent,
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
  }) async {
    final bookContent = await _loadBookContent(bookId, categoryId: categoryId);
    return _service.updateNote(
      bookId: bookId,
      bookContent: bookContent,
      noteId: noteId,
      content: content,
      contentPlain: contentPlain,
      contentFormat: contentFormat,
      tags: tags,
    );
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
    final bookContent = tagsOnly
        ? ''
        : await _loadBookContent(bookId, categoryId: categoryId);
    return _service.persistNote(
      bookId: bookId,
      bookContent: bookContent,
      noteId: noteId,
      content: tagsOnly ? null : content,
      contentPlain: tagsOnly ? null : contentPlain,
      contentFormat: tagsOnly ? null : contentFormat,
      tags: changedTags,
    );
  }

  Future<List<PersonalNote>> deleteNote({
    required String bookId,
    required String noteId,
  }) => _service.deleteNote(bookId: bookId, noteId: noteId);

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
    final bookContent = await _loadBookContent(bookId, categoryId: categoryId);
    return _service.repositionNote(
      bookId: bookId,
      bookContent: bookContent,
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
    final bookContent = await _loadBookContent(bookId, categoryId: categoryId);
    return _service.moveNote(
      bookId: bookId,
      bookContent: bookContent,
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
  }) async {
    final bookContent = scope == PersonalNoteScope.book
        ? ''
        : await _loadBookContent(bookId, categoryId: categoryId);
    return _service.setNoteLocation(
      bookId: bookId,
      bookContent: bookContent,
      noteId: noteId,
      scope: scope,
      lineNumber: lineNumber,
      endLineNumber: endLineNumber,
      sourceText: sourceText,
      sourceOffset: sourceOffset,
      occurrenceIndex: occurrenceIndex,
    );
  }

  /// תוכן הספר של מפתח ההערות [bookId], כפי שההערות מעוגנות אליו.
  Future<String> loadBookContent(String bookId, {int? categoryId}) =>
      _loadBookContent(bookId, categoryId: categoryId, refresh: true);

  Future<List<BookNotesInfo>> listBooksWithNotes() {
    return _database.listBooksWithNotes();
  }

  Future<String> _loadBookContent(
    String bookId, {
    int? categoryId,
    bool refresh = false,
  }) async {
    if (bookId == PersonalNote.generalBookId) return '';
    final parsed = parsePersonalNotesBookKey(bookId);
    if (parsed.source case final source?) {
      _lastContent = null;
      return _loadSourceBookContent(parsed.title, source, categoryId);
    }
    try {
      final location = await BookLocator.locateBook(
        bookId,
        categoryId: categoryId,
      );
      if (location != null) {
        if (location.storage == BookStorageKind.database &&
            location.book != null) {
          final dbBook = location.book!;
          if (dbBook.isFileBacked && dbBook.filePath != null) {
            _lastContent = null;
            final file = File(dbBook.filePath!);
            if (await file.exists()) {
              // PDF מחזיר null — '' הוא הסיגנל לעיגון-לפי-עמוד בהמשך.
              return await readFileBackedBookText(
                    file,
                    dbBook.fileType,
                    bookId,
                  ) ??
                  '';
            }
          }

          final cacheRepository =
              location.source.isOfficial &&
                  !dbBook.isFileBacked &&
                  identical(
                    location.repository,
                    SqliteDataProvider.instance.repository,
                  )
              ? location.repository
              : null;
          final connection = cacheRepository == null
              ? null
              : await cacheRepository.database.database;
          int dataVersion() =>
              connection!.select('PRAGMA data_version').first.values.first
                  as int;
          final key =
              cacheRepository == null ||
                  !identical(
                    cacheRepository,
                    SqliteDataProvider.instance.repository,
                  )
              ? null
              : (
                  repository: cacheRepository,
                  bookId: dbBook.id,
                  title: bookId,
                  categoryId: dbBook.categoryId,
                  fileType: dbBook.fileType ?? 'txt',
                  generation: BooksCache.instance.generation,
                  dataVersion: dataVersion(),
                );
          final last = _lastContent;
          if (!refresh &&
              key != null &&
              identical(
                key.repository,
                SqliteDataProvider.instance.repository,
              ) &&
              last?.key == key) {
            return last!.content;
          }
          _lastContent = null;
          final fileType = dbBook.fileType ?? 'txt';
          final resolvedCategoryId = location.categoryId;
          final dbText = await SqliteDataProvider.instance.getBookTextFromDb(
            bookId,
            resolvedCategoryId,
            fileType,
          );
          if (dbText != null) {
            if (key != null &&
                dbText.isNotEmpty &&
                key.generation == BooksCache.instance.generation &&
                identical(
                  key.repository,
                  SqliteDataProvider.instance.repository,
                ) &&
                key.dataVersion == dataVersion()) {
              _lastContent = (key: key, content: dbText);
            }
            return dbText;
          }
        } else if (location.storage == BookStorageKind.fileSystem &&
            location.filePath != null) {
          _lastContent = null;
          final file = File(location.filePath!);
          if (await file.exists()) {
            return await readFileBackedBookText(file, null, bookId) ?? '';
          }
        }
      }

      _lastContent = null;
      return await _fileSystem.getBookText(bookId);
    } catch (e) {
      _lastContent = null;
      // ספר PDF (או שנמחק) מגיע לכאן דרך חריגה, ו-'' הוא הסיגנל לעיגון לפי
      // עמוד ב-_reconcileLocation — ולכן אין rethrow.
      debugPrint('[PersonalNotes] book content load failed for "$bookId": $e');
      return '';
    }
  }

  /// תוכן ספר אישי או ממסד מצורף — רק מאותו מסד, לעולם לא ספר רשמי באותה כותרת.
  Future<String> _loadSourceBookContent(
    String title,
    BookSource source,
    int? categoryId,
  ) async {
    try {
      final record = await BookDatabaseResolver.resolveBook(
        title: title,
        categoryId: categoryId,
        preferSource: source,
      );
      if (record == null || record.source != source) return '';
      final dbBook = record.book;
      if (dbBook.isFileBacked) {
        final path = dbBook.filePath;
        if (path == null || !await File(path).exists()) return '';
        return await readFileBackedBookText(
              File(path),
              dbBook.fileType,
              title,
            ) ??
            '';
      }
      return await DatabaseLibraryProvider.instance.getBookText(
            title,
            dbBook.categoryId,
            dbBook.fileType ?? 'txt',
            preferSource: source,
          ) ??
          '';
    } catch (e) {
      debugPrint(
        '[PersonalNotes] ${source.wireKey} content load failed for "$title": $e',
      );
      return '';
    }
  }
}
