import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';

import 'dart:async';

import 'package:otzaria/plugins/view/plugin_search_field_actions.dart';

import 'dart:math';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/plugins/models/plugin_search_field_action.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/messages/messages_exports.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/search/view/layout_fix_suggestion_banner.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/empty_library/empty_library_screen.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart' show bookIdentity;
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_match_filter.dart';
import 'package:otzaria/library/models/library_search_scope.dart';
import 'package:otzaria/library/models/library_navigation_history.dart';
import 'package:otzaria/library/view/library_history_navigation.dart';
import 'package:otzaria/library/models/library_book_selection.dart';
import 'package:otzaria/library/models/shelf_order.dart';
import 'package:otzaria/library/view/library_selection_bar.dart';
import 'package:otzaria/tools/calendar/helpers/daf_yomi_navigation.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/library/view/library_breadcrumb_bar.dart';
import 'package:otzaria/library/view/library_daf_yomi.dart';
import 'package:otzaria/library/view/library_filter_groups_row.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';
import 'package:positioned_sliver_list/positioned_list.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;
import 'package:otzaria/widgets/lists/filter_chips_widget.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/models/plugin_book_filter.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/utils/plugin_context_menu_entries.dart';
import 'package:otzaria/plugins/utils/plugin_filter_book_resolver.dart';
import 'package:otzaria/plugins/services/plugin_library_books_registry.dart';
import 'package:otzaria/plugins/services/plugin_search_field_session_service.dart';
import 'package:otzaria/library/view/grid_items.dart';
import 'package:otzaria/library/view/otzar_book_dialog.dart';
import 'package:otzaria/library/view/book_preview_panel.dart';
import 'package:otzaria/library/view/category_preview_panel.dart';
import 'package:otzaria/library/view/library_empty_state_widget.dart';
import 'package:otzaria/search/utils/search_catalogue_order_helper.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/widgets/layout/context_overlay_panel.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/utils/ui/book_format_icon.dart';
import 'package:otzaria/utils/ui/editable_focus.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';

// ── קבועים ────────────────────────────────────────────────────────────────────

/// רוחב מינימלי להצגת LibraryDafYomi בשורה הראשית (לא בשורה שניה)
const double _kDafYomiInlineMinWidth = 820.0;

/// דיבאונס לגלילה (ms) — מונע rebuild חוזר
const int _kScrollDebounceMs = 100;

/// דיבאונס לחיפוש ספרים — מונע הרצת חיפוש כבד על כל אות.
const Duration _kLibrarySearchDebounceDuration = Duration(milliseconds: 250);

enum _LibraryListItemStyle { root, grouped, search }

/// מעל מספר זה של שורות נראות, עץ הקטגוריות משוטח ומרונדר וירטואלית
/// (כמו ב-TOC) — מתחתיו נשמר העץ המקונן עם אנימציות ההרחבה.
const int _kLibraryTreeFlattenThreshold = 500;

/// הזחה לכל רמה של תיקייה מקוננת ושל ספר בתוכה בתצוגת הרשימה: 18, ובמצומצם
/// 12.
const double _kTreeIndent = 18;
const double _kCompactTreeIndent = AppTokens.spaceSMD;

/// מכסת הספרים המוצגים לקטגוריה; מעבר לה מופיעה שורת "הצג עוד".
const int _kCategoryBooksCap = 500;

/// מכסת הספרים ברשת תוצאות החיפוש.
const int _kSearchGridBooksCap = 100;

/// הסמל בכפתור עדכון הספרייה. מצב מנותק מקבל סמל משלו — כך המשתמש יודע
/// שהעדכון לא רץ, בלי הודעת שגיאה קופצת שאין לו מה לעשות איתה.
@visibleForTesting
IconData libraryUpdateButtonIcon(LibraryUpdateStatus status) =>
    switch (status) {
      LibraryUpdateStatus.completed => FluentIcons.checkmark_circle_24_regular,
      LibraryUpdateStatus.disconnected => FluentIcons.cloud_off_24_regular,
      LibraryUpdateStatus.error => FluentIcons.error_circle_24_regular,
      _ => FluentIcons.arrow_sync_24_regular,
    };

/// התיאור (tooltip) של כפתור עדכון הספרייה, וגם מצב העדכון במסך צורת הדף.
String libraryUpdateButtonTooltip(LibraryUpdateState state) =>
    switch (state.status) {
      LibraryUpdateStatus.completed =>
        state.hasUpdate ? 'העדכון הושלם' : 'הספרייה מעודכנת',
      LibraryUpdateStatus.error => 'שגיאה בעדכון - לחץ לנסות שוב',
      LibraryUpdateStatus.disconnected => '${state.message} - לחץ לנסות שוב',
      LibraryUpdateStatus.needsFullConfirmation => state.message,
      LibraryUpdateStatus.needsRouteChoice => state.message,
      LibraryUpdateStatus.blocked when !state.isUnsupportedByAppVersion =>
        state.message,
      _ when state.isBusy => state.message,
      _ => 'עדכון ספרייה',
    };

/// האם לחיצה על הכפתור מנקה את המצב הקודם במקום להתחיל עדכון. מצב מנותק
/// מתחיל ניסיון חדש מיד — אין הודעה שצריך לנקות, ורק הרשת הייתה חסרה.
@visibleForTesting
bool libraryUpdateButtonResets(LibraryUpdateStatus status) =>
    status == LibraryUpdateStatus.completed ||
    status == LibraryUpdateStatus.error ||
    status == LibraryUpdateStatus.blocked;

/// פוקוס אוטומטי לשדה החיפוש נוח עם מקלדת פיזית; במכשיר מגע הוא פותח את
/// המקלדת הווירטואלית בכל כניסה למסך (issue #1317).
bool shouldAutofocusLibrarySearch(TargetPlatform platform) =>
    platform != TargetPlatform.android && platform != TargetPlatform.iOS;

/// פעולת לחצני "חזור"/"בית" במצב "אין תוצאות".
enum LibraryEmptyStateAction {
  /// אין טקסט חיפוש — ניווט רגיל בתיקיות.
  navigate,

  /// ניווט שמשמר את הטקסט ומריץ אותו מחדש בהיקף הרחב יותר.
  navigateKeepingSearch,

  /// אין היקף רחב יותר לנסות בו — איפוס החיפוש והחזרת עץ הספרייה.
  resetSearch,
}

/// [inSubCategory] — האם החיפוש נעשה בתת-תיקייה, שאז התיקייה שמעליה היא
/// היקף רחב יותר לאותו טקסט. בתיקייה הראשית אין היקף כזה.
@visibleForTesting
LibraryEmptyStateAction libraryEmptyStateAction({
  required bool hasSearchText,
  required bool inSubCategory,
}) {
  if (!hasSearchText) return LibraryEmptyStateAction.navigate;
  return inSubCategory
      ? LibraryEmptyStateAction.navigateKeepingSearch
      : LibraryEmptyStateAction.resetSearch;
}

enum FlatLibraryRowKind { categoryHeader, book, rootBook, showMore }

/// שורה בעץ הספרייה המשוטח. דגלי הקצוות משחזרים את מראה הכרטיס של
/// [ExpandableCard] ברמה העליונה (פינות מעוגלות ורווח בין קבוצות).
@visibleForTesting
class FlatLibraryRow {
  final FlatLibraryRowKind kind;
  final Category? category;
  final Book? book;
  final List<Book>? showMoreBooks;
  final int level;

  /// נתיב הקטגוריה המכילה — מבדיל בין שורות זהות תחת הורים שונים (keys).
  final String parentPath;
  final bool isGroupStart;
  bool isGroupEnd = false;

  FlatLibraryRow({
    required this.kind,
    required this.level,
    required this.parentPath,
    this.category,
    this.book,
    this.showMoreBooks,
    this.isGroupStart = false,
  });
}

/// משטח את הצמתים הנראים בעץ הספרייה (לפי [expandedPaths]) לרשימת שורות —
/// אותו סדר ואותם גבולות (מכסה + "הצג עוד") כמו העץ המקונן.
@visibleForTesting
List<FlatLibraryRow> buildFlatLibraryRows({
  required Category category,
  required Set<String> expandedPaths,
  BookSortOrder bookSortOrder = BookSortOrder.catalog,
  Map<Book, int> deathYears = const {},
}) {
  final rows = <FlatLibraryRow>[];

  void collect(Category current, int level) {
    final shelf = libraryShelfOrder(
      current,
      order: bookSortOrder,
      deathYearOf: (book) => deathYears[book],
    );
    final orderedBooks = shelf.books;

    // ספר מוביל נספר במכסה כמו כל ספר, ו"הצג עוד" מכיל את כולם בסדר התצוגה.
    var shownBooks = 0;
    void addBook(Book book) {
      if (shownBooks++ >= _kCategoryBooksCap) return;
      rows.add(
        FlatLibraryRow(
          kind: level == 0
              ? FlatLibraryRowKind.rootBook
              : FlatLibraryRowKind.book,
          book: book,
          level: level,
          parentPath: current.path,
        ),
      );
    }

    shelf.leadingBooks.forEach(addBook);
    for (final sub in shelf.subCategories) {
      rows.add(
        FlatLibraryRow(
          kind: FlatLibraryRowKind.categoryHeader,
          category: sub,
          level: level,
          parentPath: current.path,
          isGroupStart: level == 0,
        ),
      );
      if (expandedPaths.contains(sub.path)) {
        collect(sub, level + 1);
      }
      if (level == 0) {
        rows.last.isGroupEnd = true;
      }
    }
    shelf.trailingBooks.forEach(addBook);
    if (orderedBooks.length > _kCategoryBooksCap) {
      rows.add(
        FlatLibraryRow(
          kind: FlatLibraryRowKind.showMore,
          showMoreBooks: orderedBooks,
          level: level,
          parentPath: current.path,
        ),
      );
    }
  }

  collect(category, 0);
  return rows;
}

/// רוחב המסך המזערי שבו יש מקום לחלונית התצוגה המקדימה לצד רשת הספרים.
/// אותו סף שבו הספרייה מצמצמת את כפתורי הניווט שלה.
const double kLibraryPreviewMinScreenWidth = LayoutBreakpoints.compact;

/// האם חלונית התצוגה המקדימה פעילה. מתחת ל-[kLibraryPreviewMinScreenWidth]
/// היא הייתה נפרשת כשכבה שמכסה את הספרייה וחוסמת אותה, ולכן שם היא כבויה
/// והקשה על ספר פותחת אותו לקריאה במקום לבחור אותו לתצוגה.
@visibleForTesting
bool libraryPreviewPaneEnabled({
  required double screenWidth,
  required bool preferenceEnabled,
}) => preferenceEnabled && screenWidth >= kLibraryPreviewMinScreenWidth;

/// מחשב רוחב תקין לחלונית התצוגה המקדימה לפי הרוחב הפנוי בספרייה.
@visibleForTesting
({double paneWidth, double minPaneWidth, double maxPaneWidth})
calculateLibraryPreviewPaneWidths({
  required double availableWidth,
  required String viewMode,
  double? paneWidthOverride,
}) {
  const spec = SidePaneSpecs.libraryPreview;
  final minPaneWidth = min(spec.minPaneWidth, max(0.0, availableWidth));
  final previewWidth = viewMode == 'list'
      ? availableWidth * spec.defaultPaneFractionList!
      : availableWidth * spec.defaultPaneFraction!;
  final maxPaneWidth = max(
    minPaneWidth,
    availableWidth - spec.dragLeavesForMain!,
  );
  final paneWidth = (paneWidthOverride ?? previewWidth)
      .clamp(minPaneWidth, maxPaneWidth)
      .toDouble();

  return (
    paneWidth: paneWidth,
    minPaneWidth: minPaneWidth,
    maxPaneWidth: maxPaneWidth,
  );
}

/// הפעולה שמקש Backspace מבצע בספרייה.
enum LibraryBackspaceAction { none, navigateUp, clearSearch }

/// מכריע מה Backspace עושה לפי מצב הפוקוס והחיפוש: בשדה טקסט המקש נשאר
/// מחיקת תו, למעט שדה החיפוש של הספרייה כשהוא ריק — אז עולים תיקייה.
@visibleForTesting
LibraryBackspaceAction resolveLibraryBackspaceAction({
  required bool isEditableTextFocused,
  required bool isLibrarySearchFocused,
  required bool isSearchTextEmpty,
}) {
  if (isEditableTextFocused) {
    return isLibrarySearchFocused && isSearchTextEmpty
        ? LibraryBackspaceAction.navigateUp
        : LibraryBackspaceAction.none;
  }
  // הפוקוס על כרטיס/רכיב אחר: חיפוש פעיל נסגר תחילה, אחרת עולים תיקייה.
  return isSearchTextEmpty
      ? LibraryBackspaceAction.navigateUp
      : LibraryBackspaceAction.clearSearch;
}

/// האם התצוגה המקדימה מראה משהו אחר מהתיקייה הנוכחית (תיקייה שנבחרה בלחיצה
/// אחת, או ספר). בתוצאות חיפוש הספר שנבחר הוא התוצאה עצמה, ואין לאן לחזור.
@visibleForTesting
bool libraryPreviewCanReturnToCurrent(LibraryState state) =>
    state.currentCategory != null &&
    state.searchResults == null &&
    state.previewCategory != state.currentCategory;

/// נתיב האב של קטגוריה לתצוגה בתוצאות ('תנך, ראשונים'); ריק לקטגוריית שורש.
/// [Library] היא ההורה של עצמה — בלי בדיקת הזהות הטיפוס למעלה לא מסתיים.
@visibleForTesting
String categoryParentPath(Category category) {
  final parts = <String>[];
  for (
    var c = category.parent;
    c != null && c.parent != null && !identical(c, c.parent);
    c = c.parent
  ) {
    parts.insert(0, c.title);
  }
  return parts.join(', ');
}

// ─────────────────────────────────────────────────────────────────────────────

/// נתיב הקטגוריה כפי שתוספים מצהירים עליו ב-`libraryBooks`: שמות מהשורש,
/// מופרדים בפסיק ורווח; ריק בשורש הספרייה.
@visibleForTesting
String pluginCategoryPath(Category? category, {required Category? root}) =>
    category == null || identical(category, root)
    ? ''
    : category.displayPath.substring(1).replaceAll('/', ', ');

/// "נסה שוב" במסכי הכישלון של הספרייה (שגיאת טעינה, ואין נתוני ספרייה).
Widget _retryLoadAction(BuildContext context) => ActionButton.recommended(
  text: context.settingsText('נסה שוב'),
  icon: FluentIcons.arrow_clockwise_24_regular,
  onPressed: () => context.read<LibraryBloc>().add(const RefreshLibrary()),
);

class LibraryBrowser extends StatefulWidget {
  final BookChronologyRepository? chronologyRepository;

  const LibraryBrowser({super.key, this.chronologyRepository});

  @override
  State<LibraryBrowser> createState() => _LibraryBrowserState();
}

final _libraryBrowserKeys = Expando<GlobalKey<State<LibraryBrowser>>>();

extension LibraryBrowserKeyX on AppWindowKeys {
  /// מפתח הספרייה של החלון. נוצר בגישה הראשונה וקבוע לחיי ה-[AppWindowKeys].
  GlobalKey<State<LibraryBrowser>> get libraryBrowser =>
      _libraryBrowserKeys[this] ??= GlobalKey<State<LibraryBrowser>>();
}

class _LibraryBrowserState extends State<LibraryBrowser>
    with AutomaticKeepAliveClientMixin, TickerProviderStateMixin {
  @override
  bool get wantKeepAlive => true;

  final FocusNode _libraryFocusNode = FocusNode();
  final FocusNode _firstGridItemFocusNode = FocusNode();
  final ScrollController _categoryGridController = ScrollController();
  final GlobalKey _tourLibraryKey = GlobalKey();
  final GlobalKey _tourLibrarySearchKey = GlobalKey();
  final GlobalKey _tourBookCardKey = GlobalKey();
  final Map<String, GlobalKey> _tourCategoryKeys = {};
  Book? _tourPreviewBook;
  Rect? _lastTourBookCardRect;
  final Set<String> _expandedCategories = {};
  Library? _chronologyLibrary;
  Map<Book, int> _deathYears = const {};
  int _chronologyRequest = 0;

  Future<void> _refreshChronology() async {
    final request = ++_chronologyRequest;
    final library = context.read<LibraryBloc>().state.library;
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
        !identical(library, context.read<LibraryBloc>().state.library)) {
      return;
    }
    setState(() => _deathYears = years);
  }

  /// סדר התצוגה של [category] לפי הגדרת המיון ([libraryShelfOrder]).
  ShelfOrder _shelfOrder(Category category) => libraryShelfOrder(
    category,
    order: context.read<SettingsBloc>().state.bookSortOrder,
    deathYearOf: (book) => _deathYears[book],
  );

  /// ספרים שנבחרו לפתיחה בבת אחת (Ctrl/Cmd/Shift+לחיצה); נפרד מהתצוגה המקדימה.
  final _selection = LibraryBookSelection();
  bool _escapeHandlerRegistered = false;
  final _settingsPanelOpen = ValueNotifier<bool>(false);
  LibraryNavigationHistory get _history =>
      context.read<LibraryBloc>().navigationHistory;

  final _reloadRequestId = ValueNotifier<int?>(null);
  bool _reportHebrewBooksAfterReload = false;
  double? _previewPaneWidthOverride;
  late final ValueNotifier<double> _topBarTotalHeight;

  /// שולט בנראות השורה השניה — מוגן מפני flicker ע"י debounce ב-AppTopBar
  late final ValueNotifier<bool> _secondaryRowVisible;

  /// דיבאונס timer לגלילה — מונע setState חוזר בכל scroll event
  Timer? _scrollDebounce;
  Timer? _searchDebounce;
  bool _pendingKeepPreview = false;
  bool _lastScrollVisible = true;

  // רק המצב הריק מציג את טקסט החיפוש; בלעדיו הקלדה לא בונה מחדש את התוכן.
  bool _showsEmptyState = false;

  /// חלון נמוך (טלפון לרוחב): שם התצוגה המקדימה סגורה עד שהמשתמש פותח אותה,
  /// ובחירה שם נשמרת בנפרד (ss5).
  bool get _isShortWindow => WindowClass.isShortOf(context);

  bool _isPreviewPanelVisible(SettingsState s) => libraryPreviewPaneEnabled(
    screenWidth: MediaQuery.sizeOf(context).width,
    preferenceEnabled: s.libraryShowPreviewFor(isShortWindow: _isShortWindow),
  );

  void _openSettingsPanel() => _settingsPanelOpen.value = true;

  void _closeSettingsPanel() => _settingsPanelOpen.value = false;

  void _setPreviewPanel(bool show) {
    context.read<SettingsBloc>().add(
      UpdateLibraryShowPreview(show, shortWindow: _isShortWindow),
    );
  }

  void _showPreviewPanel(SettingsState s) => _setPreviewPanel(true);

  void _hidePreviewPanel(SettingsState s) => _setPreviewPanel(false);

  /// מחזיר את התצוגה המקדימה לתיקייה הנוכחית; false כשאין מה להחזיר.
  bool _returnPreviewToCurrent() {
    final libraryState = context.read<LibraryBloc>().state;
    if (!_isPreviewPanelVisible(context.read<SettingsBloc>().state) ||
        !libraryPreviewCanReturnToCurrent(libraryState)) {
      return false;
    }
    context.read<LibraryBloc>().add(
      SelectCategoryForPreview(libraryState.currentCategory!),
    );
    return true;
  }

  void _togglePreviewPanel(SettingsState s) =>
      _setPreviewPanel(!s.libraryShowPreviewFor(isShortWindow: _isShortWindow));

  @override
  void initState() {
    super.initState();
    _secondaryRowVisible = ValueNotifier<bool>(true);
    _topBarTotalHeight = ValueNotifier<double>(0);
    context.read<LibraryBloc>().add(LoadLibrary());
    _refreshChronology();
    _selection.addListener(_syncSelectionEscapeHandler);
    final pluginBooks = PluginLibraryBooksRegistry.instance;
    pluginBooks.addListener(_onPluginBooksChanged);
    pluginBooks.sourceFilter.addListener(_onPluginBooksChanged);
    _focusRepository = context.read<FocusRepository>()
      ..registerLibraryHomeHandler(_onLibraryHomeRequested);
  }

  late final FocusRepository _focusRepository;

  /// קיצור "בית הספרייה" — אותה פעולה כמו כפתור הבית.
  void _onLibraryHomeRequested() {
    if (mounted) navigateHome();
  }

  @override
  void deactivate() {
    _settingsPanelOpen.value = false;
    super.deactivate();
  }

  @override
  void dispose() {
    final pluginBooks = PluginLibraryBooksRegistry.instance;
    pluginBooks.removeListener(_onPluginBooksChanged);
    pluginBooks.sourceFilter.removeListener(_onPluginBooksChanged);
    _focusRepository.unregisterLibraryHomeHandler(_onLibraryHomeRequested);
    _libraryFocusNode.dispose();
    _firstGridItemFocusNode.dispose();
    _categoryGridController.dispose();
    _scrollDebounce?.cancel();
    _searchDebounce?.cancel();
    _secondaryRowVisible.dispose();
    _topBarTotalHeight.dispose();
    _settingsPanelOpen.dispose();
    _reloadRequestId.dispose();
    _selection.dispose();
    if (_escapeHandlerRegistered) {
      HardwareKeyboard.instance.removeHandler(_handleSelectionEscape);
    }
    super.dispose();
  }

  // ── גלילה עם דיבאונס ─────────────────────────────────────────────────────

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification is! ScrollUpdateNotification) return false;

    // מוצג רק בראש הרשימה — לא לפי כיוון הגלילה, אחרת כל תנועה כלפי מעלה
    // באמצע הרשימה הייתה מחזירה את השורה השנייה.
    final atTop = notification.metrics.pixels <= 8;
    if (atTop == _lastScrollVisible) return false;

    _lastScrollVisible = atTop;
    _scrollDebounce?.cancel();
    _scrollDebounce = Timer(
      const Duration(milliseconds: _kScrollDebounceMs),
      () {
        if (mounted) _secondaryRowVisible.value = atTop;
      },
    );
    return false;
  }

  // ── build ────────────────────────────────────────────────────────────────

  void closeTransientPanels() {
    _settingsPanelOpen.value = false;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return LibraryHistoryNavigator(
      onNavigate: _refocusSearchBar,
      child: _buildScaffold(context),
    );
  }

  Future<void> _handleLibraryLoaded() async {
    await context.read<NavigationBloc>().refreshLibrary();
    if (!mounted) return;
    context.read<LibraryBloc>().add(RefreshLibrary());
  }

  Widget _buildScaffold(BuildContext context) {
    return MultiBlocListener(
      listeners: [
        BlocListener<LibraryBloc, LibraryState>(
          listenWhen: (previous, current) =>
              current.activeAuthorFilter != null &&
              previous.activeAuthorFilter != current.activeAuthorFilter,
          listener: (_, _) => _resetSearchForAuthorView(),
        ),
        BlocListener<LibraryBloc, LibraryState>(
          listenWhen: (previous, current) =>
              !identical(previous.library, current.library),
          listener: (_, _) => _refreshChronology(),
        ),
        BlocListener<SettingsBloc, SettingsState>(
          listenWhen: (previous, current) =>
              previous.bookSortOrder != current.bookSortOrder,
          listener: (_, _) => _refreshChronology(),
        ),
        // רענון או הסתרה בונים מופעי ספר חדשים; הבחירה עוברת אליהם, וספר שנמחק
        // יוצא ממנה.
        BlocListener<LibraryBloc, LibraryState>(
          listenWhen: (p, c) => p.library != c.library && _selection.isNotEmpty,
          listener: (_, state) async {
            var localHebrewBooks = const <Book>[];
            if (_selection.books.any(
              (book) =>
                  book is PdfBook &&
                  book.source.isOfficial &&
                  (book.externalLibraryId?.startsWith('hb:') ?? false),
            )) {
              try {
                localHebrewBooks =
                    await DataRepository.instance.localHebrewBooks;
              } catch (error, stackTrace) {
                debugPrint(
                  'Library selection refresh failed: $error\n$stackTrace',
                );
                return;
              }
            }
            if (!mounted) return;
            if (!identical(
              state.library,
              this.context.read<LibraryBloc>().state.library,
            )) {
              return;
            }
            final books = {
              for (final book
                  in (state.library?.getIndexableBooks() ?? <Book>[])
                      .followedBy(localHebrewBooks))
                (bookIdentity(book), book.externalLibraryId): book,
            };
            _selection.reconcile(
              (book) => books[(bookIdentity(book), book.externalLibraryId)],
            );
          },
        ),
        BlocListener<LibraryBloc, LibraryState>(
          listenWhen: (previous, current) =>
              current.error == null &&
              LibraryState.reloadCompleted(previous, current),
          listener: (context, state) {
            if (state.authorFilter == null || state.searchResults == null) {
              context.read<LibraryBloc>().add(
                SelectCategoryForPreview(
                  state.currentCategory ?? state.library!,
                ),
              );
            }
          },
        ),
        BlocListener<LibraryBloc, LibraryState>(
          listenWhen: (_, state) {
            final requestId = _reloadRequestId.value;
            return requestId != null &&
                LibraryState.refreshRequestSettled(state, requestId);
          },
          listener: (_, state) {
            final requestId = _reloadRequestId.value;
            final didRefresh =
                state.completedRefreshRequestIds?.contains(requestId) == true;
            if (_reportHebrewBooksAfterReload && didRefresh) {
              unawaited(_reportUnrecognizedHebrewBooks());
            }
            _reloadRequestId.value = null;
          },
        ),
        BlocListener<CustomFoldersBloc, CustomFoldersState>(
          listenWhen: (_, state) =>
              state.completedScan != null &&
              state.completedScan?.requestId == _reloadRequestId.value,
          listener: (_, state) {
            final scan = state.completedScan!;
            _reportHebrewBooksAfterReload =
                scan.isSuccess && scan.errors.isEmpty;
            if (!scan.isSuccess) {
              UiSnack.showError(SettingsMessages.customFolderSyncFailed);
              _reloadRequestId.value = null;
            } else if (scan.errors.isNotEmpty) {
              UiSnack.showError(
                SettingsMessages.customFolderScanErrors(scan.errors),
              );
            }
          },
        ),
        BlocListener<SettingsBloc, SettingsState>(
          listenWhen: (p, c) =>
              p.showExternalBooks != c.showExternalBooks ||
              p.showHebrewBooks != c.showHebrewBooks ||
              p.showLocalHebrewBooks != c.showLocalHebrewBooks ||
              p.showOtzarHachochma != c.showOtzarHachochma,
          listener: (ctx, s) {
            final q = ctx.read<LibraryBloc>().state.searchQuery;
            if (q != null && q.trim().length >= 3) _searchWithSettings(ctx, s);
          },
        ),
      ],
      child: BlocBuilder<SettingsBloc, SettingsState>(
        builder: (context, settingsState) {
          return BlocBuilder<LibraryBloc, LibraryState>(
            buildWhen: (p, c) =>
                p.isLoading != c.isLoading ||
                p.error != c.error ||
                p.library != c.library ||
                p.currentCategory != c.currentCategory ||
                p.searchResults != c.searchResults ||
                p.searchCategoryResults != c.searchCategoryResults ||
                (_showsEmptyState && p.searchQuery != c.searchQuery) ||
                p.selectedTopics != c.selectedTopics ||
                p.searchScope != c.searchScope ||
                p.selectedMatchFilters != c.selectedMatchFilters,
            builder: (context, state) {
              if (state.error != null) {
                return OtzariaErrorState(
                  title: CommonMessages.loadFailed,
                  details: state.error,
                  actions: [_retryLoadAction(context)],
                );
              }
              if (state.library == null && !state.isLoading) {
                return OtzariaErrorState(
                  title: CommonMessages.noLibraryData,
                  icon: OtzariaIcons.library_exclamation_24_regular,
                  actions: [_retryLoadAction(context)],
                );
              }

              return Stack(
                key: _tourLibraryKey,
                children: [
                  Focus(
                    focusNode: _libraryFocusNode,
                    skipTraversal: true,
                    onKeyEvent: (node, event) =>
                        _handleLibraryKey(event, state, settingsState),
                    child: Scaffold(
                      backgroundColor: AppSurfaces.panelBackground(context),
                      body: LayoutBuilder(
                        builder: (ctx, constraints) {
                          // האם יש מספיק מקום ל-DafYomi בשורה הראשית?
                          final dafYomiInline =
                              constraints.maxWidth >= _kDafYomiInlineMinWidth;
                          final isCompact = AppDensity.of(context).isCompact;

                          // גובה הסרגל הראשי (קבוע) — ממנו נגזר ה-padding התחתון
                          final primaryBarH = AppTopBar.barHeight(isCompact);

                          // גובה השורה השניה המקסימלי משמש כ-fallback לפני שיש
                          // מדידה בפועל מה-AppTopBar.
                          const double kSecondaryRowMaxH = 52.0;
                          final hasSecondaryRow = !dafYomiInline;
                          final topPad = hasSecondaryRow
                              ? primaryBarH + kSecondaryRowMaxH
                              : primaryBarH;

                          // Stack: תוכן מאחורה עם padding קבוע, סרגל צף מעל
                          // כך הסרגל לא גורם ל-reflow של ה-ScrollView בגלילה.
                          return Stack(
                            children: [
                              Positioned.fill(
                                child: ValueListenableBuilder<double>(
                                  valueListenable: _topBarTotalHeight,
                                  builder: (context, topBarHeight, child) {
                                    final effectiveTopPad = topBarHeight > 0
                                        ? topBarHeight
                                        : topPad;
                                    return AnimatedPadding(
                                      duration: AppMotion.duration(
                                        context,
                                        AppTokens.animPanelOpacity,
                                      ),
                                      curve: Curves.easeOut,
                                      padding: EdgeInsets.only(
                                        top: effectiveTopPad,
                                      ),
                                      child: child,
                                    );
                                  },
                                  child:
                                      NotificationListener<ScrollNotification>(
                                        onNotification:
                                            _handleScrollNotification,
                                        child: _buildBodyRow(
                                          ctx,
                                          state,
                                          settingsState,
                                        ),
                                      ),
                                ),
                              ),
                              Positioned(
                                top: 0,
                                left: 0,
                                right: 0,
                                child: _buildAppTopBar(
                                  ctx,
                                  state,
                                  settingsState,
                                  dafYomiInline: dafYomiInline,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                  ValueListenableBuilder<double>(
                    valueListenable: _topBarTotalHeight,
                    builder: (context, topBarHeight, _) {
                      return ValueListenableBuilder<bool>(
                        valueListenable: _settingsPanelOpen,
                        builder: (context, isOpen, _) {
                          return Positioned.fill(
                            top: topBarHeight,
                            child: _buildSettingsOverlay(context, isOpen),
                          );
                        },
                      );
                    },
                  ),
                  // גם בזמן סריקת התיקיות שקודמת לרענון ידני.
                  ValueListenableBuilder<int?>(
                    valueListenable: _reloadRequestId,
                    builder: (context, requestId, _) =>
                        state.isLoading || requestId != null
                        ? _buildLoadingOverlay(context)
                        : const SizedBox.shrink(),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  // ── AppTopBar ─────────────────────────────────────────────────────────────

  Widget _buildAppTopBar(
    BuildContext context,
    LibraryState state,
    SettingsState settingsState, {
    required bool dafYomiInline,
  }) {
    final isCompact = AppDensity.of(context).isCompact;
    final isLibraryEmpty = context.select<NavigationBloc, bool>(
      (b) => b.state.isLibraryEmpty,
    );
    final previewSelected =
        !isLibraryEmpty && _isPreviewPanelVisible(settingsState);

    // ── Trailing items ────────────────────────────────────────────────────
    final trailingItems = <AppTopBarItem>[];

    // LibraryDafYomi (תאריך + דף יומי): בשורה הראשית כשיש מקום, אחרת בשורה שניה
    if (dafYomiInline) {
      trailingItems.add(
        AppTopBarItem(
          widget: LibraryDafYomi(
            dafEnabled: !isLibraryEmpty,
            onDafYomiTap: (tractate, daf) =>
                openDafYomiBook(context, tractate, ' $daf.'),
          ),
        ),
      );
    }

    trailingItems.addAll([
      if (MediaQuery.sizeOf(context).width >= kLibraryPreviewMinScreenWidth)
        AppTopBarItem(
          dividerBefore: true,
          widget: BarButton.icon(
            compact: isCompact,
            tooltip: previewSelected
                ? context.settingsText('הסתר תצוגה מקדימה')
                : context.settingsText('הצג תצוגה מקדימה'),
            icon: previewSelected
                ? FluentIcons.eye_24_filled
                : FluentIcons.eye_24_regular,
            selected: previewSelected,
            // אין ספרייה — אין תצוגה מקדימה, לכן הכפתור מושבת.
            onPressed: isLibraryEmpty
                ? null
                : () => _togglePreviewPanel(context.read<SettingsBloc>().state),
          ),
        ),
      AppTopBarItem(
        widget: ValueListenableBuilder<bool>(
          valueListenable: _settingsPanelOpen,
          builder: (context, isOpen, _) => BarButton.icon(
            compact: isCompact,
            tooltip: isOpen
                ? context.settingsText('סגור הגדרות ספרייה')
                : context.settingsText('הגדרות ספרייה'),
            icon: isOpen
                ? FluentIcons.settings_24_filled
                : FluentIcons.settings_24_regular,
            selected: isOpen,
            onPressed: isOpen ? _closeSettingsPanel : _openSettingsPanel,
          ),
        ),
      ),
    ]);

    // ── Secondary row ─────────────────────────────────────────────────────
    final secondaryRow = _buildSecondaryRow(
      context,
      settingsState,
      showDafYomi: !dafYomiInline,
      isLibraryEmpty: isLibraryEmpty,
    );

    return AppTopBar(
      totalHeightNotifier: _topBarTotalHeight,
      scrollDebounceMs: _kScrollDebounceMs,
      secondaryRowVisible: secondaryRow != null ? _secondaryRowVisible : null,
      leadingItems: [
        AppTopBarItem(
          widget: ListenableBuilder(
            listenable: _history,
            builder: (context, _) => _buildNavActions(
              context,
              state,
              settingsState,
              isLibraryEmpty: isLibraryEmpty,
            ),
          ),
        ),
      ],
      center: _buildSearchBar(state, isCompact),
      trailingItems: trailingItems,
      secondaryRow: secondaryRow,
    );
  }

  // ── Secondary row ─────────────────────────────────────────────────────────

  Widget? _buildSecondaryRow(
    BuildContext context,
    SettingsState settingsState, {
    required bool showDafYomi,
    required bool isLibraryEmpty,
  }) {
    final cs = Theme.of(context).colorScheme;

    final children = <Widget>[];

    if (showDafYomi) {
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Center(
            child: LibraryDafYomi(
              dafEnabled: !isLibraryEmpty,
              onDafYomiTap: (tractate, daf) =>
                  openDafYomiBook(context, tractate, ' $daf.'),
            ),
          ),
        ),
      );
    }

    if (children.isEmpty) return null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(
          height: 1,
          thickness: 1,
          color: cs.outline.withValues(alpha: 0.15),
        ),
        ...children,
      ],
    );
  }

  // ── Nav actions ──────────────────────────────────────────────────────────

  Widget _buildNavActions(
    BuildContext context,
    LibraryState state,
    SettingsState settingsState, {
    required bool isLibraryEmpty,
  }) {
    final isCompact = AppDensity.of(context).isCompact;
    final screenWidth = MediaQuery.of(context).size.width;

    const twoButtonsBelow = 400.0, fourButtonsBelow = 800.0;
    final maxButtons = screenWidth < twoButtonsBelow
        ? 2
        : screenWidth < LayoutBreakpoints.compact
        ? 3
        : screenWidth < fourButtonsBelow
        ? 4
        : 6;

    return ResponsiveActionBar(
      key: ValueKey('action-bar-offline-${settingsState.isOfflineMode}'),
      actions: _buildPrioritizedActions(
        context,
        state,
        settingsState,
        isCompact,
        isLibraryEmpty: isLibraryEmpty,
      ),
      alwaysInMenu: const [],
      originalOrder: _buildOriginalOrderActions(
        context,
        state,
        settingsState,
        isCompact,
        isLibraryEmpty: isLibraryEmpty,
      ),
      maxVisibleButtons: maxButtons,
      overflowOnRight: true,
    );
  }

  // ── Deep link from search bar ─────────────────────────────────────────────

  /// בודק אם מחרוזת היא קישור נתמך וניתן לפענוח (otzaria://,
  /// kitveihakodeshapp://).
  static bool _isDeepLinkText(String text) =>
      ExternalUriRouter.isDeepLinkText(text);

  /// בודק אם הטקסט שהוגש הוא קישור נתמך ומנתב אותו.
  /// מחזיר true אם הטקסט טופל כקישור (ואז שדה החיפוש מנוקה).
  /// השדה מנוקה רק לאחר אימות הצלחת הטיפול — אם הקישור תקין תחבירית אך
  /// ה-bookId לא קיים בספרייה, השדה נשאר עם הטקסט שהמשתמש הדביק.
  Future<bool> _tryHandleDeepLink(BuildContext context, String text) async {
    if (!_isDeepLinkText(text)) return false;

    final uri = Uri.tryParse(text.trim())!;
    final normalized = ExternalUriRouter.normalizeUri(uri) ?? uri;

    // מעבירים את הטיפול ל-MainWindowScreenState שמכיל את כל הלוגיקה. רק אם
    // ההחזרה היא true (הספר אומת ונפתח) ננקה את שדה החיפוש.
    final libraryBloc = context.read<LibraryBloc>();
    final focusRepository = context.read<FocusRepository>();

    final handled =
        await AppWindowKeys.of(context).mainWindowScreen.currentState
            ?.handleInternalDeepLink(normalized.toString()) ??
        false;

    if (handled) {
      focusRepository.librarySearchController.clear();
      libraryBloc.add(const UpdateSearchQuery(''));
      libraryBloc.add(const SearchBooks());
    }
    return handled;
  }

  // ── Search bar ────────────────────────────────────────────────────────────

  /// מקלדת בשדה החיפוש: Esc משחרר את הפוקוס, Tab/חץ-מטה נכנסים לרשת הספרים
  /// תמיד, וימינה/שמאלה רק כשהשדה ריק — עם טקסט הם נשארים תזוזת סמן רגילה.
  KeyEventResult _handleSearchFieldKey(
    KeyEvent event,
    LibraryState state,
    BuildContext fieldContext,
  ) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape &&
        event is KeyDownEvent &&
        ModalRoute.isCurrentOf(fieldContext) != false) {
      // העברת הפוקוס בסוף האירוע שומרת על קיצורי הספרייה ועל המשך העברת Esc.
      _libraryFocusNode.requestFocus();
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.tab) {
      if (!_focusFirstGridItem(state)) {
        FocusScope.of(fieldContext).nextFocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _focusFirstGridItem(state);
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight) &&
        context.read<FocusRepository>().librarySearchController.text.isEmpty) {
      return _focusFirstGridItem(state)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  Widget _buildSearchBar(LibraryState state, bool isCompact) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      builder: (context, settingsState) {
        final focusRepository = context.read<FocusRepository>();
        return Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (node, event) =>
              _handleSearchFieldKey(event, state, context),
          child: KeyedSubtree(
            key: _tourLibrarySearchKey,
            child: AppTopBarField(
              child: OtzariaSearchField(
                icon: OtzariaIcons.search_in_library_24_regular,
                controller: focusRepository.librarySearchController,
                focusNode: focusRepository.librarySearchFocusNode,
                autofocus: shouldAutofocusLibrarySearch(defaultTargetPlatform),
                slim: isCompact,
                hintText: context.settingsText(
                  'איתור ספר או מחבר ב{category}',
                  args: {'category': state.currentCategory?.title ?? ''},
                ),
                compactHintText: context.settingsText('איתור ספר או מחבר'),
                maxWidth: isCompact ? 500 : 400,
                extraActions: PluginSearchFieldExtraActions(
                  PluginSearchField.library,
                  invocationContext: () {
                    final current = context.read<LibraryBloc>().state;
                    return {
                      PluginSearchFieldContext.categoryPathKey:
                          pluginCategoryPath(
                            current.currentCategory,
                            root: current.library,
                          ),
                    };
                  },
                  place: PluginFilterBook(
                    categoryPath: () => state.currentCategory?.path,
                  ),
                ),
                onChanged: (value) {
                  context.read<LibraryBloc>().add(UpdateSearchQuery(value));
                  context.read<LibraryBloc>().add(const SelectTopics([]));
                  _scheduleSearchWithSettings(context, settingsState);
                },
                onSubmitted: (value) async {
                  if (await _tryHandleDeepLink(context, value)) return;
                  if (!context.mounted) return;
                  if (_selection.isNotEmpty) {
                    await _openSelectedBooks();
                    return;
                  }
                  // Enter על תוצאה מסומנת פותח אותה; החיפוש כבר רץ בהקלדה (#4468).
                  final marked = _markedSearchResult(
                    context.read<LibraryBloc>().state,
                    settingsState,
                  );
                  if (marked != null) {
                    _openBookInReader(marked, marked is PdfBook ? 1 : 0);
                    return;
                  }
                  context.read<LibraryBloc>().add(const SelectTopics([]));
                  _scheduleSearchWithSettings(context, settingsState);
                },
                onClear: () {
                  _update(
                    context,
                    state,
                    settingsState,
                    restoreSearchFocus: true,
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  // ── Topics filter chips ───────────────────────────────────────────────────

  // סמן הזהות אינו מחזיק ספרים ודרכם ספרייה ישנה אחרי רענון וניקוי החיפוש.
  WeakReference<List<Book>>? _topicsSourceResults;
  List<String> _relevantTopicsCache = const [];

  Widget? _buildTopicFilterRow(BuildContext context, LibraryState state) {
    if (state.searchResults == null) return null;
    final author = state.authorFilter;
    if (author != null) {
      final density = AppDensity.of(context);
      return Padding(
        padding: EdgeInsets.symmetric(
          horizontal: density.spacing(AppTokens.spaceSM),
          vertical: density.spacing(AppTokens.spaceXS),
        ),
        child: Center(
          child: Chip(
            label: Text(
              context.settingsText('מחבר: {author}', args: {'author': author}),
            ),
            labelStyle: Theme.of(context).textTheme.labelSmall,
            deleteIcon: const Icon(
              FluentIcons.dismiss_24_regular,
              size: AppTokens.iconXS,
            ),
            deleteButtonTooltipMessage: context.settingsText('נקה סינון'),
            onDeleted: () {
              context.read<LibraryBloc>().add(const ShowAuthorBooks(null));
              _refocusSearchBar();
            },
          ),
        ),
      );
    }
    const categoryTopics = [
      'תנך',
      'מדרש',
      'משנה',
      'תלמוד בבלי',
      'תלמוד ירושלמי',
      'הלכה',
      'משנה תורה',
      'שולחן ערוך',
      'חסידות',
      'קבלה',
      'ספרי מוסר',
      'שות',
      'גאונים',
      'ראשונים',
      'אחרונים',
      'מחברי זמננו',
    ];
    if (!identical(state.searchResults, _topicsSourceResults?.target)) {
      _topicsSourceResults = WeakReference(state.searchResults!);
      final allTopics = _getAllTopics(state.searchResults!);
      _relevantTopicsCache = categoryTopics.where(allTopics.contains).toList();
    }
    final relevant = _relevantTopicsCache;
    if (relevant.isEmpty) return null;

    return _buildTopicsSelection<String>(
      items: relevant,
      selectedItems: state.selectedTopics ?? [],
      labelBuilder: (item) => item,
      onSelectionChanged: (list) {
        // צ׳יפי הקטגוריות מבוססים על כל התוצאות; הסינון לא מפעיל חיפוש מחדש.
        context.read<LibraryBloc>().add(SelectTopics(list));
        _refocusSearchBar();
      },
    );
  }

  Widget _buildTopicsSelection<T>({
    required List<T> items,
    required List<T> selectedItems,
    required String Function(T) labelBuilder,
    required ValueChanged<List<T>> onSelectionChanged,
  }) => FilterChipsSelector<T>(
    items: items,
    selectedItems: selectedItems,
    labelBuilder: labelBuilder,
    wrapAlignment: WrapAlignment.center,
    padding: EdgeInsets.symmetric(
      horizontal: AppDensity.of(context).spacing(AppTokens.spaceSM),
      vertical: AppDensity.of(context).spacing(AppTokens.spaceXS),
    ),
    onSelectionChanged: onSelectionChanged,
    chipBuilder: (context, item, isSelected) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
        child: Chip(
          label: Text(labelBuilder(item)),
          backgroundColor: isSelected ? colors.secondaryContainer : null,
          labelStyle: theme.textTheme.labelSmall?.copyWith(
            color: isSelected ? colors.onSecondaryContainer : null,
          ),
          labelPadding: EdgeInsets.zero,
        ),
      );
    },
  );

  Widget? _buildSearchScopeFilterRow(BuildContext context, LibraryState state) {
    if (state.searchResults == null || !state.searchScope.isActive) return null;
    final scope = state.searchScope;
    final bloc = context.read<LibraryBloc>();

    Widget chip(String label, VoidCallback clear) => Tooltip(
      message: label,
      child: Chip(
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        labelStyle: Theme.of(context).textTheme.labelSmall,
        deleteIcon: const Icon(
          FluentIcons.dismiss_24_regular,
          size: AppTokens.iconXS,
        ),
        deleteButtonTooltipMessage: context.settingsText('נקה סינון'),
        onDeleted: () {
          clear();
          _refocusSearchBar();
        },
      ),
    );

    final density = AppDensity.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: density.spacing(AppTokens.spaceSM),
        vertical: density.spacing(AppTokens.spaceXS),
      ),
      child: Center(
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: AppTokens.spaceSM,
          runSpacing: AppTokens.spaceXS,
          children: [
            if (scope.author case final author?)
              chip(
                context.settingsText(
                  'מחבר: {author}',
                  args: {'author': author},
                ),
                () => bloc.add(const SelectSearchAuthor(null)),
              ),
            if (scope.category case final category?)
              chip(
                context.settingsText(
                  'קטגוריה: {category}',
                  args: {'category': category.label},
                ),
                () => bloc.add(const SelectSearchCategory(null)),
              ),
          ],
        ),
      ),
    );
  }

  /// צמצום לפי ספר, סוג ההתאמה והנושאים נשארים ניתנים לביטול בנפרד; סוג
  /// ההתאמה והנושאים חולקים שורה אחת עם קו מפריד כשיש מקום (#6893).
  Widget? _buildResultFilters(BuildContext context, LibraryState state) {
    final match = _buildMatchFilterSelection(context, state);
    final topics = _buildTopicFilterRow(context, state);
    final rows = [
      ?_buildSearchScopeFilterRow(context, state),
      if (match != null && topics != null)
        LibraryFilterGroupsRow(first: match, second: topics)
      else
        ?(match ?? topics),
    ];
    if (rows.isEmpty) return null;
    return rows.length == 1 ? rows.single : Column(children: rows);
  }

  // מפת סוגי ההתאמה מתחלפת עם כל חיפוש, ולכן מזהה את התוצאות שנספרו.
  WeakReference<Map<Book, int>>? _matchCountsSource;
  List<String>? _matchCountsTopics;
  LibrarySearchScope? _matchCountsScope;
  Map<LibraryMatchFilter, int> _matchCountsCache = const {};

  Widget? _buildMatchFilterSelection(BuildContext context, LibraryState state) {
    final results = state.searchResults;
    final kinds = state.searchMatchKinds;
    if (results == null || kinds == null) return null;
    final topics = state.selectedTopics;
    if (!identical(kinds, _matchCountsSource?.target) ||
        !identical(topics, _matchCountsTopics) ||
        state.searchScope != _matchCountsScope) {
      _matchCountsSource = WeakReference(kinds);
      _matchCountsTopics = topics;
      _matchCountsScope = state.searchScope;
      final counts = <LibraryMatchFilter, int>{};
      for (final book in _filterByTopics(results, topics)) {
        if (!state.searchScope.matchesBook(book)) continue;
        final bookKinds = kinds[book] ?? 0;
        for (final filter in LibraryMatchFilter.values) {
          final bit = filter.bookKind?.bit;
          if (bit != null && bookKinds & bit != 0) {
            counts[filter] = (counts[filter] ?? 0) + 1;
          }
        }
      }
      final folders = _filterByTopics(
        state.searchCategoryResults ?? const <Category>[],
        topics,
      ).where(state.searchScope.matchesCategory).length;
      if (folders > 0) counts[LibraryMatchFilter.folders] = folders;
      _matchCountsCache = counts;
    }
    final counts = _matchCountsCache;
    final selected = state.selectedMatchFilters;
    // סינון לפי סוג יחיד לא משנה דבר; צ'יפ שנבחר נשאר כדי שאפשר יהיה לבטלו.
    if (counts.length < 2 && selected.isEmpty) return null;

    return _buildTopicsSelection<LibraryMatchFilter>(
      items: [
        for (final filter in LibraryMatchFilter.values)
          if (counts.containsKey(filter) || selected.contains(filter)) filter,
      ],
      selectedItems: selected.toList(),
      labelBuilder: (filter) => '${filter.label} (${counts[filter] ?? 0})',
      onSelectionChanged: (list) {
        context.read<LibraryBloc>().add(SelectMatchFilters(list.toSet()));
        _refocusSearchBar();
      },
    );
  }

  /// תוצאות האיתור אחרי סינון הנושאים וסוג ההתאמה, לפי סדר התצוגה.
  List<Book> _displayedSearchBooks(LibraryState state, List<Book> visible) {
    if (state.selectedMatchFilters.isEmpty &&
        !state.searchScope.isActive &&
        (state.selectedTopics?.isEmpty ?? true)) {
      return visible;
    }
    return visible.where(state.matchesSearchBook).toList();
  }

  ({List<Category> official, List<Category> other}) _displayedSearchCategories(
    LibraryState state,
  ) {
    if (!LibraryMatchFilter.showsFolders(state.selectedMatchFilters)) {
      return (official: const [], other: const []);
    }
    final official = <Category>[];
    final other = <Category>[];
    final categories = _filterByTopics(
      state.searchCategoryResults ?? const <Category>[],
      state.selectedTopics,
    );
    for (final category in categories) {
      if (!state.searchScope.matchesCategory(category)) continue;
      (category.isOfficial ? official : other).add(category);
    }
    return (official: official, other: other);
  }

  // ── Body row ──────────────────────────────────────────────────────────────

  Widget _buildBodyRow(
    BuildContext context,
    LibraryState state,
    SettingsState settingsState,
  ) {
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final previewPaneWidths = calculateLibraryPreviewPaneWidths(
          availableWidth: constraints.maxWidth,
          viewMode: settingsState.libraryViewMode,
          paneWidthOverride: _previewPaneWidthOverride,
        );
        // כשאין ספרייה מוגדרת מציגים את מסך ההגדרה בתוך אזור התוכן — הסרגל
        // העליון נשאר, ורק התוכן מתחלף. מגיב לשינוי isLibraryEmpty (למשל אחרי
        // הורדה/ייבוא) ומחליף לעץ הספרייה.
        final isLibraryEmpty = ctx.select<NavigationBloc, bool>(
          (b) => b.state.isLibraryEmpty,
        );
        final mainContent = isLibraryEmpty
            ? LibrarySetupView(
                onLibraryLoaded: _handleLibraryLoaded,
                unsupportedDbSchemaVersion:
                    SqliteDataProvider.instance.unsupportedDbSchemaVersion,
              )
            : Column(
                children: [
                  // הצעת תיקון-מקלדת חיה לשדה האיתור (issue #975): לחיצה
                  // מחליפה את הטקסט בשדה ומריצה את החיפוש החי מחדש.
                  TypingLayoutFixSuggestion(
                    controller: context
                        .read<FocusRepository>()
                        .librarySearchController,
                    fieldFocusNode: context
                        .read<FocusRepository>()
                        .librarySearchFocusNode,
                    hint: context.settingsText('לחיצה תחליף את הטקסט שהוקלד'),
                    onApplied: _applyLibraryLayoutFix,
                  ),
                  ?_buildBreadcrumbBar(context, state, settingsState),
                  Expanded(child: _buildContent(state)),
                  // בתחתית ולא מעל הרשימה: הכרטיסים נשארים במקומם (הרשימה
                  // מעוגנת למעלה), והסרגל לא מכסה את השורה האחרונה בגלילה.
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: LibrarySelectionBar(
                        selection: _selection,
                        onOpen: _openSelectedBooks,
                      ),
                    ),
                  ),
                ],
              );

        return AdaptiveSidePane(
          followsDensity: false,
          // אין ספרייה — התצוגה המקדימה סגורה כפויה (אין ספרים להציג).
          isOpen: !isLibraryEmpty && _isPreviewPanelVisible(settingsState),
          alignment: AlignmentDirectional.centerStart, // שמאל בעברית (RTL)
          // פס הגלילה של הספרייה בקצה ימין: ברירת המחדל בעברית היא הקצה
          // השמאלי, שם נפגש התוכן עם חלונית התצוגה המקדימה.
          mainContent: RepaintBoundary(
            child: ScrollConfiguration(
              behavior: const EdgeScrollbarBehavior.right(),
              child: mainContent,
            ),
          ),
          paneContent: _buildPreviewPane(settingsState),
          paneWidth: previewPaneWidths.paneWidth,
          minMainContentWidth: SidePaneSpecs.libraryPreview.minMainContentWidth,
          onClose: () => _hidePreviewPanel(settingsState),
          onOpen: () => _showPreviewPanel(settingsState),
          paneColor: Theme.of(ctx).colorScheme.surface,
          isResizable: true,
          minPaneWidth: previewPaneWidths.minPaneWidth,
          maxPaneWidth: previewPaneWidths.maxPaneWidth,
          onPaneWidthChanged: (nextWidth) {
            _previewPaneWidthOverride = nextWidth;
          },
          autoHandleResponsiveVisibility: false,
          wrapPaneInFloatingPanel: false,
          narrowPaneBuilder: (context, paneContent) => Material(
            color: Theme.of(context).colorScheme.surface,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 16),
                child: paneContent,
              ),
            ),
          ),
        );
      },
    );
  }

  // ── Breadcrumb bar ────────────────────────────────────────────────────────

  /// שרשרת הקטגוריות מהעליונה ועד הנוכחית, ללא קטגוריית השורש.
  List<Category> _breadcrumbChain(LibraryState state) {
    final chain = <Category>[];
    for (
      Category? c = state.currentCategory;
      c != null && !identical(c, state.library) && !identical(c, c.parent);
      c = c.parent
    ) {
      chain.insert(0, c);
    }
    return chain;
  }

  /// נתיב הניווט המלא בקטלוג (issue #1086); מוסתר בשורש ובתוצאות חיפוש.
  Widget? _buildBreadcrumbBar(
    BuildContext context,
    LibraryState state,
    SettingsState settingsState,
  ) {
    if (state.searchResults != null) return null;
    final chain = _breadcrumbChain(state);
    if (chain.isEmpty) return null;
    return LibrarySwipeExclusion(
      child: LibraryBreadcrumbBar(
        chain: chain,
        onNavigate: _openCategory,
        onNavigateHome: () =>
            _handleNavigateHome(context, state, settingsState),
      ),
    );
  }

  // ── Loading overlay ───────────────────────────────────────────────────────

  Widget _buildLoadingOverlay(BuildContext context) {
    return Positioned.fill(
      child: Container(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.3),
        child: Center(
          child: Container(
            width: 200,
            // גובה מינימלי ולא קבוע: בהגדלת טקסט ההודעה נשברת ליותר שורות.
            constraints: const BoxConstraints(minHeight: 144),
            padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceMD),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: AppTokens.borderRadiusAll,
              boxShadow: AppShadows.floating(Theme.of(context).colorScheme),
            ),
            child: IntrinsicHeight(
              child: LoadingIndicator(
                strokeWidth: 3,
                icon: OtzariaIcons.bookshelf_24_regular,
                message: context.settingsText('טוען את הספרייה'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Action builders ───────────────────────────────────────────────────────

  ActionButtonData _buildSyncActionButton({required bool compact}) {
    return ActionButtonData(
      // ריענון הספרייה אחרי עדכון מטופל ב-MainWindowScreen (listener שתמיד
      // mounted). כאן רק בונים את הכפתור.
      widget: BlocBuilder<LibraryUpdateBloc, LibraryUpdateState>(
        builder: (ctx, state) {
          final isBusy = state.isBusy;
          return BarButton.icon(
            compact: compact,
            tooltip: ctx.settingsText(libraryUpdateButtonTooltip(state)),
            icon: libraryUpdateButtonIcon(state.status),
            // ספינר מסתובב בזמן עדכון — אינדיקציית פעילות רציפה (ticker עצמאי),
            // כי בשלב ה-apply הארוך אין שינויי state שיבנו מחדש את הכפתור.
            iconWidget: isBusy ? const LoadingIndicator.inline() : null,
            onPressed: () {
              final b = ctx.read<LibraryUpdateBloc>();
              if (isBusy) {
                b.add(const CancelLibraryUpdate());
              } else if (libraryUpdateButtonResets(state.status)) {
                b.add(const ResetLibraryUpdate());
              } else {
                b.add(const StartLibraryUpdate());
              }
            },
          );
        },
      ),
      icon: FluentIcons.arrow_sync_24_regular,
      tooltip: context.settingsText('עדכון ספרייה'),
      actionId: ToolbarActionId.sync,
      onPressed: () {
        final b = context.read<LibraryUpdateBloc>();
        if (!b.state.isBusy) {
          b.add(const StartLibraryUpdate());
        }
      },
    );
  }

  /// קובצי PDF בתיקיית היברובוקס שלא יוצגו, מתוך הסריקה שהחיפוש משתמש בה.
  Future<void> _reportUnrecognizedHebrewBooks() async {
    final count = await DataRepository.instance.unrecognizedHebrewBooksPdfCount
        .catchError((Object _) => 0);
    if (count > 0 && mounted) {
      UiSnack.show(LibraryMessages.unrecognizedHebrewBooksFiles(count));
    }
  }

  void _refreshWithPersonalFolders() {
    final folders = context.read<CustomFoldersBloc>();
    if (_reloadRequestId.value != null || folders.isScanningAllFolders) return;
    final requestId = CustomFoldersBloc.nextUiScanRequestId();
    _reportHebrewBooksAfterReload = false;
    _reloadRequestId.value = requestId;
    folders.add(
      RescanCustomFolders(showNoChangesMessage: false, requestId: requestId),
    );
  }

  List<ActionButtonData> _buildOriginalOrderActions(
    BuildContext context,
    LibraryState state,
    SettingsState settingsState,
    bool compact, {
    required bool isLibraryEmpty,
  }) {
    return [
      libraryBackAction(
        context,
        _history,
        compact: compact,
        onNavigate: _refocusSearchBar,
      ),
      libraryForwardAction(
        context,
        _history,
        compact: compact,
        onNavigate: _refocusSearchBar,
      ),
      ActionButtonData.simple(
        compact: compact,
        tooltip: context.settingsText('לתיקייה העליונה'),
        icon: FluentIcons.arrow_up_24_regular,
        actionId: ToolbarActionId.navigateUp,
        onPressed: isLibraryEmpty
            ? null
            : () => _handleNavigateUp(context, state, settingsState),
      ),
      ActionButtonData.simple(
        compact: compact,
        tooltip: context.settingsText('חזרה לתיקיה הראשית'),
        icon: FluentIcons.home_24_regular,
        actionId: ToolbarActionId.navigateHome,
        onPressed: isLibraryEmpty
            ? null
            : () => _handleNavigateHome(context, state, settingsState),
      ),
      if (settingsState.canUseSoftwareAndBookUpdates && !isLibraryEmpty)
        _buildSyncActionButton(compact: compact),
      // לתיקיית היברובוקס אין פעולת רענון חלופית בהגדרות.
      if (settingsState.hebrewBooksPath.isNotEmpty)
        ActionButtonData.simple(
          compact: compact,
          tooltip: context.settingsText('טעינה מחדש'),
          icon: FluentIcons.arrow_clockwise_24_regular,
          actionId: ToolbarActionId.refresh,
          onPressed: isLibraryEmpty ? null : _refreshWithPersonalFolders,
        ),
    ];
  }

  List<ActionButtonData> _buildPrioritizedActions(
    BuildContext context,
    LibraryState state,
    SettingsState settingsState,
    bool compact, {
    required bool isLibraryEmpty,
  }) {
    return [
      libraryBackAction(
        context,
        _history,
        compact: compact,
        onNavigate: _refocusSearchBar,
      ),
      ActionButtonData.simple(
        compact: compact,
        tooltip: context.settingsText('לתיקייה העליונה'),
        icon: FluentIcons.arrow_up_24_regular,
        actionId: ToolbarActionId.navigateUp,
        onPressed: isLibraryEmpty
            ? null
            : () => _handleNavigateUp(context, state, settingsState),
      ),
      if (settingsState.canUseSoftwareAndBookUpdates && !isLibraryEmpty)
        _buildSyncActionButton(compact: compact),
      libraryForwardAction(
        context,
        _history,
        compact: compact,
        onNavigate: _refocusSearchBar,
      ),
      ActionButtonData.simple(
        compact: compact,
        tooltip: context.settingsText('חזרה לתיקיה הראשית'),
        icon: FluentIcons.home_24_regular,
        actionId: ToolbarActionId.navigateHome,
        onPressed: isLibraryEmpty
            ? null
            : () => _handleNavigateHome(context, state, settingsState),
      ),
      if (settingsState.hebrewBooksPath.isNotEmpty)
        ActionButtonData.simple(
          compact: compact,
          tooltip: context.settingsText('טעינה מחדש'),
          icon: FluentIcons.arrow_clockwise_24_regular,
          actionId: ToolbarActionId.refresh,
          onPressed: isLibraryEmpty ? null : _refreshWithPersonalFolders,
        ),
    ];
  }

  /// [keepSearchQuery] — הטקסט בתיבה נשאר לשימוש, ולכן אינו מסומן כולו
  /// בחזרת הפוקוס (הקלדת תו אחת הייתה מוחקת אותו).
  void _handleNavigateUp(
    BuildContext context,
    LibraryState state,
    SettingsState settingsState, {
    bool keepSearchQuery = false,
  }) {
    // כשמוצגות תוצאות חיפוש עץ הקטגוריות אינו על המסך, וכיווץ הרחבה בו היה
    // נראה כלחיצה שלא עשתה דבר — במצב הזה מנווטים לתיקיית האב.
    if (state.searchResults == null &&
        settingsState.libraryViewMode == 'list' &&
        _expandedCategories.isNotEmpty) {
      setState(() => _expandedCategories.remove(_expandedCategories.last));
    } else if (state.currentCategory case final category?
        when category.parent != null && !identical(category.parent, category)) {
      // הניווט משמר את שאילתת החיפוש ב-state, לכן החיפוש רץ מחדש בתיקיית
      // האב עם אותו טקסט — עם דגלי הספרים החיצוניים שבהגדרות.
      context.read<LibraryBloc>().add(NavigateUp());
      _searchWithSettings(context, settingsState);
      _refocusSearchBar(selectAll: !keepSearchQuery);
    }
  }

  static final _arrowKeys = {
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
  };

  /// קיצורי המקלדת של מסך הספרייה: Backspace = עלייה תיקייה (כמו בסייר של
  /// Windows), Esc מחזיר את התצוגה המקדימה לתיקייה הנוכחית (מחוץ לשדה טקסט),
  /// וחץ מחוץ לרשת מחזיר את הפוקוס לספרים במקום לטייל בין לחצנים.
  ///
  /// בשדה טקסט Backspace נשאר מחיקת תו; רק בשדה החיפוש של הספרייה, כשהוא
  /// ריק (ובלחיצה חדשה, לא בחזרת-מקש), הוא עולה תיקייה.
  KeyEventResult _handleLibraryKey(
    KeyEvent event,
    LibraryState state,
    SettingsState settingsState,
  ) {
    if (event is KeyUpEvent || _settingsPanelOpen.value) {
      return KeyEventResult.ignored;
    }
    if (ShortcutHelper.matchesShortcut(
          event,
          ShortcutValidator.getShortcutValue(
                ShortcutValidator.refreshBookKey,
              ) ??
              '',
        ) &&
        !ShortcutValidator.hasConflict(ShortcutValidator.refreshBookKey)) {
      _refreshWithPersonalFolders();
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }

    final repo = context.read<FocusRepository>();
    final isEditableTextFocused = isEditableTextFocusTarget();

    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      return !isEditableTextFocused && _returnPreviewToCurrent()
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }

    if (_arrowKeys.contains(event.logicalKey)) {
      if (isEditableTextFocused) return KeyEventResult.ignored;
      // בשורת רשימה החץ נשאר לניווט הכיווני הרגיל, אחרת היה חוזר לשורה הראשונה.
      if (FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<_LibraryBrowserList>() !=
          null) {
        return KeyEventResult.ignored;
      }
      // כשהפוקוס על כרטיס, LibraryGridKeyNavigator כבר טיפל באירוע לפנינו —
      // כאן הפוקוס על לחצן אחר במסך, והחץ מחזיר אותו לרשת הספרים.
      return _focusFirstGridItem(state)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }

    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.backspace) {
      return KeyEventResult.ignored;
    }

    final action = resolveLibraryBackspaceAction(
      isEditableTextFocused: isEditableTextFocused,
      isLibrarySearchFocused: repo.librarySearchFocusNode.hasFocus,
      isSearchTextEmpty: repo.librarySearchController.text.isEmpty,
    );
    switch (action) {
      case LibraryBackspaceAction.none:
        return KeyEventResult.ignored;
      case LibraryBackspaceAction.navigateUp:
        _handleNavigateUp(context, state, settingsState);
      case LibraryBackspaceAction.clearSearch:
        repo.librarySearchController.clear();
        context.read<LibraryBloc>().add(const UpdateSearchQuery(''));
        context.read<LibraryBloc>().add(const SearchBooks());
        _refocusSearchBar();
    }
    return KeyEventResult.handled;
  }

  /// [keepSearchQuery] משאיר את טקסט החיפוש בתיבה, כך שהחיפוש יורץ מחדש
  /// בתיקייה הראשית במקום להתאפס.
  void _handleNavigateHome(
    BuildContext context,
    LibraryState state,
    SettingsState settingsState, {
    bool keepSearchQuery = false,
  }) {
    setState(() {
      _expandedCategories.clear();
    });
    if (state.library != null) {
      context.read<LibraryBloc>().add(NavigateToCategory(state.library!));
    }
    if (!keepSearchQuery) {
      context.read<FocusRepository>().librarySearchController.clear();
    }
    _update(
      context,
      state,
      settingsState,
      restoreSearchFocus: true,
      selectAllOnRestore: !keepSearchQuery,
    );
  }

  void _openSearchDialog(BuildContext context, {String? searchQuery}) {
    final tab = searchQuery != null && searchQuery.isNotEmpty
        ? SearchingTab.newSearch('חיפוש', searchQuery)
        : null;
    showDialogUntilTornDown(
      context: context,
      builder: (context) => SearchDialog(existingTab: tab),
    );
  }

  /// בונה את ווידג'ט המצב הריק עם הלוגיקה המתאימה.
  /// אם טקסט החיפוש הוא קישור נתמך, מציג מצב קישור ישיר.
  Widget _buildEmptyState(
    BuildContext context,
    LibraryState state,
    SettingsState settingsState,
    FocusRepository repo, {
    bool filteredOutAllResults = false,
  }) {
    _showsEmptyState = true;
    final searchText = repo.librarySearchController.text;
    final isDeepLink = _isDeepLinkText(searchText);

    final message = searchText.isNotEmpty
        ? context.settingsText(
            'אין תוצאות עבור "{query}"',
            args: {'query': searchText},
          )
        : context.settingsText('אין פריטים להצגה בתיקייה זו');

    final action = libraryEmptyStateAction(
      hasSearchText: searchText.isNotEmpty,
      inSubCategory: state.currentCategory != state.library,
    );
    final keepSearch = action == LibraryEmptyStateAction.navigateKeepingSearch;

    // איפוס בלי לכווץ את העץ — בתצוגת רשימה ההרחבות נשמרות, בשונה מ"בית".
    void resetSearch() {
      repo.librarySearchController.clear();
      _update(context, state, settingsState, restoreSearchFocus: true);
    }

    final emptyState = LibraryEmptyStateWidget(
      message: message,
      onBack: action == LibraryEmptyStateAction.resetSearch
          ? resetSearch
          : () => _handleNavigateUp(
              context,
              state,
              settingsState,
              keepSearchQuery: keepSearch,
            ),
      onHome: () => _handleNavigateHome(
        context,
        state,
        settingsState,
        keepSearchQuery: keepSearch,
      ),
      onOpenSearch: () => _openSearchDialog(context, searchQuery: searchText),
      onOpenLink: isDeepLink
          ? () => _tryHandleDeepLink(context, searchText)
          : null,
      onSearchWholeLibrary: () => _handleNavigateHome(
        context,
        state,
        settingsState,
        keepSearchQuery: true,
      ),
      showSearchElsewhereHint: keepSearch,
    );
    final filters = filteredOutAllResults
        ? _buildResultFilters(context, state)
        : _buildSearchScopeFilterRow(context, state);
    return filters == null
        ? emptyState
        : Column(
            children: [
              filters,
              Expanded(child: emptyState),
            ],
          );
  }

  // ── Content ───────────────────────────────────────────────────────────────

  Widget _buildContent(LibraryState state) {
    if (state.library == null || state.currentCategory == null) {
      return const Center(child: SizedBox.shrink());
    }
    return BlocSelector<LibraryBloc, LibraryState, bool>(
      selector: (s) => s.isSearching,
      builder: (ctx, isSearching) {
        _showsEmptyState = false;
        if (isSearching) {
          return const Center(child: _SearchingIndicator());
        }
        final settingsState = context.read<SettingsBloc>().state;
        if (state.searchResults case final results?) {
          final displayBooks = _displayedSearchBooks(state, results);
          final (:official, :other) = _displayedSearchCategories(state);
          final noUnfilteredResults =
              results.isEmpty && (state.searchCategoryResults?.isEmpty ?? true);
          if (noUnfilteredResults ||
              (state.searchScope.isActive &&
                  displayBooks.isEmpty &&
                  official.isEmpty &&
                  other.isEmpty)) {
            final repo = context.read<FocusRepository>();
            return _buildEmptyState(
              context,
              state,
              settingsState,
              repo,
              filteredOutAllResults: !noUnfilteredResults,
            );
          }
          final filtersHeader = _buildResultFilters(context, state);
          if (settingsState.libraryViewMode == 'grid') {
            final displayLimit = min(displayBooks.length, _kSearchGridBooksCap);
            return SingleChildScrollView(
              key: PageStorageKey(state.currentCategory),
              child: Column(
                children: [
                  ?filtersHeader,
                  if (official.isNotEmpty || displayBooks.isNotEmpty)
                    _buildSearchResultsGrid(
                      official,
                      displayBooks,
                      displayLimit,
                    ),
                  if (other.isNotEmpty)
                    _buildSearchCategoriesGrid(
                      other,
                      firstFocus: official.isEmpty && displayBooks.isEmpty,
                    ),
                ],
              ),
            );
          }
          return _buildSearchListView(
            displayBooks,
            filtersHeader,
            leadingCategories: official,
            categories: other,
          );
        }
        if (settingsState.libraryViewMode == 'grid') {
          return _buildCategoryContent(state.currentCategory!);
        }
        return _buildListView(state.currentCategory!);
      },
    );
  }

  Widget _buildCategoryContent(Category category) {
    final shelf = _shelfOrder(category);
    final tourBookTitle = _tourPreviewBook?.title;
    // בוחרים לפי סדר התצוגה גם כשהגלילה בונה קודם ספר בעל שם זהה בהמשך.
    final tourBookIndex = tourBookTitle == null
        ? -1
        : shelf.entries.indexWhere(
            (entry) => entry is Book && entry.title == tourBookTitle,
          );

    final grid = MyGridView.builder(
      key: PageStorageKey(category),
      itemCount: shelf.length,
      itemBuilder: (_, index) {
        // הפריט הראשון ברשת מקבל את צומת הפוקוס לכניסה מהחיפוש.
        final focusNode = index == 0 ? _firstGridItemFocusNode : null;
        final entry = shelf.entryAt(index);
        if (entry is Category) {
          return KeyedSubtree(
            key: _tourCategoryKeys.putIfAbsent(entry.path, GlobalKey.new),
            child: _buildCategoryGridItem(entry, focusNode: focusNode),
          );
        }

        final item = _buildBookItem(entry as Book, focusNode: focusNode);
        return index == tourBookIndex
            ? KeyedSubtree(key: _tourBookCardKey, child: item)
            : item;
      },
      // בחלון קטן (AppDensity.isSmallWindow) ובמצומצם כרטיסי התיקייה נמוכים
      // מכרטיסי הספר (q12 Q8, ss4), רק כשאין ספר מוביל לפני התיקיות.
      leadingCategoryCount:
          (AppDensity.isSmallWindow(MediaQuery.sizeOf(context)) ||
                  AppDensity.of(context).isCompact) &&
              shelf.leadingBooks.isEmpty
          ? shelf.subCategories.length
          : 0,
      onExitTop: () => _refocusSearchBar(selectAll: true),
      scrollable: true,
      controller: _categoryGridController,
    );
    // לחיצה על רקע ריק (בין כרטיסים או מתחתם): כרטיס שנלחץ מנצח בזירת המחוות.
    // הפוקוס עובר לרקע, אחרת הכרטיס נשאר צבוע בשכבת הפוקוס (#5607).
    return Focus(
      skipTraversal: true,
      child: Builder(
        builder: (context) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            Focus.of(context).requestFocus();
            _returnPreviewToCurrent();
          },
          child: grid,
        ),
      ),
    );
  }

  Widget _buildBookItem(
    Book book, {
    bool showTopics = false,
    FocusNode? focusNode,
  }) {
    if (book is ExternalLibraryBook) {
      return _withBookKeyboardActivation(
        book,
        false,
        _BookPointerActivation(
          key: ObjectKey(book),
          builder: (bind, bindFocus) => BookGridItem(
            book: book,
            onBookClickCallback: bind(
              (modifiers) => _openExternalBookUnlessSelecting(book, modifiers),
            ),
            showTopics: showTopics,
            focusNode: focusNode,
          ),
        ),
      );
    }
    final supportsTreeLinks = book.isOfficialLibraryBook || book.isPersonalBook;
    final authors = supportsTreeLinks ? book.authors : const <String>[];
    final categoryPath = showTopics && supportsTreeLinks
        ? _bookCategoryPath(book)
        : const <Category>[];
    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (p, c) =>
          p.libraryShowPreview != c.libraryShowPreview ||
          p.libraryShowPreviewShortWindow != c.libraryShowPreviewShortWindow,
      builder: (ctx, settingsState) {
        return BlocBuilder<LibraryBloc, LibraryState>(
          buildWhen: (p, c) =>
              (p.previewBook != c.previewBook) &&
              (p.previewBook == book || c.previewBook == book),
          builder: (ctx, libState) {
            final isPreviewed =
                _isPreviewPanelVisible(settingsState) &&
                libState.previewBook == book;
            return ListenableBuilder(
              listenable: _selection,
              builder: (ctx, _) {
                final isChecked = _selection.contains(book);
                return _withBookContextMenu(
                  book,
                  book is PdfBook ? 1 : 0,
                  _BookPointerActivation(
                    key: ObjectKey(book),
                    selectionActive: _selection.isNotEmpty,
                    builder: (bind, bindFocus) => _withBookKeyboardActivation(
                      book,
                      _isPreviewPanelVisible(settingsState),
                      BookGridItem(
                        book: book,
                        showTopics: showTopics,
                        authorLinks: [
                          for (final author in authors)
                            (
                              authors.length == 1
                                  ? book.author ?? author
                                  : author,
                              () {
                                if (BookGridItem.hasFocusedLink) {
                                  _refocusSearchBar();
                                }
                                _showAuthorBooks(author);
                              },
                            ),
                        ],
                        pathLinks: [
                          for (final category in categoryPath)
                            (category.title, () => _openCategory(category)),
                        ],
                        isSelected: isPreviewed || isChecked,
                        isChecked: isChecked,
                        focusNode: focusNode,
                        onBookDoubleTap: bind((modifiers) {
                          if (_inSelectionGesture(modifiers)) return;
                          _openBookInReader(book, book is PdfBook ? 1 : 0);
                        }),
                        // בזמן איסוף ספרים הפוקוס לא משנה תצוגה מקדימה.
                        onFocused: _isPreviewPanelVisible(settingsState)
                            ? bindFocus(() {
                                if (!_inSelectionGesture(
                                  _currentBookModifiers(),
                                )) {
                                  _showBookPreview(book);
                                }
                              })
                            : null,
                        onBookClickCallback: bind((modifiers) {
                          if (_handleBookSelectionTap(book, modifiers)) {
                            return;
                          }
                          if (_isPreviewPanelVisible(settingsState)) {
                            _showBookPreview(book);
                          } else {
                            _openBookInReader(book, book is PdfBook ? 1 : 0);
                          }
                        }, requestsFocus: true),
                        onBookDeleted: () {
                          if (ctx.mounted) {
                            ctx.read<LibraryBloc>().add(RefreshLibrary());
                          }
                        },
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  void _showBookPreview(Book book) =>
      context.read<LibraryBloc>().add(SelectBookForPreview(book));

  /// הספר המסומן בתוצאות כשהתצוגה המקדימה גלויה והחיפוש הסתיים;
  /// בזמן חיפוש הסימון עדיין עלול להשתייך לתוצאות הקודמות.
  Book? _markedSearchResult(LibraryState state, SettingsState settings) {
    final marked = state.previewBook;
    if (marked == null ||
        _searchDebounce != null ||
        state.isSearching ||
        !_isPreviewPanelVisible(settings)) {
      return null;
    }
    return (state.searchResults?.contains(marked) ?? false) &&
            state.matchesSearchBook(marked)
        ? marked
        : null;
  }

  /// הפעלה מהמקלדת משתמשת במקשים הנוכחיים, בנפרד מלחיצת עכבר מושהית.
  Widget _withBookKeyboardActivation(
    Book book,
    bool previewVisible,
    Widget child,
  ) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (!node.children.any((child) => child.hasPrimaryFocus)) {
          return KeyEventResult.ignored;
        }
        final activate = const [
          SingleActivator(LogicalKeyboardKey.enter),
          SingleActivator(LogicalKeyboardKey.numpadEnter),
          SingleActivator(LogicalKeyboardKey.space),
        ].any((shortcut) => shortcut.accepts(event, HardwareKeyboard.instance));
        if (!activate) return KeyEventResult.ignored;
        if (_selection.isNotEmpty) {
          if (event.logicalKey == LogicalKeyboardKey.space) {
            _selection.toggle(book);
          } else {
            _openSelectedBooks();
          }
        } else if (previewVisible &&
            event.logicalKey == LogicalKeyboardKey.space) {
          _showBookPreview(book);
        } else {
          _openBookInReader(book, book is PdfBook ? 1 : 0);
        }
        return KeyEventResult.handled;
      },
      child: child,
    );
  }

  // ── בחירה מרובה לפתיחה בבת אחת ─────────────────────────────────────────────

  bool _inSelectionGesture(_BookSelectionModifiers modifiers) =>
      _selection.isNotEmpty || modifiers.shift || modifiers.additive;

  /// Shift מוסיף טווח; Ctrl/Cmd או בחירה קיימת מחליפים את מצב הספר.
  bool _handleBookSelectionTap(Book book, _BookSelectionModifiers modifiers) {
    if (!_inSelectionGesture(modifiers)) return false;
    if (modifiers.shift) {
      _selection.selectRange(book, _visibleBookOrder());
    } else {
      _selection.toggle(book);
    }
    return true;
  }

  /// הספרים המוצגים עכשיו, לפי סדר התצוגה — הבסיס לבחירת טווח.
  List<Book> _visibleBookOrder() {
    final state = context.read<LibraryBloc>().state;
    final isGrid = context.read<SettingsBloc>().state.libraryViewMode == 'grid';
    final results = state.searchResults;
    if (results != null) {
      final books = _displayedSearchBooks(state, results);
      return isGrid ? books.take(_kSearchGridBooksCap).toList() : books;
    }
    final category = state.currentCategory;
    if (category == null) return const [];
    if (isGrid) return _shelfOrder(category).books;
    return [
      for (final row in _buildFlatTreeRows(category))
        if (row.book != null) row.book!,
    ];
  }

  /// Esc מבטל את הבחירה גם כשהפוקוס לא על הספרייה (לחיצה על שורה ברשימה לא
  /// מעבירה אליה פוקוס), ולכן המאזין נרשם רק כל עוד יש בחירה.
  void _syncSelectionEscapeHandler() {
    if (_selection.isNotEmpty == _escapeHandlerRegistered) return;
    _escapeHandlerRegistered = _selection.isNotEmpty;
    if (_escapeHandlerRegistered) {
      HardwareKeyboard.instance.addHandler(_handleSelectionEscape);
    } else {
      HardwareKeyboard.instance.removeHandler(_handleSelectionEscape);
    }
  }

  bool _handleSelectionEscape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !mounted ||
        BookGridItem.hasFocusedLink) {
      return false;
    }
    // כשדיאלוג פתוח או כשעורכים טקסט במקום אחר, שומרים את הבחירה בספרייה.
    final onLibraryScreen =
        context.read<NavigationBloc>().state.currentScreen == Screen.library;
    final searchFocused = context
        .read<FocusRepository>()
        .librarySearchFocusNode
        .hasFocus;
    if (!onLibraryScreen ||
        !AppWindowKeys.isActiveWindow(context) ||
        !(ModalRoute.isCurrentOf(context) ?? true) ||
        (isEditableTextFocusTarget() && !searchFocused)) {
      return false;
    }
    _selection.clear();
    return true;
  }

  /// פותח את הספרים שנבחרו לפי סדר הבחירה: כל ספר עובר באותו מסלול כמו פתיחה
  /// בודדת (פורמט בבלי, היסטוריה, טאב קיים), ורק בסוף עוברים למסך הקריאה.
  Future<void> _openSelectedBooks() async {
    final books = _selection.books;
    if (books.isEmpty) return;
    // מנקים מיד, כדי שלחיצה כפולה על הכפתור לא תפתח את הספרים פעמיים.
    _selection.clear();
    final coordinator = bookOpenCoordinatorOf(context);
    for (final (i, book) in books.indexed) {
      if (!mounted) return;
      await _openBookInReader(
        book,
        book is PdfBook ? 1 : 0,
        navigate: false,
        // רק הטאב שעוזבים נשמר להיסטוריה, לא טאבים שנפתחו בתוך אותה פעולה.
        captureHistory: i == 0,
      );
    }
    if (mounted) coordinator.showReadingScreen();
  }

  Widget _buildSearchListView(
    List<Book> books,
    Widget? header, {
    List<Category> leadingCategories = const [],
    List<Category> categories = const [],
  }) {
    final leading = leadingCategories.length;
    return _LibraryBrowserList(
      header: header,
      itemCount: leading + books.length + categories.length,
      forPanel: false,
      itemBuilder: (context, index) {
        if (index < leading || index >= leading + books.length) {
          return _buildSearchCategoryListItem(
            index < leading
                ? leadingCategories[index]
                : categories[index - leading - books.length],
            focusNode: index == 0 ? _firstGridItemFocusNode : null,
          );
        }
        return _buildListBookItem(
          books[index - leading],
          0,
          itemStyle: _LibraryListItemStyle.search,
          focusNode: index == 0 ? _firstGridItemFocusNode : null,
        );
      },
    );
  }

  /// שורת תיקייה בתוצאות האיתור — לחיצה מנווטת לקטגוריה.
  Widget _buildSearchCategoryListItem(
    Category category, {
    FocusNode? focusNode,
  }) {
    const double iconBoxSize = 26.0;
    const double iconSize = 14.0;
    final cs = Theme.of(context).colorScheme;

    return _withCategorySelection(
      category,
      (isSelected, onTap, onDoubleTap) => _buildLibraryListRowBase(
        context: context,
        leadingWidget: Container(
          width: iconBoxSize,
          height: iconBoxSize,
          decoration: BoxDecoration(
            color: cs.secondaryContainer,
            borderRadius: AppTokens.borderRadiusAll,
          ),
          child: Center(
            child: Icon(
              FluentIcons.folder_24_regular,
              color: cs.onSecondaryContainer,
              size: iconSize,
            ),
          ),
        ),
        title: category.title,
        subtitle: null,
        pathLine: categoryParentPath(category),
        level: 0,
        itemStyle: _LibraryListItemStyle.search,
        isSelected: isSelected,
        onTap: onTap,
        onDoubleTap: onDoubleTap,
        focusNode: focusNode,
      ),
    );
  }

  Widget _buildCategoryGridItem(
    Category category, {
    FocusNode? focusNode,
    String? parentPath,
    bool compact = false,
  }) {
    return _withCategorySelection(
      category,
      (isSelected, onTap, onDoubleTap) => GestureDetector(
        onDoubleTap: onDoubleTap,
        child: CategoryGridItem(
          category: category,
          isSelected: isSelected,
          onCategoryClickCallback: onTap,
          // onDoubleTap קיים רק כשהתצוגה המקדימה פעילה, ואז onTap הוא בחירה.
          onFocused: onDoubleTap == null ? null : onTap,
          focusNode: focusNode,
          parentPath: parentPath,
          compact: compact,
        ),
      ),
    );
  }

  /// כשהתצוגה המקדימה פעילה תיקייה מתנהגת כמו ספר: לחיצה בוחרת, כפולה או Enter
  /// נכנסות. בלעדיה אין לחיצה כפולה — היא מעכבת את הלחיצה הבודדת.
  Widget _withCategorySelection(
    Category category,
    Widget Function(
      bool isSelected,
      VoidCallback onTap,
      VoidCallback? onDoubleTap,
    )
    builder,
  ) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (p, c) =>
          p.libraryShowPreview != c.libraryShowPreview ||
          p.libraryShowPreviewShortWindow != c.libraryShowPreviewShortWindow,
      builder: (ctx, settingsState) {
        return BlocBuilder<LibraryBloc, LibraryState>(
          buildWhen: (p, c) =>
              p.previewCategory != c.previewCategory &&
              (p.previewCategory == category || c.previewCategory == category),
          builder: (ctx, libState) {
            final previewVisible = _isPreviewPanelVisible(settingsState);
            final child = builder(
              previewVisible && libState.previewCategory == category,
              previewVisible
                  ? () => context.read<LibraryBloc>().add(
                      SelectCategoryForPreview(category),
                    )
                  : () => _openCategory(category),
              previewVisible ? () => _openCategory(category) : null,
            );
            if (!previewVisible) return child;
            return CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter): () =>
                    _openCategory(category),
                const SingleActivator(LogicalKeyboardKey.numpadEnter): () =>
                    _openCategory(category),
              },
              child: child,
            );
          },
        );
      },
    );
  }

  Widget _buildSearchCategoriesGrid(
    List<Category> categories, {
    required bool firstFocus,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final textScaler = MediaQuery.textScalerOf(context);
    double lineHeight(TextStyle style) =>
        textScaler.scale(style.fontSize!) * (style.height ?? 1);
    // שתי שורות כותרת, שורת נתיב, רווח 3 וריפוד אנכי 20.
    final minItemHeight =
        categories.any((category) => categoryParentPath(category).isNotEmpty)
        ? (23 +
                  2 * lineHeight(textTheme.titleMedium!) +
                  lineHeight(textTheme.bodySmall!))
              .ceilToDouble()
        : 0.0;
    return MyGridView(
      minItemHeight: minItemHeight,
      items: [
        for (final (i, category) in categories.indexed)
          _buildCategoryGridItem(
            category,
            focusNode: firstFocus && i == 0 ? _firstGridItemFocusNode : null,
            parentPath: categoryParentPath(category),
          ),
      ],
    );
  }

  Widget _buildListView(Category category) {
    final flatRows = _buildFlatTreeRows(category);
    if (flatRows.length <= _kLibraryTreeFlattenThreshold) {
      return _LibraryBrowserList(
        forPanel: false,
        children: _buildCategoryTree(category, 0),
      );
    }
    return _LibraryBrowserList(
      forPanel: false,
      itemCount: flatRows.length,
      itemBuilder: (context, index) =>
          _buildFlatTreeRow(context, flatRows[index]),
    );
  }

  List<FlatLibraryRow> _buildFlatTreeRows(Category category) =>
      buildFlatLibraryRows(
        category: category,
        expandedPaths: _expandedCategories,
        bookSortOrder: context.read<SettingsBloc>().state.bookSortOrder,
        deathYears: _deathYears,
      );

  /// Key יציב לשורה — בלעדיו אנימציית השברון ומצב hover "זולגים" בין
  /// שורות כשההרחבה מזיזה אינדקסים ב-ListView.builder.
  Key _flatRowKey(FlatLibraryRow row) => switch (row.kind) {
    FlatLibraryRowKind.categoryHeader => ValueKey(row.category!.path),
    // ObjectKey ולא title — מהדורות חיצוניות וצמדי טקסט/PDF יכולים
    // לשאת אותו title תחת אותו הורה.
    FlatLibraryRowKind.book ||
    FlatLibraryRowKind.rootBook => ObjectKey(row.book!),
    FlatLibraryRowKind.showMore => ValueKey('more:${row.parentPath}'),
  };

  /// בונה שורה משוטחת בסגנון הכרטיס של העץ המקונן: רקע כרטיס, מפריד בין
  /// שורות, פינות מעוגלות ורווח אנכי בקצות כל קבוצה עליונה.
  Widget _buildFlatTreeRow(BuildContext context, FlatLibraryRow row) {
    final isExpanded =
        row.category != null &&
        _expandedCategories.contains(row.category!.path);

    if (row.kind == FlatLibraryRowKind.rootBook) {
      return KeyedSubtree(
        key: _flatRowKey(row),
        child: _buildListBookItem(
          row.book!,
          row.level,
          itemStyle: _LibraryListItemStyle.root,
        ),
      );
    }

    // "הצג עוד" ברמה 0 מוצג חשוף גם בעץ המקונן — בלי עטיפת כרטיס.
    if (row.kind == FlatLibraryRowKind.showMore && row.level == 0) {
      return KeyedSubtree(
        key: _flatRowKey(row),
        child: _buildShowMoreRow(row.showMoreBooks!, row.level),
      );
    }

    final Widget child = switch (row.kind) {
      FlatLibraryRowKind.categoryHeader => _buildCategoryHeaderRow(
        row.category!,
        row.level,
        isExpanded,
      ),
      FlatLibraryRowKind.book => _buildListBookItem(
        row.book!,
        row.level,
        itemStyle: _LibraryListItemStyle.grouped,
      ),
      FlatLibraryRowKind.showMore => _buildShowMoreRow(
        row.showMoreBooks!,
        row.level,
      ),
      FlatLibraryRowKind.rootBook => throw StateError('unreachable'),
    };

    const radius = Radius.circular(AppTokens.radius);
    Widget content = Material(
      color: AppSurfaces.card(context),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!row.isGroupStart) AppCard.sectionDivider(context),
          child,
        ],
      ),
    );
    content = ClipRRect(
      borderRadius: BorderRadius.vertical(
        top: row.isGroupStart ? radius : Radius.zero,
        bottom: row.isGroupEnd ? radius : Radius.zero,
      ),
      child: content,
    );
    return KeyedSubtree(
      key: _flatRowKey(row),
      child: Padding(
        padding: EdgeInsets.only(
          top: row.isGroupStart ? 2 : 0,
          bottom: row.isGroupEnd ? 2 : 0,
        ),
        child: content,
      ),
    );
  }

  List<Widget> _buildCategoryTree(Category category, int level) {
    final List<Widget> widgets = [];
    final shelf = _shelfOrder(category);
    final filteredBooks = shelf.books;
    // ספר מוביל נספר במכסה כמו כל ספר (#6232).
    var shownBooks = 0;
    void addBook(Book book) {
      if (shownBooks++ >= _kCategoryBooksCap) return;
      widgets.add(
        _buildListBookItem(
          book,
          level,
          itemStyle: level == 0
              ? _LibraryListItemStyle.root
              : _LibraryListItemStyle.grouped,
        ),
      );
    }

    shelf.leadingBooks.forEach(addBook);
    for (final sub in shelf.subCategories) {
      final isExpanded = _expandedCategories.contains(sub.path);
      final subChildren = isExpanded
          ? _buildCategoryTree(sub, level + 1)
          : <Widget>[];
      if (level == 0) {
        widgets.add(
          ExpandableCard(
            key: ValueKey(sub.path),
            header: _buildCategoryHeaderRow(sub, level, isExpanded),
            isExpanded: isExpanded,
            margin: const EdgeInsets.symmetric(vertical: 2),
            children: subChildren,
          ),
        );
      } else {
        widgets.add(
          _buildNestedCategorySection(sub, level, isExpanded, subChildren),
        );
      }
    }
    shelf.trailingBooks.forEach(addBook);
    if (filteredBooks.length > _kCategoryBooksCap) {
      widgets.add(_buildShowMoreRow(filteredBooks, level));
    }
    return widgets;
  }

  /// שורת "הצג עוד" לקטגוריה שחצתה את מכסת הספרים המוצגים.
  Widget _buildShowMoreRow(List<Book> books, int level) {
    final density = AppDensity.of(context);
    return InkWell(
      onTap: () => _showAllBooksDialog(books),
      child: Container(
        constraints: _listRowConstraints(context),
        // ברגיל 16 בצדדים ו-10 מעל ומתחת; במצומצם 8 ו-4.
        padding: EdgeInsetsDirectional.only(
          start:
              (density.isCompact ? density.panelPadding : AppTokens.spaceMD) +
              level * (density.isCompact ? _kCompactTreeIndent : _kTreeIndent),
          end: density.isCompact ? density.panelPadding : AppTokens.spaceMD,
          top: density.isCompact ? density.treeRowVerticalPadding : 10,
          bottom: density.isCompact ? density.treeRowVerticalPadding : 10,
        ),
        // Align ולא alignment: של Container, כדי שהרוחב יישאר כרוחב הטקסט.
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            context.settingsText(
              'הצג עוד {count} פריטים',
              args: {'count': books.length - _kCategoryBooksCap},
            ),
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: Theme.of(context).colorScheme.secondary),
          ),
        ),
      ),
    );
  }

  /// במצומצם שורת רשימה לא יורדת מתחת ליעד הלחיצה (§2.5.6), ולא גבוהה מהשורה
  /// הרגילה הנמוכה ביותר (42), כמו [NavTreeTile]. ברגיל בלי הגבלה.
  BoxConstraints _listRowConstraints(BuildContext context) => BoxConstraints(
    minHeight: AppDensity.of(context).isCompact
        ? min(
            AppDensity.minTapTarget(context),
            2 * AppTokens.spaceSM + NavTreeTile.iconBoxSize,
          )
        : 0,
  );

  /// שורת כותרת לתיקייה — ללא עטיפת כרטיס (נוסף ע"י [ExpandableCard]).
  Widget _buildCategoryHeaderRow(
    Category category,
    int level,
    bool isExpanded,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const double iconBoxSize = 26.0;
    const double iconSize = 14.0;
    final density = AppDensity.of(context);
    final horizontalPadding = density.spacing(AppTokens.spaceSMD);
    final verticalPadding = density.treeRowVerticalPadding;
    final indent =
        level * (density.isCompact ? _kCompactTreeIndent : _kTreeIndent);
    final titleStyle = theme.textTheme.titleMedium?.merge(
      AppTextStyles.settingTitle.copyWith(
        fontWeight: level == 0 ? FontWeight.w700 : FontWeight.w600,
        color: cs.onSurface,
        height: level > 0 ? 1.15 : null,
      ),
    );

    return InkWell(
      mouseCursor: SystemMouseCursors.click,
      borderRadius: BorderRadius.zero,
      hoverDuration: Durations.medium1,
      onTap: () {
        if (_isPreviewPanelVisible(context.read<SettingsBloc>().state)) {
          context.read<LibraryBloc>().add(SelectCategoryForPreview(category));
        }
        setState(() {
          if (isExpanded) {
            _expandedCategories.remove(category.path);
          } else {
            _expandedCategories.add(category.path);
          }
        });
      },
      child: Container(
        constraints: _listRowConstraints(context),
        padding: EdgeInsets.only(
          right: horizontalPadding + indent,
          left: horizontalPadding,
          top: verticalPadding,
          bottom: verticalPadding,
        ),
        child: Row(
          children: [
            Container(
              width: iconBoxSize,
              height: iconBoxSize,
              decoration: BoxDecoration(
                color: cs.secondaryContainer,
                borderRadius: AppTokens.borderRadiusAll,
              ),
              child: Center(
                child: Icon(
                  isExpanded
                      ? FluentIcons.folder_open_24_regular
                      : FluentIcons.folder_24_regular,
                  color: cs.onSecondaryContainer,
                  size: iconSize,
                ),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: LibraryOverflowTooltipText(
                text: category.title,
                maxLines: 1,
                textAlign: TextAlign.start,
                style: titleStyle,
              ),
            ),
            ExcludeFocusTraversal(
              child: CategoryActionsMenuButton(category: category),
            ),
            ExpandingChevron(
              isExpanded: isExpanded,
              color: cs.onSecondaryContainer,
              size: AppTokens.iconSM,
            ),
          ],
        ),
      ),
    );
  }

  /// שורת תיקייה מקוננת — ללא גבול כרטיס, מיועדת לשימוש
  /// בתוך [ExpandableCard.children] (רמה 1+).
  Widget _buildNestedCategorySection(
    Category category,
    int level,
    bool isExpanded,
    List<Widget> children,
  ) {
    return ExpandableCard(
      key: ValueKey(category.path),
      header: _buildCategoryHeaderRow(category, level, isExpanded),
      isExpanded: isExpanded,
      wrapInCard: false,
      children: children,
    );
  }

  TextStyle? _libraryListTitleStyle(
    TextTheme textTheme,
    ColorScheme cs, {
    required FontWeight fontWeight,
    double? height,
  }) {
    return textTheme.titleMedium?.merge(
      AppTextStyles.settingTitle.copyWith(
        fontWeight: fontWeight,
        color: cs.onSurface,
        height: height,
        fontSize: (AppTokens.fontMD),
      ),
    );
  }

  TextStyle? _libraryListSubtitleStyle(
    TextTheme textTheme,
    ColorScheme cs, {
    double? height,
  }) {
    return textTheme.bodySmall?.merge(
      AppTextStyles.settingSubtitle.copyWith(
        color: cs.onSecondaryContainer,
        height: height,
      ),
    );
  }

  /// בניית שורת ספר משותפת למספר סוגי ספרים
  Widget _buildLibraryListRowBase({
    required BuildContext context,
    required Widget leadingWidget,
    required String title,
    required String? subtitle,
    required int level,
    required _LibraryListItemStyle itemStyle,
    required bool isSelected,
    required VoidCallback onTap,
    String? pathLine,
    List<Category> pathCategories = const [],
    List<String> authorLinks = const [],
    VoidCallback? onDoubleTap,
    FocusNode? focusNode,
    Widget? trailing,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isGrouped = itemStyle == _LibraryListItemStyle.grouped;
    final isSearch = itemStyle == _LibraryListItemStyle.search;
    final density = AppDensity.of(context);
    final horizontalPadding = density.spacing(
      isSearch ? AppTokens.spaceSM : AppTokens.spaceSMD,
    );
    final verticalPadding = density.treeRowVerticalPadding;
    final indent = isGrouped
        ? level * (density.isCompact ? _kCompactTreeIndent : _kTreeIndent)
        : level * (density.isCompact ? AppTokens.spaceMD : AppTokens.spaceLG);
    final titleStyle = _libraryListTitleStyle(
      theme.textTheme,
      cs,
      fontWeight: isGrouped ? FontWeight.w600 : FontWeight.w700,
      height: isGrouped ? 1.15 : null,
    );
    final subtitleStyle = _libraryListSubtitleStyle(
      theme.textTheme,
      cs,
      height: isGrouped ? 1.1 : null,
    );

    // רקע הבחירה על ה-Material כדי שהריחוף יצויר מעליו; ב"לבן" נדרש גם קו.
    // לשורה מקובצת קווים אופקיים בלבד, כדי לא לחתוך את פינות הקבוצה.
    final groupedSelectedBorder = isSelected && isGrouped
        ? AppSurfaces.selectedBorder(context)
        : null;
    final row = Material(
      color: isSelected ? AppSurfaces.selectedRow(cs) : Colors.transparent,
      shape: groupedSelectedBorder == null
          ? null
          : Border.symmetric(
              horizontal: BorderSide(
                color: groupedSelectedBorder,
                width: AppTokens.borderThin,
              ),
            ),
      textStyle: DefaultTextStyle.of(context).style,
      child: InkWell(
        focusNode: focusNode,
        mouseCursor: SystemMouseCursors.click,
        borderRadius: isGrouped ? BorderRadius.zero : AppTokens.borderRadiusAll,
        hoverDuration: Durations.medium1,
        onTap: onTap,
        onDoubleTap: onDoubleTap,
        child: Container(
          constraints: _listRowConstraints(context),
          padding: EdgeInsets.only(
            right: horizontalPadding + indent,
            left: horizontalPadding,
            top: verticalPadding,
            bottom: verticalPadding,
          ),
          child: Row(
            children: [
              leadingWidget,
              SizedBox(width: isSearch ? 8 : 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LibraryOverflowTooltipText(
                      text: title,
                      maxLines: 1,
                      textAlign: TextAlign.start,
                      style: titleStyle,
                    ),
                    if (subtitle != null && subtitle.isNotEmpty)
                      if (authorLinks.isNotEmpty)
                        LibraryRowLinks(
                          links: [
                            for (final author in authorLinks)
                              (
                                authorLinks.length == 1 ? subtitle : author,
                                () => _showAuthorBooks(author),
                              ),
                          ],
                          tooltip: context.settingsText('כל ספרי המחבר'),
                          style: subtitleStyle,
                        )
                      else
                        LibraryOverflowTooltipText(
                          text: subtitle,
                          maxLines: 1,
                          textAlign: TextAlign.start,
                          style: subtitleStyle,
                        ),
                    if (pathCategories.isNotEmpty)
                      LibraryRowLinks(
                        links: [
                          for (final category in pathCategories)
                            (category.title, () => _openCategory(category)),
                        ],
                        tooltip: context.settingsText('עבור לקטגוריה'),
                        style: subtitleStyle?.copyWith(color: cs.secondary),
                        fullText: pathCategories
                            .map((category) => category.title)
                            .join(' › '),
                      )
                    else if (pathLine != null && pathLine.isNotEmpty)
                      LibraryOverflowTooltipText(
                        text: pathLine,
                        maxLines: 1,
                        textAlign: TextAlign.start,
                        style: subtitleStyle?.copyWith(color: cs.secondary),
                      ),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing],
            ],
          ),
        ),
      ),
    );

    if (isGrouped) {
      return row;
    }

    return AppCard(
      margin: const EdgeInsets.symmetric(vertical: 2),
      selected: isSelected,
      child: row,
    );
  }

  Widget _buildBookListRow({
    required BuildContext context,
    required Book book,
    required int level,
    required _LibraryListItemStyle itemStyle,
    required bool isSelected,
    required VoidCallback onTap,
    required VoidCallback onDoubleTap,
    bool isChecked = false,
    FocusNode? focusNode,
    VoidCallback? onBookDeleted,
  }) {
    const double iconBoxSize = 26.0;
    const double iconSize = 14.0;
    final cs = Theme.of(context).colorScheme;

    // ספר שנבחר לפתיחה מרובה מציג וי במקום סמל הפורמט.
    final leadingWidget = Container(
      width: iconBoxSize,
      height: iconBoxSize,
      decoration: BoxDecoration(
        color: isChecked ? cs.primary : cs.secondaryContainer,
        borderRadius: AppTokens.borderRadiusAll,
      ),
      child: Center(
        child: isChecked
            ? Icon(
                FluentIcons.checkmark_24_regular,
                color: cs.onPrimary,
                size: iconSize,
              )
            : _buildListRowIconChild(book, cs, iconSize),
      ),
    );

    // בתוצאות חיפוש בלבד: נתיב הקטגוריות, שמסביר למה הספר הותאם ומזהה ספר
    // אישי ששמו יושב על התיקייה ולא על הקובץ.
    final pathLine = itemStyle == _LibraryListItemStyle.search
        ? ((book.categoryPath ?? '').trim().isNotEmpty
              ? book.categoryPath!.trim()
              : book.topics.trim())
        : null;

    return _buildLibraryListRowBase(
      context: context,
      leadingWidget: leadingWidget,
      title: book.title,
      subtitle: book.author,
      authorLinks: book.authors,
      pathLine: pathLine,
      pathCategories: itemStyle == _LibraryListItemStyle.search
          ? _bookCategoryPath(book)
          : const [],
      level: level,
      itemStyle: itemStyle,
      isSelected: isSelected,
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      focusNode: focusNode,
      // מוחרג ממסלול הפוקוס — חיצים/Tab עוצרים רק על השורה, כמו בכרטיס הרשת.
      trailing: ExcludeFocusTraversal(
        child: BookActionsMenuButton(book: book, onBookDeleted: onBookDeleted),
      ),
    );
  }

  /// תוכן אייקון שורת הספר: לוגו הקטלוג החיצוני אם הספר הגיע ממנו (גם כשהוא
  /// ספר היברובוקס מקומי שהומר ל-PdfBook), אחרת אייקון לפי סוג הספר.
  Widget _buildListRowIconChild(Book book, ColorScheme cs, double iconSize) {
    final logoAsset = externalCatalogLogoAsset(book);
    if (logoAsset != null) {
      return Image.asset(
        logoAsset,
        width: iconSize,
        height: iconSize,
        fit: BoxFit.contain,
      );
    }
    return BookFormatIcon(
      book: book,
      color: cs.onSecondaryContainer,
      size: iconSize,
    );
  }

  Widget _buildExternalBookListRow({
    required BuildContext context,
    required ExternalLibraryBook book,
    required int level,
    required _LibraryListItemStyle itemStyle,
    required VoidCallback onTap,
    FocusNode? focusNode,
  }) {
    const double iconBoxSize = 32.0; // הגדלנו מ-26 ל-32 כדי להכיל שני אייקונים
    const double iconSize = 14.0;
    final cs = Theme.of(context).colorScheme;

    final leadingWidget = Container(
      width: iconBoxSize,
      height: iconBoxSize,
      decoration: BoxDecoration(
        color: cs.secondaryContainer,
        borderRadius: AppTokens.borderRadiusAll,
      ),
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            pluginBookIcon(
                  book,
                  color: cs.onSecondaryContainer,
                  size: iconSize,
                ) ??
                Image.asset(
                  book.link.toString().contains('tablet.otzar.org')
                      ? 'assets/logos/otzar.ico'
                      : 'assets/logos/hebrew_books.png',
                  width: iconSize,
                  height: iconSize,
                  fit: BoxFit.contain,
                ),
            const SizedBox(width: 4),
            Icon(
              FluentIcons.open_24_regular,
              color: cs.onSecondaryContainer,
              size: iconSize,
            ),
          ],
        ),
      ),
    );

    return _buildLibraryListRowBase(
      context: context,
      leadingWidget: leadingWidget,
      title: book.title,
      subtitle: book.author,
      level: level,
      itemStyle: itemStyle,
      isSelected: false,
      onTap: onTap,
      focusNode: focusNode,
    );
  }

  /// פריט ספר בתצוגת רשימה
  Widget _buildListBookItem(
    Book book,
    int level, {
    _LibraryListItemStyle itemStyle = _LibraryListItemStyle.root,
    FocusNode? focusNode,
  }) {
    if (book is ExternalLibraryBook) {
      return _buildExternalBookListItem(
        book,
        level,
        itemStyle: itemStyle,
        focusNode: focusNode,
      );
    }
    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (p, c) =>
          p.libraryShowPreview != c.libraryShowPreview ||
          p.libraryShowPreviewShortWindow != c.libraryShowPreviewShortWindow,
      builder: (ctx, settingsState) {
        return BlocBuilder<LibraryBloc, LibraryState>(
          buildWhen: (p, c) =>
              (p.previewBook != c.previewBook) &&
              (p.previewBook == book || c.previewBook == book),
          builder: (ctx, libState) {
            final isPreviewed =
                _isPreviewPanelVisible(settingsState) &&
                libState.previewBook == book;
            return ListenableBuilder(
              listenable: _selection,
              builder: (ctx, _) {
                final isChecked = _selection.contains(book);
                return _withBookContextMenu(
                  book,
                  book is PdfBook ? 1 : 0,
                  _BookPointerActivation(
                    key: ObjectKey(book),
                    builder: (bind, bindFocus) => _withBookKeyboardActivation(
                      book,
                      _isPreviewPanelVisible(settingsState),
                      _buildBookListRow(
                        context: ctx,
                        book: book,
                        level: level,
                        itemStyle: itemStyle,
                        isSelected: isPreviewed || isChecked,
                        isChecked: isChecked,
                        focusNode: focusNode,
                        onTap: bind((modifiers) {
                          if (_handleBookSelectionTap(book, modifiers)) return;
                          if (_isPreviewPanelVisible(settingsState)) {
                            _showBookPreview(book);
                          } else {
                            _openBookInReader(book, book is PdfBook ? 1 : 0);
                          }
                        }),
                        onDoubleTap: bind((modifiers) {
                          if (_inSelectionGesture(modifiers)) return;
                          _openBookInReader(book, book is PdfBook ? 1 : 0);
                        }),
                        onBookDeleted: () {
                          if (ctx.mounted) {
                            ctx.read<LibraryBloc>().add(RefreshLibrary());
                          }
                        },
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  /// פריט ספר חיצוני בתצוגת רשימה
  Widget _buildExternalBookListItem(
    ExternalLibraryBook book,
    int level, {
    _LibraryListItemStyle itemStyle = _LibraryListItemStyle.root,
    FocusNode? focusNode,
  }) {
    return _withBookKeyboardActivation(
      book,
      false,
      _BookPointerActivation(
        key: ObjectKey(book),
        builder: (bind, bindFocus) => _buildExternalBookListRow(
          context: context,
          book: book,
          level: level,
          itemStyle: itemStyle,
          focusNode: focusNode,
          onTap: bind(
            (modifiers) => _openExternalBookUnlessSelecting(book, modifiers),
          ),
        ),
      ),
    );
  }

  /// [navigate] ו-[captureHistory] כבויים כשהספר נפתח כחלק מפתיחת כמה ספרים
  /// ([_openSelectedBooks]).
  Future<void> _openBookInReader(
    Book book,
    int index, {
    bool? forcePdf,
    bool navigate = true,
    bool captureHistory = true,
  }) async {
    // אין לספר חיצוני טאב קריאה; "פתח" בתצוגה המקדימה מגיע גם לכאן.
    if (book is ExternalLibraryBook) {
      _openExternalBook(book);
      return;
    }
    final coordinator = bookOpenCoordinatorOf(context, fromLibrary: true);
    final handled = await openLibraryBookPerTalmudBavliFormat(
      context,
      book,
      index,
      forcePdf: forcePdf,
      navigate: navigate,
      captureHistory: captureHistory,
      bookOpener: coordinator,
    );
    if (handled || !mounted) return;
    // בקשה מפורשת ל-PDF שלא נענתה = אין מהדורת PDF למסכת; נפתח הטקסט.
    if (forcePdf == true) {
      UiSnack.showError(LibraryMessages.talmudPdfEditionMissing(book.title));
    }
    coordinator.openBook(
      book,
      index,
      '',
      navigate: navigate,
      captureHistory: captureHistory,
    );
  }

  /// האם ל-[book] רלוונטית בחירת פורמט פתיחה — מסכת בבלי רשמית, שקיימת לה
  /// גם מהדורת טקסט וגם מהדורת PDF שמוזגו לרשומה אחת בספרייה.
  bool _offersTalmudFormatChoice(Book book) =>
      book is TextBook && book.source.isOfficial && isTalmudBavliBook(book);

  /// עוטף פריט ספר בתפריט הקשר: הוספה לבחירה המרובה (גם בלי מקלדת, ובמגע
  /// בלחיצה ארוכה), ולמסכת בבלי גם בחירת פורמט הפתיחה.
  Widget _withBookContextMenu(Book book, int index, Widget child) {
    // קיצורי הבחירה נשארים מקומיים לספר; Enter רגיל פותח את הבחירה כולה.
    void toggle() => _selection.toggle(book);
    void range() => _selection.selectRange(book, _visibleBookOrder());
    return CallbackShortcuts(
      bindings: {
        for (final key in const [
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter,
          LogicalKeyboardKey.space,
        ]) ...{
          SingleActivator(key, control: true): toggle,
          SingleActivator(key, meta: true): toggle,
        },
        const SingleActivator(LogicalKeyboardKey.enter, shift: true): range,
        const SingleActivator(LogicalKeyboardKey.numpadEnter, shift: true):
            range,
      },
      child: _buildBookContextMenuRegion(book, index, child),
    );
  }

  List<AppContextMenuEntry> _searchScopeMenuEntries(Book book) {
    final bloc = context.read<LibraryBloc>();
    final state = bloc.state;
    final results = state.searchResults;
    if (results == null ||
        state.isSearching ||
        (state.searchQuery?.trim().length ?? 0) < 3 ||
        !results.contains(book)) {
      return const [];
    }
    final authors = book.authors
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList();
    final category = book.category;

    void selectScope(LibraryEvent event) {
      if (!mounted) return;
      final current = bloc.state;
      if (current.isSearching ||
          current.searchQuery != state.searchQuery ||
          !identical(current.searchResults, results)) {
        return;
      }
      bloc.add(event);
      _refocusSearchBar();
    }

    return [
      if (authors.isNotEmpty)
        AppContextMenuEntry(
          label: context.settingsText('צמצם לפי מחבר'),
          icon: FluentIcons.person_24_regular,
          onTap: authors.length == 1
              ? () => selectScope(SelectSearchAuthor(authors.single))
              : null,
          children: authors.length == 1
              ? null
              : [
                  for (final author in authors)
                    AppContextMenuEntry(
                      label: author,
                      onTap: () => selectScope(SelectSearchAuthor(author)),
                    ),
                ],
        ),
      if (category != null && category.path != '/')
        AppContextMenuEntry(
          label: context.settingsText('צמצם לפי קטגוריה'),
          icon: FluentIcons.folder_24_regular,
          onTap: () => selectScope(SelectSearchCategory(category)),
        ),
    ];
  }

  Widget _buildBookContextMenuRegion(Book book, int index, Widget child) {
    return AppContextMenuRegion(
      // בלי isSelected: אייקון מוביל יחד עם סימון-נבחר מאפס את תקציב הרוחב
      // של הלייבל, וה-Spacer שבשורת הפריט נופל על רוחב לא-חסום.
      menuBuilder: (menuContext, _) => [
        AppContextMenuEntry(
          label: context.settingsText(
            _selection.contains(book) ? 'הסר מהבחירה' : 'הוסף לבחירה',
          ),
          icon: _selection.contains(book)
              ? FluentIcons.checkbox_checked_24_regular
              : FluentIcons.checkbox_unchecked_24_regular,
          onTap: () => _selection.toggle(book),
        ),
        ..._searchScopeMenuEntries(book),
        if (_offersTalmudFormatChoice(book)) ...[
          AppContextMenuEntry(
            label: context.settingsText('פתיחה כטקסט'),
            icon: OtzariaIcons.book_alef_24_regular,
            onTap: () => _openBookInReader(book, index, forcePdf: false),
          ),
          AppContextMenuEntry(
            label: context.settingsText('פתיחה כ-PDF'),
            icon: OtzariaIcons.book_pdf_24_regular,
            onTap: () => _openBookInReader(book, index, forcePdf: true),
          ),
        ],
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
      ],
      child: Semantics(selected: _selection.contains(book), child: child),
    );
  }

  /// הספר הראשון בסדר התצוגה מבין ספרי [category] עצמה (מוביל לפני שאר);
  /// רק בלעדיהם — הראשון בתתי-התיקיות, כי רק לספר ישיר יש כרטיס ברשת.
  Book? _getFirstDisplayedBook(Category category) {
    final shelf = _shelfOrder(category);
    final books = shelf.books;
    if (books.isNotEmpty) return books.first;

    for (final sub in shelf.subCategories) {
      final book = _getFirstDisplayedBook(sub);
      if (book != null) return book;
    }
    return null;
  }

  Category? _findTourCategoryWithBooks(Category category) {
    if (category.title == 'תורה' && category.books.isNotEmpty) {
      return category;
    }

    final subs = category.subCategories.toList()
      ..sort(SearchCatalogueOrderHelper.subCategoryOrder(category));

    for (final sub in subs) {
      final match = _findTourCategoryWithBooks(sub);
      if (match != null) {
        return match;
      }
    }

    return category.books.isNotEmpty ? category : null;
  }

  /// פותח קטגוריה יציבה עם ספרים ובוחר את הספר הראשון לתצוגה מקדימה עבור הסיור.
  void prepareTourBookPreview() {
    final libraryState = context.read<LibraryBloc>().state;
    final library = libraryState.library;
    if (library == null) {
      return;
    }

    final category = _findTourCategoryWithBooks(library);
    if (category == null) {
      return;
    }

    context.read<FocusRepository>().librarySearchController.clear();
    context.read<LibraryBloc>().add(const SearchBooks());
    context.read<LibraryBloc>().add(NavigateToCategory(category));

    final book = _getFirstDisplayedBook(category);
    if (book != null) {
      setState(() {
        _tourPreviewBook = book;
        _lastTourBookCardRect = null;
      });
      context.read<LibraryBloc>().add(SelectBookForPreview(book));
    }
    _refocusSearchBar();
  }

  void navigateHome() {
    final libraryState = context.read<LibraryBloc>().state;
    final settingsState = context.read<SettingsBloc>().state;
    _handleNavigateHome(context, libraryState, settingsState);
  }

  Rect? tourBookCardRect() {
    return _rectForTourKey(_tourBookCardKey);
  }

  Rect? tourLibraryRect() {
    return _rectForTourKey(_tourLibraryKey);
  }

  Rect? tourLibrarySearchRect() {
    return _rectForTourKey(_tourLibrarySearchKey);
  }

  Rect? tourLibraryCategoriesRect() {
    Rect? combined;
    for (final key in _tourCategoryKeys.values) {
      final rect = _rectForTourKey(key);
      if (rect == null) continue;
      combined = combined == null ? rect : combined.expandToInclude(rect);
    }
    return combined;
  }

  Rect? _rectForTourKey(GlobalKey key) {
    final keyContext = key.currentContext;
    if (keyContext == null) {
      return key == _tourBookCardKey ? _lastTourBookCardRect : null;
    }
    RenderObject? renderObject;
    try {
      renderObject = keyContext.findRenderObject();
    } on FlutterError {
      return key == _tourBookCardKey ? _lastTourBookCardRect : null;
    }
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return key == _tourBookCardKey ? _lastTourBookCardRect : null;
    }
    final topLeft = renderObject.localToGlobal(Offset.zero);
    final rect = topLeft & renderObject.size;
    if (key == _tourBookCardKey) {
      _lastTourBookCardRect = rect;
    }
    return rect;
  }

  /// שרשרת התיקיות של הספר מתחת לשורש, לקישורים בשורת הנתיב.
  List<Category> _bookCategoryPath(Book book) {
    final path = <Category>[];
    for (
      var c = book.category;
      c != null && c.parent != null && !identical(c, c.parent);
      c = c.parent
    ) {
      path.insert(0, c);
    }
    return path;
  }

  void _showAuthorBooks(String author) {
    _resetSearchForAuthorView();
    context.read<LibraryBloc>().add(ShowAuthorBooks(author));
  }

  void _resetSearchForAuthorView() {
    _searchDebounce?.cancel();
    _searchDebounce = null;
    context.read<FocusRepository>().librarySearchController.clear();
  }

  void _openCategory(Category category) {
    // פתיחת מדף מסיימת את החיפוש: שאילתה שנשארת בתיבה רצה שוב בעלייה לתיקיית
    // האב, ו-Backspace מוחק ממנה במקום לעלות מדף.
    final bloc = context.read<LibraryBloc>();
    final searchController = context
        .read<FocusRepository>()
        .librarySearchController;
    if (searchController.text.isNotEmpty ||
        (bloc.state.searchQuery?.isNotEmpty ?? false)) {
      _searchDebounce?.cancel();
      _searchDebounce = null;
      searchController.clear();
      bloc.add(const UpdateSearchQuery(''));
    }
    bloc.add(NavigateToCategory(category));
    _refocusSearchBar();
  }

  /// ספר חיצוני (אוצר החכמה, היברובוקס מקוון, ספק מתוסף) נפתח בדיאלוג או
  /// בפעולת התוסף ואינו טאב קריאה, ולכן אינו נבחר; בזמן בחירה הלחיצה עליו
  /// לא פותחת דיאלוג באמצע איסוף הספרים.
  void _openExternalBookUnlessSelecting(
    ExternalLibraryBook book,
    _BookSelectionModifiers modifiers,
  ) {
    if (_inSelectionGesture(modifiers)) return;
    _openExternalBook(book);
  }

  void _openExternalBook(ExternalLibraryBook book) {
    if (PluginLibraryBooksRegistry.instance.open(
      book,
      actionDispatcher: _pluginBookActionDispatcher(),
      viewId: View.of(context).viewId,
      windowKeys: AppWindowKeys.of(context),
    )) {
      return;
    }
    // ספר של תוסף שהוסר בינתיים: אין לו קישור, ודיאלוג אוצר החכמה ריק.
    if (book.link.isEmpty) return;
    _openOtzarBook(book);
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

  void _openOtzarBook(ExternalLibraryBook book) {
    showDialogUntilTornDown(
      context: context,
      builder: (ctx) => OtzarBookDialog(book: book),
    );
    _refocusSearchBar();
  }

  void _showAllBooksDialog(List<Book> books) {
    showSingleActionDialog(
      context: context,
      title: context.settingsText(
        'כל הספרים ({count})',
        args: {'count': books.length},
      ),
      icon: FluentIcons.library_24_regular,
      size: AppDialogSize.large,
      confirmText: context.settingsText('סגור'),
      customContent: SizedBox(
        width: 600,
        height: 400,
        // ListView בונה בקפיצה בפס הגלילה כל שורה שבדרך (#4766).
        child: SuperListView.builder(
          itemCount: books.length,
          itemBuilder: (context, i) => _buildListBookItem(books[i], 0),
        ),
      ),
    );
  }

  List<String> _getAllTopics(List<Book> books) {
    final Set<String> topics = {};
    for (final b in books) {
      topics.addAll(b.topics.split(', '));
    }
    return topics.toList();
  }

  /// מסנן את התוצאות המוצגות לפי הקטגוריות הנבחרות — ספר נכלל אם הוא שייך לאחת
  /// מהן (OR). כל צ'יפ נגזר מהתוצאות הקיימות, ולכן הסינון לעולם לא ריק. הרשימה
  /// המלאה נשמרת ב-state כדי שצ'יפי שאר הקטגוריות יישארו. תיקייה שייכת
  /// לקטגוריות שבנתיב שלה ולשמה — כמו topics של ספר.
  List<T> _filterByTopics<T>(List<T> items, List<String>? topics) {
    if (topics == null || topics.isEmpty) return items;
    return items.where((item) {
      final itemTopics = switch (item) {
        Book book => book.topics,
        Category c => '${categoryParentPath(c)}, ${c.title}',
        _ => '',
      }.split(',').map((t) => t.trim()).toSet();
      return topics.any(itemTopics.contains);
    }).toList();
  }

  void _update(
    BuildContext context,
    LibraryState state,
    SettingsState settingsState, {
    bool restoreSearchFocus = false,
    bool selectAllOnRestore = false,
  }) {
    _searchDebounce?.cancel();
    final searchText = context
        .read<FocusRepository>()
        .librarySearchController
        .text;
    // אותה שאילתה כמו בהקלדה ישירה — מנוע החיפוש מנרמל מרכאות בעצמו.
    // הסרתן כאן מפילה שאילתות כמו ש"ס מתחת למינימום 3 התווים ב-SearchBooks.
    context.read<LibraryBloc>().add(UpdateSearchQuery(searchText));
    _searchWithSettings(context, settingsState);
    setState(() {});
    if (restoreSearchFocus) {
      _refocusSearchBar(selectAll: selectAllOnRestore);
    }
  }

  /// תוסף ששלח רשימה חדשה, או שהמשתמש כיבה אצלו את ההצגה, משנה את התוצאות
  /// שכבר מוצגות.
  void _onPluginBooksChanged() {
    if (!mounted) return;
    final query = context.read<LibraryBloc>().state.searchQuery;
    if (query == null || query.trim().length < 3) return;
    _scheduleSearchWithSettings(
      context,
      context.read<SettingsBloc>().state,
      keepPreview: true,
    );
  }

  void _scheduleSearchWithSettings(
    BuildContext context,
    SettingsState s, {
    bool keepPreview = false,
  }) {
    // הקלדה שממתינה גוברת: החיפוש שלה בוחר תצוגה מקדימה חדשה.
    final keep =
        keepPreview && (_searchDebounce == null || _pendingKeepPreview);
    _searchDebounce?.cancel();
    _pendingKeepPreview = keep;
    _searchDebounce = Timer(_kLibrarySearchDebounceDuration, () {
      if (!mounted) return;
      _searchWithSettings(context, s, keepPreview: keep);
    });
  }

  /// המשתמש קיבל את הצעת תיקון-המקלדת: הטקסט בשדה כבר הוחלף (בווידג'ט),
  /// וכאן מריצים את אותו מסלול שהקלדה ידנית מפעילה — עדכון שאילתה, איפוס
  /// נושאים וחיפוש מיידי (בלי debounce: זו פעולה מפורשת, לא הקלדה).
  void _applyLibraryLayoutFix(String suggestion) {
    context.read<LibraryBloc>().add(UpdateSearchQuery(suggestion));
    context.read<LibraryBloc>().add(const SelectTopics([]));
    _searchWithSettings(context, context.read<SettingsBloc>().state);
    _refocusSearchBar();
  }

  void _searchWithSettings(
    BuildContext context,
    SettingsState s, {
    bool keepPreview = false,
  }) {
    _searchDebounce?.cancel();
    _searchDebounce = null;
    final pluginBooks = PluginLibraryBooksRegistry.instance;
    context.read<LibraryBloc>().add(
      SearchBooks(
        showHebrewBooks: s.showExternalBooks && s.showHebrewBooks,
        showOtzarHachochma: s.showExternalBooks && s.showOtzarHachochma,
        showLocalHebrewBooks: s.showLocalHebrewBooks,
        extraBooks: pluginBooks.filteredVisibleBooks,
        extraBooksOnly: pluginBooks.searchesExtraBooksOnly,
        keepPreview: keepPreview,
      ),
    );
  }

  void _refocusSearchBar({bool selectAll = false}) {
    context.read<FocusRepository>().requestLibrarySearchFocus(
      selectAll: selectAll,
    );
  }

  bool _focusFirstGridItem(LibraryState state) {
    // הצומת מחובר לפריט הראשון גם בעיון בקטגוריות, לא רק בתוצאות חיפוש.
    if ((_firstGridItemFocusNode.context?.mounted ?? false) &&
        _firstGridItemFocusNode.canRequestFocus) {
      LibraryGridKeyNavigator.focusCard(_firstGridItemFocusNode);
      return true;
    }

    // ברשת קטגוריה שנגללה עמוק הכרטיס הראשון אינו בנוי; גוללים לראש וממקדים אחרי הבנייה.
    if (_categoryGridController.hasClients &&
        _categoryGridController.offset > 0) {
      _categoryGridController.jumpTo(0);
    } else if (state.searchResults?.isNotEmpty != true) {
      return false;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      if (_firstGridItemFocusNode.canRequestFocus) {
        _firstGridItemFocusNode.requestFocus();
      }
    });
    return true;
  }

  /// הרשת הראשית של תוצאות האיתור: פס המדפים הרשמיים במשבצות מצומצמות
  /// ([CategoryGridItem.compact]), ואחריו הספרים מהשורה הבאה (#2691).
  Widget _buildSearchResultsGrid(
    List<Category> officialCategories,
    List<Book> books,
    int displayLimit,
  ) {
    final shelves = officialCategories.length;
    return MyGridView(
      onExitTop: () => _refocusSearchBar(selectAll: true),
      leadingCategoryCount: shelves,
      compactLeadingTitles: [
        for (final category in officialCategories) category.title,
      ],
      items: [
        for (final (i, category) in officialCategories.indexed)
          _buildCategoryGridItem(
            category,
            focusNode: i == 0 ? _firstGridItemFocusNode : null,
            parentPath: categoryParentPath(category),
            compact: true,
          ),
        for (var i = 0; i < displayLimit; i++)
          _buildBookItem(
            books[i],
            showTopics: true,
            focusNode: shelves == 0 && i == 0 ? _firstGridItemFocusNode : null,
          ),
      ],
    );
  }

  Widget _buildPreviewPane(SettingsState settingsState) {
    return BlocBuilder<LibraryBloc, LibraryState>(
      buildWhen: (p, c) =>
          p.previewBook != c.previewBook ||
          p.previewCategory != c.previewCategory ||
          p.currentCategory != c.currentCategory,
      builder: (ctx, previewState) {
        final category = previewState.previewCategory;
        if (category != null) {
          final content = _shelfOrder(category);
          return CategoryPreviewPanel(
            key: ObjectKey(category),
            category: category,
            parentPath: categoryParentPath(category),
            content: content,
            onOpen: identical(category, previewState.currentCategory)
                ? null
                : () => _openCategory(category),
            onOpenSubCategory: _openCategory,
          );
        }
        return BookPreviewPanel(
          emptyMessage: 'בחר ספר או תיקייה לתצוגה מקדימה',
          book: previewState.previewBook,
          onOpenInReader: (i, {bool? forcePdf}) {
            if (previewState.previewBook != null) {
              _openBookInReader(
                previewState.previewBook!,
                i,
                forcePdf: forcePdf,
              );
            }
          },
        );
      },
    );
  }

  Widget _buildSettingsOverlay(BuildContext context, bool isOpen) {
    // הפאנל מציג תוכן של מסך ההגדרות מחוץ לתת-העץ שלו, ולכן הכיווניות
    // נקבעת כאן לפי שפת ההגדרות.
    return Directionality(
      textDirection: SettingsTextScope.languageOf(context).textDirection,
      child: ContextOverlayPanel(
        isOpen: isOpen,
        onClose: _closeSettingsPanel,
        deferChildBuildOnOpen: true,
        preserveChildStateOnClose: true,
        title: context.settingsText('הגדרות'),
        child: const Expanded(
          child: SingleChildScrollView(
            child: LibrarySettingsPanel(hebrewBooksPathWidget: null),
          ),
        ),
      ),
    );
  }
}

// ── _SearchingIndicator ───────────────────────────────────────────────────────

class _SearchingIndicator extends StatelessWidget {
  const _SearchingIndicator();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 36,
          height: 36,
          child: CircularProgressIndicator(strokeWidth: 3, color: cs.primary),
        ),
        const SizedBox(height: 12),
        Text(
          context.settingsText('מחפש...'),
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _LibraryBrowserList extends StatefulWidget {
  const _LibraryBrowserList({
    this.children,
    this.itemCount,
    this.itemBuilder,
    this.header,
    this.forPanel = false,
  }) : assert(
         children != null || (itemCount != null && itemBuilder != null),
         'Provide either children or itemCount with itemBuilder',
       );

  final List<Widget>? children;
  final int? itemCount;
  final IndexedWidgetBuilder? itemBuilder;

  /// פריט קבוע בראש הרשימה (למשל צ'יפי סינון) — נגלל יחד עם התוצאות.
  final Widget? header;
  final bool forPanel;

  @override
  State<_LibraryBrowserList> createState() => _LibraryBrowserListState();
}

class _LibraryBrowserListState extends State<_LibraryBrowserList> {
  final ItemScrollController _itemScrollController = ItemScrollController();

  @override
  Widget build(BuildContext context) {
    final density = AppDensity.of(context);
    final padding = EdgeInsets.symmetric(
      horizontal: density.spacing(
        widget.forPanel ? AppTokens.spaceSMD : AppTokens.spaceMD,
      ),
      vertical: density.spacing(AppTokens.spaceSM),
    );

    // ListView בונה בקפיצה של פס הגלילה כל שורה שבדרך (אלפי תוצאות) ומפרק את
    // כולן. גם רשימת children עוברת כאן, כדי שחציית סף השיטוח לא תאפס את הגלילה.
    final children = widget.children;
    final header = widget.header;
    final hasHeader = header != null;
    final itemCount =
        (children?.length ?? widget.itemCount!) + (hasHeader ? 1 : 0);
    return ScrollablePositionedListScrollbar(
      scrollController: _itemScrollController,
      itemCount: itemCount,
      child: ScrollablePositionedList.builder(
        itemScrollController: _itemScrollController,
        padding: padding,
        itemCount: itemCount,
        itemBuilder: (context, index) {
          if (hasHeader && index == 0) return header;
          final i = hasHeader ? index - 1 : index;
          return children != null
              ? children[i]
              : widget.itemBuilder!(context, i);
        },
      ),
    );
  }
}

typedef _BookSelectionModifiers = ({bool shift, bool additive});
typedef _BindBookPointer = VoidCallback Function(
  void Function(_BookSelectionModifiers) activate, {
  bool requestsFocus,
});

_BookSelectionModifiers _currentBookModifiers() {
  final keyboard = HardwareKeyboard.instance;
  return (
    shift: keyboard.isShiftPressed,
    additive: keyboard.isControlPressed || keyboard.isMetaPressed,
  );
}

class _BookPointerActivation extends StatefulWidget {
  const _BookPointerActivation({
    super.key,
    required this.builder,
    this.selectionActive = false,
  });

  final bool selectionActive;
  final Widget Function(
    _BindBookPointer bind,
    VoidCallback Function(VoidCallback) bindFocus,
  )
  builder;

  @override
  State<_BookPointerActivation> createState() => _BookPointerActivationState();
}

class _BookPointerActivationState extends State<_BookPointerActivation> {
  _BookSelectionModifiers? _modifiers;
  Offset? _downPosition;
  bool _selectionFocusPending = false;

  VoidCallback _bind(
    void Function(_BookSelectionModifiers) activate, {
    bool requestsFocus = false,
  }) => () {
    final modifiers = _modifiers ?? _currentBookModifiers();
    _selectionFocusPending =
        requestsFocus &&
        _modifiers != null &&
        (widget.selectionActive || modifiers.shift || modifiers.additive);
    _modifiers = null;
    _downPosition = null;
    activate(modifiers);
  };

  VoidCallback _bindFocus(VoidCallback activate) => () {
    final selectionFocus = _selectionFocusPending;
    _selectionFocusPending = false;
    if (!selectionFocus) activate();
  };

  void _cancelPointer() {
    _modifiers = null;
    _downPosition = null;
    _selectionFocusPending = false;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) {
      if (!focused) _selectionFocusPending = false;
    },
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        _selectionFocusPending = false;
        _modifiers = _currentBookModifiers();
        _downPosition = event.position;
      },
      onPointerMove: (event) {
        final down = _downPosition;
        if (down != null && (event.position - down).distance > kTouchSlop) {
          _cancelPointer();
        }
      },
      onPointerCancel: (_) => _cancelPointer(),
      // Tap callbacks and their focus notification can follow pointer-up.
      // Each snapshot belongs to this book and is consumed independently.
      child: widget.builder(_bind, _bindFocus),
    ),
  );
}
