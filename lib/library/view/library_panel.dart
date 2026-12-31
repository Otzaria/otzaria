import 'dart:async';
import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, defaultTargetPlatform, setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/book_common/view/book_source_dialog.dart'
    show showBookDetailsDialog;
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/messages/messages_exports.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/empty_library/library_setup_host.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_panel_memory.dart';
import 'package:otzaria/library/models/library_tree_rows.dart';
import 'package:otzaria/library/view/book_hover_preview.dart';
import 'package:otzaria/library/view/category_details_dialog.dart';
import 'package:otzaria/library/view/library_branch_surface.dart';
import 'package:otzaria/library/view/library_drawer_motion.dart';
import 'package:otzaria/library/view/library_result_filters.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/library/view/library_sticky_headers.dart';
import 'package:otzaria/library/view/otzar_book_dialog.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/side_panels/side_panel_frame.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/models/plugin_book_filter.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/models/plugin_search_field_action.dart';
import 'package:otzaria/plugins/services/plugin_library_books_registry.dart';
import 'package:otzaria/plugins/services/plugin_search_field_session_service.dart';
import 'package:otzaria/plugins/utils/plugin_context_menu_entries.dart';
import 'package:otzaria/plugins/utils/plugin_filter_book_resolver.dart';
import 'package:otzaria/plugins/view/plugin_search_field_actions.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/view/layout_fix_suggestion_banner.dart';
import 'package:otzaria/services/book_details_service.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tour/tour_target_keys.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';
import 'package:otzaria/widgets/layout/scroll_edge_shadow.dart';
import 'package:otzaria/widgets/lists/marked_list_row.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/misc/middle_click_open.dart';
import 'package:otzaria/widgets/misc/smooth_wheel_scroll.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

/// השהיה מההקלדה האחרונה עד החיפוש.
const Duration _kSearchDebounce = Duration(milliseconds: 250);

/// אורך השאילתה שממנו מחפשים; מתחתיו מוצג העץ.
const int _kMinQueryLength = 3;

/// פוקוס אוטומטי לשדה החיפוש נוח עם מקלדת פיזית; במכשיר מגע הוא פותח את
/// המקלדת הווירטואלית בכל פתיחה (issue #1317).
bool shouldAutofocusLibrarySearch(TargetPlatform platform) =>
    platform != TargetPlatform.android && platform != TargetPlatform.iOS;

/// חלונית הספרייה: חיפוש ספר או מחבר, ומתחתיו עץ הקטגוריות.
class LibraryPanel extends StatefulWidget {
  const LibraryPanel({super.key, this.chronologyRepository});

  final BookChronologyRepository? chronologyRepository;

  @override
  State<LibraryPanel> createState() => _LibraryPanelState();
}

/// שורה בתוצאות החיפוש: תיקייה או ספר.
typedef _ResultRow = ({Category? category, Book? book});

class _LibraryPanelState extends State<LibraryPanel>
    with TickerProviderStateMixin {
  late final FocusRepository _focus = FocusRepository.of(context);
  late final LibraryPanelMemory _memory = LibraryPanelMemory.forWindow(
    AppWindowKeys.of(context),
  );
  late final FocusRestorer _focusRestorer;

  Library? _chronologyLibrary;
  Map<Book, int> _deathYears = const {};
  int _chronologyRequest = 0;

  final _reloadRequestId = ValueNotifier<int?>(null);
  bool _reportHebrewBooksAfterReload = false;

  Timer? _searchDebounce;

  /// Enter הוקש לפני שהתוצאות הגיעו: הראשונה תיפתח כשיגיעו.
  bool _openFirstWhenReady = false;

  bool _isSettingsOpen = false;
  final _settingsFocus = FocusScopeNode(debugLabel: 'library_settings');
  final _settingsButtonFocus = FocusNode(
    debugLabel: 'library_settings_button',
  );

  /// נשמר כי ב-dispose אסור לחפש ב-context.
  late final AppWindowKeys _window;

  /// השורה שהמקלדת עומדת עליה; ‎-1 = אין.
  final _marked = ValueNotifier<int>(-1);

  /// תיקייה שהעץ ייפתח עליה אחרי שהתוצאות ייעלמו.
  Category? _pendingReveal;

  final _listController = ItemScrollController();
  final _listPositions = ItemPositionsListener.create();
  final _sticky = LibraryStickyHeaders();
  bool _showsTree = false;

  late final _drawers = LibraryDrawerMotions(
    vsync: this,
    onRowsChanged: () => setState(() {}),
  );

  /// השורות שברשימת העץ; בזמן תנועה של מגירה הן שונות מ-[_treeRows].
  List<LibraryTreeEntry> _treeEntries = const [];

  TextEditingController get _query => _focus.librarySearchController;

  LibraryBloc get _bloc => context.read<LibraryBloc>();

  @override
  void initState() {
    super.initState();
    _window = AppWindowKeys.of(context);
    SidePanelScope.maybeOf(context)?.controller.contentBack = _closeSettings;
    _bloc.add(LoadLibrary());
    unawaited(_refreshChronology());
    final pluginBooks = PluginLibraryBooksRegistry.instance;
    pluginBooks.addListener(_onSourcesChanged);
    pluginBooks.sourceFilter.addListener(_onSourcesChanged);
    _listPositions.itemPositions.addListener(_rememberTreePosition);
    _focus.registerLibraryHomeHandler(_goHome);
    _focusRestorer = _focus.registerActiveRestorer(
      restore: () {
        if (!mounted) return;
        (_isSettingsOpen ? _settingsFocus : _focus.librarySearchFocusNode)
            .requestFocus();
      },
      canRestore: () =>
          mounted &&
          SidePanelScope.isSurfaceActive(context) &&
          (_isSettingsOpen || _focus.librarySearchFocusNode.canRequestFocus),
    );
    // autofocus לבדו נכשל כשהמסך שמתחת לחלונית כבר מחזיק את הפוקוס.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refocusField();
    });
    // המקורות יכלו להשתנות בזמן שהחלונית הייתה סגורה.
    if (_bloc.state.searchResults != null) {
      _marked.value = 0;
      _onSourcesChanged();
    }
  }

  @override
  void dispose() {
    final pluginBooks = PluginLibraryBooksRegistry.instance;
    pluginBooks.removeListener(_onSourcesChanged);
    pluginBooks.sourceFilter.removeListener(_onSourcesChanged);
    _listPositions.itemPositions.removeListener(_rememberTreePosition);
    _focus.unregisterLibraryHomeHandler(_goHome);
    _focus.unregisterActiveRestorer(_focusRestorer);
    _searchDebounce?.cancel();
    // תצוגה מקדימה שקובעה בלחיצה אינה נסגרת עם השורה שפתחה אותה.
    LinkPreviewOverlay.dismiss(window: _window);
    _reloadRequestId.dispose();
    _marked.dispose();
    _drawers.finish();
    _sticky.dispose();
    _settingsFocus.dispose();
    _settingsButtonFocus.dispose();
    super.dispose();
  }

  // ── סדר המדף ─────────────────────────────────────────────────────────────

  Future<void> _refreshChronology() async {
    final request = ++_chronologyRequest;
    final library = _bloc.state.library;
    if (!identical(library, _chronologyLibrary)) {
      _chronologyLibrary = library;
      _deathYears = const {};
    }
    if (library == null ||
        context.read<SettingsBloc>().state.bookSortOrder !=
            BookSortOrder.chronological) {
      return;
    }
    final years =
        await (widget.chronologyRepository ?? BookChronologyRepository.instance)
            .forBooks(library.getAllBooks());
    if (!mounted ||
        request != _chronologyRequest ||
        !identical(library, _bloc.state.library)) {
      return;
    }
    setState(() => _deathYears = years);
  }

  List<LibraryTreeRow> _treeRows(
    Library library, {
    Iterable<String> closingPaths = const [],
  }) => buildLibraryTreeRows(
    root: library,
    expandedPaths: {..._memory.expandedPaths, ...closingPaths},
    fullPaths: _memory.fullPaths,
    bookSortOrder: context.read<SettingsBloc>().state.bookSortOrder,
    deathYears: _deathYears,
  );

  // ── חיפוש ────────────────────────────────────────────────────────────────

  void _onQueryChanged(String value) {
    _openFirstWhenReady = false;
    _bloc
      ..add(UpdateSearchQuery(value))
      ..add(const SelectTopics([]));
    _searchDebounce?.cancel();
    _searchDebounce = Timer(_kSearchDebounce, _searchNow);
  }

  void _searchNow() {
    _cancelPendingSearch();
    if (!mounted) return;
    final settings = context.read<SettingsBloc>().state;
    final pluginBooks = PluginLibraryBooksRegistry.instance;
    _bloc.add(
      SearchBooks(
        showHebrewBooks: settings.showExternalBooks && settings.showHebrewBooks,
        showOtzarHachochma:
            settings.showExternalBooks && settings.showOtzarHachochma,
        showLocalHebrewBooks: settings.showLocalHebrewBooks,
        extraBooks: pluginBooks.filteredVisibleBooks,
        extraBooksOnly: pluginBooks.searchesExtraBooksOnly,
      ),
    );
  }

  void _cancelPendingSearch() {
    _searchDebounce?.cancel();
    _searchDebounce = null;
  }

  /// ספרים שמחוץ לספרייה (תוספים, היברובוקס, אוצר החכמה) נוספו או הוסתרו.
  void _onSourcesChanged() {
    if (!mounted || _searchDebounce != null) return;
    if ((_bloc.state.searchQuery?.trim().length ?? 0) < _kMinQueryLength) {
      return;
    }
    _searchDebounce = Timer(_kSearchDebounce, _searchNow);
  }

  /// ההצעה לתיקון פריסת המקלדת כבר הוחלה על השדה.
  void _onLayoutFixApplied(String text) {
    _onQueryChanged(text);
    _searchNow();
    _refocusField();
  }

  Future<void> _submitQuery(String text) async {
    if (await _openDeepLink(text) || !mounted) return;
    _activateMarked();
    _refocusField();
  }

  void _refocusField() {
    if (shouldAutofocusLibrarySearch(defaultTargetPlatform)) {
      _focus.librarySearchFocusNode.requestFocus();
    }
  }

  /// פותח קישור ישיר שהודבק בשדה, ומנקה את השדה רק כשהקישור נפתח.
  Future<bool> _openDeepLink(String text) async {
    if (!ExternalUriRouter.isDeepLinkText(text)) return false;
    final uri = Uri.parse(text.trim());
    final target = ExternalUriRouter.normalizeUri(uri) ?? uri;
    final bloc = _bloc;
    final controller = _query;
    final close = SidePanelScope.maybeOf(context)?.close;
    final opened =
        await AppWindowKeys.of(context).mainWindowScreen.currentState
            ?.handleInternalDeepLink(target.toString()) ??
        false;
    if (opened) {
      controller.clear();
      bloc
        ..add(const UpdateSearchQuery(''))
        ..add(const SearchBooks());
      close?.call();
    }
    return true;
  }

  // ── עץ ───────────────────────────────────────────────────────────────────

  /// חוזר מהתוצאות אל העץ; עם [reveal] העץ נפתח על התיקייה הזו.
  void _showTree({Category? reveal}) {
    _cancelPendingSearch();
    _openFirstWhenReady = false;
    _query.clear();
    final wasShowingTree = _showsTree;
    if (reveal != null) {
      _memory.reveal(reveal);
      _pendingReveal = reveal;
    }
    _bloc
      ..add(const UpdateSearchQuery(''))
      ..add(const ShowAuthorBooks(null));
    if (wasShowingTree) setState(_applyReveal);
    _refocusField();
  }

  /// "בית הספרייה": עץ סגור מראשו, בלי חיפוש.
  void _goHome() {
    if (!mounted) return;
    _memory.reset();
    _drawers.finish();
    _marked.value = -1;
    _showTree();
    if (_listController.isAttached) _listController.jumpTo(index: 0);
  }

  /// מסמן את התיקייה שהתבקשה ומציב אותה סמוך לראש העץ.
  void _applyReveal() {
    final target = _pendingReveal;
    final library = _bloc.state.library;
    if (target == null || library == null) return;
    _pendingReveal = null;
    _drawers.finish();
    final path = target.path;
    final rows = _treeRows(library);
    final index = rows.indexWhere((row) => row.category?.path == path);
    if (index < 0) return;
    _marked.value = index;
    final inset = _sticky.insetOf(rows[index].level);
    _memory
      ..topRow = index
      ..topRowAlignment = 0
      ..topRowOffset = inset;
    if (_showsTree && _listController.isAttached) {
      _sticky.expect(index);
      _listController.jumpTo(index: index, offset: inset);
    }
  }

  void _toggleCategory(Category category) {
    final path = category.path;
    final header = _treeEntries.indexWhere(
      (entry) => entry.row.category?.path == path,
    );
    final headerRow = _rowOfItem(header);
    final marked = _marked.value;
    final movesMark = headerRow >= 0 && marked > headerRow;
    final countBefore = movesMark ? _rowCount : 0;
    final isOpening = !_memory.expandedPaths.contains(path);
    final fold = isOpening ? null : _sticky.foldOf(header);
    _sticky
      ..held = fold?.key
      ..expect(header);
    setState(() {
      _memory.toggle(category);
      _drawers.toggle(
        context,
        path,
        isOpening: isOpening,
        visibleExtent: fold == null
            ? _extentBelowItem(header)
            : fold.start == null
            ? null
            : fold.visibleExtent,
        start: fold?.start,
      );
    });
    if (fold != null) _returnHeaderToList(header, fold);
    if (!movesMark) return;
    final added = _rowCount - countBefore;
    // סימון על שורה שבתוך המגירה שנסגרה עובר לתיקייה.
    _marked.value = marked <= headerRow - added ? headerRow : marked + added;
  }

  /// מציב את השורה של כותרת דבוקה שנסגרה בדיוק במקום שבו היא נראית.
  void _returnHeaderToList(int header, LibraryStickyFold fold) {
    _listController.restoreAnchor(
      ListAnchor(index: header, offsetInItem: -fold.itemTop, itemExtent: 0),
    );
    // כותרת שכבר נדחפה מעט החוצה חוזרת למקומה יחד עם הסגירה.
    if ((fold.itemTop - fold.restingTop).abs() < 0.5) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_showsTree || !_listController.isAttached) return;
      unawaited(
        AppMotion.scroll(
          context,
          AppTokens.animFast,
          animate: (duration) => _listController.scrollTo(
            index: header,
            offset: fold.restingTop,
            duration: duration,
            curve: AppTokens.curveExit,
          ),
          jump: () => _listController.jumpTo(
            index: header,
            offset: fold.restingTop,
          ),
        ),
      );
    });
  }

  /// השורה ב-[_treeRows] או ב-[_resultRows] שפריט [item] ברשימה מציג.
  int _rowOfItem(int item) => !_showsTree
      ? item
      : item >= 0 && item < _treeEntries.length
      ? _treeEntries[item].index
      : -1;

  /// הגובה שבין תחתית הפריט לתחתית התצוגה; null כשהפריט אינו נראה.
  double? _extentBelowItem(int item) {
    final scroll = _listController.scrollController;
    if (scroll == null || !scroll.hasClients) return null;
    for (final position in _listPositions.itemPositions.value) {
      if (position.index != item) continue;
      final share = math.max(0.0, 1 - position.itemTrailingEdge);
      return share * scroll.position.viewportDimension;
    }
    return null;
  }

  void _rememberTreePosition() {
    if (!_showsTree) return;
    ItemPosition? top;
    for (final position in _listPositions.itemPositions.value) {
      if (position.itemTrailingEdge <= 0) continue;
      if (top == null || position.index < top.index) top = position;
    }
    final row = top == null ? -1 : _rowOfItem(top.index);
    if (top == null || row < 0) return;
    _memory
      ..topRow = row
      ..topRowAlignment = top.itemLeadingEdge
      ..topRowOffset = 0;
  }

  void _showAuthor(String author) {
    _cancelPendingSearch();
    _query.clear();
    _bloc.add(ShowAuthorBooks(author));
    _refocusField();
  }

  // ── מקלדת ────────────────────────────────────────────────────────────────

  List<_ResultRow> _resultRows(LibraryState state) {
    final results = displayedLibraryResults(state);
    return [
      for (final category in results.shelves) (category: category, book: null),
      for (final book in results.books) (category: null, book: book),
      for (final category in results.folders) (category: category, book: null),
    ];
  }

  int get _rowCount {
    final state = _bloc.state;
    if (state.searchResults != null) return _resultRows(state).length;
    final library = state.library;
    return library == null ? 0 : _treeRows(library).length;
  }

  void _moveMark(int target) {
    final count = _rowCount;
    if (count == 0) return;
    final index = target.clamp(0, count - 1);
    _marked.value = index;
    if (!_listController.isAttached) return;
    // השורה המסומנת אינה נעצרת בתוך הצל שבראש הרשימה.
    const edge = AppShadows.scrollEdgeExtent;
    final viewport =
        _listController.scrollController?.position.viewportDimension ?? 1;
    final covered =
        ((_showsTree ? _sticky.stackExtent : 0) + edge - 0.5) / viewport;
    for (final position in _listPositions.itemPositions.value) {
      if (_rowOfItem(position.index) != index) continue;
      if (position.itemLeadingEdge >= covered &&
          position.itemTrailingEdge <= 1) {
        return;
      }
    }
    if (_showsTree &&
        _sticky.isStuckInView(
          _treeEntries.indexWhere((entry) => entry.index == index),
        )) {
      return;
    }
    final movesUp = _listPositions.itemPositions.value.any(
      (position) => _rowOfItem(position.index) > index,
    );
    void jump() {
      final library = _bloc.state.library;
      var inset = 0.0;
      if (_showsTree && library != null) {
        _sticky.expect(index);
        inset = _sticky.insetOf(_treeRows(library)[index].level);
      }
      _listController.jumpTo(
        index: index,
        alignment: movesUp ? 0 : 0.85,
        offset: movesUp ? inset + edge : 0,
      );
    }

    if (_drawers.isEmpty) {
      jump();
      return;
    }
    // בזמן תנועה חלק מהשורות עוד אינן ברשימה.
    setState(_drawers.finish);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _listController.isAttached) jump();
    });
  }

  /// פותח את השורה המסומנת. לפני שהתוצאות הגיעו — את הראשונה, כשיגיעו.
  void _activateMarked({bool inBackground = false}) {
    final state = _bloc.state;
    final hasQuery = _query.text.trim().length >= _kMinQueryLength;
    if (hasQuery && (_searchDebounce != null || state.isSearching)) {
      _openFirstWhenReady = true;
      if (_searchDebounce != null) _searchNow();
      return;
    }
    final index = _marked.value;
    if (index < 0) return;
    if (state.searchResults != null) {
      final rows = _resultRows(state);
      if (index >= rows.length) return;
      final row = rows[index];
      if (row.category case final category?) {
        _showTree(reveal: category);
      } else {
        unawaited(_openBook(row.book!, inBackground: inBackground));
      }
      return;
    }
    final library = state.library;
    if (library == null) return;
    final rows = _treeRows(library);
    if (index >= rows.length) return;
    final row = rows[index];
    switch (row.kind) {
      case LibraryTreeRowKind.category:
        _toggleCategory(row.category!);
      case LibraryTreeRowKind.showMore:
        setState(() => _memory.fullPaths.add(row.parentPath));
      case LibraryTreeRowKind.book:
        unawaited(_openBook(row.book!, inBackground: inBackground));
    }
  }

  KeyEventResult _onFieldKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final isEnter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    if (isEnter && _isBackgroundOpenPressed && event is KeyDownEvent) {
      _activateMarked(inBackground: true);
      return KeyEventResult.handled;
    }
    if (MarkedListRow.openMenu(context, event)) return KeyEventResult.handled;
    final bare = ShortcutHelper.hasNoModifiers;
    final ctrlOnly = ShortcutHelper.isCtrlOrMacCmdAlone;
    final current = _marked.value;
    final page = _listPositions.itemPositions.value.length.clamp(1, 20);
    final target = switch (key) {
      LogicalKeyboardKey.arrowDown when bare => current + 1,
      LogicalKeyboardKey.arrowUp when bare => current - 1,
      LogicalKeyboardKey.pageDown when bare => current + page,
      LogicalKeyboardKey.pageUp when bare => current - page,
      // בלי Ctrl הם מזיזים את הסמן בשדה.
      LogicalKeyboardKey.home when ctrlOnly => 0,
      LogicalKeyboardKey.end when ctrlOnly => _rowCount - 1,
      _ => null,
    };
    if (target == null) return KeyEventResult.ignored;
    _moveMark(target);
    return KeyEventResult.handled;
  }

  KeyEventResult _onPanelKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape && _closeSettings()) {
      return KeyEventResult.handled;
    }
    final refresh = ShortcutValidator.getShortcutValue(
      ShortcutValidator.refreshBookKey,
    );
    if (refresh != null &&
        ShortcutHelper.matchesShortcut(event, refresh) &&
        !ShortcutValidator.hasConflict(ShortcutValidator.refreshBookKey)) {
      _reload();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// false כשהגדרות הספרייה אינן פתוחות.
  bool _closeSettings() {
    if (!_isSettingsOpen) return false;
    setState(() => _isSettingsOpen = false);
    _settingsButtonFocus.requestFocus();
    return true;
  }

  void _toggleSettings() {
    if (_closeSettings()) return;
    setState(() => _isSettingsOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isSettingsOpen) _settingsFocus.requestFocus();
    });
  }

  static bool get _isBackgroundOpenPressed {
    final keyboard = HardwareKeyboard.instance;
    return keyboard.isControlPressed || keyboard.isMetaPressed;
  }

  // ── פתיחת ספר ────────────────────────────────────────────────────────────

  /// [inBackground] פותח כרטיסייה בלי לעבור אליה, והחלונית נשארת פתוחה.
  Future<void> _openBook(
    Book book, {
    bool inBackground = false,
    bool? forcePdf,
  }) async {
    if (book is ExternalLibraryBook) {
      _openExternalBook(book);
      return;
    }
    final index = book is PdfBook ? 1 : 0;
    final close = SidePanelScope.maybeOf(context)?.close;
    final coordinator = bookOpenCoordinatorOf(context, fromLibrary: true);
    final handled = await openLibraryBookPerTalmudBavliFormat(
      context,
      book,
      index,
      forcePdf: forcePdf,
      navigate: !inBackground,
      captureHistory: !inBackground,
      bookOpener: coordinator,
    );
    if (!handled) {
      // בקשה מפורשת ל-PDF שלא נענתה = אין מהדורת PDF למסכת; נפתח הטקסט.
      if (forcePdf == true) {
        UiSnack.showError(LibraryMessages.talmudPdfEditionMissing(book.title));
      }
      coordinator.openBook(
        book,
        index,
        '',
        navigate: !inBackground,
        captureHistory: !inBackground,
      );
    }
    if (!inBackground) close?.call();
  }

  void _openExternalBook(ExternalLibraryBook book) {
    if (PluginLibraryBooksRegistry.instance.open(
      book,
      actionDispatcher: _pluginBookActionDispatcher(),
      viewId: View.of(context).viewId,
      windowKeys: AppWindowKeys.of(context),
    )) {
      SidePanelScope.maybeOf(context)?.close();
      return;
    }
    // ספר של תוסף שהוסר בינתיים: אין לו קישור, ודיאלוג אוצר החכמה ריק.
    if (book.link.isEmpty) return;
    showDialogUntilTornDown(
      context: context,
      builder: (context) => OtzarBookDialog(book: book),
    );
  }

  /// `openAction` של ספק ספרים מתוסף. עץ בלי PluginSystemBloc (בדיקות
  /// widget) מחזיר null, והלחיצה נמסרת לתוסף באירוע.
  PluginLibraryBookActionDispatcher? _pluginBookActionDispatcher() {
    try {
      return context
          .read<PluginSystemBloc>()
          .declarativeHost
          ?.dispatchLibraryBookAction;
    } on ProviderNotFoundException {
      return null;
    }
  }

  /// מעביר את הטקסט לאיתור מקור בתוך הספרים.
  void _findReference() {
    _focus.findRefSearchController.text = _query.text;
    SidePanelsController.of(context).open(SidePanel.findRef);
  }

  // ── טעינה מחדש ───────────────────────────────────────────────────────────

  void _reload() {
    final folders = context.read<CustomFoldersBloc>();
    if (_reloadRequestId.value != null || folders.isScanningAllFolders) return;
    final requestId = CustomFoldersBloc.nextUiScanRequestId();
    _reportHebrewBooksAfterReload = false;
    _reloadRequestId.value = requestId;
    folders.add(
      RescanCustomFolders(showNoChangesMessage: false, requestId: requestId),
    );
  }

  void _onScanCompleted(CustomFoldersState state) {
    final scan = state.completedScan!;
    _reportHebrewBooksAfterReload = scan.isSuccess && scan.errors.isEmpty;
    if (!scan.isSuccess) {
      UiSnack.showError(SettingsMessages.customFolderSyncFailed);
      _reloadRequestId.value = null;
    } else if (scan.errors.isNotEmpty) {
      UiSnack.showError(SettingsMessages.customFolderScanErrors(scan.errors));
    }
  }

  void _onReloadSettled(LibraryState state) {
    final didRefresh =
        state.completedRefreshRequestIds?.contains(_reloadRequestId.value) ??
        false;
    if (_reportHebrewBooksAfterReload && didRefresh) {
      unawaited(_reportUnrecognizedHebrewBooks());
    }
    _reloadRequestId.value = null;
  }

  /// קובצי PDF בתיקיית היברובוקס שלא יוצגו, מתוך הסריקה שהחיפוש משתמש בה.
  Future<void> _reportUnrecognizedHebrewBooks() async {
    final count = await DataRepository.instance.unrecognizedHebrewBooksPdfCount
        .catchError((Object _) => 0);
    if (count > 0 && mounted) {
      UiSnack.show(LibraryMessages.unrecognizedHebrewBooksFiles(count));
    }
  }

  // ── תפריט ימני ───────────────────────────────────────────────────────────

  List<AppContextMenuEntry> _bookMenu(BuildContext menuContext, Book book) => [
    if (book is! ExternalLibraryBook)
      AppContextMenuEntry(
        label: context.settingsText('פתיחה ברקע'),
        icon: FluentIcons.tab_add_24_regular,
        onTap: () => _openBook(book, inBackground: true),
      ),
    // מסכת בבלי רשמית: מהדורות הטקסט וה-PDF שלה מוצגות כרשומה אחת.
    if (book is TextBook &&
        book.source.isOfficial &&
        isTalmudBavliBook(book)) ...[
      AppContextMenuEntry(
        label: context.settingsText('פתיחה כטקסט'),
        icon: OtzariaIcons.book_alef_24_regular,
        onTap: () => _openBook(book, forcePdf: false),
      ),
      AppContextMenuEntry(
        label: context.settingsText('פתיחה כ-PDF'),
        icon: OtzariaIcons.book_pdf_24_regular,
        onTap: () => _openBook(book, forcePdf: true),
      ),
    ],
    ..._scopeMenu(book),
    AppContextMenuEntry(
      label: context.settingsText('אודות הספר'),
      icon: OtzariaIcons.book_information_24_regular,
      onTap: () => _showBookDetails(menuContext, book),
    ),
    // ספר מספק חיצוני אינו מקבל פריטי תוספים (#4466).
    if (book is! ExternalLibraryBook)
      ...buildPluginContextMenuSection(
        context: 'library-book',
        selection: {
          ...PluginBookIdentity.toJsonWithUid(book),
          'bookTitle': book.title,
          'categoryPath': FacetHelper.resolveCategoryPath(book),
          'text': '',
        },
        menuContext: menuContext,
        book: pluginFilterBookOf(book),
      ),
  ];

  void _showBookDetails(BuildContext row, Book book) {
    if (!row.mounted) return;
    // על ספר של תוסף מוצג רק מה שהתוסף שלח: חיפוש לפי הכותרת היה מוצא
    // בספרייה ספר אחר באותו שם.
    final provider = PluginLibraryBooksRegistry.instance.providerOf(book);
    unawaited(
      showBookDetailsDialog(
        context,
        book,
        anchor: row,
        onOpenBiography: () => SidePanelScope.maybeOf(context)?.close(),
        information: provider == null
            ? null
            : BookInformation.pluginProvided(
                book as ExternalLibraryBook,
                providerName: provider.title,
              ),
      ),
    );
  }

  /// צמצום התוצאות למחבר או לקטגוריה של [book].
  List<AppContextMenuEntry> _scopeMenu(Book book) {
    final state = _bloc.state;
    final results = state.searchResults;
    if (results == null ||
        state.isSearching ||
        state.activeAuthorFilter != null) {
      return const [];
    }
    final authors = {
      for (final name in book.authors)
        if (name.trim().isNotEmpty) name.trim(),
    }.toList();
    final category = book.category;

    void select(LibraryEvent event) {
      // התפריט נפתח על תוצאות שכבר התחלפו.
      if (!mounted || !identical(_bloc.state.searchResults, results)) return;
      _bloc.add(event);
      _refocusField();
    }

    return [
      if (authors.isNotEmpty)
        AppContextMenuEntry(
          label: context.settingsText('צמצם לפי מחבר'),
          icon: FluentIcons.person_24_regular,
          onTap: authors.length == 1
              ? () => select(SelectSearchAuthor(authors.single))
              : null,
          children: authors.length == 1
              ? null
              : [
                  for (final author in authors)
                    AppContextMenuEntry(
                      label: author,
                      onTap: () => select(SelectSearchAuthor(author)),
                    ),
                ],
        ),
      if (category != null && category.path != '/')
        AppContextMenuEntry(
          label: context.settingsText('צמצם לפי קטגוריה'),
          icon: FluentIcons.folder_24_regular,
          onTap: () => select(SelectSearchCategory(category)),
        ),
    ];
  }

  // ── build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final tourKeys = AppWindowKeys.of(context).tour;
    final isLibraryEmpty = context.select(
      (NavigationBloc bloc) => bloc.state.isLibraryEmpty,
    );
    return MultiBlocListener(
      listeners: [
        BlocListener<NavigationBloc, NavigationState>(
          listenWhen: (previous, current) =>
              !previous.isLibraryEmpty && current.isLibraryEmpty,
          listener: (_, _) {
            if (_isSettingsOpen) setState(() => _isSettingsOpen = false);
          },
        ),
        BlocListener<LibraryBloc, LibraryState>(
          listenWhen: (previous, current) =>
              !identical(previous.library, current.library),
          listener: (_, _) {
            // כותרת שחוזרת למקומה הייתה נגללת לפי השורות של הספרייה הקודמת.
            _sticky.list.cancelPositioning();
            _refreshChronology();
          },
        ),
        BlocListener<SettingsBloc, SettingsState>(
          listenWhen: (previous, current) =>
              previous.bookSortOrder != current.bookSortOrder,
          listener: (_, _) {
            setState(() {});
            unawaited(_refreshChronology());
          },
        ),
        BlocListener<SettingsBloc, SettingsState>(
          listenWhen: (p, c) =>
              p.showExternalBooks != c.showExternalBooks ||
              p.showHebrewBooks != c.showHebrewBooks ||
              p.showLocalHebrewBooks != c.showLocalHebrewBooks ||
              p.showOtzarHachochma != c.showOtzarHachochma,
          listener: (_, _) => _onSourcesChanged(),
        ),
        BlocListener<LibraryBloc, LibraryState>(
          listenWhen: (previous, current) =>
              !identical(previous.searchResults, current.searchResults) ||
              previous.isSearching && !current.isSearching,
          listener: (_, state) => _onResultsChanged(state),
        ),
        BlocListener<LibraryBloc, LibraryState>(
          listenWhen: (_, state) {
            final requestId = _reloadRequestId.value;
            return requestId != null &&
                LibraryState.refreshRequestSettled(state, requestId);
          },
          listener: (_, state) => _onReloadSettled(state),
        ),
        BlocListener<CustomFoldersBloc, CustomFoldersState>(
          listenWhen: (_, state) =>
              state.completedScan != null &&
              state.completedScan?.requestId == _reloadRequestId.value,
          listener: (_, state) => _onScanCompleted(state),
        ),
      ],
      child: LinkPreviewLayer(
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onPanelKey,
          child: SidePanelFrame(
            surfaceKey: tourKeys.libraryPanel,
            icon: FluentIcons.library_24_regular,
            title: context.settingsText('ספרייה'),
            trailing: isLibraryEmpty
                ? null
                : _SettingsButton(
                    isOpen: _isSettingsOpen,
                    isReloading: _reloadRequestId,
                    focusNode: _settingsButtonFocus,
                    onPressed: _toggleSettings,
                  ),
            child: isLibraryEmpty
                ? const LibrarySetupHost()
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      ExcludeFocus(
                        excluding: _isSettingsOpen,
                        child: ExcludeSemantics(
                          excluding: _isSettingsOpen,
                          child: _buildBody(tourKeys),
                        ),
                      ),
                      _LibrarySettingsSheet(
                        isOpen: _isSettingsOpen,
                        focusScopeNode: _settingsFocus,
                        onClose: _closeSettings,
                        isReloading: _reloadRequestId,
                        onReload: _reload,
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  void _onResultsChanged(LibraryState state) {
    if (state.searchResults == null) {
      if (state.error != null) _openFirstWhenReady = false;
      _marked.value = -1;
      _applyReveal();
      return;
    }
    if (!state.isSearching) _marked.value = 0;
    if (state.isSearching || !_openFirstWhenReady) return;
    _openFirstWhenReady = false;
    _activateMarked();
  }

  Widget _buildBody(TourTargetKeys tourKeys) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(
          AppTokens.spaceMD,
          AppTokens.spaceSM,
          AppTokens.spaceMD,
          AppTokens.spaceSM,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            KeyedSubtree(
              key: tourKeys.librarySearchField,
              child: _buildSearchField(),
            ),
            TypingLayoutFixSuggestion(
              controller: _query,
              fieldFocusNode: _focus.librarySearchFocusNode,
              onApplied: _onLayoutFixApplied,
            ),
          ],
        ),
      ),
      Expanded(
        child: KeyedSubtree(
          key: tourKeys.libraryTree,
          child: _buildContent(),
        ),
      ),
    ],
  );

  Widget _buildSearchField() => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _onFieldKey,
    child: OtzariaSearchField(
      icon: OtzariaIcons.search_in_library_24_regular,
      controller: _query,
      focusNode: _focus.librarySearchFocusNode,
      autofocus: shouldAutofocusLibrarySearch(defaultTargetPlatform),
      hintText: context.settingsText('חיפוש ספר או מחבר'),
      extraActions: PluginSearchFieldExtraActions(
        PluginSearchField.library,
        // החיפוש הוא תמיד בכל הספרייה, ולכן אין תיקייה נוכחית.
        invocationContext: () => {PluginSearchFieldContext.categoryPathKey: ''},
        place: PluginFilterBook(
          categoryPath: () => _bloc.state.library?.path,
        ),
      ),
      onChanged: _onQueryChanged,
      onSubmitted: _submitQuery,
      onClear: _showTree,
    ),
  );

  Widget _buildContent() => BlocBuilder<LibraryBloc, LibraryState>(
    buildWhen: (p, c) =>
        p.isLoading != c.isLoading ||
        p.isSearching != c.isSearching ||
        p.error != c.error ||
        !identical(p.library, c.library) ||
        p.searchResults != c.searchResults ||
        p.searchCategoryResults != c.searchCategoryResults ||
        p.selectedTopics != c.selectedTopics ||
        p.searchScope != c.searchScope ||
        // לפי תוכן: קבוצה ריקה חדשה מגיעה בכל חיפוש ובאות שאחריו.
        !setEquals(p.selectedMatchFilters, c.selectedMatchFilters),
    builder: (context, state) {
      _showsTree = false;
      final library = state.library;
      if (state.error != null || library == null && !state.isLoading) {
        return OtzariaErrorState(
          title: state.error != null
              ? CommonMessages.loadFailed
              : CommonMessages.noLibraryData,
          icon: state.error != null
              ? FluentIcons.error_circle_24_regular
              : OtzariaIcons.library_exclamation_24_regular,
          details: state.error,
          isCompact: true,
          actions: [
            ActionButton.recommended(
              text: context.settingsText('נסה שוב'),
              icon: FluentIcons.arrow_clockwise_24_regular,
              onPressed: () => _bloc.add(const RefreshLibrary()),
            ),
          ],
        );
      }
      if (library == null || state.isLoading && _isPlaceholder(library)) {
        return LoadingIndicator.compact(
          message: context.settingsText('טוען את הספרייה'),
        );
      }
      if (state.searchResults != null) return _buildResults(state);
      if (state.isSearching) {
        return LoadingIndicator.compact(
          message: context.settingsText('מחפש...'),
        );
      }
      return _buildTree(library);
    },
  );

  /// עד שהקטלוג נטען מוצגות קטגוריות קבועות וריקות.
  static bool _isPlaceholder(Library library) => library.subCategories.every(
    (category) => category.subCategories.isEmpty && category.books.isEmpty,
  );

  Widget _buildTree(Library library) {
    final entries = _drawers.entriesOf(
      _treeRows(library, closingPaths: _drawers.closingPaths),
    );
    if (entries.isEmpty) {
      return OtzariaEmptyState(
        icon: FluentIcons.library_24_regular,
        title: context.settingsText('אין ספרים בספרייה'),
        isCompact: true,
      );
    }
    _showsTree = true;
    _treeEntries = entries;
    _sticky.minRowHeight = BarButton.isTouch(context)
        ? kMinInteractiveDimension
        : 0;
    if (!_sticky.list.isAttached) _sticky.expect(_memory.topRow);
    _sticky.setEntries(entries);
    final itemOfKey = {
      for (final (item, entry) in entries.indexed) entry.key: item,
    };
    return _buildList(
      key: const ValueKey('library-tree'),
      itemCount: entries.length,
      keyOfItem: (item) => entries[item].key,
      itemOfKey: (key) => itemOfKey[key],
      initialIndex: _memory.topRow,
      initialAlignment: _memory.topRowAlignment,
      initialOffset: _memory.topRowOffset,
      listController: _sticky.list,
      wrapList: (list) => LibraryStickyTree(
        headers: _sticky,
        headerBuilder: (item) => ValueListenableBuilder(
          valueListenable: _marked,
          builder: (context, marked, _) => _cachedTreeRow(
            entries[item],
            isMarked: marked >= 0 && marked == entries[item].index,
            isSticky: true,
          ),
        ),
        child: list,
      ),
      itemBuilder: (context, item, isMarked) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        // Tab גולל רק עד קצה הרשימה, שהכותרות הדבוקות מכסות.
        onFocusChange: (hasFocus) {
          if (hasFocus) _sticky.uncover(item);
        },
        child: LibraryDrawerSlice(
          slots: entries[item].slots,
          child: _cachedTreeRow(entries[item], isMarked: isMarked),
        ),
      ),
    );
  }

  /// [_treeRow], מהמטמון כשדבר ממה שהשורה נבנית ממנו לא השתנה.
  Widget _cachedTreeRow(
    LibraryTreeEntry entry, {
    required bool isMarked,
    bool isSticky = false,
  }) {
    final row = entry.row;
    final inputs = (
      row.kind,
      row.category,
      row.category?.title,
      row.category?.description,
      row.category?.shortDescription,
      row.book,
      row.book?.author,
      row.book?.heDesc,
      row.book?.heShortDesc,
      row.book?.filePath,
      row.book?.fileType,
      row.level,
      row.parentPath,
      row.hiddenBooks,
      row.isGroupStart,
      row.isGroupEnd,
      row.isBranchStart,
      row.opensBranch,
      row.closedBranches,
      row.category != null &&
          _memory.expandedPaths.contains(row.category!.path),
      // רק שורת ספר משתמשת במקומה (סימון בפתיחה ברקע).
      row.kind == LibraryTreeRowKind.book ? entry.index : null,
      isMarked,
    );
    return _CachedTreeRow(
      key: entry.key,
      inputs: inputs,
      builder: () => _treeRow(entry, isMarked: isMarked, isSticky: isSticky),
    );
  }

  /// שורה בעץ. ב-[isSticky] ראש המגירה שמעל השורה מצויר עם הכותרת שמעליה.
  Widget _treeRow(
    LibraryTreeEntry entry, {
    required bool isMarked,
    bool isSticky = false,
  }) {
    final row = entry.row;
    return LibraryBranchSurface(
      level: row.level,
      isGroupStart: row.isGroupStart,
      isGroupEnd: row.isGroupEnd,
      isBranchStart: row.isBranchStart && !isSticky,
      opensBranch: row.opensBranch,
      closedBranches: row.closedBranches,
      child: switch (row.kind) {
        LibraryTreeRowKind.category => _categoryRow(
          row.category!,
          level: row.level,
          isExpanded: _memory.expandedPaths.contains(row.category!.path),
          isMarked: isMarked,
          onTap: () => _toggleCategory(row.category!),
        ),
        LibraryTreeRowKind.book => _bookRow(
          row.book!,
          index: entry.index,
          level: row.level,
          isMarked: isMarked,
        ),
        LibraryTreeRowKind.showMore => LibraryShowMoreRow(
          hiddenBooks: row.hiddenBooks,
          level: row.level,
          isMarked: isMarked,
          onTap: () => setState(() => _memory.fullPaths.add(row.parentPath)),
        ),
      },
    );
  }

  Widget _buildResults(LibraryState state) {
    final rows = _resultRows(state);
    final hasAnyResults =
        state.searchResults!.isNotEmpty ||
        (state.searchCategoryResults?.isNotEmpty ?? false);
    if (!hasAnyResults && state.isSearching) {
      return LoadingIndicator.compact(
        message: context.settingsText('מחפש...'),
      );
    }
    // צמצום פעיל חל גם על החיפוש הבא, ולכן חייב להישאר גלוי וניתן לביטול.
    if (!hasAnyResults && !state.searchScope.isActive) return _buildNoResults();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceMD),
          child: LibraryResultFilters(
            state: state,
            resultCount: rows.length,
            onChanged: _refocusField,
          ),
        ),
        Expanded(
          child: !hasAnyResults
              ? _buildNoResults()
              : rows.isEmpty
              ? OtzariaEmptyState(
                  icon: OtzariaIcons.search_not_found_24_regular,
                  title: context.settingsText('הסינון מסתיר את כל התוצאות'),
                  isCompact: true,
                )
              : ScrollEdgeShadow(
                  child: _buildList(
                    key: const ValueKey('library-results'),
                    itemCount: rows.length,
                    itemBuilder: (context, index, isMarked) {
                      final row = rows[index];
                      return LibraryBranchSurface(
                        key: ObjectKey(row.category ?? row.book),
                        child: row.category != null
                            ? _categoryRow(
                                row.category!,
                                isMarked: isMarked,
                                onTap: () => _showTree(reveal: row.category),
                              )
                            : _bookRow(
                                row.book!,
                                index: index,
                                showPath: true,
                                isMarked: isMarked,
                              ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildNoResults() => ValueListenableBuilder(
    valueListenable: _query,
    builder: (context, value, _) => ExternalUriRouter.isDeepLinkText(value.text)
        ? OtzariaEmptyState(
            icon: OtzariaIcons.link_24_regular,
            title: context.settingsText('זהו קישור ישיר'),
            isCompact: true,
            action: ActionButton.recommended(
              text: context.settingsText('פתיחת קישור'),
              icon: OtzariaIcons.link_24_regular,
              onPressed: () => _openDeepLink(_query.text),
            ),
          )
        : OtzariaEmptyState(
            icon: OtzariaIcons.search_not_found_24_regular,
            title: context.settingsText('לא נמצא ספר בשם הזה'),
            message: context.settingsText(
              'מחפשים מקום מסוים בתוך ספר? זה באיתור.',
            ),
            isCompact: true,
            action: ActionButton.recommended(
              text: context.settingsText('איתור מקור'),
              icon: OtzariaIcons.book_search_24_regular,
              onPressed: _findReference,
            ),
          ),
  );

  Widget _buildList({
    required Key key,
    required int itemCount,
    required Widget Function(BuildContext, int index, bool isMarked)
    itemBuilder,
    Key Function(int item)? keyOfItem,
    int? Function(Key key)? itemOfKey,
    int initialIndex = 0,
    double initialAlignment = 0,
    double initialOffset = 0,
    ListController? listController,
    Widget Function(Widget list)? wrapList,
  }) {
    final hasInitial = initialIndex < itemCount;
    final list = ScrollablePositionedList.builder(
      itemScrollController: _listController,
      itemPositionsListener: _listPositions,
      listController: listController,
      initialScrollIndex: initialIndex.clamp(0, itemCount - 1),
      initialAlignment: hasInitial ? initialAlignment : 0,
      initialOffset: hasInitial ? initialOffset : 0,
      padding: const EdgeInsets.symmetric(
        horizontal: AppTokens.spaceMD,
        vertical: AppTokens.spaceXS,
      ),
      itemCount: itemCount,
      // המפתחות שומרים את מצב השורות שזזות כשתיקייה מעליהן נפתחת.
      findChildIndexCallback: itemOfKey,
      itemBuilder: (context, item) => _MarkedRow(
        key: keyOfItem?.call(item),
        marked: _marked,
        row: _rowOfItem(item),
        builder: (context, isMarked) => MarkedListRow(
          isMarked: isMarked,
          child: itemBuilder(context, item, isMarked),
        ),
      ),
    );
    final content = wrapList?.call(list) ?? list;
    return ScrollablePositionedListScrollbar(
      key: key,
      scrollController: _listController,
      itemCount: itemCount,
      hideThumb: _isSettingsOpen,
      // בלי החלקה כל נקישת גלגלת מחליפה כותרת דבוקה שלמה בפריים אחד.
      child: MarkedListFocusGroup(
        child: SmoothWheelScroll(child: LibraryScrollActivity(child: content)),
      ),
    );
  }

  Widget _categoryRow(
    Category category, {
    required VoidCallback onTap,
    required bool isMarked,
    int level = 0,
    bool? isExpanded,
  }) {
    final row = LibraryCategoryRow(
      category: category,
      onTap: onTap,
      level: level,
      isExpanded: isExpanded,
      isMarked: isMarked,
    );
    if (category.description.trim().isEmpty &&
        category.shortDescription.trim().isEmpty) {
      return row;
    }
    return AppContextMenuRegion(
      menuBuilder: (row, _) => [
        AppContextMenuEntry(
          label: context.settingsText('אודות הקטגוריה'),
          icon: FluentIcons.info_24_regular,
          onTap: () => showCategoryDetails(row, category),
        ),
      ],
      child: row,
    );
  }

  Widget _bookRow(
    Book book, {
    required int index,
    required bool isMarked,
    int level = 0,
    bool showPath = false,
  }) {
    void open({required bool inBackground}) {
      // החלונית נשארת פתוחה: הסימון מראה מה נפתח, והחצים ממשיכים ממנו.
      if (inBackground) _marked.value = index;
      unawaited(_openBook(book, inBackground: inBackground));
    }

    final row = AppContextMenuRegion(
      menuBuilder: (menuContext, _) => _bookMenu(menuContext, book),
      child: LibraryBookRow(
        book: book,
        level: level,
        showPath: showPath,
        isMarked: isMarked,
        onTap: () => open(inBackground: _isBackgroundOpenPressed),
        onShowAuthor: _showAuthor,
        onShowCategory: (category) => _showTree(reveal: category),
        onShowDetails: (row) => _showBookDetails(row, book),
        onDeleted: () => _bloc.add(const RefreshLibrary()),
      ),
    );
    if (book is ExternalLibraryBook) return row;
    return MiddleClickOpen(
      onMiddleClick: () => open(inBackground: true),
      child: BookHoverPreview(
        book: book,
        onOpen: () => open(inBackground: false),
        child: row,
      ),
    );
  }
}

/// שומר את הווידג'ט שבנתה שורת העץ כל עוד השורה עצמה מותקנת.
class _CachedTreeRow extends StatefulWidget {
  const _CachedTreeRow({
    super.key,
    required this.inputs,
    required this.builder,
  });

  final Object inputs;
  final Widget Function() builder;

  @override
  State<_CachedTreeRow> createState() => _CachedTreeRowState();
}

class _CachedTreeRowState extends State<_CachedTreeRow> {
  Object? _inputs;
  late Widget _child;

  @override
  Widget build(BuildContext context) {
    if (_inputs != widget.inputs) {
      _inputs = widget.inputs;
      _child = widget.builder();
    }
    return _child;
  }
}

/// שורה שנבנית מחדש רק כשהסימון שלה משתנה, ולא בכל מעבר של הסימון בין
/// שורות: [row] היא השורה ב-[marked] שהפריט מציג (-1 = אף שורה).
class _MarkedRow extends StatefulWidget {
  const _MarkedRow({
    super.key,
    required this.marked,
    required this.row,
    required this.builder,
  });

  final ValueListenable<int> marked;
  final int row;
  final Widget Function(BuildContext, bool isMarked) builder;

  @override
  State<_MarkedRow> createState() => _MarkedRowState();
}

class _MarkedRowState extends State<_MarkedRow> {
  bool get _isMarked => widget.row >= 0 && widget.marked.value == widget.row;
  late bool _builtMarked = _isMarked;

  @override
  void initState() {
    super.initState();
    widget.marked.addListener(_onMarked);
  }

  @override
  void didUpdateWidget(_MarkedRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.marked != widget.marked) {
      oldWidget.marked.removeListener(_onMarked);
      widget.marked.addListener(_onMarked);
    }
  }

  void _onMarked() {
    if (_isMarked != _builtMarked) setState(() {});
  }

  @override
  void dispose() {
    widget.marked.removeListener(_onMarked);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _builtMarked = _isMarked;
    return widget.builder(context, _builtMarked);
  }
}

/// כפתור הגדרות הספרייה; בזמן טעינה מחדש מוצג במקומו מחוון.
class _SettingsButton extends StatelessWidget {
  const _SettingsButton({
    required this.isOpen,
    required this.isReloading,
    required this.focusNode,
    required this.onPressed,
  });

  final bool isOpen;
  final ValueNotifier<int?> isReloading;
  final FocusNode focusNode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: isReloading,
    builder: (context, requestId, _) => AppIconButton(
      size: AppIconButtonSize.medium,
      icon: requestId != null
          ? const LoadingIndicator.inline()
          : const Icon(FluentIcons.settings_24_regular),
      tooltip: context.settingsText('הגדרות הספרייה'),
      isSelected: isOpen,
      focusNode: focusNode,
      onPressed: onPressed,
    ),
  );
}

/// התוכן הנגלל של [_LibrarySettingsSheet].
class _LibrarySettingsSection extends StatelessWidget {
  const _LibrarySettingsSection({
    required this.isReloading,
    required this.onReload,
  });

  final ValueNotifier<int?> isReloading;
  final VoidCallback onReload;

  @override
  Widget build(BuildContext context) => Directionality(
    // תוכן של מסך ההגדרות: הכיווניות לפי שפת ההגדרות.
    textDirection: SettingsTextScope.languageOf(context).textDirection,
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceSMD),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const LibrarySettingsPanel(),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ValueListenableBuilder(
              valueListenable: isReloading,
              builder: (context, requestId, _) => ActionButton.neutral(
                text: context.settingsText('טעינת הספרייה מחדש'),
                icon: FluentIcons.arrow_clockwise_24_regular,
                isLoading: requestId != null,
                onPressed: onReload,
              ),
            ),
          ),
          const SizedBox(height: AppTokens.spaceMD),
        ],
      ),
    ),
  );
}

/// הגדרות הספרייה כגיליון שעולה מתחתית החלונית מעל תוכן מוחשך.
/// גובהו לפי התוכן; גרירה למטה או לחיצה על ההחשכה סוגרות אותו.
class _LibrarySettingsSheet extends StatefulWidget {
  const _LibrarySettingsSheet({
    required this.isOpen,
    required this.focusScopeNode,
    required this.onClose,
    required this.isReloading,
    required this.onReload,
  });

  final bool isOpen;
  final FocusScopeNode focusScopeNode;
  final VoidCallback onClose;
  final ValueNotifier<int?> isReloading;
  final VoidCallback onReload;

  @override
  State<_LibrarySettingsSheet> createState() => _LibrarySettingsSheetState();
}

class _LibrarySettingsSheetState extends State<_LibrarySettingsSheet>
    with SingleTickerProviderStateMixin {
  /// הרצועה המוחשכת שנשארת מעל גיליון מלא; בחלון נמוך היא מצטמצמת.
  static const double _topGap = AppTokens.spaceXL * 2;
  static const double _maxTopGapShare = 0.2;

  static const double _closeVelocity = 700;

  final _sheetKey = GlobalKey();
  late final _controller = AnimationController(
    vsync: this,
    value: widget.isOpen ? 1 : 0,
  );
  late final _offset = _controller.drive(
    Tween(begin: const Offset(0, 1), end: Offset.zero),
  );

  @override
  void didUpdateWidget(_LibrarySettingsSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isOpen != oldWidget.isOpen) _settle();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _settle() {
    final duration = AppMotion.duration(context, AppTokens.animPanelSlide);
    if (widget.isOpen) {
      _controller.animateTo(
        1,
        duration: duration,
        curve: AppTokens.curveEnter,
      );
    } else {
      _controller.animateBack(
        0,
        duration: duration,
        curve: AppTokens.curveExit,
      );
    }
  }

  // ב-Esc באמצע גרירה הגיליון כבר נסגר, והגרירה הייתה עוצרת את הסגירה.
  void _onDragUpdate(DragUpdateDetails details) {
    if (!widget.isOpen) return;
    final height = _sheetKey.currentContext?.size?.height ?? 0;
    if (height > 0) _controller.value -= details.delta.dy / height;
  }

  void _onDragEnd(DragEndDetails details) {
    if (!widget.isOpen) return;
    final velocity = details.primaryVelocity ?? 0;
    if (velocity > _closeVelocity ||
        velocity > -_closeVelocity && _controller.value < 0.5) {
      widget.onClose();
    } else {
      _settle();
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, sheet) => !widget.isOpen && _controller.isDismissed
        ? const SizedBox.shrink()
        : sheet!,
    child: IgnorePointer(
      ignoring: !widget.isOpen,
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: widget.onClose,
              child: FadeTransition(
                opacity: _controller,
                child: ColoredBox(
                  color: AppSurfaces.scrim(Theme.of(context).colorScheme),
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) => Padding(
                padding: EdgeInsets.only(
                  left: AppTokens.spaceSMD,
                  right: AppTokens.spaceSMD,
                  top: math.min(
                    _topGap,
                    constraints.maxHeight * _maxTopGapShare,
                  ),
                ),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: SlideTransition(
                    position: _offset,
                    child: _buildSheet(context),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildSheet(BuildContext context) => FocusScope(
    node: widget.focusScopeNode,
    canRequestFocus: widget.isOpen,
    // בלי ערך מפורש הצומת נשאר חסום מאז הסגירה הקודמת.
    descendantsAreFocusable: true,
    child: Semantics(
      container: true,
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: context.settingsText('הגדרות הספרייה'),
      child: Material(
        key: _sheetKey,
        color: AppSurfaces.cardDialogBackground(context),
        elevation: AppTokens.elevation2,
        shadowColor: AppShadows.color(Theme.of(context).colorScheme),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppTokens.radius),
          ),
          side: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
            width: AppTokens.borderThin,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context),
            Flexible(
              // הפס יושב בשוליים שבצד הכרטיסים: רצועה נפרדת הייתה מסיטה אותם מהמרכז.
              child: ScrollConfiguration(
                behavior: const EdgeScrollbarBehavior.right(
                  reserveGutter: false,
                ),
                child: ScrollEdgeShadow(
                  child: _LibrarySettingsSection(
                    isReloading: widget.isReloading,
                    onReload: widget.onReload,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// הידית ושורת הכותרת; כל האזור נגרר.
  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onVerticalDragUpdate: _onDragUpdate,
      onVerticalDragEnd: _onDragEnd,
      child: Column(
        children: [
          const SizedBox(height: AppTokens.spaceSM),
          SizedBox(
            width: AppTokens.spaceXL,
            height: AppTokens.spaceXS,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.outline,
                borderRadius: AppTokens.borderRadiusAll,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(
              start: AppTokens.spaceMD,
              end: AppTokens.spaceXS,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    context.settingsText('הגדרות הספרייה'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                AppIconButton(
                  size: AppIconButtonSize.small,
                  icon: const Icon(FluentIcons.dismiss_24_regular),
                  tooltip: context.settingsText('סגור'),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
