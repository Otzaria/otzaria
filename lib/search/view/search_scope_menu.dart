import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/indexing/utils/book_facet_metadata_cache.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/search_scope_preferences.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/utils/find_match_utils.dart';
import 'package:otzaria/search/utils/foundational_book_classifier.dart';
import 'package:otzaria/search/utils/scope_tree.dart';
import 'package:otzaria/search/view/search_panel_rows.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/dialogs/input_dialog.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;

/// האם [selection] אינה מצמצמת דבר: כל הספרים, בלי תקופה, מחבר או ספרי יסוד.
bool isWholeLibrarySelection(Set<String> selection) =>
    selection.every((facet) => facet == '/');

/// ההיקף שנבחר בשורה אחת: עד שני שמות של ספרים וקטגוריות (מעבר לזה מספרם),
/// ואחריהם ספרי יסוד, תקופות ומחברים.
String searchScopeSummary(
  BuildContext context,
  Set<String> selection, {
  Library? library,
}) {
  final tree = library == null ? null : ScopeTree.cachedFor(library);
  final categories = [
    for (final facet in FacetHelper.categoryFacetsOf(selection))
      if (facet != '/') facet,
  ];
  String? nameOf(String facet) {
    final name = ScopeTree.facetDisplayName(facet, tree: tree);
    if (name != null || library == null) return name;
    return ScopeTree.bookTitleInLibrary(library, facet);
  }

  final names = [
    if (categories.length <= 2)
      for (final facet in categories) ?nameOf(facet),
  ];
  final parts = [
    if (names.length == categories.length)
      ...names
    else if (categories.length == 1)
      context.settingsText('ספר אחד')
    else
      context.settingsText(
        '{count} פריטים',
        args: {'count': categories.length},
      ),
    for (final facet in FacetHelper.dimensionFacetsOf(selection))
      facet == FacetHelper.baseDimensionFacet
          ? context.settingsText('ספרי יסוד')
          : ScopeTree.facetDisplayName(facet) ?? facet,
  ];
  return parts.isEmpty ? context.settingsText('כל הספרים') : parts.join(', ');
}

/// התקופות המוצגות לסינון. 'שאר מפרשים' לעולם לא מוטבעת, ו'תורה שבכתב'
/// אינה תקופת פרשנות רלוונטית לסינון.
final List<String> _eraNames = [
  for (final era in CommentaryEra.values)
    if (era != CommentaryEra.other && era != CommentaryEra.torahShebichtav)
      era.hebrewName,
];

/// "איפה לחפש": תוכן הרשימה הנפתחת לבחירת ספרים, קטגוריות, תקופות ומחברים.
/// כל שינוי מדווח מיד ב-[onChanged].
class SearchScopeMenu extends StatefulWidget {
  const SearchScopeMenu({
    super.key,
    required this.selected,
    required this.onChanged,
    required this.onClose,
    this.officialBooksOnly = false,
    this.coveredFilePaths,
    this.excludeUserBooks = false,
  });

  /// ה-facets שנבחרו, קטגוריות וממדים יחד. `/` = כל הספרים.
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;
  final VoidCallback onClose;

  /// בחיפוש החכם: רק ספרים עם וקטורים ([coveredFilePaths]), ועד שהם ידועים
  /// רק ספרים מהספרייה הרשמית.
  final bool officialBooksOnly;
  final Set<String>? coveredFilePaths;

  /// מסתיר ספרים אישיים כשאינם באינדקס ("בלי ספרים אישיים").
  final bool excludeUserBooks;

  @override
  State<SearchScopeMenu> createState() => _SearchScopeMenuState();
}

enum _View { root, categories, base }

/// שורה ברשימה. בלי [onToggle] היא פעולה ([onTap]) ואין לה תיבה.
class _ScopeRow {
  const _ScopeRow({
    required this.label,
    required this.icon,
    this.subtitle = '',
    this.check = false,
    this.onToggle,
    this.onTap,
    this.onOpen,
    this.onOnly,
    this.onUpdate,
    this.onDelete,
  });

  final String label;
  final String subtitle;
  final IconData icon;

  /// null = חלק מהתוכן מסומן.
  final bool? check;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onTap;

  /// נכנס לתוך השורה.
  final VoidCallback? onOpen;

  /// בוחר את השורה הזו בלבד.
  final VoidCallback? onOnly;
  final VoidCallback? onUpdate;
  final VoidCallback? onDelete;

  bool get isEnabled => onTap != null || onToggle != null;

  void activate() {
    if (onTap case final onTap?) {
      onTap();
    } else {
      onToggle?.call(!(check ?? false));
    }
  }
}

/// קבוצת שורות בכרטיס אחד.
class _ScopeGroup {
  const _ScopeGroup(this.rows, {this.title});

  final String? title;
  final List<_ScopeRow> rows;
}

class _SearchScopeMenuState extends State<SearchScopeMenu> {
  static const int _minSearchQueryLength = 2;
  static const int _authorSuggestionsLimit = 15;

  final _searchController = TextEditingController();
  final _fieldFocus = FocusNode();
  final _menuFocus = FocusScopeNode(debugLabel: 'SearchScopeMenu');
  final _scrollController = ScrollController();

  late Set<String> _selection = _normalized(widget.selected);
  Set<String>? _ancestorsCache;

  /// "כל הספרים" סומן במפורש, ולכן התיבות מסומנות וביטול של אחת מוציא אותה.
  /// בלי זה "הכול" הוא ברירת המחדל, והסימון הראשון בוחר רק את מה שסומן.
  bool _explicitAll = false;

  _View _view = _View.root;
  final List<ScopeNode> _stack = [];

  /// השורה שהמקלדת עומדת עליה, או ‎-1.
  int _highlight = -1;
  BuildContext? _highlightContext;

  // ריחוף משנה רק את כפתור "רק" בשורה, בלי לבנות מחדש את כל הרשימה.
  final _hoveredRow = ValueNotifier<int>(-1);

  /// מגע (או עט) בלי ריחוף: "רק" מוצג בכל השורות. לפי המצביע האחרון; לפני
  /// הראשון — מכשיר נייד, או שאין עכבר מחובר.
  final _touchInput = ValueNotifier<bool>(
    defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        !RendererBinding.instance.mouseTracker.mouseIsConnected,
  );

  List<SavedSearchScope> _savedScopes = const [];

  Library? _library;
  ScopeTree? _tree;
  Future<ScopeTree>? _treeFuture;

  Set<int> _baseBookIds = const {};
  Set<int> _baseUserBookIds = const {};
  List<BookScopeNode>? _baseBooks;
  Set<String> _baseFacets = const {};
  Future<void>? _baseBooksFuture;
  int _baseBooksGeneration = 0;

  // חיצים, סימון ותוצאות המחברים בונים את הרשימה מחדש עם אותה שאילתה.
  ({
    ScopeTree tree,
    String query,
    int aliasRevision,
    List<ScopeSearchResultItem> results,
  })?
  _treeSearch;
  List<String> _authorResults = const [];
  int _authorRequestId = 0;

  @override
  void initState() {
    super.initState();
    _savedScopes = SearchScopePreferences.loadSavedScopes();
    _searchController.addListener(_onQueryChanged);
    unawaited(_loadBaseBookIds());
    unawaited(_refreshAliases());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // במכשיר נייד המקלדת הייתה מכסה את הרשימה.
      (DeviceChrome.isMobile ? _menuFocus : _fieldFocus).requestFocus();
    });
  }

  @override
  void didUpdateWidget(SearchScopeMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = _normalized(widget.selected);
    if (incoming.length != _selection.length ||
        !incoming.containsAll(_selection)) {
      _replaceSelection(incoming);
      _explicitAll = false;
    }
    if (oldWidget.officialBooksOnly != widget.officialBooksOnly ||
        !identical(oldWidget.coveredFilePaths, widget.coveredFilePaths) ||
        oldWidget.excludeUserBooks != widget.excludeUserBooks) {
      final library = _library;
      final fullTree = library == null ? null : ScopeTree.cachedFor(library);
      _setTree(fullTree == null ? null : _visibleTree(fullTree));
      _resetBaseBooks();
      _requireData();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _fieldFocus.dispose();
    _menuFocus.dispose();
    _scrollController.dispose();
    _hoveredRow.dispose();
    _touchInput.dispose();
    super.dispose();
  }

  // ── הנתונים: העץ, ספרי היסוד והמחברים ────────────────────────────────

  ScopeTree _visibleTree(ScopeTree tree) => widget.officialBooksOnly
      ? switch (widget.coveredFilePaths) {
          final covered? => tree.coveredOnly(covered),
          null => tree.officialOnly(),
        }
      : widget.excludeUserBooks
      ? tree.withoutUserBooks()
      : tree;

  void _onLibrary(Library? library) {
    if (identical(library, _library)) return;
    _library = library;
    _setTree(null);
    _treeFuture = null;
    _resetBaseBooks();
    _baseBooksFuture = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _requireData();
    });
  }

  /// מחליף את העץ, והתיקייה הפתוחה נשארת כל עוד היא קיימת בו.
  void _setTree(ScopeTree? tree) {
    _tree = tree;
    if (tree == null) return;
    for (var i = 0; i < _stack.length; i++) {
      final node = tree.nodesByFacet[_stack[i].facet];
      if (node == null) {
        _stack.removeRange(i, _stack.length);
        break;
      }
      _stack[i] = node;
    }
  }

  void _resetBaseBooks() {
    _baseBooksGeneration++;
    _baseBooks = null;
    _baseFacets = const {};
  }

  /// טוען את מה שהתצוגה הנוכחית צריכה. בשורש אין צורך בעץ, ולכן הוא לא נבנה.
  void _requireData() {
    if (_hasActiveSearch || _view == _View.categories) {
      unawaited(_ensureTree());
    } else if (_view == _View.base) {
      unawaited(_ensureBaseBooks());
    }
  }

  Future<ScopeTree?> _ensureTree() async {
    final library = _library;
    if (library == null) return null;
    if (_tree case final tree?) return tree;
    final future = _treeFuture ??= ScopeTree.fromLibraryAsync(library);
    try {
      final fullTree = await future;
      if (!mounted || !identical(library, _library)) return null;
      if (_tree case final tree?) return tree;
      final tree = _visibleTree(fullTree);
      setState(() => _setTree(tree));
      return tree;
    } finally {
      if (identical(_treeFuture, future)) _treeFuture = null;
    }
  }

  Future<void> _ensureBaseBooks() async {
    final library = _library;
    if (_baseBooks != null || _baseBooksFuture != null || library == null) {
      return;
    }
    final generation = _baseBooksGeneration;
    final future = _classifyBaseBooks(library);
    _baseBooksFuture = future;
    try {
      await future;
    } finally {
      if (identical(_baseBooksFuture, future)) _baseBooksFuture = null;
    }
    if (mounted &&
        identical(library, _library) &&
        generation != _baseBooksGeneration) {
      await _ensureBaseBooks();
    }
  }

  Future<void> _classifyBaseBooks(Library library) async {
    final generation = _baseBooksGeneration;
    final tree = await _ensureTree();
    if (tree == null) return;
    final result = <BookScopeNode>[];
    final books = tree.allBookNodes();
    for (var i = 0; i < books.length; i++) {
      if (_isBaseBook(books[i].book)) result.add(books[i]);
      if ((i + 1) % 200 == 0) await Future<void>.delayed(Duration.zero);
    }
    if (!mounted ||
        !identical(library, _library) ||
        generation != _baseBooksGeneration) {
      return;
    }
    setState(() {
      _baseBooks = result;
      _baseFacets = {for (final node in result) node.facet};
    });
  }

  Future<void> _loadBaseBookIds() async {
    // מהמטמון שנקרא ב-isolate: סריקת טבלת book על חיבור ה-UI חוסמת בדיסק איטי.
    final cache = BookFacetMetadataCache.instance;
    await cache.warmUp();
    if (!mounted) return;
    setState(() {
      _baseBookIds = cache.baseBookIds;
      _baseUserBookIds = cache.baseUserBookIds;
      _resetBaseBooks();
    });
    _requireData();
  }

  bool _isBaseBook(Book book) {
    if (FoundationalBookClassifier.classify(
          FacetHelper.resolveCategoryPath(book),
          book.title,
        ) !=
        null) {
      return true;
    }
    final id = book.id;
    if (id == null) return false;
    return switch (book.source) {
      OfficialBookSource() => _baseBookIds.contains(id),
      UserBookSource() => _baseUserBookIds.contains(id),
      AttachedBookSource() => false,
    };
  }

  Future<void> _refreshAliases() async {
    if (!Settings.isInitialized) return;
    final cache = AcronymsCache.instance;
    final revision = cache.revision;
    await Future.wait([cache.warmUp(), cache.warmUpAttached()]);
    if (mounted && revision != cache.revision) setState(() {});
  }

  String get _query => normalizeFindQuery(_searchController.text);
  bool get _hasActiveSearch => _query.length >= _minSearchQueryLength;

  void _onQueryChanged() {
    setState(() => _highlight = _hasActiveSearch ? 0 : -1);
    if (_hasActiveSearch) unawaited(_ensureTree());
    unawaited(_fetchAuthors());
  }

  Future<void> _fetchAuthors() async {
    final requestId = ++_authorRequestId;
    if (!_hasActiveSearch) {
      if (_authorResults.isNotEmpty) setState(() => _authorResults = const []);
      return;
    }
    final repo = SqliteDataProvider.instance.repository;
    if (repo == null) return;
    List<String> names;
    try {
      names = await repo.searchAuthorNames(
        _searchController.text.trim(),
        limit: _authorSuggestionsLimit,
      );
    } catch (_) {
      names = const [];
    }
    if (!mounted || requestId != _authorRequestId) return;
    setState(() => _authorResults = names);
  }

  // ── הבחירה ────────────────────────────────────────────────────────────

  /// בלי קטגוריה פירושו כל הספרים, ולכן `/` נרשם תמיד במפורש.
  static Set<String> _normalized(Set<String> selection) {
    final categories = FacetHelper.categoryFacetsOf(selection);
    return {
      if (categories.isEmpty || categories.contains('/'))
        '/'
      else
        ...categories,
      ...FacetHelper.dimensionFacetsOf(selection),
    };
  }

  bool get _isEverything => isWholeLibrarySelection(_selection);

  /// הקטגוריות והספרים שהתיבות שלהם מסומנות; עותק, כי [ScopeTree] משנה אותו.
  Set<String> get _checked => {
    for (final facet in FacetHelper.categoryFacetsOf(_selection))
      if (facet != '/' || _explicitAll) facet,
  };

  Set<String> get _ancestors =>
      _ancestorsCache ??= ScopeTree.ancestorsOfSelectedFacets(_checked);

  void _replaceSelection(Set<String> next) {
    _selection = next;
    _ancestorsCache = null;
  }

  void _apply(Set<String> next, {bool explicitAll = false}) {
    setState(() {
      _explicitAll = explicitAll;
      _replaceSelection(_normalized(next));
    });
    widget.onChanged(Set.of(_selection));
  }

  void _setCategories(Set<String> categories) => _apply({
    ...categories,
    ...FacetHelper.dimensionFacetsOf(_selection),
  }, explicitAll: categories.contains('/'));

  void _toggleFacet(String facet, bool select) {
    final tree = _tree;
    if (tree == null) return;
    _setCategories(
      select
          ? tree.selectFacet(facet, _checked)
          : tree.deselectFacet(facet, _checked),
    );
  }

  void _toggleDimension(String facet, bool select) => _apply(
    select ? {..._selection, facet} : ({..._selection}..remove(facet)),
    explicitAll: _explicitAll,
  );

  void _clear() => _apply(const {'/'});

  bool _isCurrentScope(SavedSearchScope scope) {
    final saved = _normalized(scope.facets);
    return saved.length == _selection.length && saved.containsAll(_selection);
  }

  // ── היקפים שמורים ─────────────────────────────────────────────────────

  Future<void> _saveCurrentScope() async {
    final facets = Set<String>.of(_selection);
    final name = await showInputDialog(
      context: context,
      title: context.settingsText('שמירת היקף החיפוש'),
      subtitle: context.settingsText(
        'הבחירה הנוכחית תישמר ותוכל לחזור אליה בלחיצה אחת',
      ),
      labelText: context.settingsText('שם ההיקף'),
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('שמור'),
    );
    if (name == null || name.isEmpty) return;
    final next = await SearchScopePreferences.addSavedScope(name, facets);
    if (mounted) setState(() => _savedScopes = next);
  }

  Future<void> _updateSavedScope(String name) async {
    final next = await SearchScopePreferences.addSavedScope(
      name,
      Set<String>.of(_selection),
    );
    if (mounted) setState(() => _savedScopes = next);
  }

  Future<void> _deleteSavedScope(String name) async {
    final before = SearchScopePreferences.loadSavedScopes();
    final index = before.indexWhere((scope) => scope.name == name);
    if (index < 0) return;
    final deleted = before[index];
    final next = await SearchScopePreferences.removeSavedScope(name);
    if (!mounted) return;
    setState(() => _savedScopes = next);
    UiSnack.showWithAction(
      message: LibraryMessages.savedScopeDeleted(name),
      actionLabel: context.settingsText('בטל'),
      onAction: () async {
        final restored = SearchScopePreferences.loadSavedScopes().toList();
        // שמירה חדשה באותו שם קודמת לביטול המחיקה הישנה.
        if (!restored.any((scope) => scope.name == name)) {
          restored.insert(index.clamp(0, restored.length), deleted);
          await SearchScopePreferences.saveSavedScopes(restored);
        }
        if (mounted) setState(() => _savedScopes = restored);
      },
    );
  }

  // ── ניווט ─────────────────────────────────────────────────────────────

  void _navigate(VoidCallback change) {
    setState(() {
      change();
      _highlight = -1;
    });
    _searchController.clear();
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _requireData();
  }

  void _enter(_View view) => _navigate(() {
    _view = view;
    _stack.clear();
  });

  void _open(ScopeNode node) => _navigate(() {
    if (_view == _View.root) _view = _View.categories;
    _stack.add(node);
  });

  /// מנקה את הסינון, או עולה רמה אחת, או סוגר את הרשימה.
  void _goBack() {
    if (_searchController.text.isNotEmpty) {
      _searchController.clear();
    } else if (_view == _View.root) {
      widget.onClose();
    } else {
      _navigate(() {
        if (_stack.isEmpty) {
          _view = _View.root;
        } else {
          _stack.removeLast();
        }
      });
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) _goBack();
      return KeyEventResult.handled;
    }
    if (!_fieldFocus.hasFocus || !ShortcutHelper.hasNoModifiers) {
      return KeyEventResult.ignored;
    }
    final emptyQuery = _searchController.text.isEmpty;
    switch (key) {
      case LogicalKeyboardKey.arrowDown:
        _moveHighlight(1);
      case LogicalKeyboardKey.arrowUp:
        _moveHighlight(-1);
      case LogicalKeyboardKey.pageDown:
        _moveHighlightByPage(1);
      case LogicalKeyboardKey.pageUp:
        _moveHighlightByPage(-1);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        final row = _highlightedRow;
        if (row != null) {
          (row.onOpen ?? row.activate)();
        } else if (emptyQuery) {
          widget.onClose();
        }
      case LogicalKeyboardKey.space when emptyQuery && _highlightedRow != null:
        _highlightedRow!.activate();
      case LogicalKeyboardKey.backspace
          when emptyQuery && _view != _View.root && event is KeyDownEvent:
        _goBack();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  List<_ScopeRow> get _rows => [
    for (final group in _groups()) ...group.rows,
  ];

  _ScopeRow? get _highlightedRow {
    final rows = _rows;
    if (_highlight < 0 || _highlight >= rows.length) return null;
    return rows[_highlight].isEnabled ? rows[_highlight] : null;
  }

  void _moveHighlight(int delta) {
    final rows = _rows;
    var next = _highlight + delta;
    while (next >= 0 && next < rows.length && !rows[next].isEnabled) {
      next += delta;
    }
    if (next < 0 || next >= rows.length) return;
    setState(() => _highlight = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _highlightContext;
      if (row == null || !row.mounted) return;
      Scrollable.ensureVisible(
        row,
        duration: AppMotion.duration(context, AppTokens.animFast),
        alignmentPolicy: delta > 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  /// PageUp/PageDown. הרשימה זזה קודם, כי שורה במרחק עמוד עדיין לא נבנתה.
  void _moveHighlightByPage(int direction) {
    final rows = _rows;
    if (rows.isEmpty ||
        !_scrollController.hasClients ||
        direction < 0 && _highlight < 0) {
      return;
    }
    final position = _scrollController.position;
    final rowHeight = SearchPanelRow.tapHeight(context);
    final page = (position.viewportDimension / rowHeight).floor().clamp(1, 20);
    final target = (_highlight + direction * page).clamp(0, rows.length - 1);
    position.jumpTo(
      (position.pixels + direction * page * rowHeight).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
    // שורה מושבתת ביעד: הפעילה הבאה בכיוון, ובקצה הרשימה זו שלפניה.
    final next = _highlight = target - direction;
    _moveHighlight(direction);
    if (_highlight != next || rows[target].isEnabled) return;
    _highlight = target + direction;
    _moveHighlight(-direction);
  }

  // ── תוכן הרשימה ───────────────────────────────────────────────────────

  bool get _isLoading => _hasActiveSearch || _view == _View.categories
      ? _tree == null
      : _view == _View.base && _baseBooks == null;

  List<_ScopeGroup> _groups() {
    if (_isLoading) return const [];
    final groups = _hasActiveSearch
        ? _searchGroups(_tree!)
        : switch (_view) {
            _View.root => _rootGroups(),
            _View.categories => _categoryGroups(_tree!),
            _View.base => _baseGroups(_tree!),
          };
    return [
      for (final group in groups)
        if (group.rows.isNotEmpty) group,
    ];
  }

  List<_ScopeGroup> _rootGroups() {
    final hasCategories = !_selection.contains('/');
    return [
      _ScopeGroup([
        _ScopeRow(
          label: context.settingsText('כל הספרים'),
          icon: FluentIcons.library_24_regular,
          check: _isEverything ? true : (hasCategories ? null : false),
          onToggle: (_) => _clear(),
          onOpen: () => _enter(_View.categories),
        ),
        _ScopeRow(
          label: context.settingsText('ספרי יסוד'),
          icon: OtzariaIcons.book_star_24_regular,
          check: _selection.contains(FacetHelper.baseDimensionFacet),
          onToggle: (v) => _toggleDimension(FacetHelper.baseDimensionFacet, v),
          onOpen: () => _enter(_View.base),
        ),
      ]),
      _ScopeGroup([
        for (final facet in FacetHelper.dimensionFacetsOf(_selection))
          if (facet.startsWith(FacetHelper.authorDimensionPrefix))
            _ScopeRow(
              label: facet.substring(FacetHelper.authorDimensionPrefix.length),
              icon: OtzariaIcons.person_24_regular,
              check: true,
              onToggle: (v) => _toggleDimension(facet, v),
            ),
      ], title: context.settingsText('מחבר')),
      _ScopeGroup([
        for (final era in _eraNames)
          _ScopeRow(
            label: era,
            icon: OtzariaIcons.calendar_24_regular,
            check: _selection.contains(FacetHelper.buildEraFacet(era)),
            onToggle: (v) =>
                _toggleDimension(FacetHelper.buildEraFacet(era), v),
          ),
      ], title: context.settingsText('תקופה')),
      _ScopeGroup([
        for (final scope in _savedScopes) _savedScopeRow(scope),
        _ScopeRow(
          label: context.settingsText('שמור את הבחירה הנוכחית…'),
          subtitle: _isEverything
              ? context.settingsText(
                  'בחרו ספרים או מסנן כדי לשמור קבוצה בשם',
                )
              : '',
          icon: FluentIcons.save_24_regular,
          onTap: _isEverything ? null : () => unawaited(_saveCurrentScope()),
        ),
      ], title: context.settingsText('היקפים שמורים')),
    ];
  }

  _ScopeRow _savedScopeRow(SavedSearchScope scope) {
    final isCurrent = _isCurrentScope(scope);
    return _ScopeRow(
      label: scope.name,
      subtitle: searchScopeSummary(context, scope.facets, library: _library),
      icon: FluentIcons.bookmark_24_regular,
      check: isCurrent,
      onToggle: (v) => v ? _apply(scope.facets) : _clear(),
      onUpdate: isCurrent || _isEverything
          ? null
          : () => unawaited(_updateSavedScope(scope.name)),
      onDelete: () => unawaited(_deleteSavedScope(scope.name)),
    );
  }

  _ScopeRow _bookRow(BookScopeNode node) => _ScopeRow(
    label: node.title,
    subtitle: node.subtitle,
    icon: OtzariaIcons.book_24_regular,
    check: _tree!.isFacetCovered(node.facet, _checked),
    onToggle: (v) => _toggleFacet(node.facet, v),
    onOnly: () => _apply({node.facet}),
  );

  _ScopeRow _folderRow(ScopeNode node, {String subtitle = ''}) => _ScopeRow(
    label: node.title,
    subtitle: subtitle,
    icon: FluentIcons.folder_24_regular,
    check: _tree!.categoryCheckState(
      node.facet,
      _checked,
      selectedAncestors: _ancestors,
    ),
    onToggle: (v) => _toggleFacet(node.facet, v),
    onOpen: () => _open(node),
    onOnly: () => _apply({node.facet}),
  );

  /// תוכן התיקייה הפתוחה, עם קיפול שרשרת ילד-יחיד.
  List<_ScopeGroup> _categoryGroups(ScopeTree tree) {
    final folder = _stack.lastOrNull;
    final nodes = folder == null
        ? tree.visibleChildren(null)
        : tree.expandedChildren(folder);
    return [
      _ScopeGroup([
        _ScopeRow(
          label: context.settingsText('בחירת הכול'),
          subtitle: context.settingsText(
            'ואז אפשר לבטל את הסימון של מה שלא רוצים',
          ),
          icon: FluentIcons.select_all_on_24_regular,
          check: folder == null
              ? _checked.contains('/')
                    ? true
                    : (_checked.isEmpty ? false : null)
              : _folderRow(folder).check,
          onToggle: (v) => folder == null
              ? _setCategories(v ? {'/'} : {})
              : _toggleFacet(folder.facet, v),
        ),
      ]),
      _ScopeGroup([
        for (final node in nodes)
          switch (node is BookScopeNode ? node : tree.singleBookOf(node)) {
            final book? => _bookRow(book),
            null => _folderRow(node),
          },
      ]),
    ];
  }

  /// ספרי היסוד: בשורש התיקיות הראשיות שיש בהן כאלה, ובתוך תיקייה כל ספרי
  /// היסוד שתחתיה ברשימה אחת.
  List<_ScopeGroup> _baseGroups(ScopeTree tree) {
    if (_stack.lastOrNull case final folder?) {
      return [
        _ScopeGroup([
          for (final book in _baseBooks!)
            if (book.facet.startsWith('${folder.facet}/')) _bookRow(book),
        ]),
      ];
    }
    return [
      _ScopeGroup([
        for (final top in tree.visibleChildren(null, onlyBooks: _baseFacets))
          switch (tree.singleBookOf(top, onlyBooks: _baseFacets)) {
            final book? => _bookRow(book),
            null => _baseFolderRow(top),
          },
      ]),
    ];
  }

  /// תיקייה ברשימת ספרי היסוד בוחרת את ספרי היסוד שבה, ולא את התיקייה כולה
  /// עם המפרשים שבה (#8451).
  _ScopeRow _baseFolderRow(ScopeNode node) {
    final tree = _tree!;
    final facets = [
      for (final book in _baseBooks!)
        if (book.facet.startsWith('${node.facet}/')) book.facet,
    ];
    final checked = _checked;
    final states = {
      for (final facet in facets) tree.isFacetCovered(facet, checked),
    };
    return _ScopeRow(
      label: node.title,
      icon: FluentIcons.folder_24_regular,
      check: states.length == 1 ? states.single : null,
      onToggle: (v) => _setCategories(
        v
            ? tree.selectFacets(facets, checked)
            : tree.deselectFacets(facets, checked),
      ),
      onOpen: () => _open(node),
      onOnly: () => _apply(tree.selectFacets(facets, <String>{})),
    );
  }

  List<_ScopeGroup> _searchGroups(ScopeTree tree) {
    final query = _query;
    final aliasRevision = AcronymsCache.instance.revision;
    var search = _treeSearch;
    if (search == null ||
        !identical(search.tree, tree) ||
        search.query != query ||
        search.aliasRevision != aliasRevision) {
      search = _treeSearch = (
        tree: tree,
        query: query,
        aliasRevision: aliasRevision,
        results: tree.search(query),
      );
    }
    _ScopeRow dimension(
      String name,
      String kind,
      IconData icon,
      String facet,
    ) => _ScopeRow(
      label: name,
      subtitle: context.settingsText(kind),
      icon: icon,
      check: _selection.contains(facet),
      onToggle: (v) => _toggleDimension(facet, v),
      onOnly: () => _apply({facet}),
    );
    final checked = _checked;
    return [
      if (search.results.length > 1)
        _ScopeGroup([_allFoundRow(tree, search.results)]),
      _ScopeGroup([
        for (final author in _authorResults)
          dimension(
            author,
            'מחבר',
            OtzariaIcons.person_24_regular,
            FacetHelper.buildAuthorFacet(author),
          ),
        for (final era in _eraNames)
          if (normalizeFindText(era).contains(query))
            dimension(
              era,
              'תקופה',
              OtzariaIcons.calendar_24_regular,
              FacetHelper.buildEraFacet(era),
            ),
        for (final item in search.results)
          if (item.isBook)
            _ScopeRow(
              label: item.title,
              subtitle: item.subtitle,
              icon: OtzariaIcons.book_24_regular,
              check: tree.isFacetCovered(item.facet, checked),
              onToggle: (v) => _toggleFacet(item.facet, v),
              onOnly: () => _apply({item.facet}),
            )
          else
            _folderRow(tree.nodesByFacet[item.facet]!, subtitle: item.subtitle),
      ]),
    ];
  }

  /// שורה אחת לכל מה שנמצא (#6944): כשמשהו מסומן היא מבטלת רק את מה שנמצא,
  /// ומה שסומן מחוץ לתוצאות נשאר.
  _ScopeRow _allFoundRow(
    ScopeTree tree,
    List<ScopeSearchResultItem> results,
  ) {
    final facets = [for (final item in results) item.facet];
    final checked = _checked;
    final states = {
      for (final facet in facets)
        tree.categoryCheckState(facet, checked, selectedAncestors: _ancestors),
    };
    final anySelected = states.contains(true) || states.contains(null);
    return _ScopeRow(
      label: context.settingsText(
        anySelected ? 'ביטול הסימון של מה שנמצא' : 'בחירת כל מה שנמצא',
      ),
      icon: FluentIcons.select_all_on_24_regular,
      check: states.length == 1 ? states.single : null,
      onToggle: (_) => _setCategories(
        anySelected
            ? tree.deselectFacets(facets, checked)
            : tree.selectFacets(facets, checked),
      ),
    );
  }

  // ── בנייה ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<LibraryBloc, LibraryState>(
      builder: (context, state) {
        _onLibrary(state.library);
        return FocusScope(
          node: _menuFocus,
          onKeyEvent: _onKey,
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: context.settingsText('איפה לחפש'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(AppTokens.spaceSM),
                  child: OtzariaSearchField(
                    controller: _searchController,
                    focusNode: _fieldFocus,
                    hintText: context.settingsText('ספר, מחבר או תקופה'),
                    icon: OtzariaIcons.search_in_library_24_regular,
                    selectAllOnFocus: false,
                    enabled: _library != null,
                  ),
                ),
                if (_view != _View.root) _buildHeader(context),
                if (!_hasActiveSearch && _stack.isNotEmpty)
                  _buildBreadcrumb(context),
                Expanded(child: _buildList(context)),
                _buildFooter(context),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final title = _stack.isNotEmpty
        ? _stack.last.title
        : context.settingsText(switch (_view) {
            _View.base => 'ספרי יסוד',
            _ => 'כל הספרים',
          });
    return Padding(
      padding: const EdgeInsetsDirectional.only(
        start: AppTokens.spaceXS,
        end: AppTokens.spaceSM,
      ),
      child: Row(
        children: [
          AppIconButton(
            size: AppIconButtonSize.medium,
            icon: const Icon(FluentIcons.arrow_left_24_regular),
            tooltip: context.settingsText('חזרה'),
            onPressed: _goBack,
          ),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// הדרך אל התיקייה הפתוחה; השם שלה עצמה כבר בכותרת.
  Widget _buildBreadcrumb(BuildContext context) {
    final trail = [
      context.settingsText(_view == _View.base ? 'ספרי יסוד' : 'כל הספרים'),
      for (final node in _stack.take(_stack.length - 1)) node.title,
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceSM),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: Row(
          children: [
            for (var depth = 0; depth < trail.length; depth++) ...[
              if (depth > 0)
                Icon(
                  FluentIcons.chevron_right_16_regular,
                  size: AppTokens.iconXS,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ActionButton.inline(
                text: trail[depth],
                onPressed: () => _navigate(
                  () => _stack.removeRange(depth, _stack.length),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    if (_library == null || _isLoading) {
      return const Center(child: LoadingIndicator());
    }
    final groups = _groups();
    if (groups.isEmpty) {
      return OtzariaEmptyState(
        isCompact: true,
        icon: OtzariaIcons.search_in_library_24_regular,
        title: context.settingsText('לא נמצאו ספרים'),
      );
    }
    final items = <Widget Function(BuildContext)>[];
    var index = 0;
    for (final (groupIndex, group) in groups.indexed) {
      if (group.title case final title?) {
        items.add(
          (_) => Padding(
            padding: const EdgeInsets.only(
              top: AppTokens.spaceSM,
              bottom: AppTokens.spaceXS,
            ),
            child: SearchPanelHeading(title),
          ),
        );
      } else if (groupIndex > 0) {
        items.add(
          (context) => Divider(
            height: AppTokens.spaceSM,
            color: AppSurfaces.subtleDivider(Theme.of(context).colorScheme),
          ),
        );
      }
      for (final row in group.rows) {
        final itemIndex = index++;
        items.add((context) => _buildRow(context, row, itemIndex));
      }
    }
    return Listener(
      onPointerDown: _onPointer,
      onPointerHover: _onPointer,
      // לחיצה על שורה לא מוציאה את הפוקוס מהשדה, וההקלדה נמשכת.
      child: TextFieldTapRegion(
        child: ExcludeFocus(
          child: SuperListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(
              AppTokens.spaceSM,
              0,
              AppTokens.spaceSM,
              AppTokens.spaceSM,
            ),
            itemCount: items.length,
            itemBuilder: (context, i) => items[i](context),
          ),
        ),
      ),
    );
  }

  void _onPointer(PointerEvent event) => _touchInput.value =
      event.kind != PointerDeviceKind.mouse &&
      event.kind != PointerDeviceKind.trackpad;

  Widget _buildRow(BuildContext context, _ScopeRow row, int index) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final highlighted = row.isEnabled && index == _highlight;
    final color = row.isEnabled ? cs.onSurface : theme.disabledColor;

    final label = MergeSemantics(
      child: InkWell(
        onTap: row.isEnabled ? row.activate : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: SearchPanelRow.tapHeight(context),
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.only(
              start: AppTokens.spaceXS,
              end: AppTokens.spaceSM,
            ),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: AppTokens.spaceXL,
                  child: row.onToggle == null
                      ? null
                      : Checkbox(
                          value: row.check,
                          tristate: true,
                          onChanged: (_) => row.activate(),
                        ),
                ),
                Icon(
                  row.icon,
                  size: AppTokens.iconMD,
                  color: !row.isEnabled
                      ? theme.disabledColor
                      : row.onOpen != null
                      ? cs.primary
                      : cs.onSurfaceVariant,
                ),
                const SizedBox(width: AppTokens.spaceSM),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: color,
                        ),
                      ),
                      if (row.subtitle.isNotEmpty)
                        Text(
                          row.subtitle,
                          maxLines: row.isEnabled ? 1 : 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: row.isEnabled
                                ? cs.onSurfaceVariant
                                : theme.disabledColor,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Builder(
      builder: (rowContext) {
        if (highlighted) _highlightContext = rowContext;
        return Material(
          color: highlighted ? AppSurfaces.focusedRow(cs) : Colors.transparent,
          clipBehavior: Clip.antiAlias,
          borderRadius: AppTokens.borderRadiusAll,
          child: MouseRegion(
            onEnter: (_) => _hoveredRow.value = index,
            onExit: (_) {
              if (_hoveredRow.value == index) _hoveredRow.value = -1;
            },
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: highlighted
                  ? AppSurfaces.focusRingDecoration(cs)
                  : const BoxDecoration(),
              child: Row(
                children: [
                  Expanded(child: label),
                  if (row.onOnly case final onOnly?)
                    ListenableBuilder(
                      listenable: Listenable.merge([
                        _hoveredRow,
                        _touchInput,
                      ]),
                      builder: (context, button) =>
                          highlighted ||
                              _touchInput.value ||
                              _hoveredRow.value == index
                          ? button!
                          : const SizedBox.shrink(),
                      child: ActionButton.inline(
                        text: context.settingsText('רק'),
                        tooltip: context.settingsText('בחירה של זה בלבד'),
                        onPressed: onOnly,
                      ),
                    ),
                  if (row.onUpdate case final onUpdate?)
                    _rowButton(
                      FluentIcons.arrow_sync_24_regular,
                      context.settingsText('עדכן לפי הבחירה הנוכחית'),
                      onUpdate,
                    ),
                  if (row.onDelete case final onDelete?)
                    _rowButton(
                      FluentIcons.delete_24_regular,
                      context.settingsText('מחק היקף שמור'),
                      onDelete,
                    ),
                  if (row.onOpen case final onOpen?)
                    _rowButton(
                      FluentIcons.chevron_right_24_regular,
                      context.settingsText(
                        'פתיחת {name}',
                        args: {'name': row.label},
                      ),
                      onOpen,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _rowButton(IconData icon, String tooltip, VoidCallback onPressed) =>
      AppIconButton(
        size: AppIconButtonSize.small,
        extent: SearchPanelRow.tapHeight(context),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        icon: Icon(icon),
        tooltip: tooltip,
        onPressed: onPressed,
      );

  Widget _buildFooter(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant,
            width: AppTokens.borderThin,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTokens.spaceSMD,
          vertical: AppTokens.spaceXS,
        ),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  searchScopeSummary(context, _selection, library: _library),
                  key: const ValueKey('search-scope-summary'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppTokens.spaceXS),
            // בשורש הפעולה היא שורה ברשימה; בסינון ובתוך תיקייה היא כאן.
            if (!_isEverything && (_hasActiveSearch || _view != _View.root))
              AppIconButton(
                key: const ValueKey('search-scope-save'),
                size: AppIconButtonSize.medium,
                icon: const Icon(FluentIcons.save_24_regular),
                tooltip: context.settingsText('שמור את הבחירה הנוכחית…'),
                onPressed: () => unawaited(_saveCurrentScope()),
              ),
            if (!_isEverything)
              ActionButton.ghost(
                key: const ValueKey('search-scope-clear'),
                text: context.settingsText('ניקוי'),
                onPressed: _clear,
              ),
          ],
        ),
      ),
    );
  }
}

/// מיקום הרשימה בחלונית: מתחת לשורה שפתחה אותה (או מעליה, כשיש שם יותר
/// מקום), מיושרת לסוף השורה. בחלונית נמוכה היא מכסה חלק מהשורה.
class SearchScopeMenuLayout extends SingleChildLayoutDelegate {
  const SearchScopeMenuLayout({required this.row, required this.textDirection});

  static const double _width = 360;
  static const double _height = 440;
  static const double _minHeight = 280;
  static const double _gap = AppTokens.spaceXS;
  static const double _margin = AppTokens.spaceMD;

  /// השורה, ביחס לחלונית.
  final Rect row;
  final TextDirection textDirection;

  double _below(Size size) => size.height - row.bottom - _gap - _margin;
  double get _above => row.top - _gap - _margin;
  bool _opensBelow(Size size) {
    final below = _below(size);
    return below >= _height || below >= _above;
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final beside = _opensBelow(size) ? _below(size) : _above;
    return BoxConstraints.tight(
      Size(
        math.max(0, math.min(_width, size.width - 2 * _margin)),
        math.max(
          0,
          math.min(
            size.height - 2 * _margin,
            beside.clamp(_minHeight, _height),
          ),
        ),
      ),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final top = _opensBelow(size)
        ? row.bottom + _gap
        : row.top - _gap - childSize.height;
    return Offset(
      textDirection == TextDirection.rtl
          ? _margin
          : size.width - _margin - childSize.width,
      top.clamp(
        _margin,
        math.max(_margin, size.height - _margin - childSize.height),
      ),
    );
  }

  @override
  bool shouldRelayout(SearchScopeMenuLayout oldDelegate) =>
      row != oldDelegate.row || textDirection != oldDelegate.textDirection;
}
