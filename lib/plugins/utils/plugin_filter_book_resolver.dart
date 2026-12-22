import 'package:otzaria/data/official_book_title_renames.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_book_filter.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/search/utils/facet_helper.dart';

/// [book] כמקום הצגה לפריטי תוספים. ספר שנפתח מקישור או בכותרת בלבד אינו
/// מחזיק מזהה או קטגוריה, ולכן הם נקראים מהקטלוג הטעון כשהם חסרים.
PluginFilterBook pluginFilterBookOf(Book book) {
  late final library = DataRepository.instance.lastSuccessfulLibrary;
  late final catalogBook = _catalogBookOf(book, library);
  return PluginFilterBook(
    type: PluginBookIdentity.typeOf(book),
    source: PluginBookIdentity.sourceOf(book),
    uid: () => PluginBookIdentity.uidOf(
      _hasStableId(book) ? book : catalogBook ?? book,
    ),
    // קטגוריה שנשמרה בספר פתוח יכולה להשתנות ברענון הספרייה.
    categoryPath: () => FacetHelper.resolveCategoryPath(
      _belongsToLibrary(book.category, library) ? book : catalogBook ?? book,
    ),
  );
}

/// הספר שמתואר ב-payload של לחיצה, כשאין בידינו [Book].
PluginFilterBook pluginFilterBookOfPayload(Map<String, dynamic> payload) {
  final uid = payload['bookUid'] as String?;
  final type = payload['type'] as String?;
  final source = payload['source'] as String?;
  final title = payload['bookId'];
  return PluginFilterBook(
    type: type,
    source: source,
    uid: () => uid,
    categoryPath: () {
      if (payload['categoryPath'] case final String path) return path;
      final book = uid == null
          ? null
          : _catalogOf(DataRepository.instance.lastSuccessfulLibrary)
                ?.booksWithUid(uid)
                .where(
                  (candidate) => PluginBookIdentity.matches(
                    candidate,
                    bookId: title is String ? title : null,
                    type: type,
                    source: source,
                  ),
                )
                .singleOrNull;
      return book == null ? null : FacetHelper.resolveCategoryPath(book);
    },
  );
}

bool _hasStableId(Book book) =>
    book.id != null || (book.externalLibraryId ?? '').isNotEmpty;

bool _belongsToLibrary(Category? category, Library? library) {
  if (library == null) return false;
  while (category != null && !identical(category.parent, category)) {
    category = category.parent;
  }
  return identical(category, library);
}

Book? _catalogBookOf(Book book, Library? library) {
  final catalog = _catalogOf(library);
  if (catalog == null) return null;
  final identity = _identityOf(book);
  final candidates = catalog.booksWithUid(PluginBookIdentity.uidOf(book));
  Book? byTitle(String title) => candidates
      .where(
        (candidate) =>
            _identityOf(candidate) ==
            (title: title, type: identity.type, source: identity.source),
      )
      .firstOrNull;

  final exact = byTitle(identity.title);
  if (exact != null) return exact;
  if (_hasStableId(book)) {
    final rename = identity.type == 'text' && book.isOfficialLibraryBook
        ? officialBookTitleRenames[identity.title]
        : null;
    return rename != null && rename.id == book.id
        ? byTitle(rename.title)
        : null;
  }
  // בכותרת בלבד: רק התאמה יחידה, כדי לא לייחס לספר זהות של ספר אחר.
  return catalog.byIdentity[identity]?.singleOrNull;
}

typedef _Identity = ({String title, String type, BookSource source});

_Identity _identityOf(Book book) => (
  title: book.title,
  type: PluginBookIdentity.typeOf(book),
  source: book.source,
);

class _Catalog {
  final Map<String, Book> _byUid = {};
  final Map<String, List<Book>> _sharedUids = {};
  final Map<_Identity, List<Book>> byIdentity = {};

  Iterable<Book> booksWithUid(String uid) => _sharedUids[uid] ?? [?_byUid[uid]];

  _Catalog(Library library) {
    for (final book in library.getIndexableBooks()) {
      final uid = PluginBookIdentity.uidOf(book);
      final first = _byUid.putIfAbsent(uid, () => book);
      // למשל PDF מקומי ששאל את מזהה הספר המקביל בטקסט.
      if (!identical(first, book)) {
        _sharedUids.putIfAbsent(uid, () => [first]).add(book);
      }
      byIdentity.putIfAbsent(_identityOf(book), () => []).add(book);
    }
  }
}

// נבנה פעם אחת לכל טעינה של הספרייה, ורק כשפריט מסנן לפי ספר או קטגוריה.
final Expando<_Catalog> _catalogs = Expando();

_Catalog? _catalogOf(Library? library) =>
    library == null ? null : _catalogs[library] ??= _Catalog(library);
