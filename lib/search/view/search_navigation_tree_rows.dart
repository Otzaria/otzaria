part of 'search_navigation_tree.dart';

class _SearchTreeCatalogue {
  _SearchTreeCatalogue(this.root);

  final Library root;
  final _categories = Map<Category, _CategoryProjection>.identity();

  _CategoryProjection of(Category category) =>
      _categories[category] ??= _CategoryProjection(category);

  late final List<_FilterEntry> _filterEntries = _collectFilterEntries();
  late final _filterEntriesByFacet = _indexFilterEntries();

  Map<String, List<_FilterEntry>> _indexFilterEntries() {
    final index = <String, List<_FilterEntry>>{};
    for (final entry in _filterEntries) {
      (index[entry.facet] ??= []).add(entry);
    }
    return index;
  }

  Iterable<_FilterEntry> filterCandidates(Map<String, int> counts) {
    if (counts.isEmpty) return const [];
    // כשמרבית הקטלוג מועמד, מעבר על הסדר הקיים זול מאיסוף ומיון.
    final limit = _filterEntries.length ~/ 8;
    if (counts.length > limit) return _filterEntries;

    final candidates = <_FilterEntry>[];
    for (final count in counts.entries) {
      if (count.value == 0) continue;
      final books = _filterEntriesByFacet[count.key];
      if (books == null) continue;
      if (candidates.length + books.length > limit) return _filterEntries;
      candidates.addAll(books);
    }
    return candidates..sort((a, b) => a.index.compareTo(b.index));
  }

  List<_FilterEntry> _collectFilterEntries() {
    final entries = <_FilterEntry>[];
    void collect(Category category) {
      final projection = of(category);
      for (final book in projection.orderedBooks) {
        entries.add(_FilterEntry(book, entries.length));
      }
      for (final sub in projection.orderedSubCategories) {
        collect(sub);
      }
    }

    collect(root);
    return entries;
  }
}

/// מידע שתלוי בקטלוג בלבד; נבנה רק כשענף נבדק או נפתח.
class _CategoryProjection {
  _CategoryProjection(this.category);

  final Category category;
  late final String path = category.path;
  late final String facet = FacetHelper.categoryFacet(category);

  late final List<Category> orderedSubCategories =
      category.subCategories.toList()
        ..sort(SearchCatalogueOrderHelper.subCategoryOrder(category));

  late final List<Book> orderedBooks = _orderedUniqueBooks();

  /// סדר התצוגה בעץ: ספרים מובילים, תתי-תיקיות, שאר הספרים (#6232).
  late final ShelfOrder shelf = shelfOrder(orderedSubCategories, orderedBooks);
  final _facetsByBook = Map<Book, String>.identity();

  String bookFacet(Book book) =>
      _facetsByBook[book] ??= FacetHelper.buildBookFacet(facet, book);

  List<Book> _orderedUniqueBooks() {
    final unique = <String, Book>{};
    for (final book in category.books) {
      unique[_dedupKey(book)] ??= book;
    }
    return unique.values.toList()..sort(compareBooksByCatalog);
  }

  String _dedupKey(Book book) {
    final externalKey = book.externalLibraryId;
    if (externalKey != null && externalKey.isNotEmpty) {
      return 'ext:$externalKey';
    }
    final idKey = book.id;
    if (idKey != null) return 'id:$idKey';
    final categoryKey = book.categoryId?.toString() ?? book.categoryPath ?? '';
    return '${book.title.trim()}|$categoryKey';
  }
}

/// ספר ברשימת הסינון; הכותרת המנורמלת וה-facet מחושבים בפעם הראשונה שנדרשים.
class _FilterEntry {
  final Book book;
  final int index;

  _FilterEntry(this.book, this.index);

  late final String haystack = normalizeBookTitle(book.title).toLowerCase();

  late final String facet = FacetHelper.buildBookFacet(
    FacetHelper.resolveCategoryPath(book),
    book,
  );
}

/// ספר שעבר את סינון שדה האיתור, יחד עם ה-facet והספירה שכבר חושבו עבורו.
class _FilteredBook {
  final Book book;
  final String facet;
  final int count;

  const _FilteredBook(this.book, this.facet, this.count);
}

/// קטגוריית-על סינתטית בעץ (דלי של ספק תוצאות חיצוני) והספרים שתחתיה.
/// ה-facets נבנים בצד הקורא — העץ עצמו רק מציג ומדווח עליהם.
class SearchTreeExtraCategory {
  final String title;
  final String facet;
  final int count;
  final List<SearchTreeExtraBook> books;

  const SearchTreeExtraCategory({
    required this.title,
    required this.facet,
    required this.count,
    this.books = const [],
  });
}

/// ספר של ספק חיצוני תחת קטגוריה סינתטית.
class SearchTreeExtraBook {
  final String title;
  final String facet;
  final int hits;

  const SearchTreeExtraBook({
    required this.title,
    required this.facet,
    required this.hits,
  });
}

enum _FlatRowKind { rootHeader, category, book, extraCategory, extraBook }

/// שורה משוטחת אחת ברשימת הניווט (לבנייה עצלה ב-[SuperSliverList]).
/// [isGroupStart]/[isGroupEnd] מסמנים גבולות קבוצה עליונה — לעיצוב הכרטיס
/// המקובץ (פינות מעוגלות בקצוות ומפריד בין שורות), כמו בספרייה.
class _FlatRow {
  final _FlatRowKind kind;
  final Category? category;
  final Book? book;
  final String? facet;
  final String? extraTitle;
  final int level;
  final int count;
  final bool isExpanded;
  final bool hasChildren;
  bool isGroupStart = false;
  bool isGroupEnd = false;

  _FlatRow._({
    required this.kind,
    this.category,
    this.book,
    this.facet,
    this.extraTitle,
    this.level = 0,
    this.count = 0,
    this.isExpanded = false,
    this.hasChildren = false,
  });

  _FlatRow.rootHeader(int count)
    : this._(kind: _FlatRowKind.rootHeader, count: count);

  _FlatRow.category(
    Category category,
    int level,
    int count,
    bool isExpanded,
    bool hasChildren,
  ) : this._(
        kind: _FlatRowKind.category,
        category: category,
        level: level,
        count: count,
        isExpanded: isExpanded,
        hasChildren: hasChildren,
      );

  _FlatRow.book(Book book, String facet, int count, int level)
    : this._(
        kind: _FlatRowKind.book,
        book: book,
        facet: facet,
        count: count,
        level: level,
      );

  _FlatRow.extraCategory(
    String title,
    String facet,
    int count,
    bool isExpanded,
    bool hasChildren,
  ) : this._(
        kind: _FlatRowKind.extraCategory,
        extraTitle: title,
        facet: facet,
        level: 1,
        count: count,
        isExpanded: isExpanded,
        hasChildren: hasChildren,
      );

  _FlatRow.extraBook(String title, String facet, int hits)
    : this._(
        kind: _FlatRowKind.extraBook,
        extraTitle: title,
        facet: facet,
        level: 2,
        count: hits,
      );
}

class _FacetPathIndex {
  _FacetPathIndex(Iterable<String> paths)
    : paths = paths.toList(growable: false);

  final List<String> paths;
  late final Set<String> _exactPaths = paths.toSet();
  late final Set<String> _ancestors = _collectAncestors();

  bool contains(String path) => _exactPaths.contains(path);

  bool hasDescendant(String path) => _ancestors.contains(path);

  Set<String> _collectAncestors() {
    final ancestors = <String>{};
    for (final path in _exactPaths) {
      for (
        var slash = path.indexOf('/');
        slash >= 0;
        slash = path.indexOf('/', slash + 1)
      ) {
        ancestors.add(path.substring(0, slash));
      }
    }
    return ancestors;
  }
}
