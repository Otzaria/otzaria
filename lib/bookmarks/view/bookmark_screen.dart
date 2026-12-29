import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/utils/ui/book_format_icon.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/utils/bookmark_location.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/models/bookmark_sort_mode.dart';
import 'package:otzaria/bookmarks/utils/bookmark_date_groups.dart';
import 'package:otzaria/bookmarks/view/group_bookmark_form.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_header.dart';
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
import 'package:otzaria/widgets/lists/compact_row_edit.dart';
import 'package:otzaria/widgets/lists/inline_confirm.dart';
import 'package:otzaria/widgets/lists/items_list_view.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/utils/ui/reading_left_pane_policy.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';

/// הסימניות: תוכן החלונית שנפתחת מפס הכותרת, ולשונית בחלונית הניווט של ספר.
class BookmarkView extends StatefulWidget {
  /// אם מסופק, מסונן לרשימה רק סימניות שזהות הספר שלהן זהה לזו של [bookFilter].
  final Book? bookFilter;

  /// המארח מחליט מה לסגור אחרי הפתיחה. null — חלונית פס הכותרת נסגרת.
  final VoidCallback? onOpened;

  /// בחלונית הניווט: החיפוש משתתף במיקוד של הלשונית הפעילה, ואין כותרת.
  final bool useNavigationSearch;

  /// ניווט בספר שכבר מוצג אצל המארח. סימניות למפרשים נפתחות כרגיל.
  final ValueChanged<int>? onOpenPosition;

  const BookmarkView({
    super.key,
    this.bookFilter,
    this.onOpened,
    this.useNavigationSearch = false,
    this.onOpenPosition,
  });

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
  final _edit = CompactRowEdit();
  InlineConfirm? _confirm;
  GroupBookmarkDraft? _groupDraft;

  /// השולחן שממנו נאספו הספרים, גם אם הוחלף לפני השמירה.
  WorkspaceScope _groupScope = WorkspaceScope.all;
  TitleBarFlyoutController? _flyout;

  @override
  void initState() {
    super.initState();
    _sortMode = loadBookmarkSortMode();
    if (widget.useNavigationSearch) return;
    _flyout = TitleBarFlyoutController.of(context)
      ..addListener(_handleNewGroupRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handleNewGroupRequest();
    });
  }

  void _handleNewGroupRequest() {
    if (mounted &&
        widget.bookFilter == null &&
        _flyout!.takeNewGroupRequest()) {
      _startGroup();
    }
  }

  @override
  void dispose() {
    _flyout?.removeListener(_handleNewGroupRequest);
    _edit.dispose();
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
    bool inBackground = false,
  }) {
    if (bookmark.followsLastPosition) {
      // בלי מיקום, ולפני הניווט במארח: ספר פתוח נשאר במקומו ולא קופץ
      // לתחילתו, ואחר נפתח במקום הקריאה האחרון. בלשונית הסימניות של הספר
      // הפתוח נשארים בכרטיסייה הפעילה, גם כשהספר פתוח בכרטיסייה נוספת.
      if (widget.onOpenPosition == null &&
          (widget.bookFilter == null || widget.onOpened == null)) {
        bookOpenCoordinatorOf(
          context,
        ).openBook(bookmark.book, null, '', applyNewTabPreference: false);
      }
      if (!inBackground) _finishOpening(context);
      return;
    }
    final openPosition = widget.onOpenPosition;
    if (openPosition != null &&
        !inBackground &&
        bookmark.targetKind == BookmarkTargetKind.book) {
      openPosition(bookmark.index);
      _finishOpening(context);
      return;
    }

    context.read<TabsBloc>().add(
      OpenOrFocusTab(
        _tabHighlightingBookmark(bookmark, readingLayoutWidthOf(context)),
        targetTitle: bookmark.ref,
        // סימניה מצביעה על מיקום ספציפי. אם הספר כבר פתוח בטאב אחר,
        // נרצה לגלול אותו למיקום של הסימניה ולא רק לתת לו focus.
        navigateToPositionIfReused: true,
        inBackground: inBackground,
      ),
    );
    if (inBackground) return;
    context.read<NavigationBloc>().add(const NavigateToScreen(Screen.reading));
    _finishOpening(context);
  }

  void _finishOpening(BuildContext context) {
    final onOpened = widget.onOpened;
    if (onOpened != null) {
      onOpened();
    } else {
      TitleBarFlyoutController.of(context).closeAfterOpening();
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
  /// ספר שכבר פתוח מקבל מיקוד ונגלל למיקום הסימניה. מקום נוסף באותו ספר
  /// נפתח בטאב משלו, ולא מזיז את הטאב של המקום הקודם (#8472).
  void _openGroup(
    BuildContext context,
    BookmarkGroup group, {
    bool inBackground = false,
  }) {
    final tabsBloc = context.read<TabsBloc>();
    final screenWidth = readingLayoutWidthOf(context);
    final seenBooks = <String>{};
    for (final bookmark in group.items) {
      tabsBloc.add(
        OpenOrFocusTab(
          // כל ספר מודגש כשהשורה שלו מוצגת בטאב הפעיל.
          _tabHighlightingBookmark(bookmark, screenWidth),
          targetTitle: bookmark.ref,
          navigateToPositionIfReused: true,
          reuseOnlyAtSameLocation: !seenBooks.add(bookIdentity(bookmark.book)),
          inBackground: inBackground,
        ),
      );
    }
    if (inBackground) return;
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

  void _ask(InlineConfirm confirm) => setState(() => _confirm = confirm);

  void _closeConfirm() {
    if (mounted) setState(() => _confirm = null);
  }

  void _askDeleteGroup(BuildContext context, BookmarkGroup group) => _ask(
    InlineConfirm(
      title: 'למחוק את הסימניה המרוכזת?',
      message:
          'הסימניה המרוכזת "${group.name}" תימחק. '
          'לא ניתן לשחזר סימניה שנמחקה.',
      onCancel: _closeConfirm,
      onConfirm: () {
        context.read<BookmarkBloc>().removeGroup(group.id);
        _closeConfirm();
        UiSnack.show(NotesMessages.groupBookmarkDeleted);
      },
    ),
  );

  Future<void> _startGroup() async {
    final scope = WorkspaceScope.of(context);
    final draft = await collectOpenBooks(context.read<TabsBloc>().state);
    if (!mounted) return;
    if (draft == null) {
      UiSnack.show(NotesMessages.noOpenBooksForGroupBookmark);
      return;
    }
    setState(() {
      _groupDraft = draft;
      _groupScope = scope;
    });
  }

  void _saveGroup(String name, List<Bookmark> selected) {
    if (selected.isEmpty) {
      UiSnack.show(NotesMessages.groupBookmarkNoSelection);
      return;
    }
    final bloc = context.read<BookmarkBloc>();
    final scope = _groupScope;
    final group = BookmarkGroup(
      name: name,
      items: selected,
      createdAt: DateTime.now(),
      workspaceId: scope.activeId,
    );
    void finish(String message) {
      setState(() {
        _groupDraft = null;
        _confirm = null;
      });
      UiSnack.show(message);
    }

    void saveNew() {
      bloc.addGroup(group);
      finish(NotesMessages.groupBookmarkSaved);
    }

    final similar = bloc.findSimilarGroup(group.bookIdentities, scope: scope);
    if (similar == null) {
      saveNew();
      return;
    }
    _ask(
      InlineConfirm(
        title: 'סימניה מרוכזת דומה כבר קיימת',
        message:
            'כבר שמורה הסימניה המרוכזת "${similar.name}" עבור ספרים אלה או '
            'רובם. האם להחליף אותה במיקומים החדשים, או לשמור סימניה נוספת?',
        isDestructive: false,
        confirmText: 'החלף את הישנה',
        alternativeText: 'שמור כסימניה נוספת',
        onCancel: _closeConfirm,
        onAlternative: saveNew,
        onConfirm: () {
          bloc.replaceGroup(similar.id, group);
          finish(NotesMessages.groupBookmarkReplaced);
        },
      ),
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

  static Object _editKeyOf(Object item) => item is BookmarkGroup
      ? 'group:${item.id}'
      : (item as Bookmark).bookmarkIdentity;

  void _startEdit(Object item) => _edit.start(
    _editKeyOf(item),
    item is BookmarkGroup ? item.name : _descriptionOf(item as Bookmark),
  );

  /// תיאור ריק מאפס לברירת המחדל (המיקום). שם של סימנייה מרוכזת לא יתרוקן.
  void _saveEdit(Object item, String text) {
    final bloc = context.read<BookmarkBloc>();
    if (item is BookmarkGroup) {
      if (text.isNotEmpty) bloc.renameGroup(item.id, text);
      return;
    }
    bloc.updateBookmarkLabel(
      _currentBookmarkIndex(bloc, item as Bookmark),
      text,
    );
  }

  void _deleteBookmark(BuildContext context, Bookmark bookmark) {
    final bloc = context.read<BookmarkBloc>();
    if (bloc.removeBookmark(_currentBookmarkIndex(bloc, bookmark))) {
      UiSnack.show(NotesMessages.bookmarkDeleted);
    }
  }

  static String _descriptionOf(Bookmark bookmark) {
    final label = bookmark.label?.trim();
    return label == null || label.isEmpty
        ? bookmarkLocationSubtitle(bookmark)
        : label;
  }

  Future<void> _assignShared(BuildContext context, String workspaceId) async {
    final count = await context.read<BookmarkBloc>().assignSharedBookmarks(
      workspaceId,
    );
    if (count != null) {
      UiSnack.show(NotesMessages.bookmarksAssignedToWorkspace(count));
    }
  }

  void _askClearAll(BuildContext context) {
    final bookFilter = widget.bookFilter;
    final scope = WorkspaceScope.of(context);
    _ask(
      InlineConfirm(
        title: bookFilter == null
            ? 'למחוק את כל הסימניות?'
            : 'למחוק את סימניות הספר?',
        message:
            '${bookFilter == null ? 'כל הסימניות השמורות יימחקו.' : 'כל הסימניות בספר "${bookFilter.title}" יימחקו.'} '
            'לא ניתן לשחזר סימניות שנמחקו.',
        onCancel: _closeConfirm,
        onConfirm: () {
          final bloc = context.read<BookmarkBloc>();
          _closeConfirm();
          if (bookFilter == null) {
            bloc.clearBookmarks(scope: scope);
            UiSnack.show(NotesMessages.allBookmarksDeleted);
          } else if (bloc.clearBookmarksForBook(bookFilter, scope: scope)) {
            // ההודעה רק אם באמת היו לספר סימניות.
            UiSnack.show(NotesMessages.bookBookmarksDeleted);
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<BookmarkBloc, BookmarkState>(builder: _buildPanel);
  }

  Widget _buildPanel(BuildContext context, BookmarkState state) {
    final bookFilter = widget.bookFilter;
    final filterIdentity = bookFilter == null ? null : bookIdentity(bookFilter);
    final inNavigation = widget.useNavigationSearch;
    final fill =
        inNavigation ||
        (TitleBarFlyoutScope.maybeOf(context)?.isDocked ?? false);
    final scope = WorkspaceScope.of(context, listen: true);
    final groups = bookFilter != null
        ? const <BookmarkGroup>[]
        : state.groups.where((g) => scope.isVisible(g.workspaceId)).toList();
    // ספר עם 2+ סימניות יקבל קבוצה משלו
    final countPerBook = _getCountPerBook(state.bookmarks, scope);

    // בלי סימניות אין בחלונית הניווט שורת חיפוש, ולכן כפתור ההוספה במרכז.
    if (inNavigation &&
        bookFilter != null &&
        (countPerBook[filterIdentity] ?? 0) == 0) {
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

    return ListPanelBody(
      fill: fill,
      confirm: _confirm,
      header: inNavigation ? null : _buildHeader(context, state, scope),
      child: ItemsListView(
        searchFocusNode: _searchFocusNode,
        useNavigationSearch: inNavigation,
        shrinkWrap: !fill,
        items: [...groups, ...state.bookmarks],
        searchFieldTrailing: inNavigation
            ? _buildNavigationTrailing(context, bookFilter!)
            : null,
        footer: _buildFooter(context),
        searchAliasesBuilder: (item) =>
            item is Bookmark ? bookmarkSearchAliases(item) : const [],
        searchTitleBuilder: (item) =>
            item is Bookmark ? bookmarkSearchTitle(item) : null,
        searchKeyBuilder: (item) {
          if (item is BookmarkGroup) {
            return [
              item.name,
              for (final bookmark in item.items) bookmark.book.title,
            ].join(' ');
          }
          final bookmark = item as Bookmark;
          return '${bookmark.ref} ${bookmark.label ?? ''}';
        },
        itemSortComparator: _sortMode == BookmarkSortMode.dateAdded
            ? _byDateAdded
            : _byCategory,
        additionalFilter: (item) =>
            item is BookmarkGroup ||
            scope.isVisible((item as Bookmark).workspaceId) &&
                (filterIdentity == null ||
                    bookIdentity(item.book) == filterIdentity),
        groupKeyBuilder: (item) => _groupKey(item, countPerBook),
        groupTitleBuilder: (item) => _groupTitle(item, countPerBook),
        onItemTap: (context, item, _) => item is BookmarkGroup
            ? _openGroup(context, item)
            : _openBook(context, item as Bookmark),
        onItemOpenInBackground: (context, item, _) => item is BookmarkGroup
            ? _openGroup(context, item, inBackground: true)
            : _openBook(context, item as Bookmark, inBackground: true),
        edit: _edit,
        editKeyBuilder: (item) => _editKeyOf(item as Object),
        editLabelBuilder: (item) => item is BookmarkGroup ? 'שם' : 'תיאור',
        onEditSubmitted: (item, text) => _saveEdit(item as Object, text),
        actionsBuilder: (context, item) => [
          CompactRowAction(
            icon: FluentIcons.edit_24_regular,
            tooltip: item is BookmarkGroup
                ? context.settingsText('שנה שם')
                : context.settingsText('ערוך תיאור'),
            onPressed: () => _startEdit(item as Object),
          ),
          CompactRowAction(
            icon: FluentIcons.delete_24_regular,
            tooltip: context.settingsText('מחק'),
            isDestructive: true,
            onPressed: () => item is BookmarkGroup
                ? _askDeleteGroup(context, item)
                : _deleteBookmark(context, item as Bookmark),
          ),
        ],
        hintText: 'חיפוש בסימניות',
        searchIcon: OtzariaIcons.search_in_bookmarks_24_regular,
        emptyText: bookFilter == null ? 'אין סימניות' : 'אין סימניות בספר זה',
        notFoundText: 'לא נמצאו תוצאות',
        leadingIconBuilder: (item) => Icon(
          item is BookmarkGroup
              ? FluentIcons.bookmark_multiple_24_regular
              : bookFormatIcon((item as Bookmark).book),
        ),
        titleBuilder: (item) =>
            item is BookmarkGroup ? item.name : (item as Bookmark).book.title,
        subtitleBuilder: (item) {
          if (item is! BookmarkGroup) return _descriptionOf(item as Bookmark);
          final count = item.items.length;
          return count == 1 ? 'ספר אחד' : '$count ספרים';
        },
        // כשמוצג תיאור, המיקום (פרק/עמוד) זמין בריחוף כדי לא לאבד אותו.
        subtitleTooltipBuilder: (item) {
          if (item is BookmarkGroup) {
            return item.items.map((b) => b.book.title).join('\n');
          }
          final label = (item as Bookmark).label?.trim();
          return label == null || label.isEmpty
              ? null
              : bookmarkLocationSubtitle(item);
        },
      ),
    );
  }

  /// הסימניות המרוכזות תמיד בראש, לפי סדר השמירה.
  static int _groupsFirst(
    Object? a,
    Object? b,
    int Function(Bookmark, Bookmark) compare,
  ) => switch ((a, b)) {
    (final Bookmark a, final Bookmark b) => compare(a, b),
    (BookmarkGroup(), Bookmark()) => -1,
    (Bookmark(), BookmarkGroup()) => 1,
    _ => 0,
  };

  static int _byDateAdded(dynamic a, dynamic b) =>
      _groupsFirst(a, b, _compareByDateAdded);

  static int _byCategory(dynamic a, dynamic b) =>
      _groupsFirst(a, b, (a, b) => _compareBookmarks(b, a));

  String _groupKey(dynamic item, Map<String, int> countPerBook) {
    if (item is! Bookmark) return 'groups';
    if (_sortMode == BookmarkSortMode.dateAdded) {
      return _dateGroups.keyFor(item.createdAt);
    }
    final id = bookIdentity(item.book);
    if ((countPerBook[id] ?? 0) > 1) return 'book:$id';
    return 'folder:${item.book.categoryPath ?? id}';
  }

  String? _groupTitle(dynamic item, Map<String, int> countPerBook) {
    if (item is! Bookmark) return 'סימניות מרוכזות';
    if (_sortMode == BookmarkSortMode.dateAdded) {
      return _dateGroups.labelFor(item.createdAt);
    }
    // בתצוגת ספר בודד שם הספר ידוע, וכותרת קבוצה רק מכפילה אותו.
    if (widget.bookFilter != null) return null;
    if ((countPerBook[bookIdentity(item.book)] ?? 0) > 1) {
      return item.book.title;
    }
    final segments = (item.book.categoryPath ?? '')
        .split(', ')
        .where((s) => s.isNotEmpty);
    return segments.isEmpty ? item.book.title : segments.last;
  }

  Widget _buildHeader(
    BuildContext context,
    BookmarkState state,
    WorkspaceScope scope,
  ) {
    final bookFilter = widget.bookFilter;
    final activeId = scope.activeId;
    return TitleBarFlyoutHeader(
      title: bookFilter == null
          ? context.settingsText('סימניות')
          : '${context.settingsText('סימניות')}: ${bookFilter.title}',
      actions: [
        if (bookFilter == null &&
            activeId != null &&
            state.bookmarks.any((b) => WorkspaceScope.isShared(b.workspaceId)))
          TitleBarFlyoutButton(
            icon: FluentIcons.folder_arrow_right_24_regular,
            tooltip: 'שייך את הסימניות המשותפות לשולחן עבודה זה',
            onPressed: () => _assignShared(context, activeId),
          ),
        _buildSortButton(context),
        TitleBarFlyoutButton(
          icon: FluentIcons.delete_24_regular,
          tooltip: context.settingsText(
            bookFilter == null ? 'מחק את כל הסימניות' : 'מחק סימניות הספר',
          ),
          onPressed: () => _askClearAll(context),
        ),
      ],
    );
  }

  Widget _buildFooter(BuildContext context) {
    final bookFilter = widget.bookFilter;
    if (widget.useNavigationSearch) {
      return CompactListFooter(
        icon: FluentIcons.delete_24_regular,
        text: 'מחק סימניות הספר',
        onPressed: () => _askClearAll(context),
      );
    }
    if (bookFilter != null) {
      return CompactListFooter(
        icon: FluentIcons.bookmark_add_24_regular,
        text: _addBookBookmarkText,
        onPressed: () => _addBookBookmark(context, bookFilter),
      );
    }
    final draft = _groupDraft;
    if (draft != null) {
      return GroupBookmarkForm(
        key: ObjectKey(draft),
        draft: draft,
        onSave: _saveGroup,
        onCancel: () => setState(() => _groupDraft = null),
      );
    }
    return CompactListFooter(
      icon: FluentIcons.bookmark_multiple_24_regular,
      text: context.settingsText('סימנייה לכל הספרים הפתוחים'),
      onPressed: _startGroup,
    );
  }

  Widget _buildNavigationTrailing(BuildContext context, Book book) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      TitleBarFlyoutButton(
        icon: FluentIcons.bookmark_add_24_regular,
        tooltip: _addBookBookmarkText,
        onPressed: () => _addBookBookmark(context, book),
      ),
      _buildSortButton(context),
    ],
  );

  Widget _buildSortButton(BuildContext context) =>
      AppPopupMenuButton<BookmarkSortMode>(
        icon: const Icon(
          FluentIcons.arrow_sort_24_regular,
          size: AppTokens.iconMD,
        ),
        tooltip: context.settingsText('מיון'),
        constraints: const BoxConstraints.tightFor(
          width: TitleBarFlyoutButton.extent,
          height: TitleBarFlyoutButton.extent,
        ),
        initialValue: _sortMode,
        onSelected: _onSortModeChanged,
        entries: const [
          AppMenuEntry(value: BookmarkSortMode.category, label: 'לפי קטגוריה'),
          AppMenuEntry(
            value: BookmarkSortMode.dateAdded,
            label: 'לפי תאריך הוספה',
          ),
        ],
      );
}
