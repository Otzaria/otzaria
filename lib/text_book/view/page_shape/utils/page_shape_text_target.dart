import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_display/models/text_display_slot.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' show getTitleFromPath;

/// סיווג הטור לפי קישורי הספר שנטען; חלון שפונה אינו מוחק מטא־נתונים ידועים.
class PageShapeCommentaryDisplayRole {
  Object? _identity;
  final Set<String> _connectionTypes = {};

  TextTarget get target =>
      _connectionTypes.length == 1 &&
          _connectionTypes.contains(LinkTypes.targum)
      ? TextTarget.targum
      : TextTarget.commentary;

  void update(TextBook? book, Iterable<Link> links) {
    final identity = book == null
        ? null
        : (
            book.source,
            book.id,
            book.title,
            book.categoryId,
            book.filePath,
            book.fileType,
            book.versionTitle,
          );
    if (_identity != identity) {
      _identity = identity;
      _connectionTypes.clear();
    }
    if (book == null) return;

    for (final link in links) {
      if (link.targetSource != book.source ||
          getTitleFromPath(link.path2) != book.title ||
          (link.targetBookId != null &&
              book.id != null &&
              link.targetBookId != book.id) ||
          (link.targetCategoryId != null &&
              book.categoryId != null &&
              link.targetCategoryId != book.categoryId) ||
          (link.targetFileType != null &&
              book.fileType != null &&
              link.targetFileType != book.fileType) ||
          !LinkTypes.isDependentTextLink(link.connectionType)) {
        continue;
      }
      _connectionTypes.add(LinkTypes.normalize(link.connectionType));
    }
  }
}
