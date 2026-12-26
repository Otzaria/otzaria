import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/utils/ui/book_format_icon.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/lists/list_icon_badge.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialog_panel_scope.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/utils/bookmark_location.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/models/bookmark_sort_mode.dart';
import 'package:otzaria/bookmarks/view/save_group_bookmark_dialog.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/bookmarks/utils/bookmark_from_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/bookmarks/utils/bookmark_search_aliases.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/widgets/lists/items_list_view.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/dialogs/input_dialog.dart';
import 'package:otzaria/utils/calendar_days.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/utils/ui/reading_left_pane_policy.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';

/// מחיקה גורפת של סימניות. פעולה בלתי הפיכה ולכן מאושרת בדיאלוג אזהרה.
Future<void> confirmClearBookmarks(
  BuildContext context,
  Book? bookFilter,
) async {
  final bloc = context.read<BookmarkBloc>();
  final scope = WorkspaceScope.of(context);
  final confirmed = await showWarningDialog(
    context: context,
    title: bookFilter == null
        ? 'למחוק את כל הסימניות?'
        : 'למחוק את סימניות הספר?',
    content: bookFilter == null
        ? 'כל הסימניות השמורות יימחקו.'
        : 'כל הסימניות בספר "${bookFilter.title}" יימחקו.',
    subtitle: 'לא ניתן לשחזר סימניות שנמחקו.',
    confirmText: 'מחק',
  );
  if (confirmed != true) return;

  if (bookFilter == null) {
    bloc.clearBookmarks(scope: scope);
    UiSnack.show(NotesMessages.allBookmarksDeleted);
    return;
  }
  // הודעת ההצלחה תוצג רק אם באמת נמחקה סימניה - בלי זה היה
  // ייתכן שתוצג "סימניות הספר נמחקו" גם כשלא היו לספר סימניות
  // (לחיצת כפתור בעת מצב ריק).
  if (bloc.clearBookmarksForBook(bookFilter, scope: scope)) {
    UiSnack.show(NotesMessages.bookBookmarksDeleted);
  }
}

const _sortEntries = [
  AppMenuEntry(value: BookmarkSortMode.category, label: 'לפי קטגוריה'),
  AppMenuEntry(
    value: BookmarkSortMode.dateAdded,
    label: 'לפי תאריך הוספה',
  ),
];

class BookmarksDialog extends StatefulWidget {
  /// אם מסופק, יוצגו רק סימניות של ספר זה (הדיאלוג הופך לתצוגת
  /// "סימניות בספר הנוכחי").
  final Book? bookFilter;

  const BookmarksDialog({super.key, this.bookFilter});

  @override
  State<BookmarksDialog> createState() => _BookmarksDialogState();
}

class _BookmarksDialogState extends State<BookmarksDialog> {
  final _sortMode = ValueNotifier(loadBookmarkSortMode());

  @override
  void dispose() {
    _sortMode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bookFilter = widget.bookFilter;
    final compact = DialogPanelScope.isCompactList(context);
    return AppDialogFrame(
      size: AppDialogSize.large,
      fitTitle: true,
      // הגוף והריפוד כמו ב־upstream (הערת בעל הפרויקט 4.11, DD-11).
      backgroundColor: AppSurfaces.cardDialogBackground(context),
      padding: const EdgeInsets.all(AppTokens.spaceMD),
      title: bookFilter == null ? 'סימניות' : 'סימניות בספר זה',
      icon: FluentIcons.bookmark_multiple_24_regular,
      panelActions: [
        ValueListenableBuilder(
          valueListenable: _sortMode,
          builder: (context, mode, _) => AppPopupMenuButton<BookmarkSortMode>(
            icon: const Icon(FluentIcons.arrow_sort_24_regular),
            tooltip: 'מיון',
            initialValue: mode,
            onSelected: (value) {
              _sortMode.value = value;
              saveBookmarkSortMode(value);
            },
            entries: _sortEntries,
          ),
        ),
        AppIconButton(
          size: AppIconButtonSize.medium,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          icon: const Icon(FluentIcons.delete_24_regular),
          tooltip: context.settingsText('מחק את כל הסימניות'),
          onPressed: () => confirmClearBookmarks(context, bookFilter),
        ),
      ],
      child: BookmarkView(
        bookFilter: bookFilter,
        sortMode: compact ? _sortMode : null,
      ),
    );
  }
}

class BookmarkView extends StatefulWidget {
  /// אם מסופק, מסונן לרשימה רק סימניות שזהות הספר שלהן זהה לזו של [bookFilter].
  final Book? bookFilter;

  /// המארח מחליט מה לסגור אחרי הפתיחה. ללא callback נשמרת סגירת הדיאלוג.
  final VoidCallback? onOpened;

  /// בחלונית הניווט החיפוש משתתף במיקוד של הלשונית הפעילה.
  final bool useNavigationSearch;

  /// ניווט בספר שכבר מוצג אצל המארח. סימניות למפרשים נפתחות כרגיל.
  final ValueChanged<int>? onOpenPosition;

  const BookmarkView({
    super.key,
    this.bookFilter,
    this.onOpened,
    this.useNavigationSearch = false,
    this.onOpenPosition,
    this.sortMode,
  });

  /// מצב המיון שמוחזק אצל המארח, שמציג את כפתור המיון בכותרת שלו.
  final ValueNotifier<BookmarkSortMode>? sortMode;

  @override
  State<BookmarkView> createState() => _BookmarkViewState();
}

class _BookmarkViewState extends State<BookmarkView> {
  late BookmarkSortMode _sortMode;
  final FocusNode _searchFocusNode = FocusNode();

  /// קאש לספירת הסימניות לפי ספר — נמנע מחישוב בכל קריאה ל-build
  /// כשרשימת הסימניות לא משתנה.
  List<Bookmark>? _cachedBookmarks;
  String? _cachedScopeId;
  Set<String>? _cachedExistingIds;
  Map<String, int>? _cachedCountPerBook;

  final _dateGroups = BookmarkDateGroups();

  @override
  void initState() {
    super.initState();
    _sortMode = widget.sortMode?.value ?? loadBookmarkSortMode();
    widget.sortMode?.addListener(_syncSortMode);
  }

  void _syncSortMode() => setState(() => _sortMode = widget.sortMode!.value);

  @override
  void dispose() {
    widget.sortMode?.removeListener(_syncSortMode);
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onSortModeChanged(BookmarkSortMode mode) {
    if (mode == _sortMode) return;
    setState(() => _sortMode = mode);
    saveBookmarkSortMode(mode);
    if (!widget.useNavigationSearch || NavPanelSearch.isWide(context)) {
      _searchFocusNode.requestFocus();
    }
  }

  Map<String, int> _getCountPerBook(
    List<Bookmark> bookmarks,
    WorkspaceScope scope,
  ) {
    if (identical(_cachedBookmarks, bookmarks) &&
        _cachedScopeId == scope.activeId &&
        setEquals(_cachedExistingIds, scope.existingIds)) {
      return _cachedCountPerBook!;
    }
    final counts = <String, int>{};
    for (final bm in bookmarks) {
      if (!scope.isVisible(bm.workspaceId)) continue;
      final id = bookIdentity(bm.book);
      counts[id] = (counts[id] ?? 0) + 1;
    }
    _cachedBookmarks = bookmarks;
    _cachedScopeId = scope.activeId;
    _cachedExistingIds = scope.existingIds;
    _cachedCountPerBook = counts;
    return counts;
  }

  static int _compareBookmarks(Bookmark a, Bookmark b) {
    final aPath = a.book.categoryPath ?? '';
    final bPath = b.book.categoryPath ?? '';
    final pathCmp = aPath.compareTo(bPath);
    if (pathCmp != 0) return pathCmp;
    final aCmp = bookIdentity(a.book).compareTo(bookIdentity(b.book));
    if (aCmp != 0) return aCmp;
    return a.index.compareTo(b.index);
  }

  /// מיון לפי מועד הוספה — החדש למעלה. סימניות ישנות ללא [createdAt]
  /// נדחקות לתחתית.
  static int _compareByDateAdded(Bookmark a, Bookmark b) {
    final aDate = a.createdAt;
    final bDate = b.createdAt;
    if (aDate == null && bDate == null) return 0;
    if (aDate == null) return 1;
    if (bDate == null) return -1;
    return bDate.compareTo(aDate);
  }

  void _openBook(
    BuildContext context,
    Bookmark bookmark, {
    String? targetTitle,
  }) {
    if (bookmark.followsLastPosition) {
      // בלי מיקום, ולפני הניווט במארח: ספר פתוח נשאר במקומו ולא קופץ
      // לתחילתו, ואחר נפתח במקום הקריאה האחרון. בלשונית הסימניות של הספר
      // הפתוח נשארים בכרטיסייה הפעילה, גם כשהספר פתוח בכרטיסייה נוספת.
      if (widget.onOpenPosition == null &&
          (widget.bookFilter == null || widget.onOpened == null)) {
        bookOpenCoordinatorOf(context)
            .openBook(bookmark.book, null, '', applyNewTabPreference: false);
      }
      _finishOpening(context);
      return;
    }
    final openPosition = widget.onOpenPosition;
    if (openPosition != null &&
        bookmark.targetKind == BookmarkTargetKind.book) {
      openPosition(bookmark.index);
      _finishOpening(context);
      return;
    }
    final tab = _tabHighlightingBookmark(
      bookmark,
      readingLayoutWidthOf(context),
    );

    context.read<TabsBloc>().add(
      OpenOrFocusTab(
        tab,
        targetTitle: targetTitle,
        // סימניה מצביעה על מיקום ספציפי. אם הספר כבר פתוח בטאב אחר,
        // נרצה לגלול אותו למיקום של הסימניה ולא רק לתת לו focus.
        navigateToPositionIfReused: true,
      ),
    );
    context.read<NavigationBloc>().add(const NavigateToScreen(Screen.reading));
    _finishOpening(context);
  }

  void _finishOpening(BuildContext context) {
    final onOpened = widget.onOpened;
    if (onOpened != null) {
      onOpened();
    } else {
      DialogPanelScope.dismissIfShown(context);
    }
  }

  /// הטאב של [bookmark]; בספר טקסט השורה שלה תודגש לרגע כשתוצג בטאב הפעיל.
  static OpenedTab _tabHighlightingBookmark(
    Bookmark bookmark,
    double? screenWidth,
  ) {
    final tab = tabFromBookmark(bookmark, screenWidth: screenWidth);
    if (tab is TextBookTab) tab.highlightLineWhenVisible(bookmark.index);
    return tab;
  }

  /// פותח את כל ספרי הקבוצה במיקומם השמור, לצד הטאבים הקיימים.
  /// ספר שכבר פתוח מקבל מיקוד ונגלל למיקום הסימניה.
  void _openGroup(BuildContext context, BookmarkGroup group) {
    final tabsBloc = context.read<TabsBloc>();
    final screenWidth = readingLayoutWidthOf(context);
    for (final bookmark in group.items) {
      tabsBloc.add(
        OpenOrFocusTab(
          // כל ספר מודגש כשהשורה שלו מוצגת בטאב הפעיל.
          _tabHighlightingBookmark(bookmark, screenWidth),
          targetTitle: bookmark.ref,
          navigateToPositionIfReused: true,
        ),
      );
    }
    // הספר הראשון בקבוצה הוא הראשי — מחזירים אליו את המיקוד אחרי שכולם נפתחו.
    if (group.items.length > 1) {
      final first = group.items.first;
      tabsBloc.add(
        OpenOrFocusTab(
          _tabHighlightingBookmark(first, screenWidth),
          targetTitle: first.ref,
        ),
      );
    }
    context.read<NavigationBloc>().add(const NavigateToScreen(Screen.reading));
    _finishOpening(context);
  }

  Future<void> _renameGroup(BuildContext context, BookmarkGroup group) async {
    final bloc = context.read<BookmarkBloc>();
    final result = await showInputDialog(
      context: context,
      title: 'שינוי שם הסימניה המרוכזת',
      labelText: 'שם',
      initialValue: group.name,
    );
    if (result == null || result.trim().isEmpty) return;
    bloc.renameGroup(group.id, result);
  }

  /// מחיקת סימניה מרוכזת. פעולה בלתי הפיכה ולכן מאושרת בדיאלוג אזהרה.
  Future<void> _deleteGroup(BuildContext context, BookmarkGroup group) async {
    final bloc = context.read<BookmarkBloc>();
    final confirmed = await showWarningDialog(
      context: context,
      title: 'למחוק את הסימניה המרוכזת?',
      content: 'הסימניה המרוכזת "${group.name}" תימחק.',
      subtitle: 'לא ניתן לשחזר סימניה שנמחקה.',
      confirmText: 'מחק',
    );
    if (confirmed != true) return;
    bloc.removeGroup(group.id);
    UiSnack.show(NotesMessages.groupBookmarkDeleted);
  }

  Widget _buildGroupsSection(BuildContext context, List<BookmarkGroup> groups) {
    if (DialogPanelScope.isCompactList(context)) {
      return _buildCompactGroups(context, groups);
    }
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: AppTokens.spaceSM),
          child: Text(
            'סימניות מרוכזות',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: cs.primary,
            ),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 180),
          // כרטיס בהיר, כמו קבוצות הסימניות שמתחת (q12, DD-11).
          child: Material(
            color: AppSurfaces.card(context),
            shape: RoundedRectangleBorder(
              borderRadius: AppTokens.borderRadiusAll,
            ),
            clipBehavior: Clip.antiAlias,
            child: ListView.separated(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: groups.length,
              separatorBuilder: (_, _) =>
                  Divider(height: 1, color: AppSurfaces.subtleDivider(cs)),
              itemBuilder: (context, i) {
                final group = groups[i];
                final count = group.items.length;
                return InkWell(
                  onTap: () => _openGroup(context, group),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppTokens.spaceMD,
                      vertical: AppTokens.spaceSM,
                    ),
                    child: Row(
                      children: [
                        const ListIconBadge(
                          icon: Icon(FluentIcons.bookmark_multiple_24_regular),
                        ),
                        const SizedBox(width: AppTokens.spaceMD),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                group.name,
                                style: TextStyle(
                                  fontSize: AppTokens.fontLG,
                                  fontWeight: FontWeight.bold,
                                  color: cs.primary,
                                ),
                              ),
                              Text(
                                count == 1 ? 'ספר אחד' : '$count ספרים',
                                style: TextStyle(
                                  fontSize: AppTokens.fontMD,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(
                            FluentIcons.edit_24_regular,
                            color: cs.onSurfaceVariant,
                          ),
                          tooltip: 'שינוי שם',
                          onPressed: () => _renameGroup(context, group),
                        ),
                        IconButton(
                          icon: Icon(
                            FluentIcons.delete_24_regular,
                            color: cs.onSurfaceVariant,
                          ),
                          tooltip: 'מחיקה',
                          onPressed: () => _deleteGroup(context, group),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: AppTokens.spaceSM),
      ],
    );
  }

  Widget _buildCompactGroups(
    BuildContext context,
    List<BookmarkGroup> groups,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceXS),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const CompactListHeader(title: 'סימניות מרוכזות'),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 180),
            child: ListView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: groups.length,
              itemBuilder: (context, i) {
                final group = groups[i];
                final count = group.items.length;
                return CompactListRow(
                  icon: const Icon(FluentIcons.bookmark_multiple_24_regular),
                  title: Text(group.name),
                  subtitle: group.items
                      .map((bookmark) => bookmark.book.title)
                      .join(', '),
                  trailingText: count == 1 ? 'ספר אחד' : '$count ספרים',
                  onTap: () => _openGroup(context, group),
                  actions: [
                    CompactRowAction(
                      icon: FluentIcons.edit_24_regular,
                      tooltip: 'שינוי שם',
                      onPressed: () => _renameGroup(context, group),
                    ),
                    CompactRowAction(
                      icon: FluentIcons.delete_24_regular,
                      tooltip: 'מחיקה',
                      onPressed: () => _deleteGroup(context, group),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchTrailing(
    BuildContext context, {
    required String? activeId,
    required bool hasSharedBookmarks,
  }) {
    final inPanel = widget.sortMode != null;
    final sortButton = inPanel
        ? const SizedBox.shrink()
        : _buildSortButton(context);
    final bookFilter = widget.bookFilter;
    if (bookFilter != null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 8),
            child: IconButton(
              icon: const Icon(FluentIcons.bookmark_add_24_regular),
              color: Theme.of(context).colorScheme.primary,
              tooltip: _addBookBookmarkText,
              onPressed: () => _addBookBookmark(context, bookFilter),
            ),
          ),
          sortButton,
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (activeId != null && hasSharedBookmarks)
          IconButton(
            icon: const Icon(FluentIcons.folder_arrow_right_24_regular),
            tooltip: 'שייך את הסימניות המשותפות לשולחן עבודה זה',
            onPressed: () => _assignShared(context, activeId),
          ),
        if (!inPanel)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 8),
            child: IconButton(
              icon: const Icon(FluentIcons.bookmark_multiple_24_regular),
              color: Theme.of(context).colorScheme.primary,
              tooltip: 'שמור סימניה לכל הספרים הפתוחים',
              onPressed: () => showSaveGroupBookmarkDialog(context),
            ),
          ),
        sortButton,
      ],
    );
  }

  static const _addBookBookmarkText = 'הוסף סימניה לספר (פתיחה במקום האחרון)';

  void _addBookBookmark(BuildContext context, Book book) {
    final added = context.read<BookmarkBloc>().addBookBookmark(
      book: book,
      workspaceId: activeWorkspaceIdOf(context),
    );
    UiSnack.showQuick(
      added ? NotesMessages.bookmarkAdded : NotesMessages.bookmarkAlreadyExists,
    );
  }

  static int _currentBookmarkIndex(BookmarkBloc bloc, Bookmark bookmark) {
    final identity = bookmark.bookmarkIdentity;
    return bloc.state.bookmarks.indexWhere(
      (b) => b.bookmarkIdentity == identity,
    );
  }

  /// עריכת טקסט התיאור המוצג של סימניה. ערך ריק מאפס לברירת המחדל (המיקום).
  Future<void> _editBookmarkLabel(
    BuildContext context,
    Bookmark bookmark,
  ) async {
    final bloc = context.read<BookmarkBloc>();
    final current = bookmark.label?.trim().isNotEmpty == true
        ? bookmark.label!.trim()
        : bookmarkLocationSubtitle(bookmark);
    final result = await showInputDialog(
      context: context,
      title: 'עריכת תיאור הסימניה',
      labelText: 'תיאור',
      initialValue: current,
    );
    if (result == null) return;
    bloc.updateBookmarkLabel(_currentBookmarkIndex(bloc, bookmark), result);
  }

  Future<void> _assignShared(BuildContext context, String workspaceId) async {
    final count = await context.read<BookmarkBloc>().assignSharedBookmarks(
      workspaceId,
    );
    if (count != null) {
      UiSnack.show(NotesMessages.bookmarksAssignedToWorkspace(count));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bookFilter = widget.bookFilter;
    final filterIdentity = bookFilter == null ? null : bookIdentity(bookFilter);
    return BlocBuilder<BookmarkBloc, BookmarkState>(
      builder: (context, state) {
        final scope = WorkspaceScope.of(context, listen: true);
        final hasSharedBookmarks =
            bookFilter == null &&
            scope.activeId != null &&
            state.bookmarks.any((b) => WorkspaceScope.isShared(b.workspaceId));
        final groups = state.groups
            .where((g) => scope.isVisible(g.workspaceId))
            .toList();
        // ספר עם 2+ סימניות יקבל קבוצה משלו
        final countPerBook = _getCountPerBook(state.bookmarks, scope);

        String bookmarkGroupKey(Bookmark bm) {
          final id = bookIdentity(bm.book);
          if ((countPerBook[id] ?? 0) > 1) return 'book:$id';
          return 'folder:${bm.book.categoryPath ?? id}';
        }

        String? bookmarkGroupTitle(Bookmark bm) {
          final id = bookIdentity(bm.book);
          if ((countPerBook[id] ?? 0) > 1) return bm.book.title;
          final path = bm.book.categoryPath;
          if (path == null || path.isEmpty) return bm.book.title;
          final segments = path.split(', ').where((s) => s.isNotEmpty).toList();
          return segments.isNotEmpty ? segments.last : bm.book.title;
        }

        final byDate = _sortMode == BookmarkSortMode.dateAdded;
        final compact = DialogPanelScope.isCompactList(context);
        final fit = DialogPanelScope.isShrinkToContent(context)
            ? FlexFit.loose
            : FlexFit.tight;

        final listView = ItemsListView(
          searchFocusNode: _searchFocusNode,
          useNavigationSearch: widget.useNavigationSearch,
          items: state.bookmarks,
          searchFieldTrailing: _buildSearchTrailing(
            context,
            activeId: scope.activeId,
            hasSharedBookmarks: hasSharedBookmarks,
          ),
          belowSearch: compact && bookFilter == null && groups.isNotEmpty
              ? _buildGroupsSection(context, groups)
              : null,
          footer: compact && bookFilter == null
              ? CompactListRow(
                  icon: const Icon(FluentIcons.bookmark_add_24_regular),
                  title: const Text('שמור סימניה לכל הספרים הפתוחים'),
                  onTap: () => showSaveGroupBookmarkDialog(context),
                )
              : null,
          searchAliasesBuilder: bookmarkSearchAliases,
          searchTitleBuilder: bookmarkSearchTitle,
          searchKeyBuilder: (item) {
            final bookmark = item as Bookmark;
            return '${bookmark.ref} ${bookmark.label ?? ''}';
          },
          itemSortComparator: byDate
              ? (a, b) => _compareByDateAdded(a as Bookmark, b as Bookmark)
              : (a, b) => _compareBookmarks(b as Bookmark, a as Bookmark),
          additionalFilter: (item) =>
              scope.isVisible((item as Bookmark).workspaceId) &&
              (filterIdentity == null ||
                  bookIdentity(item.book) == filterIdentity),
          groupKeyBuilder: byDate
              ? (item) => _dateGroups.keyFor((item as Bookmark).createdAt)
              : (item) => bookmarkGroupKey(item as Bookmark),
          groupTitleBuilder: byDate
              ? (item) => _dateGroups.labelFor((item as Bookmark).createdAt)
              // בתצוגת ספר בודד שם הספר ידוע, וכותרת קבוצה רק מכפילה אותו.
              : (item) => bookFilter != null
                    ? null
                    : bookmarkGroupTitle(item as Bookmark),
          onItemTap: (ctx, item, originalIndex) =>
              _openBook(ctx, item, targetTitle: item.ref),
          onEdit: (ctx, item, _) => _editBookmarkLabel(ctx, item as Bookmark),
          onDelete: (ctx, originalIndex) {
            final bloc = ctx.read<BookmarkBloc>();
            final index = _currentBookmarkIndex(
              bloc,
              state.bookmarks[originalIndex],
            );
            if (bloc.removeBookmark(index)) {
              UiSnack.show(NotesMessages.bookmarkDeleted);
            }
          },
          onClearAll: (ctx) => confirmClearBookmarks(ctx, bookFilter),
          hintText: 'חפש בסימניות...',
          searchIcon: OtzariaIcons.search_in_bookmarks_24_regular,
          emptyText: bookFilter == null ? 'אין סימניות' : 'אין סימניות בספר זה',
          notFoundText: 'לא נמצאו תוצאות',
          clearAllText: bookFilter == null
              ? 'מחק את כל הסימניות'
              : 'מחק סימניות הספר',
          leadingIconBuilder: (item) => Icon(bookFormatIcon(item.book as Book)),
          subtitleBuilder: (item) {
            final label = (item as Bookmark).label?.trim();
            if (label != null && label.isNotEmpty) return label;
            return bookmarkLocationSubtitle(item);
          },
          // כשמוצג ה-label, המיקום (פרק/עמוד) זמין בריחוף כדי לא לאבד אותו.
          subtitleTooltipBuilder: (item) {
            final label = (item as Bookmark).label?.trim();
            if (label == null || label.isEmpty) return null;
            return bookmarkLocationSubtitle(item);
          },
        );

        // כשאין סימניות ItemsListView מציג רק את טקסט המצב הריק, בלי שורת
        // החיפוש — ולכן כפתור השמירה המרוכזת שבה לא נראה. מציגים אותו במרכז.
        if (bookFilter == null &&
            !state.bookmarks.any((b) => scope.isVisible(b.workspaceId))) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (groups.isNotEmpty) _buildGroupsSection(context, groups),
              Flexible(
                fit: fit,
                child: OtzariaEmptyState(
                  icon: FluentIcons.bookmark_24_regular,
                  title: groups.isEmpty
                      ? 'אין סימניות'
                      : context.settingsText('אין סימניות לספר בודד'),
                  action: ActionButton.neutral(
                    text: 'שמור סימניה לכל הספרים הפתוחים',
                    icon: FluentIcons.bookmark_multiple_24_regular,
                    onPressed: () => showSaveGroupBookmarkDialog(context),
                  ),
                ),
              ),
            ],
          );
        }

        // בלי סימניות אין שורת חיפוש, ולכן כפתור סימניית הספר מוצג במרכז.
        if (bookFilter != null && (countPerBook[filterIdentity] ?? 0) == 0) {
          return OtzariaEmptyState(
            icon: OtzariaIcons.search_in_bookmarks_24_regular,
            title: 'אין סימניות בספר זה',
            action: ActionButton.neutral(
              text: _addBookBookmarkText,
              icon: FluentIcons.bookmark_add_24_regular,
              onPressed: () => _addBookBookmark(context, bookFilter),
            ),
          );
        }

        if (compact || bookFilter != null || groups.isEmpty) return listView;
        return Column(
          children: [
            _buildGroupsSection(context, groups),
            Expanded(child: listView),
          ],
        );
      },
    );
  }

  Widget _buildSortButton(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 8),
      child: AppPopupMenuButton<BookmarkSortMode>(
        icon: const Icon(FluentIcons.arrow_sort_24_regular),
        tooltip: 'מיון',
        highlighted: true,
        initialValue: _sortMode,
        onSelected: _onSortModeChanged,
        entries: _sortEntries,
      ),
    );
  }
}

/// קיבוץ "לפי תאריך הוספה". השבוע מתחיל ביום ראשון (מנהג ישראלי).
/// הגבולות נשמרים כל עוד היום והיסטי אזור הזמן שלהם לא השתנו.
class BookmarkDateGroups {
  static const _keys = [
    '1_today',
    '2_yesterday',
    '3_this_week',
    '4_last_week',
    '5_this_month',
    '6_prev_month',
    '7_this_year',
  ];

  static const _labels = {
    '1_today': 'היום',
    '2_yesterday': 'אתמול',
    '3_this_week': 'השבוע',
    '4_last_week': 'שבוע שעבר',
    '5_this_month': 'החודש',
    '6_prev_month': 'חודש קודם',
    '7_this_year': 'השנה',
    '8_older': 'ישן יותר',
  };

  List<DateTime> _starts = const [];
  List<Duration> _offsets = const [];

  /// תחילת כל תקופה ב-[_keys], מהחדשה לישנה.
  List<DateTime> periodStarts(DateTime now) {
    if (_starts.isNotEmpty) {
      final today = _starts.first;
      if (today.year == now.year &&
          today.month == now.month &&
          today.day == now.day &&
          _offsetsUnchanged()) {
        return _starts;
      }
    }
    final today = DateTime(now.year, now.month, now.day);
    // ראשון=weekday 7 → 7%7=0, שני=1, ..., שבת=6
    final startOfThisWeek = addCalendarDays(today, -(today.weekday % 7));
    _starts = [
      today,
      addCalendarDays(today, -1),
      startOfThisWeek,
      addCalendarDays(startOfThisWeek, -7),
      DateTime(now.year, now.month, 1),
      now.month == 1
          ? DateTime(now.year - 1, 12, 1)
          : DateTime(now.year, now.month - 1, 1),
      DateTime(now.year, 1, 1),
    ];
    _offsets = [for (final start in _starts) start.timeZoneOffset];
    return _starts;
  }

  bool _offsetsUnchanged() {
    // ההיסט ב-DateTime ישן מחושב מחדש; גם גבול היסטורי יכול לשנות היסט לבדו.
    for (var i = 0; i < _starts.length; i++) {
      if (_starts[i].timeZoneOffset != _offsets[i]) return false;
    }
    return true;
  }

  String keyFor(DateTime? date, {DateTime? now}) {
    if (date == null) return '8_older';
    final starts = periodStarts(now ?? DateTime.now());
    final d = DateTime(date.year, date.month, date.day);
    for (var i = 0; i < starts.length; i++) {
      if (!d.isBefore(starts[i])) return _keys[i];
    }
    return '8_older';
  }

  String labelFor(DateTime? date, {DateTime? now}) =>
      _labels[keyFor(date, now: now)]!;
}
