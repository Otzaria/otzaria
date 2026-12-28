import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/library/models/catalog_order.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/shelf_order.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/utils/find_match_utils.dart';
import 'package:otzaria/search/utils/search_catalogue_order_helper.dart';

/// עץ הבחירה של היקף החיפוש (קטגוריות → תת-קטגוריות → ספרים) ואלגוריתמי
/// הבחירה שמעליו, לתפריט הסינון המאוחד. לוגיקה טהורה ללא ווידג'טים.
/// כל הפעולות מקבלות ומחזירות סט של facets
/// קטגוריאליים בלבד (בלי facets ממדיים — אלה מטופלים בנפרד).
class ScopeTree {
  final List<ScopeNode> rootNodes;
  final Map<String, ScopeNode> nodesByFacet;

  /// ספרים שהספרייה הגדירה כלא מוצגים ונשארו בחיפוש: אינם בעץ, אבל בחירת
  /// מדף כוללת אותם, ולכן גם פירוק שלו ("הכול חוץ מספר אחד").
  final List<BookScopeNode> _unlisted;

  ScopeTree._(this.rootNodes, this.nodesByFacet, this._unlisted);

  static List<BookScopeNode> _unlistedOf(Library library) => [
    for (final book in library.offTreeBooks)
      if (!book.listing.isListed && book.listing.isSearchable) _bookNode(book),
  ];

  /// [_unlisted] לפי המדף הקרוב שמוצג בעץ מעליהם; ריק = השורש.
  late final Map<String, List<String>> _unlistedByShelf = () {
    final byShelf = <String, List<String>>{};
    for (final BookScopeNode(:facet) in _unlisted) {
      (byShelf[_nearestShelf(facet)] ??= []).add(facet);
    }
    return byShelf;
  }();

  late final Map<String, BookScopeNode> _unlistedByFacet = {
    for (final node in _unlisted) node.facet: node,
  };

  String _nearestShelf(String facet) {
    final shelf = facet.substring(0, facet.lastIndexOf('/'));
    final shown = shelf.isEmpty || nodesByFacet.containsKey(shelf);
    return shown ? shelf : _nearestShelf(shelf);
  }

  List<String> _unlistedUnder(String shelf) =>
      _unlistedByShelf[shelf == '/' ? '' : shelf] ?? const [];

  // מפתח חלש מונע מהמטמון להאריך את חיי הספרייה והעץ לאחר רענון.
  static final Expando<ScopeTree> _cache = Expando<ScopeTree>('scopeTree');
  static final Expando<Future<ScopeTree>> _pendingBuilds =
      Expando<Future<ScopeTree>>('pendingScopeTree');

  /// העץ שכבר נבנה לספרייה הזו, או null. אינו בונה — מי שרק צריך שם להצגה
  /// לא ישלם בסריקת הספרייה.
  static ScopeTree? cachedFor(Library library) => _cache[library];

  static final _opaqueBookKey = RegExp(r'^(id|uid|db|ext):');

  /// שם להצגה של [facet] בלי לבנות את העץ: כותרת הצומת מ-[tree] אם נבנה,
  /// אחרת המקטע האחרון של הנתיב. מפתח ספר אטום ('id:5') אינו שם — null.
  static String? facetDisplayName(
    String facet, {
    ScopeTree? tree,
    bool allowLegacyFallback = true,
  }) {
    final isDimension = FacetHelper.isDimensionFacet(facet);
    // ספר לא מוצג שנותר לבדו בבחירה אינו בעץ, אבל שמו מוצג.
    final node = isDimension
        ? null
        : tree?.nodesByFacet[facet] ?? tree?._unlistedByFacet[facet];
    if (node != null) return node.title;

    // מפתח ספר ישן ושם קטגוריה יכולים להכיל '|'.
    final pipe = allowLegacyFallback && !isDimension ? facet.indexOf('|') : -1;
    final head = pipe < 0 ? facet : facet.substring(0, pipe);
    final segment = head
        .split('/')
        .lastWhere((segment) => segment.isNotEmpty, orElse: () => '');
    if (segment.isEmpty) return null;
    if (isDimension) return segment;
    if (_opaqueBookKey.hasMatch(segment)) return null;
    return Category.displayNameForPathSegment(segment);
  }

  /// כותרת הספר של [facet] בלי לבנות את העץ: נסרקים רק המדף שבנתיב והספרים
  /// שמחוץ לעץ. null כשהספר אינו שם.
  static String? bookTitleInLibrary(Library library, String facet) {
    final cut = facet.lastIndexOf('/');
    if (cut < 0) return null;
    final shelf = facet.substring(0, cut);
    final key = facet.substring(cut + 1);

    String? titleIn(List<Book> books) {
      for (final book in books) {
        if (BookIdentity.keyOf(book) == key && _bookNode(book).facet == facet) {
          return book.title;
        }
      }
      return null;
    }

    String? titleUnder(Category category) {
      final path = FacetHelper.categoryFacet(category);
      if (path != shelf && !shelf.startsWith('$path/')) return null;
      final title = path == shelf ? titleIn(category.books) : null;
      return title ??
          category.subCategories.map(titleUnder).nonNulls.firstOrNull;
    }

    return library.subCategories.map(titleUnder).nonNulls.firstOrNull ??
        titleIn(library.offTreeBooks);
  }

  factory ScopeTree.fromLibrary(Library library) {
    return _cache[library] ??= ScopeTree._build(library);
  }

  /// בונה את העץ במנות קטנות כדי לא לחסום את לולאת האירועים.
  static Future<ScopeTree> fromLibraryAsync(
    Library library, {
    int batchSize = 200,
  }) {
    final cached = _cache[library];
    if (cached != null) return Future<ScopeTree>.value(cached);

    final pending = _pendingBuilds[library];
    if (pending != null) return pending;

    final future = _buildAndCacheAsync(library, batchSize);
    _pendingBuilds[library] = future;
    return future;
  }

  static Future<ScopeTree> _buildAndCacheAsync(
    Library library,
    int batchSize,
  ) async {
    try {
      final tree = await _buildAsync(library, batchSize);
      return _cache[library] ??= tree;
    } finally {
      _pendingBuilds[library] = null;
    }
  }

  static ScopeTree _build(Library library) {
    final nodesByFacet = <String, ScopeNode>{};

    ScopeNode buildCategoryNode(Category category) {
      final shelf = _sortedContents(category);
      return _categoryNode(category, nodesByFacet, [
        for (final book in shelf.leadingBooks) _bookNode(book),
        for (final subCategory in shelf.subCategories)
          buildCategoryNode(subCategory),
        for (final book in shelf.trailingBooks) _bookNode(book),
      ]);
    }

    final rootNodes = [
      for (final category in _sortedTop(library)) buildCategoryNode(category),
    ];
    return ScopeTree._(rootNodes, nodesByFacet, _unlistedOf(library));
  }

  static Future<ScopeTree> _buildAsync(Library library, int batchSize) async {
    assert(batchSize > 0);
    final nodesByFacet = <String, ScopeNode>{};
    var processedNodes = 0;
    bool batchDone() => ++processedNodes % batchSize == 0;

    Future<ScopeNode> buildCategoryNode(Category category) async {
      final shelf = _sortedContents(category);
      final children = <ScopeNode>[];
      for (var index = 0; index < shelf.length; index++) {
        final entry = shelf.entryAt(index);
        if (entry is Category) {
          children.add(await buildCategoryNode(entry));
        } else {
          children.add(_bookNode(entry as Book));
          if (batchDone()) await Future<void>.delayed(Duration.zero);
        }
      }
      final node = _categoryNode(category, nodesByFacet, children);
      if (batchDone()) await Future<void>.delayed(Duration.zero);
      return node;
    }

    final rootNodes = <ScopeNode>[];
    for (final category in _sortedTop(library)) {
      rootNodes.add(await buildCategoryNode(category));
    }
    return ScopeTree._(rootNodes, nodesByFacet, _unlistedOf(library));
  }

  // התיקיות העליונות בסדר מסך הספרייה (topCategoryOrder), בדיוק כמו
  // library_browser; הרמות הפנימיות ממויינות לפי normalizeOrder.
  static List<Category> _sortedTop(Library library) =>
      library.subCategories.toList()
        ..sort(SearchCatalogueOrderHelper.subCategoryOrder(library));

  static int _byOrder(int a, int b) =>
      SearchCatalogueOrderHelper.normalizeOrder(
        a,
      ).compareTo(SearchCatalogueOrderHelper.normalizeOrder(b));

  /// תת-הקטגוריות והספרים של [category], כל אחד בסדר הקטלוג, בסדר המדף.
  static ShelfOrder _sortedContents(Category category) => shelfOrder(
    category.subCategories.toList()..sort((a, b) {
      final byOrder = _byOrder(a.order, b.order);
      return byOrder != 0 ? byOrder : a.title.compareTo(b.title);
    }),
    category.books.toList()..sort((a, b) {
      final byOrder = _byOrder(a.order, b.order);
      return byOrder != 0 ? byOrder : compareBooksByCatalogTieBreak(a, b);
    }),
  );

  static BookScopeNode _bookNode(Book book) => BookScopeNode(
    book: book,
    categoryPath: FacetHelper.resolveCategoryPath(book) ?? '',
  );

  /// צומת הקטגוריה, רשום ב-[nodesByFacet] יחד עם ילדיו.
  static ScopeNode _categoryNode(
    Category category,
    Map<String, ScopeNode> nodesByFacet,
    List<ScopeNode> children,
  ) {
    final node = CategoryScopeNode(category: category, children: children);
    nodesByFacet[node.facet] = node;
    for (final child in children) {
      nodesByFacet[child.facet] = child;
    }
    return node;
  }

  static final Expando<ScopeTree> _officialOnlyCache = Expando<ScopeTree>(
    'officialOnlyScopeTree',
  );
  static final Expando<ScopeTree> _withoutUserBooksCache = Expando<ScopeTree>(
    'withoutUserBooksScopeTree',
  );

  /// העץ בלי ספרים אישיים ומצורפים, ובלי קטגוריות שנותרו ריקות.
  ScopeTree officialOnly() =>
      _officialOnlyCache[this] ??= _pruned((book) => book.source.isOfficial);

  /// העץ בלי ספרים אישיים, ובלי קטגוריות שנותרו ריקות.
  ScopeTree withoutUserBooks() =>
      _withoutUserBooksCache[this] ??= _pruned((book) => !book.source.isUser);

  static final Expando<(Set<String>, ScopeTree)> _coveredOnlyCache = Expando(
    'coveredOnlyScopeTree',
  );

  /// העץ רק עם הספרים שה-filePath שלהם באינדקס ב-[filePaths].
  ScopeTree coveredOnly(Set<String> filePaths) {
    final cached = _coveredOnlyCache[this];
    if (cached != null && identical(cached.$1, filePaths)) return cached.$2;
    final tree = _pruned(
      (book) => filePaths.contains(BookIdentity.indexedFilePath(book)),
    );
    _coveredOnlyCache[this] = (filePaths, tree);
    return tree;
  }

  ScopeTree _pruned(bool Function(Book book) keep) {
    final nodesByFacet = <String, ScopeNode>{};
    ScopeNode? prune(ScopeNode node) {
      if (node is BookScopeNode) {
        return keep(node.book) ? node : null;
      }
      final children = [for (final child in node.children) ?prune(child)];
      if (children.isEmpty) return null;
      final pruned = CategoryScopeNode._pruned(node, children);
      nodesByFacet[pruned.facet] = pruned;
      for (final child in children) {
        nodesByFacet[child.facet] = child;
      }
      return pruned;
    }

    return ScopeTree._(
      [for (final node in rootNodes) ?prune(node)],
      nodesByFacet,
      [
        for (final node in _unlisted)
          if (keep(node.book)) node,
      ],
    );
  }

  // --- שאילתות מצב ---

  bool isAllSelected(Set<String> selection) => selection.contains('/');

  /// נתיבי קטגוריות עם צאצא נבחר, לשימוש חוזר באותה בחירה.
  static Set<String> ancestorsOfSelectedFacets(Set<String> selection) {
    final ancestors = <String>{};
    for (final facet in selection) {
      var separator = facet.lastIndexOf('/');
      while (separator >= 0) {
        if (!ancestors.add(facet.substring(0, separator)) || separator == 0) {
          break;
        }
        separator = facet.lastIndexOf('/', separator - 1);
      }
    }
    return ancestors;
  }

  /// מחזיר true/false/null (tristate) למצב הסימון של קטגוריה לפי נתיבה.
  /// בסדרת בדיקות אפשר לספק [selectedAncestors] שחושב פעם אחת מהבחירה.
  bool? categoryCheckState(
    String categoryPath,
    Set<String> selection, {
    Set<String>? selectedAncestors,
  }) {
    if (isFacetCovered(categoryPath, selection)) return true;
    final hasSelectedDescendant =
        selectedAncestors?.contains(categoryPath) ??
        selection.any((facet) => facet.startsWith('$categoryPath/'));
    return hasSelectedDescendant ? null : false;
  }

  /// האם [facet] מכוסה ע"י הבחירה (נבחר ישירות, או אב שלו נבחר, או הכל).
  bool isFacetCovered(String facet, Set<String> selection) =>
      selection.contains(facet) || _findCoveringFacet(facet, selection) != null;

  // --- בחירה ---

  Set<String> selectFacet(String facet, Set<String> selection) {
    selection.remove('/');

    for (final selected in selection.toList()) {
      if (facet == selected || facet.startsWith('$selected/')) {
        selection.remove(selected);
      }
    }

    for (final selected in selection.toList()) {
      if (selected.startsWith('$facet/')) {
        selection.remove(selected);
      }
    }

    selection.add(facet);
    return _consolidateSelection(selection);
  }

  /// כמו [selectFacet] לכל אחד מ-[facets], עם איחוד אחד בסוף: איחוד אחרי
  /// כל פסק עובר על כל העץ, ו"בחר הכל" על אלפי תוצאות נתקע (#6944).
  Set<String> selectFacets(Iterable<String> facets, Set<String> selection) {
    if (selection.contains('/')) return {'/'};
    selection.addAll(facets);
    final covered = [
      for (final facet in selection)
        if (_findCoveringFacet(facet, selection) != null) facet,
    ];
    return _consolidateSelection(selection..removeAll(covered));
  }

  /// מבטל את סימון [facets] ואת צאצאיהם, והשאר נשאר מסומן — גם מה שהיה
  /// מסומן דרך אב משותף (למשל "כל הספרייה"). איחוד אחד בסוף, כמו
  /// [selectFacets] ("נקה הכל" בסינון, #6944).
  Set<String> deselectFacets(Iterable<String> facets, Set<String> selection) {
    final excluded = facets.toSet();
    final excludedAncestors = ancestorsOfSelectedFacets(excluded);
    bool isExcluded(String facet) =>
        excluded.contains(facet) ||
        ancestorsOfSelectedFacets({facet}).any(excluded.contains);
    void keepAllBut(
      String shelf,
      List<ScopeNode> nodes,
      Set<String> result,
    ) {
      for (final node in nodes) {
        if (excluded.contains(node.facet)) continue;
        if (excludedAncestors.contains(node.facet)) {
          keepAllBut(node.facet, node.children, result);
        } else {
          result.add(node.facet);
        }
      }
      result.addAll(_unlistedUnder(shelf));
    }

    final result = <String>{};
    for (final facet in selection) {
      if (facet == '/') {
        keepAllBut(facet, rootNodes, result);
      } else if (isExcluded(facet)) {
        continue;
      } else if (excludedAncestors.contains(facet)) {
        keepAllBut(facet, nodesByFacet[facet]?.children ?? const [], result);
      } else {
        result.add(facet);
      }
    }
    return _consolidateSelection(result);
  }

  Set<String> deselectFacet(String facet, Set<String> selection) {
    if (isAllSelected(selection)) {
      selection
        ..clear()
        ..add('/');
    }
    if (selection.remove(facet)) {
      return _consolidateSelection(selection);
    }

    final coveringFacet = _findCoveringFacet(facet, selection);
    if (coveringFacet == null) {
      return selection;
    }

    final excludedNode = nodesByFacet[facet];
    if (excludedNode == null) {
      selection.remove(coveringFacet);
      return _consolidateSelection(selection);
    }

    if (coveringFacet == '/') {
      _explodeExcludingNode(excludedNode, selection, rootNodes, '/');
      return _consolidateSelection(selection);
    }

    final coveringNode = nodesByFacet[coveringFacet];
    if (coveringNode == null) {
      selection.remove(coveringFacet);
      return _consolidateSelection(selection);
    }

    _explodeExcludingNode(
      excludedNode,
      selection,
      coveringNode.children,
      coveringFacet,
    );
    return _consolidateSelection(selection);
  }

  String? _findCoveringFacet(String facet, Set<String> selection) {
    if (selection.contains('/')) return '/';
    var separator = facet.lastIndexOf('/');
    while (separator >= 0) {
      final ancestor = facet.substring(0, separator);
      if (ancestor != '/' && selection.contains(ancestor)) return ancestor;
      if (separator == 0) break;
      separator = facet.lastIndexOf('/', separator - 1);
    }
    return null;
  }

  void _explodeExcludingNode(
    ScopeNode excludedNode,
    Set<String> selection,
    List<ScopeNode> siblings,
    String coveringFacet,
  ) {
    selection.remove(coveringFacet);

    for (final child in siblings) {
      if (child.facet == excludedNode.facet) {
        continue;
      }
      if (_isAncestorFacet(child.facet, excludedNode.facet)) {
        _explodeExcludingNode(
          excludedNode,
          selection,
          child.children,
          child.facet,
        );
      } else {
        selection.add(child.facet);
      }
    }
    selection.addAll(_unlistedUnder(coveringFacet));
  }

  bool _isAncestorFacet(String ancestor, String facet) {
    return facet == ancestor || facet.startsWith('$ancestor/');
  }

  Set<String> _consolidateSelection(Set<String> selection) {
    if (selection.contains('/')) {
      return {'/'};
    }

    final result = Set<String>.from(selection);
    final allCovered =
        rootNodes.isNotEmpty &&
        rootNodes.every((node) => _consolidateNode(node, result));

    return allCovered && _unlistedUnder('/').every(result.contains)
        ? {'/'}
        : result;
  }

  bool _consolidateNode(ScopeNode node, Set<String> selection) {
    if (isFacetCovered(node.facet, selection)) return true;

    final children = node.children;
    if (children.isEmpty) {
      return false;
    }

    // מאחדים תתי-תיקיות לפני שבודקים ספר מוביל שלא נבחר.
    final afterLeadingBooks = children.indexWhere(
      (child) => child is! BookScopeNode || !child.book.leadsShelf,
    );
    final candidates = afterLeadingBooks > 0
        ? children
              .skip(afterLeadingBooks)
              .followedBy(children.take(afterLeadingBooks))
        : children;
    final allChildrenCovered = candidates.every(
      (child) => _consolidateNode(child, selection),
    );
    // סימון הספרים המוצגים אחד אחד אינו מוסיף לחיפוש ספר שלא סומן.
    final unlisted = _unlistedUnder(node.facet);
    if (!allChildrenCovered || !unlisted.every(selection.contains)) {
      return false;
    }
    selection.removeAll(unlisted);

    for (final child in children) {
      selection.remove(child.facet);
      _removeNodeDescendants(child, selection);
    }
    selection.add(node.facet);
    return true;
  }

  void _removeNodeDescendants(ScopeNode node, Set<String> selection) {
    for (final child in node.children) {
      selection.remove(child.facet);
      _removeNodeDescendants(child, selection);
    }
  }

  // --- חיפוש שטוח בעץ ---

  /// בדיקות בלבד: מספר הסריקות של העץ ב-[search].
  @visibleForTesting
  static int debugSearchScans = 0;

  /// הצמתים בסדר העץ: המיון אינו יציב, ולכן סדר הסריקה קובע את סדר השווים.
  late final List<ScopeNode> _nodesInTreeOrder = () {
    final nodes = <ScopeNode>[];
    void visit(ScopeNode node) {
      nodes.add(node);
      for (final child in node.children) {
        visit(child);
      }
    }

    for (final node in rootNodes) {
      visit(node);
    }
    return nodes;
  }();

  /// ההתאמות של החיפוש האחרון: הקשה שמאריכה את השאילתה בודקת רק אותן — נכון
  /// כל עוד [findNormalizedTextMatches] מתאים לתחילת כל שאילתה שהוא מתאים לה.
  ({String query, int aliasRevision, List<ScopeNode> matches})? _lastSearch;

  List<ScopeSearchResultItem> search(String normalizedQuery) {
    if (normalizedQuery.isEmpty) {
      return const [];
    }

    debugSearchScans++;
    final last = _lastSearch;
    final aliasRevision = AcronymsCache.instance.revision;
    final candidates =
        last != null &&
            last.aliasRevision == aliasRevision &&
            normalizedQuery.startsWith(last.query)
        ? last.matches
        : _nodesInTreeOrder;
    final matchedNodes = <ScopeNode>[];
    final results = <ScopeSearchResultItem>[];

    for (final node in candidates) {
      final normalizedTitle = node.normalizedTitle;
      final normalizedSubtitle = node.normalizedSubtitle;
      final matches = findNormalizedTextMatches(
        normalizedQuery: normalizedQuery,
        normalizedPrimaryText: normalizedTitle,
        normalizedSecondaryText: normalizedSubtitle,
      );
      final alias = !matches && node is BookScopeNode
          ? node
                ._aliasesAt(aliasRevision)
                .where((alias) => alias.contains(normalizedQuery))
                .firstOrNull
          : null;

      if (matches || alias != null) {
        matchedNodes.add(node);
        results.add(
          ScopeSearchResultItem(
            facet: node.facet,
            title: node.title,
            subtitle: node.subtitle,
            isBook: node.isBook,
            // תוצאה לפי כינוי בלבד מופיעה אחרי התאמות כותרת וכותרת משנה.
            score: alias != null
                ? 6
                : findNormalizedTextMatchRank(
                    normalizedQuery: normalizedQuery,
                    normalizedPrimaryText: normalizedTitle,
                    normalizedSecondaryText: normalizedSubtitle,
                  ),
            lengthDelta: alias != null
                ? alias.length - normalizedQuery.length
                : findNormalizedTextMatchLengthDelta(
                    normalizedQuery: normalizedQuery,
                    normalizedPrimaryText: normalizedTitle,
                    normalizedSecondaryText: normalizedSubtitle,
                  ),
          ),
        );
      }
    }
    _lastSearch = (
      query: normalizedQuery,
      aliasRevision: aliasRevision,
      matches: matchedNodes,
    );

    results.sort((a, b) {
      final scoreCompare = a.score.compareTo(b.score);
      if (scoreCompare != 0) return scoreCompare;
      final lengthDeltaCompare = a.lengthDelta.compareTo(b.lengthDelta);
      if (lengthDeltaCompare != 0) return lengthDeltaCompare;
      if (a.isBook != b.isBook) return a.isBook ? 1 : -1;
      return a.title.compareTo(b.title);
    });

    return results;
  }

  /// כל צמתי הספרים בעץ — לשיטוט/סינון לפי מאפייני ספר (למשל ספרי יסוד).
  List<BookScopeNode> allBookNodes() {
    final books = <BookScopeNode>[];
    void visit(ScopeNode node) {
      if (node is BookScopeNode) books.add(node);
      for (final child in node.children) {
        visit(child);
      }
    }

    for (final node in rootNodes) {
      visit(node);
    }
    return books;
  }

  // --- ניווט אקורדיון (ילדים גלויים + קיפול שרשרת יחיד) ---

  /// האם תחת [node] יש ספר מותר (או שהוא עצמו ספר כזה). [onlyBooks] = facets
  /// של ספרים מותרים (למשל ספרי יסוד); null = הכול מותר.
  bool _containsAllowedBook(ScopeNode node, Set<String>? onlyBooks) {
    if (onlyBooks == null) return true;
    if (node.isBook) return onlyBooks.contains(node.facet);
    for (final child in node.children) {
      if (_containsAllowedBook(child, onlyBooks)) return true;
    }
    return false;
  }

  /// הילדים הגלויים של [parent] (או השורש כש-null) בסדר הספרייה, לאחר סינון
  /// לפי [onlyBooks].
  ///
  /// ללא [onlyBooks] מוחזרת רשימת הילדים הפנימית עצמה. העץ ממוטמן ומשותף
  /// לכל צרכניו, ולכן מיון או שינוי של הרשימה המוחזרת יזהם אותם.
  List<ScopeNode> visibleChildren(ScopeNode? parent, {Set<String>? onlyBooks}) {
    final children = parent == null ? rootNodes : parent.children;
    if (onlyBooks == null) return children;
    return [
      for (final child in children)
        if (_containsAllowedBook(child, onlyBooks)) child,
    ];
  }

  /// אם [folder] מתקפל לספר בודד — שרשרת של "ילד יחיד" שמסתיימת בספר אחד.
  BookScopeNode? singleBookOf(ScopeNode folder, {Set<String>? onlyBooks}) {
    var current = folder;
    while (true) {
      final kids = visibleChildren(current, onlyBooks: onlyBooks);
      if (kids.length != 1) return null;
      final only = kids.first;
      if (only is BookScopeNode) return only;
      current = only;
    }
  }

  /// הצמתים להצגה בעת הרחבת [folder] — יורד בשרשרת תת-תיקיה-יחידה כדי
  /// שהתיקיה הראשית תיפתח ישירות לתוכן המשמעותי.
  List<ScopeNode> expandedChildren(ScopeNode folder, {Set<String>? onlyBooks}) {
    var current = folder;
    while (true) {
      final kids = visibleChildren(current, onlyBooks: onlyBooks);
      if (kids.length == 1 && !kids.first.isBook) {
        current = kids.first;
        continue;
      }
      return kids;
    }
  }
}

abstract class ScopeNode {
  final String facet;
  final String title;
  final String subtitle;
  final List<ScopeNode> children;

  ScopeNode({
    required this.facet,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  // העץ ממוטמן לספרייה, ו-search עובר על כל הצמתים בכל הקשה — מנרמלים פעם אחת.
  late final String normalizedTitle = normalizeFindText(title);
  late final String normalizedSubtitle = normalizeFindText(subtitle);

  bool get isBook;
}

class CategoryScopeNode extends ScopeNode {
  CategoryScopeNode({required Category category, required super.children})
    : super(
        facet: FacetHelper.categoryFacet(category),
        title: category.title,
        subtitle: category.displayPath.substring(1),
      );

  CategoryScopeNode._pruned(ScopeNode source, List<ScopeNode> children)
    : super(
        facet: source.facet,
        title: source.title,
        subtitle: source.subtitle,
        children: children,
      );

  @override
  bool get isBook => false;
}

class BookScopeNode extends ScopeNode {
  final Book book;
  int _aliasRevision = -1;
  List<String> _aliases = const [];

  BookScopeNode({required this.book, required String categoryPath})
    : super(
        facet: FacetHelper.buildBookFacet(categoryPath, book),
        title: book.title,
        subtitle: [
          if (categoryPath.isNotEmpty) categoryPath.replaceFirst('/', ''),
          if ((book.author ?? '').trim().isNotEmpty) book.author!.trim(),
        ].join(' • '),
        children: const [],
      );

  List<String> _aliasesAt(int revision) {
    if (_aliasRevision != revision) {
      _aliases =
          book is ExternalLibraryBook ||
              (book.source.isOfficial && !book.isOfficialLibraryBook)
          ? const []
          : AcronymsCache.instance.aliasesFor(book.source, book.id, title);
      _aliasRevision = revision;
    }
    return _aliases;
  }

  @override
  bool get isBook => true;
}

class ScopeSearchResultItem {
  final String facet;
  final String title;
  final String subtitle;
  final bool isBook;
  final int score;
  final int lengthDelta;

  const ScopeSearchResultItem({
    required this.facet,
    required this.title,
    required this.subtitle,
    required this.isBook,
    required this.score,
    required this.lengthDelta,
  });
}
