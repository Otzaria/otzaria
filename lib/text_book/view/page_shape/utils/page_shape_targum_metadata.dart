import 'package:flutter/foundation.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show getTitleFromPath;

typedef PageShapeLinkSummaryLoader = Future<List<LinkTargetSummary>?> Function(
  TextBook book,
);

/// סוגי התרגום של הספר הפתוח, בלי תלות בחלון הקישורים שנטען לגלילה.
/// נוצר לכל מסך צורת הדף; פתיחה מחדש קוראת שוב את המטא־נתונים מהמסד.
class PageShapeTargumMetadata {
  final PageShapeLinkSummaryLoader _loadSummary;
  final Map<String, Set<BookSource>> _sourcesByTitle = {};
  Object? _bookIdentity;
  Object? _request;

  PageShapeTargumMetadata({PageShapeLinkSummaryLoader? loadSummary})
    : _loadSummary = loadSummary ?? _databaseSummary;

  static Object _identity(TextBook book) =>
      (book.source, book.id, book.categoryId, book.title, book.filePath);

  static Future<List<LinkTargetSummary>?> _databaseSummary(
    TextBook book,
  ) async {
    final categoryId = book.categoryId;
    if (categoryId == null) return null;
    return (await LibraryProviderManager.instance.databaseProvider
            .getBookLinkTargetsSummary(
              book.title,
              categoryId,
              source: book.source,
            ))
        ?.targets;
  }

  /// מחזיר true רק כשתוצאת טעינה חדשה שייכת עדיין לספר הנוכחי.
  Future<bool> load(TextBook book) async {
    final identity = _identity(book);
    if (_bookIdentity == identity) return false;
    _bookIdentity = identity;
    _sourcesByTitle.clear();
    final request = _request = Object();
    List<LinkTargetSummary>? summary;
    try {
      summary = await _loadSummary(book);
    } catch (error) {
      debugPrint('Failed to read page-shape targum metadata: $error');
    }
    if (!identical(request, _request)) return false;
    for (final target in summary ?? const <LinkTargetSummary>[]) {
      if (LinkTypes.normalize(target.connectionType) != LinkTypes.targum) {
        continue;
      }
      (_sourcesByTitle[target.targetTitle] ??= {}).add(
        target.targetSource ?? book.source,
      );
    }
    return true;
  }

  /// ספרים אישיים אינם מספקים סיכום מסד. קישור מסווג הוא עדיין ראיה חיובית;
  /// חלון ריק אינו מבטל אותה. איפוס הסיווג נעשה רק בהחלפת ספר או מסך.
  bool rememberLinks(TextBook book, Iterable<Link> links) {
    if (_bookIdentity != _identity(book)) return false;
    var changed = false;
    for (final link in links) {
      if (LinkTypes.normalize(link.connectionType) != LinkTypes.targum) {
        continue;
      }
      if ((_sourcesByTitle[getTitleFromPath(link.path2)] ??= {}).add(
        link.targetSource,
      )) {
        changed = true;
      }
    }
    return changed;
  }

  Set<BookSource> sourcesFor(TextBook book, String targetTitle) =>
      _bookIdentity == _identity(book)
      ? Set.unmodifiable(_sourcesByTitle[targetTitle] ?? const {})
      : const {};
}
