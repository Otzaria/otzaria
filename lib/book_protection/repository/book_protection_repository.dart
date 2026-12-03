import 'package:flutter/foundation.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show getTitleFromPath;

/// מאתר את הגבלת המו"ל והבאנר של ספר מתוך המסד שלו.
///
/// רק הספרייה הרשמית ומסדים מצורפים נבדקים; ספר אישי — אין הגבלה. מזהי ספרים
/// חופפים בין מסדים, ולכן כל חיפוש נעשה במסד של מקור הספר בלבד. האיתור כולו
/// בזיכרון, מתוך הטבלאות שנטענו פעם אחת לכל מסד.
class BookProtectionRepository {
  BookProtectionRepository._();

  static final BookProtectionRepository instance = BookProtectionRepository._();

  /// מחליף את איתור המסד לפי מקור — לבדיקות בלבד.
  @visibleForTesting
  Future<SeforimRepository?> Function(BookSource source)? debugRepositoryFor;

  @visibleForTesting
  void debugReset() => debugRepositoryFor = null;

  /// ההגבלה של [book]. גרסה חלופית (versionTitle) חולקת את כותרת הספר הראשי.
  Future<BookProtection> forBook(
    Book book, {
    bool requireAvailable = false,
  }) async {
    if (book is! TextBook) return BookProtection.none;
    if (book.source.isOfficial && !book.isOfficialLibraryBook) {
      return BookProtection.none;
    }
    final id = book.id;
    if (requireAvailable && id != null) {
      final tables = await _tablesFor(book.source, requireAvailable: true);
      return tables == null ? BookProtection.none : _fromTables(tables, id);
    }
    return forTitle(
      book.title,
      source: book.source,
      categoryId: book.categoryId,
      requireAvailable: requireAvailable,
    );
  }

  /// ההגבלה של הספר [bookId] במסד של [source].
  Future<BookProtection> forBookId(
    int bookId, {
    BookSource source = BookSource.official,
  }) async {
    final tables = await _tablesFor(source);
    return tables == null ? BookProtection.none : _fromTables(tables, bookId);
  }

  /// ההגבלה של ספר היעד של [link] (מפרש, קישור).
  Future<BookProtection> forLink(Link link) async {
    final source = link.targetSource;
    final bookId = link.targetBookId;
    if (bookId == null) {
      return forTitle(
        getTitleFromPath(link.path2),
        source: source,
        categoryId: link.targetCategoryId,
      );
    }
    return forBookId(bookId, source: source);
  }

  /// ההגבלה של הספר [title] במסד של [source]. עם [categoryId] נדרשת התאמה
  /// מדויקת — ספר בשם זהה בקטגוריה אחרת הוא ספר אחר.
  Future<BookProtection> forTitle(
    String title, {
    BookSource source = BookSource.official,
    int? categoryId,
    bool requireAvailable = false,
  }) async {
    if (title.trim().isEmpty) return BookProtection.none;
    final tables = await _tablesFor(source, requireAvailable: requireAvailable);
    final candidates = tables?.booksByTitle[title];
    if (tables == null || candidates == null) return BookProtection.none;
    for (final candidate in candidates) {
      if (categoryId == null || candidate.categoryId == categoryId) {
        return _fromTables(tables, candidate.id);
      }
    }
    return BookProtection.none;
  }

  /// ההגבלה המחמירה מבין ספרי היעד של [links].
  Future<BookProtection> strictestForLinks(Iterable<Link> links) async {
    var result = BookProtection.none;
    final seen = <String>{};
    for (final link in links) {
      final key =
          '${link.targetSource.wireKey}|${link.targetBookId}|${link.path2}';
      if (!seen.add(key)) continue;
      result = result.strictest(await forLink(link));
    }
    return BookProtection(level: result.level);
  }

  Future<BookProtectionTables?> _tablesFor(
    BookSource source, {
    bool requireAvailable = false,
  }) async {
    if (source.isUser) return null;
    try {
      final override = debugRepositoryFor;
      final BookProtectionTables? tables;
      if (source.isOfficial && override == null) {
        tables = await SqliteDataProvider.instance.getBookProtectionTables();
      } else {
        final repository = override != null
            ? await override(source)
            : await AttachedLibraryRegistry.instance.repositoryForSource(
                source,
              );
        tables = await repository?.getBookProtectionTables();
      }
      if (requireAvailable && tables == null) {
        throw StateError('לא ניתן לאמת את הגבלות הספר');
      }
      return tables;
    } catch (error) {
      if (requireAvailable) rethrow;
      debugPrint('BookProtection tables failed for $source: $error');
      return null;
    }
  }

  static BookProtection _fromTables(BookProtectionTables tables, int bookId) {
    final level = tables.levels[bookId] ?? 0;
    final banner = tables.banners[bookId];
    if (level == 0 && banner == null) return BookProtection.none;
    return BookProtection(level: level, bannerText: banner);
  }
}
