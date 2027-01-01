import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/user_content_import/models/user_import_models.dart';
import 'package:otzaria/user_content_import/repository/user_content_repository.dart';
import 'package:otzaria/user_content_import/services/user_content_importer.dart';
import 'package:otzaria/user_content_import/services/user_headings_builder.dart';
import 'package:otzaria/user_content_import/services/user_import_parser.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/user_content_import/services/user_link_ref_resolver.dart';
import 'package:otzaria/utils/file/document_converter.dart';
import 'package:otzaria/utils/file/document_format.dart';
import 'package:otzaria/utils/file/text_encoding.dart';
import 'package:path/path.dart' as p;

/// שמות קובץ הכותרות הרוחבי (לכל התיקייה), ושל קובץ הגרסאות.
const _folderHeadingFileNames = {'כותרות.csv', 'headings.csv'};
const _versionFileNames = {'גרסאות.csv', 'versions.csv'};

/// סיומות קובץ כותרות של ספר בודד: `<שם הקובץ>.כותרות.csv`.
const _perBookHeadingSuffixes = ['.כותרות.csv', '.headings.csv'];

/// קולט קובצי כותרות וגרסאות שיושבים בתיקיית הספרים האישיים, כחלק מסריקת
/// התיקייה. הזיהוי הוא לפי נתיב הקובץ, כך שהנתונים עוברים עם התיקייה
/// ונמחקים עם הספר.
///
/// קובץ שלא השתנה, ושהספרים שלו לא השתנו, מדולג.
class UserSidecarSync {
  /// מיישם את כל הקבצים הנלווים שתחת [folderPath]. מחזיר שגיאות לתצוגה
  /// למשתמש; לעולם אינו זורק. ב-isolate חובה להעביר [attachedLibraries].
  static Future<List<String>> applyForFolder({
    required MyDatabase userDb,
    required String folderPath,
    SeforimRepository? officialRepository,
    Exception? officialError,
    List<AttachedLinkLibrary>? attachedLibraries,
    List<String> Function(String path)? storedBookCategoryPath,
    Future<bool> Function(String path, String title)?
    storedBookLocationOverlaps,
  }) async {
    final repo = UserContentRepository(userDb);
    final errors = <String>[];
    final sourceName = CustomFolderSource.nameForFolder(folderPath);
    final seen = <String>{};
    final libraries =
        attachedLibraries ?? await UserContentImporter.attachedLinkLibraries();
    final catalogStamp = await _officialDatabaseStamp(
      officialRepository ?? SqliteDataProvider.instance.repository,
    );
    final officialStamp =
        '${catalogStamp ?? 'unavailable'}'
        '${await _attachedDatabasesStamp(libraries)}';
    final attachedBooks = AttachedLinkBooks.open(libraries);

    try {
      final dir = Directory(folderPath);
      if (await dir.exists()) {
        await for (final entity in dir.list(recursive: true)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          final kind = _kindOf(name);
          if (kind == null) continue;
          seen.add(entity.path);
          try {
            await _applyFile(
              repo,
              userDb,
              entity,
              kind,
              errors,
              officialRepository: officialRepository,
              officialError: officialError,
              officialStamp: officialStamp,
              attachedBooks: attachedBooks,
              sourceName: sourceName,
              storedBookCategoryPath: storedBookCategoryPath,
              storedBookLocationOverlaps: storedBookLocationOverlaps,
            );
          } catch (e, stackTrace) {
            debugPrint('⚠️ [UserSidecarSync] $name: $e\n$stackTrace');
            errors.add(SettingsMessages.customFolderFileImportFailed(name));
          }
        }
      }

      // קובץ שנמחק מהתיקייה — הנתונים שהגיעו ממנו יורדים איתו.
      for (final tracked in await repo.trackedSidecarsUnder(folderPath)) {
        if (seen.contains(tracked)) continue;
        await repo.forgetSidecar(tracked);
      }
    } catch (e, stackTrace) {
      debugPrint('⚠️ [UserSidecarSync] failed: $e\n$stackTrace');
      errors.add(SettingsMessages.customFolderSidecarScanFailed);
    } finally {
      attachedBooks.close();
    }
    return errors;
  }

  static _SidecarKind? _kindOf(String fileName) {
    if (_folderHeadingFileNames.contains(fileName)) {
      return _SidecarKind.folderHeadings;
    }
    if (_versionFileNames.contains(fileName)) return _SidecarKind.versions;
    final lower = fileName.toLowerCase();
    for (final suffix in _perBookHeadingSuffixes) {
      if (lower.endsWith(suffix.toLowerCase())) {
        return _SidecarKind.bookHeadings;
      }
    }
    // קובץ קישורים שיושב בתיקיית הספרים (בעיקר תיקיית links של אוצריא) —
    // נקלט אוטומטית, בדיוק כמו כותרות וגרסאות.
    if (UserContentImporter.kindOf(fileName) == UserImportKind.links) {
      return _SidecarKind.links;
    }
    return null;
  }

  static Future<void> _applyFile(
    UserContentRepository repo,
    MyDatabase userDb,
    File file,
    _SidecarKind kind,
    List<String> errors, {
    SeforimRepository? officialRepository,
    Exception? officialError,
    String? officialStamp,
    AttachedLinkBooks? attachedBooks,
    required String sourceName,
    required List<String> Function(String path)? storedBookCategoryPath,
    required Future<bool> Function(String path, String title)?
    storedBookLocationOverlaps,
  }) async {
    final name = p.basename(file.path);
    if (kind == _SidecarKind.links) {
      await _applyLinks(
        userDb,
        file,
        name,
        errors,
        officialRepository: officialRepository,
        officialError: officialError,
        officialStamp: officialStamp,
        attachedBooks: attachedBooks,
      );
      return;
    }
    final content = await readTextFileSmart(file);

    if (kind == _SidecarKind.versions) {
      await _applyVersions(repo, file, name, content, errors);
      return;
    }

    final perBook = kind == _SidecarKind.bookHeadings;
    final parsed = UserImportParser.parseHeadings(
      content,
      requireBook: !perBook,
    );
    _collectParseErrors(name, parsed.errors, errors);

    // כל הכותרות של ספר אחד נכתבות יחד, כדי שהקובץ יגדיר את מבניו במלואם.
    final rowsByBook = <String, List<ParsedHeading>>{};
    final booksByKey = <String, _UserBookFile>{};
    final booksByTitle = <(String, int?), Future<_UserBookFile?>>{};
    final fileBooks = perBook
        ? await _booksOfPerBookFile(
            repo,
            file,
            sourceName: sourceName,
            categoryPath: storedBookCategoryPath?.call(file.path),
          )
        : const <_UserBookFile>[];
    final fileBook = fileBooks.firstOrNull;
    // אותו נתיב מייצג קובץ כותרות אחד גם אם שני שורשים מקוננים
    // שומרים לו עותקים עצמאיים. מזהים זאת גם לפני ייבוא השורש השני.
    if (fileBooks.length > 1 ||
        (fileBook != null &&
            fileBook.filePath == null &&
            await storedBookLocationOverlaps?.call(file.path, fileBook.title) ==
                true)) {
      errors.add(
        SettingsMessages.headingsBookAmbiguous(name, _bookFileBaseName(file)),
      );
      return;
    }
    final fileBookTitle = perBook ? _bookFileBaseName(file) : null;
    final missing = <(String, int?), int>{};
    for (final row in parsed.rows) {
      final book = perBook
          ? fileBook
          : await booksByTitle.putIfAbsent((
              row.bookTitle!,
              row.categoryId,
            ), () => _bookByTitle(repo, row.bookTitle!, row.categoryId));
      if (book == null) {
        final key = fileBookTitle != null
            ? (fileBookTitle, null)
            : (row.bookTitle!, row.categoryId);
        missing[key] = (missing[key] ?? 0) + 1;
        continue;
      }
      final key = '${book.id}';
      booksByKey[key] = book;
      (rowsByBook[key] ??= []).add(row);
    }
    for (final MapEntry(key: (title, categoryId), value: headings)
        in missing.entries) {
      errors.add(
        SettingsMessages.headingsBookNotFound(
          name,
          title,
          headings,
          categoryId: categoryId,
        ),
      );
    }

    if (perBook &&
        (fileBook == null ||
            (parsed.rows.isEmpty && parsed.errors.isNotEmpty))) {
      return;
    }
    final signature = StringBuffer(await _fileStamp(file));
    for (final key in rowsByBook.keys.toList()..sort()) {
      final book = booksByKey[key]!;
      signature.write('|${book.id}:${book.lastModified}');
      if (book.storedFileSize case final size?) signature.write(':$size');
    }
    if (await _isUnchanged(repo, file.path, signature.toString())) return;

    if (!perBook || rowsByBook.isEmpty) await repo.forgetSidecar(file.path);
    for (final entry in rowsByBook.entries) {
      final book = booksByKey[entry.key]!;
      final lines = await readUserBookLines(
        repo,
        bookId: book.id,
        filePath: book.filePath,
        fileType: book.fileType,
        title: book.title,
        errors: errors,
        errorPrefix: name,
      );
      if (lines == null) {
        if (perBook) return;
        continue;
      }
      final built = UserHeadingsBuilder.build(entry.value, lines);
      for (final error in built.errors) {
        errors.add('$name $error');
      }
      if (perBook) {
        if (built.structures.isEmpty && built.errors.isNotEmpty) return;
        await repo.forgetSidecar(file.path);
      }
      await repo.replaceBookHeadings(
        book.id,
        built.structures,
        source: file.path,
      );
    }
    await repo.setSidecarSignature(file.path, signature.toString());
  }

  /// קובץ גרסאות: כל שורה מצמידה גרסה לספר הראשי שלה.
  static Future<void> _applyVersions(
    UserContentRepository repo,
    File file,
    String name,
    String content,
    List<String> errors,
  ) async {
    final parsed = UserImportParser.parseVersions(content);
    _collectParseErrors(name, parsed.errors, errors);
    final records = <UserBookVersionRecord>[];
    final signature = StringBuffer(await _fileStamp(file));
    final booksByPath = <String, Future<_UserBookFile?>>{};
    final directory = p.dirname(file.path);
    Future<_UserBookFile?> bookAt(String relativePath) {
      final path = p.normalize(
        p.join(directory, relativePath.replaceAll('\\', '/')),
      );
      return booksByPath.putIfAbsent(path, () => _bookAt(repo, path));
    }

    for (final row in parsed.rows) {
      if (!row.primarySource.isUser) {
        final version = await bookAt(row.version);
        if (version == null) {
          errors.add(
            '$name שורה ${row.rowNumber}: הספר "${row.version}" לא נמצא',
          );
          continue;
        }
        signature.write(
          '|${row.primarySource.wireKey}:${row.primary}:'
          '${row.primaryCategoryPath ?? ''}:${version.id}',
        );
        records.add(
          UserBookVersionRecord.ofCatalogBook(
            versionBookId: version.id,
            primarySource: row.primarySource,
            primaryTitle: row.primary,
            primaryCategoryPath: row.primaryCategoryPath,
            versionTitle: row.label ?? p.basenameWithoutExtension(row.version),
            versionNotes: row.notes,
            priority: row.priority,
          ),
        );
        continue;
      }
      final primary = await bookAt(row.primary);
      final version = await bookAt(row.version);
      if (primary == null || version == null) {
        errors.add(
          '$name שורה ${row.rowNumber}: הספר '
          '"${primary == null ? row.primary : row.version}" לא נמצא',
        );
        continue;
      }
      signature.write('|${primary.id}:${version.id}');
      records.add(
        UserBookVersionRecord(
          versionBookId: version.id,
          primaryBookId: primary.id,
          versionTitle: row.label ?? p.basenameWithoutExtension(row.version),
          versionNotes: row.notes,
          priority: row.priority,
        ),
      );
    }
    if (await _isUnchanged(repo, file.path, signature.toString())) return;
    if (await repo.replaceVersions(records, source: file.path)) {
      await repo.setSidecarSignature(file.path, signature.toString());
    }
  }

  /// קולט קובץ קישורים מהתיקייה עם נתיבו כ-source. ⚠️ חתימה רק כשאין שגיאות:
  /// קובץ שנכשל כי ספריו טרם נסרקו חייב להיקלט שוב בסריקה הבאה.
  static Future<void> _applyLinks(
    MyDatabase userDb,
    File file,
    String name,
    List<String> errors, {
    SeforimRepository? officialRepository,
    Exception? officialError,
    String? officialStamp,
    AttachedLinkBooks? attachedBooks,
  }) async {
    final repo = UserContentRepository(userDb);
    final stamp = await _fileStamp(file);
    final catalogStamp = officialStamp ?? 'unavailable';
    // לפני הקריאה: תיקיית links יכולה להכיל אלפי קבצים שלא השתנו.
    final previousSignature = await repo.sidecarSignature(file.path);
    if (previousSignature != null &&
        previousSignature ==
            '$stamp|${await repo.sidecarLinkBookSignature(file.path)}|$catalogStamp') {
      return;
    }
    final content = await readTextFileSmart(file);

    final resolvers = userLinkResolversFor(
      userDb,
      officialRepository: officialRepository,
      officialError: officialError,
    );
    final db = await userDb.database;
    db.execute('SAVEPOINT apply_sidecar_links');
    try {
      final result = await UserContentImporter.importContents(
        [ImportedFile(name: name, content: content)],
        userDb,
        resolveRef: resolvers.resolveRef,
        sourceExists: resolvers.sourceExists,
        locateBook: resolvers.locateBook,
        attachedBooks: attachedBooks,
        source: file.path,
      );
      if (result.errors.isNotEmpty) {
        errors.addAll(result.errors);
        db.execute('ROLLBACK TO apply_sidecar_links');
      } else {
        await repo.replaceSidecarLinkBookDependencies(file.path);
        final signature =
            '$stamp|${await repo.sidecarLinkBookSignature(file.path)}|$catalogStamp';
        await repo.setSidecarSignature(file.path, signature);
      }
      db.execute('RELEASE apply_sidecar_links');
    } catch (_) {
      db.execute('ROLLBACK TO apply_sidecar_links');
      db.execute('RELEASE apply_sidecar_links');
      rethrow;
    }
  }

  /// שורות ספר אישי לבניית הכותרות: מהקובץ, או מהמסד כשהספר שמור כעותק
  /// עצמאי ואין לו קובץ ([filePath] null, issue #7924).
  static Future<List<String>?> readUserBookLines(
    UserContentRepository repo, {
    required int bookId,
    required String? filePath,
    required String? fileType,
    required String title,
    required List<String> errors,
    required String errorPrefix,
  }) async {
    if (filePath != null && filePath.trim().isNotEmpty) {
      return readBookLines(
        filePath: filePath,
        fileType: fileType,
        title: title,
        errors: errors,
        errorPrefix: errorPrefix,
      );
    }
    final lines = await repo.storedBookLines(bookId);
    if (lines == null) {
      errors.add(
        SettingsMessages.customFolderBookReadFailed(errorPrefix, title),
      );
    }
    return lines;
  }

  /// שורות הספר באותה המרה שבה הסורק מפרסר את תוכן העניינים — כך מספרי
  /// השורות תואמים לניווט. סינכרוני ובלי מטמון, כי רץ גם ב-isolate הסנכרון.
  static Future<List<String>?> readBookLines({
    required String filePath,
    required String? fileType,
    required String title,
    required List<String> errors,
    required String errorPrefix,
  }) async {
    final format = documentFormatOf(fileType: fileType, path: filePath);
    if (format == null || !format.isTextual) {
      errors.add(
        '$errorPrefix: כותרות נתמכות רק בספרי טקסט ("$title")',
      );
      return null;
    }
    try {
      final bytes = await File(filePath).readAsBytes();
      final text = convertDocumentBytesSync(
        bytes,
        title,
        format: format,
        embedImages: false,
        path: filePath,
      );
      return text.split('\n');
    } catch (e, stackTrace) {
      debugPrint('⚠️ [UserSidecarSync] $errorPrefix: $e\n$stackTrace');
      errors.add(
        SettingsMessages.customFolderBookReadFailed(errorPrefix, title),
      );
      return null;
    }
  }

  /// מחפש קודם נתיב קובץ מדויק, ואז עותק עצמאי בתיקייה של קובץ הכותרות.
  static Future<List<_UserBookFile>> _booksOfPerBookFile(
    UserContentRepository repo,
    File file, {
    required String sourceName,
    required List<String>? categoryPath,
  }) async {
    final base = _bookFileBaseName(file);
    final dir = Directory(p.dirname(file.path));
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      if (p.basenameWithoutExtension(entity.path) != base) continue;
      final book = await _bookAt(repo, entity.path);
      if (book != null) return [book];
    }
    if (categoryPath == null) return const [];
    final rows = await repo.storedBooksInFolder(
      base,
      categoryPath: categoryPath,
      sourceName: sourceName,
    );
    return [
      for (final row in rows)
        _UserBookFile(
          id: row.id,
          title: base,
          filePath: null,
          fileType: row.fileType,
          lastModified: row.lastModified,
          storedFileSize: row.fileSize,
        ),
    ];
  }

  static Future<_UserBookFile?> _bookAt(
    UserContentRepository repo,
    String filePath,
  ) async {
    final row = await repo.bookByFilePath(filePath);
    if (row == null) return null;
    return _UserBookFile(
      id: row.id,
      title: p.basenameWithoutExtension(filePath),
      filePath: filePath,
      fileType: row.fileType,
      lastModified: row.lastModified,
    );
  }

  static Future<_UserBookFile?> _bookByTitle(
    UserContentRepository repo,
    String title,
    int? categoryId,
  ) async {
    final row = await repo.bookFileByTitle(title, categoryId: categoryId);
    if (row == null) return null;
    return _UserBookFile(
      id: row.id,
      title: title,
      filePath: row.filePath,
      fileType: row.fileType,
      lastModified: row.lastModified,
      storedFileSize: row.filePath?.trim().isNotEmpty == true
          ? null
          : row.fileSize,
    );
  }

  static String _bookFileBaseName(File file) {
    final name = p.basename(file.path);
    final lower = name.toLowerCase();
    for (final suffix in _perBookHeadingSuffixes) {
      if (lower.endsWith(suffix.toLowerCase())) {
        return name.substring(0, name.length - suffix.length);
      }
    }
    return p.basenameWithoutExtension(name);
  }

  static Future<bool> _isUnchanged(
    UserContentRepository repo,
    String path,
    String signature,
  ) async => await repo.sidecarSignature(path) == signature;

  static Future<String> _fileStamp(File file) async {
    final stat = await file.stat();
    return '${stat.size}:${stat.modified.millisecondsSinceEpoch}';
  }

  static Future<String?> _officialDatabaseStamp(
    SeforimRepository? repository,
  ) async {
    if (repository == null) return null;
    try {
      final path = repository.database.path;
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.file) return null;
      return '$path:${stat.size}:${stat.modified.millisecondsSinceEpoch}:'
          '${stat.changed.millisecondsSinceEpoch}';
    } on FileSystemException {
      return null;
    }
  }

  /// מסד מצורף שנוסף, הוסר או השתנה מבטל את חתימת קובצי הקישורים.
  static Future<String> _attachedDatabasesStamp(
    List<AttachedLinkLibrary> libraries,
  ) async {
    final stamp = StringBuffer();
    for (final library in libraries) {
      stamp.write('|${library.slug}:${library.visible}:');
      try {
        final stat = await File(library.path).stat();
        stamp.write('${stat.size}:${stat.modified.millisecondsSinceEpoch}');
      } on FileSystemException {
        stamp.write('missing');
      }
    }
    return stamp.toString();
  }

  static void _collectParseErrors(
    String fileName,
    List<ImportRowError> parseErrors,
    List<String> errors,
  ) {
    for (final error in parseErrors) {
      errors.add('$fileName שורה ${error.lineNumber}: ${error.message}');
    }
  }
}

enum _SidecarKind { bookHeadings, folderHeadings, versions, links }

class _UserBookFile {
  final int id;
  final String title;

  /// null = ספר ששמור כעותק עצמאי במסד, בלי קובץ.
  final String? filePath;
  final String? fileType;
  final int lastModified;
  final int? storedFileSize;

  const _UserBookFile({
    required this.id,
    required this.title,
    required this.filePath,
    required this.fileType,
    required this.lastModified,
    this.storedFileSize,
  });
}
