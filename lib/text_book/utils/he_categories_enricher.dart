import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:otzaria/data/data_providers/book_database_resolver.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/models/books.dart';

/// תוצאת העשרה — ערכים חדשים בלבד, ללא מוטציה ב-TextBook.
typedef EnrichedBookData = ({
  int? resolvedId,
  String? heCategories,
  String? author,
  String? heEra,
});

/// מעשיר מידע קטגוריה לספר ברקע משלוש מקורות: DB, metadata, ונתיב.
/// מחזיר [EnrichedBookData] עם הערכים החדשים — לא משנה את ה-book.
Future<EnrichedBookData> enrichHeCategories(TextBook book) async {
  if (book.heCategories != null && book.heCategories!.isNotEmpty) {
    // heCategories קיים — משלימים רק id ומחבר חסרים מה-DB
    return _tryGetIdAndAuthorFromDatabase(book);
  }

  try {
    final fromDb = await _tryLoadFromDatabase(book);
    if (fromDb != null) return fromDb;
    final fromMeta = await _tryLoadFromMetadata(book);
    if (fromMeta != null) return fromMeta;
    final fromPath = await _tryLoadFromPath(book);
    if (fromPath != null) return fromPath;
  } catch (e) {
    debugPrint('⚠️ Failed to enrich heCategories in background: $e');
  }
  return (resolvedId: null, heCategories: null, author: null, heEra: null);
}

/// מזהה הספר במסד, לספר שנבנה בלי מזהה (למשל יעד קישור).
Future<int?> resolveOfficialBookId(TextBook book) async {
  if (book.id != null) return book.id;
  if (await _officialDatabaseMissing(book)) return null;
  try {
    return (await _resolveInDatabase(book))?.book.id;
  } catch (_) {
    return null;
  }
}

Future<bool> _officialDatabaseMissing(TextBook book) async =>
    book.source.isOfficial &&
    !await SqliteDataProvider.instance.databaseExists();

Future<ResolvedDbBookRecord?> _resolveInDatabase(TextBook book) {
  return BookDatabaseResolver.resolveBook(
    title: book.title,
    categoryId: book.categoryId,
    fileType: book.fileType,
    filePath: book.filePath,
    preferSource: BookDatabaseResolver.likelySource(
      source: book.source,
      categoryPath: book.categoryPath,
    ),
  );
}

/// המחבר מהמסד, רק כשלספר עצמו אין מחבר.
String? _missingAuthor(TextBook book, ResolvedDbBookRecord resolvedBook) {
  final dbAuthors = resolvedBook.book.authors;
  return book.author == null && dbAuthors.isNotEmpty
      ? dbAuthors.first.name
      : null;
}

Future<EnrichedBookData?> _tryLoadFromDatabase(TextBook book) async {
  if (await _officialDatabaseMissing(book)) return null;
  final resolvedBook = await _resolveInDatabase(book);
  if (resolvedBook == null) return null;

  // ספר מצורף: הנתיב בעץ הממוזג (למשל תחת 'תנ"ך' הרשמי), לא הנתיב הפנימי של
  // המסד — ממנו נגזרות הגדרות הקטגוריה (מפרשי צורת הדף).
  final treePath = book.categoryPath;
  final heCategories =
      book.source.isAttached && treePath != null && treePath.isNotEmpty
      ? treePath
      : await BookDatabaseResolver.buildCategoryPath(
          resolvedBook.repository,
          resolvedBook.book.categoryId,
        );
  return (
    resolvedId: resolvedBook.book.id,
    heCategories: heCategories,
    author: _missingAuthor(book, resolvedBook),
    heEra: null,
  );
}

/// משלים מה-DB רק id ומחבר חסרים, מבלי לשנות heCategories (כשהוא כבר קיים).
Future<EnrichedBookData> _tryGetIdAndAuthorFromDatabase(TextBook book) async {
  const EnrichedBookData empty = (
    resolvedId: null,
    heCategories: null,
    author: null,
    heEra: null,
  );
  if (book.id != null && book.author != null) return empty;
  if (await _officialDatabaseMissing(book)) return empty;
  try {
    final resolvedBook = await _resolveInDatabase(book);
    if (resolvedBook == null) return empty;
    return (
      resolvedId: book.id == null ? resolvedBook.book.id : null,
      heCategories: null,
      author: _missingAuthor(book, resolvedBook),
      heEra: null,
    );
  } catch (e) {
    debugPrint('⚠️ Failed to get book id/author from DB: $e');
    return empty;
  }
}

Future<EnrichedBookData?> _tryLoadFromMetadata(TextBook book) async {
  final metadata = await FileSystemData.instance.metadata;
  final bookMetadata = metadata[book.title];
  if (bookMetadata == null) return null;

  final heCategories = bookMetadata['heCategories'] as String?;
  final author = bookMetadata['author'] as String?;
  final heEra = bookMetadata['heEra'] as String?;

  if (heCategories != null && heCategories.isNotEmpty) {
    return (
      resolvedId: null,
      heCategories: heCategories,
      author: author,
      heEra: heEra,
    );
  }
  return null;
}

Future<EnrichedBookData?> _tryLoadFromPath(TextBook book) async {
  final titleToPath = await FileSystemData.instance.titleToPath;
  final bookPath = titleToPath[book.title];
  if (bookPath == null) return null;

  String? heCategories;
  if (bookPath.contains(Platform.pathSeparator)) {
    final pathParts = bookPath.split(Platform.pathSeparator);
    final otzariaIndex = pathParts.indexOf('אוצריא');
    if (otzariaIndex >= 0 && otzariaIndex < pathParts.length - 2) {
      heCategories = pathParts
          .sublist(otzariaIndex + 1, pathParts.length - 1)
          .join(', ');
    }
  } else {
    final normalized = bookPath
        .split(',')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .join(', ');
    if (normalized.isNotEmpty) {
      heCategories = normalized;
    }
  }

  if (heCategories == null) return null;
  return (
    resolvedId: null,
    heCategories: heCategories,
    author: null,
    heEra: null,
  );
}
