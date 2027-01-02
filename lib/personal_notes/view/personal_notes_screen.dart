import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/core/messages/common_messages.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/models/personal_notes_sort_order.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/printing/word_export_service.dart';
import 'package:otzaria/utils/file/save_file_with_extension.dart';
import 'package:pdf/pdf.dart';
import 'package:otzaria/personal_notes/services/personal_notes_import_export_service.dart';
import 'package:otzaria/personal_notes/services/personal_note_draft_service.dart';
import 'package:otzaria/personal_notes/services/personal_notes_user_book_keys.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_changes.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/personal_notes/widgets/personal_notes_export_dialog.dart';
import 'package:otzaria/personal_notes/widgets/personal_notes_sidebar.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_view_dialog.dart';
import 'package:otzaria/personal_notes/utils/note_collection_utils.dart';
import 'package:otzaria/personal_notes/utils/note_location_ref.dart';
import 'package:otzaria/personal_notes/utils/open_personal_notes_target.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/personal_notes/utils/personal_note_source_link.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/shelf_order.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:file_picker/file_picker.dart';
import 'package:otzaria/utils/file/file_picker_dialog_options.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/shortcuts/current_window_search_activator.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_date_picker_panel.dart';
import 'package:otzaria/utils/file/hebrew_dated_file_name.dart';

class PersonalNotesManagerScreen extends StatefulWidget {
  const PersonalNotesManagerScreen({
    super.key,
    this.repository,
    this.importExportService,
  });

  final PersonalNotesRepository? repository;
  final PersonalNotesImportExportService? importExportService;

  @override
  State<PersonalNotesManagerScreen> createState() =>
      _PersonalNotesManagerScreenState();
}

/// גובה שורת כרטיסי ההערות במחשב.
const double _noteCardHeight = 170;

/// במגע: שלושה כפתורים של 48 בטור נכנסים בכרטיס (שאלה פתוחה 5).
const double _noteCardHeightTouch = 188;

class _PersonalNotesManagerScreenState
    extends State<PersonalNotesManagerScreen> {
  late final PersonalNotesRepository _repository;
  late final PersonalNotesImportExportService _importExportService;

  List<BookNotesInfo> _books = [];
  Map<String, int> _bookCounts = const {};
  String? _selectedFilter; // null = all notes
  String? _selectedTag;
  bool _isLoadingBooks = true;

  /// כרטיסים שנפתחו להצגת כל נוסח ההערה (#7982).
  final Set<String> _expandedNoteIds = {};
  String? _booksError;
  late final PersonalNotesSearch _search;
  late final PersonalNotesSearch _snapshotSearch;
  PersonalNotesSearchCatalog? _catalog;
  PersonalNotesSearchPage? _page;
  final List<PersonalNotesSearchHit> _hits = [];
  PersonalNotesSearchCancellation? _request;
  Timer? _queryTimer;
  bool _snapshotBusy = false;
  final Map<String, bool> _expansionState = {};
  Widget? _notesTree;
  int _notesLoadGeneration = 0;
  late final StreamSubscription<String> _notesChangesSubscription;
  bool _isLoadingNotes = true;
  // קאש ל-TOC לכל ספר, לחישוב כתובת המיקום של ההערות. נטען עצלן פעם אחת.
  final Map<String, Future<List<TocEntry>?>> _tocFutureByBook = {};
  bool _isNavigationVisible = true;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _windowFocusNode = FocusNode(skipTraversal: true);
  final ScrollController _contentScrollController = ScrollController();
  final GlobalKey _moreMenuKey = GlobalKey();
  String _searchQuery = '';
  double _navigationWidth = 250.0;
  // טווח תאריכים לסינון לפי תאריך עדכון ההערה. null = ללא סינון תאריכים.
  DateTimeRange? _dateRange;
  late PersonalNotesSortOrder _sortOrder;

  @override
  void initState() {
    super.initState();
    _sortOrder = loadPersonalNotesSortOrder();
    _repository = widget.repository ?? PersonalNotesRepository();
    _search = _repository.createSearch();
    _snapshotSearch = _repository.createSearch();
    _importExportService =
        widget.importExportService ?? PersonalNotesImportExportService();
    _notesChangesSubscription = PersonalNotesChanges.stream.listen((_) {
      _scheduleSearch(refreshCatalog: true);
    });
    _contentScrollController.addListener(_loadNearEnd);
    _loadBooks();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _notesTree = null;
  }

  int _invalidateSearch() {
    _queryTimer?.cancel();
    _request?.cancel();
    final generation = ++_notesLoadGeneration;
    setState(() {
      _hits.clear();
      _page = null;
      _isLoadingBooks = _catalog == null;
      _isLoadingNotes = true;
      _booksError = null;
    });
    if (_contentScrollController.hasClients) {
      _contentScrollController.jumpTo(0);
    }
    return generation;
  }

  Future<void> _loadBooks() =>
      _runSearch(_invalidateSearch(), refreshCatalog: true);

  void _scheduleSearch({bool refreshCatalog = false, bool debounce = false}) {
    if (!mounted) return;
    final generation = _invalidateSearch();
    _queryTimer = Timer(
      debounce ? const Duration(milliseconds: 150) : Duration.zero,
      () => unawaited(_runSearch(generation, refreshCatalog: refreshCatalog)),
    );
  }

  Set<String>? _queryBooks() {
    final filter = _selectedFilter;
    if (filter == null || filter == '__missing__') return null;
    if (!filter.startsWith('/')) return {filter};
    Category? findCategory(Category category) {
      if (category.path == filter) return category;
      for (final child in category.subCategories) {
        final found = findCategory(child);
        if (found != null) return found;
      }
      return null;
    }

    final library = context.read<LibraryBloc>().state.library;
    final category = library == null ? null : findCategory(library);
    return category == null
        ? <String>{}
        : personalNotesBookKeysInCategory(category);
  }

  Future<void> _runSearch(
    int generation, {
    bool refreshCatalog = false,
    bool append = false,
  }) async {
    if (!mounted || generation != _notesLoadGeneration) return;
    final request = _request = PersonalNotesSearchCancellation();
    try {
      if (refreshCatalog || _catalog == null) {
        final catalog = await _search.catalog(cancellation: request);
        if (!mounted || generation != _notesLoadGeneration) return;
        setState(() {
          _catalog = catalog;
          _notesTree = null;
          _books = catalog.books;
          _bookCounts = {
            for (final book in catalog.books) book.bookId: book.noteCount,
          };
          _isLoadingBooks = false;
        });
      }
      final page = await _search.query(
        _searchQuery,
        options: PersonalNotesSearchOptions(
          sortOrder: _sortOrder,
          tag: _selectedTag,
          updatedFrom: _dateRange?.start,
          updatedThrough: _dateRange?.end,
          missingOnly: _selectedFilter == '__missing__',
          includeMissing:
              _selectedFilter == null || _selectedFilter == '__missing__',
          allowGeneralBookFilter: _selectedFilter == PersonalNote.generalBookId,
        ),
        bookFilter: _queryBooks(),
        offset: append ? _page!.nextOffset : 0,
        expectedRevision: append ? _page!.revision : _catalog!.revision,
        cancellation: request,
      );
      if (!mounted || generation != _notesLoadGeneration) return;
      setState(() {
        if (!append) _hits.clear();
        _hits.addAll(page.hits);
        _page = page;
      });
    } on PersonalNotesSearchCancelled {
      // בקשה חדשה/סגירת חלון מחליפות את הקורא הישן. סגירת מסד (למשל
      // העברת ספרייה) מבטלת קורא גם בלי שינוי שאילתה; נקרא מהמקור החדש.
      if (mounted && generation == _notesLoadGeneration) {
        _scheduleSearch(refreshCatalog: true);
      }
    } on PersonalNotesSearchStale {
      if (mounted && generation == _notesLoadGeneration) {
        _scheduleSearch(refreshCatalog: true);
      }
    } catch (error) {
      if (mounted && generation == _notesLoadGeneration) {
        setState(() {
          _hits.clear();
          _page = null;
          _booksError = error.toString();
        });
      }
    } finally {
      if (mounted && generation == _notesLoadGeneration) {
        setState(() {
          _isLoadingBooks = false;
          _isLoadingNotes = false;
        });
      }
    }
  }

  void _loadNearEnd() {
    if (_contentScrollController.hasClients &&
        _contentScrollController.position.extentAfter < 300) {
      _loadMore();
    }
  }

  void _loadMore() {
    if (_isLoadingNotes || _hasNotesLoadError || !(_page?.hasMore ?? false)) {
      return;
    }
    setState(() => _isLoadingNotes = true);
    unawaited(_runSearch(_notesLoadGeneration, append: true));
  }

  bool get _hasNotesLoadError => _booksError != null;

  bool get _canExportNotes =>
      !_isLoadingNotes && !_snapshotBusy && !_hasNotesLoadError;

  void _onFilterChanged(String? filter) {
    setState(() {
      _selectedFilter = filter;
      _notesTree = null;
    });
    _scheduleSearch();
  }

  /// פתיחת בורר טווח תאריכים לסינון ההערות לפי תאריך עדכון.
  ///
  /// שני דיאלוגים ברצף (תחילה תאריך התחלה ואז תאריך סיום), בבורר הלוח המשותף
  /// לפי הגדרת סוג הלוח.
  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final firstDate = DateTime(2000);

    final pickedStart = await showCalendarDatePickerDialog(
      context: context,
      firstDate: firstDate,
      lastDate: today,
      initialDate: _dateRange?.start ?? today,
      calendarType: _calendarType,
      showTypeToggle: false,
      title: 'בחר תאריך התחלה',
      confirmText: 'הבא',
      size: AppDialogSize.medium,
    );
    if (!mounted || pickedStart == null) return;
    final start = DateUtils.dateOnly(pickedStart);

    final previousEnd = _dateRange?.end;
    final pickedEnd = await showCalendarDatePickerDialog(
      context: context,
      firstDate: start,
      lastDate: today,
      initialDate: (previousEnd != null && !previousEnd.isBefore(start))
          ? previousEnd
          : today,
      calendarType: _calendarType,
      showTypeToggle: false,
      title: 'בחר תאריך סיום',
      confirmText: 'סנן',
      size: AppDialogSize.medium,
    );
    if (!mounted || pickedEnd == null) return;
    final end = DateUtils.dateOnly(pickedEnd);

    setState(() {
      _dateRange = DateTimeRange(start: start, end: end);
    });
    _scheduleSearch();
  }

  void _clearDateRange() {
    setState(() {
      _dateRange = null;
    });
    _scheduleSearch();
  }

  CalendarType get _calendarType =>
      context.read<CalendarCubit?>()?.state.calendarType ??
      CalendarType.combined;

  void requestKeyboardFocus() {
    if (!mounted || !_windowFocusNode.canRequestFocus) return;
    if (!_windowFocusNode.hasFocus) _windowFocusNode.requestFocus();
  }

  void _focusSearchField() {
    if (!mounted || !_searchFocusNode.canRequestFocus) return;
    if (!_searchFocusNode.hasFocus) _searchFocusNode.requestFocus();
  }

  KeyEventResult _handleWindowKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (FocusManager.instance.primaryFocus != _windowFocusNode) {
      return KeyEventResult.ignored;
    }

    if (event.logicalKey == LogicalKeyboardKey.space ||
        event.logicalKey == LogicalKeyboardKey.pageDown) {
      scrollToolContentByPage(_contentScrollController, forward: true);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.pageUp) {
      scrollToolContentByPage(_contentScrollController, forward: false);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _notesLoadGeneration++;
    _queryTimer?.cancel();
    _request?.cancel();
    unawaited(_search.dispose());
    unawaited(_snapshotSearch.dispose());
    unawaited(_notesChangesSubscription.cancel());
    _searchController.dispose();
    _searchFocusNode.dispose();
    _windowFocusNode.dispose();
    _contentScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoadingBooks) return const LoadingIndicator();

    if (_booksError != null && _books.isEmpty) {
      return OtzariaErrorState(
        title: 'אירעה שגיאה בעת טעינת רשימת ההערות',
        details: _booksError,
        actions: [
          ActionButton.recommended(text: 'נסה שוב', onPressed: _loadBooks),
        ],
      );
    }

    return CallbackShortcuts(
      bindings: {
        ?currentWindowSearchActivator(context): () {
          _focusSearchField();
        },
      },
      // מעל ה-Focus כי ממנו Ctrl+חצים מחפשים בקר; בלי ירושה, שהסרגל לא יתחבר.
      child: PrimaryScrollController(
        controller: _contentScrollController,
        automaticallyInheritForPlatforms: const {},
        child: Focus(
          focusNode: _windowFocusNode,
          autofocus: true,
          onKeyEvent: _handleWindowKeyEvent,
          child: Column(
            children: [
              // שורת כלים עליונה לכל רוחב העמוד
              _buildTopBar(),
              if (_isLoadingNotes) const LinearProgressIndicator(),
              if (_hasNotesLoadError)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(NotesMessages.notesLoadIncomplete),
                      ),
                      ActionButton.recommended(
                        text: 'נסה שוב',
                        onPressed: _loadBooks,
                      ),
                    ],
                  ),
                ),
              // תוכן העמוד
              Expanded(
                child: NavSidePanel(
                  isOpen: _isNavigationVisible,
                  alignment: AlignmentDirectional
                      .centerEnd, // ימין בעברית (RTL) - סרגל ניווט
                  mainContent: Column(
                    children: [
                      if (_dateRange != null) _buildDateFilterBanner(),
                      if (_selectedTag != null) _buildTagFilterBanner(),
                      Expanded(
                        child: BlocListener<LibraryBloc, LibraryState>(
                          listenWhen: LibraryState.catalogChanged,
                          listener: (_, _) {
                            _tocFutureByBook.clear();
                            if (_selectedFilter?.startsWith('/') ?? false) {
                              _scheduleSearch();
                            }
                          },
                          child: _buildAllNotesList(),
                        ),
                      ),
                    ],
                  ),
                  // שמות הקטגוריות בעץ מקוננים, וברוחב מצומצם הם נחתכים.
                  followsDensity: false,
                  paneWidth: _navigationWidth,
                  minMainContentWidth:
                      SidePaneSpecs.personalNotes.minMainContentWidth,
                  onClose: () => setState(() => _isNavigationVisible = false),
                  onOpen: () => setState(() => _isNavigationVisible = true),
                  isResizable: true,
                  minPaneWidth: SidePaneSpecs.personalNotes.minPaneWidth,
                  maxPaneWidth: SidePaneSpecs.personalNotes.maxPaneWidth,
                  onPaneWidthChanged: (nextWidth) {
                    _navigationWidth = nextWidth;
                  },
                  paneContent: _buildNotesTree(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Builder(
      builder: (context) {
        final isCompact = AppDensity.of(context).isCompact;
        // בחלון צר סינון תגיות ופעולות הקבצים עוברים ל"עוד",
        // כדי ששדה החיפוש יישאר רחב גם עם כפתורי המגע.
        final narrow = WindowClass.of(context).isCompact;
        final tagEntries = _tagFilterEntries();
        final fileActions =
            <({String tooltip, IconData icon, VoidCallback? onPressed})>[
              (
                tooltip: 'הערה כללית חדשה',
                icon: FluentIcons.note_add_24_regular,
                onPressed: _addGeneralNote,
              ),
              (
                tooltip: 'רענן',
                icon: FluentIcons.arrow_clockwise_24_regular,
                onPressed: _loadBooks,
              ),
              (
                tooltip: 'גיבוי הערות',
                icon: OtzariaIcons.note_export_24_regular,
                onPressed: _canExportNotes ? _exportNotes : null,
              ),
              (
                tooltip: 'ייצוא לטקסט',
                icon: OtzariaIcons.document_download_24_regular,
                onPressed: _canExportNotes ? _exportNotesToText : null,
              ),
              (
                tooltip: 'ייצוא לוורד',
                icon: OtzariaIcons.document_word_24_regular,
                onPressed: _canExportNotes ? _exportNotesToWord : null,
              ),
              (
                tooltip: 'ייבוא הערות',
                icon: FluentIcons.arrow_upload_24_regular,
                onPressed: _importNotes,
              ),
            ];
        return AppTopBar(
          leadingItems: [
            AppTopBarItem(
              widget: NavPanelToggleButton(
                isOpen: _isNavigationVisible,
                onToggle: () => setState(() {
                  _isNavigationVisible = !_isNavigationVisible;
                }),
              ),
            ),
          ],
          center: AppTopBarField(
            child: OtzariaSearchField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              icon: OtzariaIcons.search_in_notes_24_regular,
              hintText: 'חפש בהערות...',
              onSubmitted: (_) => requestKeyboardFocus(),
              onChanged: (value) {
                _searchQuery = value;
                _scheduleSearch(debounce: true);
              },
              onClear: () {
                _searchQuery = '';
                _scheduleSearch();
              },
            ),
          ),
          trailingItems: [
            if (!narrow) AppTopBarItem(widget: _buildTagFilter(tagEntries)),
            AppTopBarItem(
              widget: AppPopupMenuButton<PersonalNotesSortOrder>(
                iconData: FluentIcons.arrow_sort_24_regular,
                tooltip: 'מיון הערות',
                highlighted: _sortOrder != PersonalNotesSortOrder.bookLocation,
                initialValue: _sortOrder,
                entries: [
                  for (final order in PersonalNotesSortOrder.values)
                    AppMenuEntry(value: order, label: order.label),
                ],
                onSelected: (order) {
                  setState(() => _sortOrder = order);
                  unawaited(savePersonalNotesSortOrder(order));
                  _scheduleSearch();
                  if (_contentScrollController.hasClients) {
                    _contentScrollController.jumpTo(0);
                  }
                },
              ),
            ),
            AppTopBarItem(
              widget: BarButton.icon(
                compact: isCompact,
                tooltip: _dateRange != null
                    ? 'סינון תאריך פעיל - לחץ לשינוי'
                    : 'סנן לפי תאריך',
                icon: _dateRange != null
                    ? FluentIcons.calendar_checkmark_24_filled
                    : OtzariaIcons.calendar_24_regular,
                onPressed: _pickDateRange,
              ),
            ),
            if (narrow)
              AppTopBarItem(
                widget: AppPopupMenuButton<VoidCallback>(
                  key: _moreMenuKey,
                  iconData: FluentIcons.more_horizontal_24_regular,
                  tooltip: context.settingsText('עוד פעולות'),
                  entries: [
                    AppMenuEntry(
                      value: _showTagFilter,
                      label: context.settingsText('סנן לפי תגית'),
                      icon: FluentIcons.tag_24_regular,
                      enabled: tagEntries.length > 1,
                    ),
                    for (final action in fileActions)
                      AppMenuEntry(
                        value: action.onPressed ?? () {},
                        label: action.tooltip,
                        icon: action.icon,
                        enabled: action.onPressed != null,
                      ),
                  ],
                  onSelected: (action) => action(),
                ),
              )
            else
              for (final action in fileActions)
                AppTopBarItem(
                  widget: BarButton.icon(
                    compact: isCompact,
                    tooltip: action.tooltip,
                    icon: action.icon,
                    onPressed: action.onPressed,
                  ),
                ),
          ],
        );
      },
    );
  }

  void _setTagFilter(String? tag) {
    setState(() => _selectedTag = tag);
    _scheduleSearch();
    if (_contentScrollController.hasClients) {
      _contentScrollController.jumpTo(0);
    }
  }

  List<AppMenuEntry<String>> _tagFilterEntries() {
    final tags =
        normalizePersonalNoteTags([
          // גם אם ההערה האחרונה בתגית נערכה/נמחקה, אפשר לנקות את הסינון הפעיל.
          ?_selectedTag,
          ...?_catalog?.tags,
        ]).toList()..sort(
          (a, b) => personalNoteTagKey(a).compareTo(personalNoteTagKey(b)),
        );
    return [
      AppMenuEntry(value: '', label: context.settingsText('כל התגיות')),
      for (final tag in tags) AppMenuEntry(value: tag, label: tag),
    ];
  }

  Future<void> _showTagFilter() async {
    final anchor = _moreMenuKey.currentContext;
    if (anchor == null) return;
    final tag = await showAnchoredAppMenu<String>(
      context: context,
      anchorContext: anchor,
      initialValue: _selectedTag ?? '',
      itemsBuilder: (metrics) => [
        for (final entry in _tagFilterEntries())
          buildAppPopupMenuItem(context, entry, metrics, _selectedTag ?? ''),
      ],
    );
    if (mounted && tag != null) _setTagFilter(tag.isEmpty ? null : tag);
  }

  Widget _buildTagFilter(List<AppMenuEntry<String>> entries) =>
      AppPopupMenuButton<String>(
        iconData: FluentIcons.tag_24_regular,
        tooltip: context.settingsText('סנן לפי תגית'),
        highlighted: _selectedTag != null,
        initialValue: _selectedTag ?? '',
        enabled: entries.length > 1,
        entries: entries,
        onSelected: (tag) => _setTagFilter(tag.isEmpty ? null : tag),
      );

  Widget _buildTagFilterBanner() {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsetsDirectional.fromSTEB(
        AppTokens.spaceLG,
        AppTokens.spaceSM,
        AppTokens.spaceLG,
        0,
      ),
      padding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceSM),
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: AppTokens.borderRadiusAll,
      ),
      child: Row(
        children: [
          Icon(
            FluentIcons.tag_24_regular,
            size: AppTokens.iconSM,
            color: colors.onSecondaryContainer,
          ),
          const SizedBox(width: AppTokens.spaceSM),
          Expanded(
            child: Tooltip(
              message: _selectedTag!,
              child: Text(
                context.settingsText(
                  'תגית: {tag}',
                  args: {'tag': _selectedTag!},
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.onSecondaryContainer),
              ),
            ),
          ),
          AppIconButton(
            icon: const Icon(FluentIcons.dismiss_24_regular),
            tooltip: context.settingsText('נקה סינון תגית'),
            onPressed: () => _setTagFilter(null),
          ),
        ],
      ),
    );
  }

  /// טוען (פעם אחת, עם קאש) את ה-TOC של ספר טקסט לפי כותרתו, לחישוב המיקום.
  Future<List<TocEntry>?> _tocFor(String bookId) {
    return _tocFutureByBook.putIfAbsent(
      bookId,
      () => personalNotesBookToc(
        context.read<LibraryBloc>().state.library,
        bookId,
      ),
    );
  }

  Future<List<PersonalNote>?> _completeSnapshot() async {
    if (_snapshotBusy) return null;
    setState(() => _snapshotBusy = true);
    try {
      // מקור מלא ונפרד מהעמוד המוצג. כשל אינו מחזיר רשימה חלקית לייצוא/עורך.
      final notes = await _snapshotSearch.snapshot();
      return mounted ? notes : null;
    } catch (error) {
      if (mounted) UiSnack.showError(NotesMessages.notesListLoadError(error));
      return null;
    } finally {
      if (mounted) setState(() => _snapshotBusy = false);
    }
  }

  /// זרימת ייצוא משותפת: סיסמת מצב בטוח, בחירת הערות, בניית הקובץ ושמירתו.
  Future<void> _exportSelected({
    required String title,
    required String confirmText,
    required String dialogTitle,
    required String fileName,
    required String extension,
    required String successMessage,
    required Future<Uint8List?> Function(NotesExportSelection selection)
    buildBytes,
  }) async {
    if (!_canExportNotes) return;
    if (!await verifySaferModePassword(context)) return;
    if (!mounted || !_canExportNotes) return;
    final exportSnapshot = await _completeSnapshot();
    if (!mounted || exportSnapshot == null) return;
    final selection = await showDialogUntilTornDown<NotesExportSelection>(
      context: context,
      builder: (context) => PersonalNotesExportDialog(
        allNotes: exportSnapshot,
        title: title,
        confirmText: confirmText,
      ),
    );
    if (!mounted) return;
    if (selection == null || selection.notes.isEmpty) return;

    final bytes = await buildBytes(selection);
    if (bytes == null) return;
    if (!mounted) return;
    final path = await saveFileWithExtension(
      context: context,
      dialogTitle: dialogTitle,
      fileName: fileName,
      extension: extension,
      bytes: bytes,
      directoryPurpose: 'personal-notes.export.$extension',
    );
    if (!mounted) return;
    if (path == null) return;

    UiSnack.show(successMessage);
  }

  Future<void> _exportNotes() => _exportSelected(
    title: 'גיבוי הערות',
    confirmText: 'גבה',
    dialogTitle: 'בחר מיקום לשמירת קובץ הגיבוי',
    fileName: personalNotesBackupFileName(DateTime.now()),
    extension: 'json',
    successMessage: NotesMessages.backupCompleted,
    buildBytes: (selection) async => Uint8List.fromList(
      utf8.encode(
        jsonEncode(
          _importExportService.buildExport(
            notes: selection.notes,
            description: selection.description,
          ),
        ),
      ),
    ),
  );

  Future<void> _exportNotesToText() => _exportSelected(
    title: 'ייצוא לטקסט',
    confirmText: 'ייצא',
    dialogTitle: 'בחר מיקום לשמירת קובץ הטקסט',
    fileName: hebrewDatedFileName('ייצוא הערות אוצריא', 'txt', DateTime.now()),
    extension: 'txt',
    successMessage: NotesMessages.textExportCompleted,
    buildBytes: (selection) async => Uint8List.fromList(
      utf8.encode(
        _importExportService.buildPlainTextExport(
          notes: selection.notes,
          description: selection.description,
        ),
      ),
    ),
  );

  Future<void> _exportNotesToWord() => _exportSelected(
    title: 'ייצוא לוורד',
    confirmText: 'ייצא',
    dialogTitle: 'בחר מיקום לשמירת קובץ הוורד',
    fileName: hebrewDatedFileName('ייצוא הערות אוצריא', 'docx', DateTime.now()),
    extension: 'docx',
    successMessage: NotesMessages.wordExportCompleted,
    buildBytes: _buildWordExport,
  );

  Future<Uint8List?> _buildWordExport(NotesExportSelection selection) async {
    final fontFamily = context.read<SettingsBloc>().state.fontFamily;
    final library = context.read<LibraryBloc>().state.library;
    final pdfLinkCandidatesById = <(String, int), List<PdfBook>>{};
    if (library != null) {
      for (final book in library.getIndexableBooks().whereType<PdfBook>()) {
        if (book.id != null) {
          pdfLinkCandidatesById
              .putIfAbsent((book.source.wireKey, book.id!), () => [])
              .add(book);
        }
      }
    }

    final notesByBook = <String, List<PersonalNote>>{};
    for (final note in selection.notes) {
      notesByBook.putIfAbsent(note.bookId, () => []).add(note);
    }
    final refByNoteId = <String, String?>{};
    final sourceLinkByNoteId = <String, String?>{};
    for (final entry in notesByBook.entries) {
      if (!mounted) return null;
      final book = library == null
          ? null
          : findBookForPersonalNotesKey(library, entry.key);
      final pdfBooks = <String?, PdfBook?>{};
      final dbRefByLine = <int, Future<String?>>{};
      for (final note in entry.value) {
        if (!mounted) return null;
        if (!note.hasLocation) continue;
        final lineNumber = note.lineNumber!;
        final sourceBook = note.pdfAnchor == null
            ? book
            : pdfBooks.putIfAbsent(
                note.pdfAnchor?.documentId,
                () => library == null
                    ? null
                    : findPdfBookForPersonalNotesKey(
                        library,
                        entry.key,
                        documentId: note.pdfAnchor?.documentId,
                      ),
              );
        final link = personalNoteSourceLink(
          sourceBook,
          note,
          pdfLinkCandidates: sourceBook is PdfBook
              ? pdfLinkCandidatesById[(
                  sourceBook.source.wireKey,
                  sourceBook.id,
                )]
              : null,
        );
        sourceLinkByNoteId[note.id] = link;
        if (sourceBook is PdfBook || note.pdfAnchor != null) {
          refByNoteId[note.id] =
              'עמוד ${note.pdfAnchor?.pageNumber ?? lineNumber}';
          continue;
        }
        // heRef כולל את כתובת השורה; תוכן העניינים עשוי להסתיים בפרק.
        final dbRef = sourceBook is! TextBook || lineNumber < 1
            ? null
            : await dbRefByLine.putIfAbsent(
                lineNumber,
                () => heRefFromDbLine(sourceBook, lineNumber - 1),
              );
        if (!mounted) return null;
        refByNoteId[note.id] =
            dbRef ??
            personalNoteLocationRef(
              note,
              isPdf: false,
              bookTitle: parsePersonalNotesBookKey(entry.key).title,
              tableOfContents: await _tocFor(entry.key),
              includeBookTitle: false,
            ) ??
            (link == null ? null : 'שורה $lineNumber');
      }
    }
    if (!mounted) return null;

    final blocks = _importExportService.buildWordExportBlocks(
      notes: selection.notes,
      locationRef: (note) => refByNoteId[note.id],
      sourceLink: (note) => sourceLinkByNoteId[note.id],
    );
    return WordExportService.createWordDocument(
      title: 'הערות אישיות',
      blocks: blocks,
      format: PdfPageFormat.a4,
      isLandscape: false,
      pageMargin: 20,
      fontFamily: fontFamily,
    );
  }

  Future<void> _importNotes() async {
    if (!await verifySaferModePassword(context)) return;
    if (!mounted) return;
    final picked = await withFilePickerOwner(
      context,
      (picker) => picker.pickFile(
        dialogTitle: 'בחר קובץ ייבוא',
        allowedExtensions: ['json'],
        type: FileType.custom,
        windowsOptions: modalWindowsOptions(context),
        linuxOptions: kModalLinuxOptions,
      ),
      directoryPurpose: 'personal-notes.import',
    );
    if (!mounted) return;
    final pickedPath = picked?.path;
    if (pickedPath == null) return;

    final strategy = await showDialogUntilTornDown<NotesImportConflictStrategy>(
      context: context,
      builder: (context) => AppDialogFrame(
        // ארבע פעולות לא נכנסות בשורה אחת ברוחב small.
        size: AppDialogSize.medium,
        title: 'ייבוא הערות - טיפול בהתנגשויות',
        icon: FluentIcons.warning_24_regular,
        tone: AppDialogHeaderTone.error,
        actions: [
          ActionButton.neutral(
            text: 'מזג',
            onPressed: () =>
                Navigator.of(context).pop(NotesImportConflictStrategy.merge),
          ),
          ActionButton.neutral(
            text: 'דלג על כפולים',
            onPressed: () =>
                Navigator.of(context).pop(NotesImportConflictStrategy.skip),
          ),
          ActionButton.neutral(
            text: 'שמור גם וגם',
            onPressed: () => Navigator.of(
              context,
            ).pop(NotesImportConflictStrategy.keepBoth),
          ),
          ActionButton.warning(
            text: 'דרוס',
            onPressed: () => Navigator.of(
              context,
            ).pop(NotesImportConflictStrategy.overwrite),
          ),
        ],
        child: Text(
          'כיצד לטפל בהערות קיימות עם אותו מזהה?',
          style:
              Theme.of(context).dialogTheme.contentTextStyle ??
              Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
      ),
    );
    if (!mounted) return;
    if (strategy == null) return;

    final NotesImportSummary summary;
    try {
      summary = await _importExportService.importFromFile(
        path: pickedPath,
        strategy: strategy,
      );
    } catch (e) {
      UiSnack.showError(NotesMessages.importFailed(e));
      return;
    }

    if (!mounted) return;
    final libraryState = context.read<LibraryBloc>().state;
    final library = libraryState.library;
    if (library != null &&
        !libraryState.isLoading &&
        libraryState.error == null) {
      await PersonalNotesUserBookKeys().assignPending(library);
      if (!mounted) return;
    }
    UiSnack.show(
      NotesMessages.importCompleted(
        inserted: summary.inserted,
        updated: summary.updated,
        skipped: summary.skipped,
        duplicated: summary.duplicated,
      ),
    );
    _loadBooks();
  }

  Widget _buildNotesTree() {
    return _notesTree ??= BlocBuilder<LibraryBloc, LibraryState>(
      buildWhen: LibraryState.catalogChanged,
      builder: (context, libraryState) {
        if (libraryState.isLoading) return const LoadingIndicator();

        if (libraryState.error != null) {
          return OtzariaErrorState(
            title: CommonMessages.loadFailed,
            details: libraryState.error,
          );
        }

        if (libraryState.library == null) {
          return const OtzariaErrorState(
            title: CommonMessages.noLibraryData,
            icon: OtzariaIcons.library_exclamation_24_regular,
          );
        }

        final rootCategory = libraryState.library!;
        final categoryCounts = personalNotesCategoryCounts(
          rootCategory,
          _getNotesCountForBook,
        );
        final totalNotesCount = _books.fold<int>(
          0,
          (sum, book) => sum + book.noteCount,
        );

        // שיטוח לרשימת שורות + ListView.builder (בנייה עצלה) — ספריית ההערות
        // דינמית ועלולה להיות ארוכה; בנייה מוקדמת של כל העץ הכבידה.
        final rows = <_NotesNavRow>[
          _NotesNavRow.root(totalNotesCount),
          _NotesNavRow.general(
            _getNotesCountForBook(PersonalNote.generalBookId),
          ),
        ];
        _flattenNotes(rootCategory, 0, rows, categoryCounts);
        for (final book in unlistedBooksWithNotes(
          rootCategory,
          _getNotesCountForBook,
        )) {
          final count = _getNotesCountForBook(personalNotesBookKey(book));
          rows.add(_NotesNavRow.book(book, 1, count));
        }
        rows.add(_NotesNavRow.missing());
        // כל הקטגוריות/הספרים הם כרטיס אחד רציף (מעוגל בקצוות, מפריד בין
        // כל השורות). השורש וה"הערות ללא מיקום" נשארים מחוץ לכרטיס.
        int? firstGrouped;
        int? lastGrouped;
        for (var i = 0; i < rows.length; i++) {
          final k = rows[i].kind;
          if (k == _NotesNavRowKind.root ||
              k == _NotesNavRowKind.general ||
              k == _NotesNavRowKind.missing) {
            continue;
          }
          firstGrouped ??= i;
          lastGrouped = i;
        }
        if (firstGrouped != null) {
          rows[firstGrouped].isGroupStart = true;
          rows[lastGrouped!].isGroupEnd = true;
        }

        return NavTreeFocusGroup(
          child: ListView.builder(
            padding: kNavTreeListPadding,
            itemCount: rows.length,
            itemBuilder: (context, index) => _buildNotesNavRow(rows[index]),
          ),
        );
      },
    );
  }

  void _flattenNotes(
    Category category,
    int level,
    List<_NotesNavRow> rows,
    Map<Category, int> categoryCounts,
  ) {
    // איחוד ספרים כפולים לפי כותרת (טקסט + PDF של אותו ספר).
    final seenTitles = <String>{};
    void addBook(Book book) {
      final key = personalNotesBookKey(book);
      if (seenTitles.contains(key)) return;
      final count = _getNotesCountForBook(key);
      if (count <= 0) return;
      seenTitles.add(key);
      rows.add(_NotesNavRow.book(book, level + 1, count));
    }

    final shelf = shelfOrder(category.subCategories, category.books);
    shelf.leadingBooks.forEach(addBook);
    for (final sub in shelf.subCategories) {
      final count = categoryCounts[sub]!;
      if (count <= 0) continue;
      final childLevel = level + 1;
      final isExpanded = _expansionState[sub.path] ?? childLevel <= 1;
      rows.add(_NotesNavRow.category(sub, childLevel, count, isExpanded));
      if (isExpanded) _flattenNotes(sub, childLevel, rows, categoryCounts);
    }
    shelf.trailingBooks.forEach(addBook);
  }

  Widget _buildNotesNavRow(_NotesNavRow row) {
    switch (row.kind) {
      case _NotesNavRowKind.root:
        // שורש "הערות אישיות" — תמיד פתוח וללא כפתור חץ (כמו בחיפוש).
        // שורש — כותרת על רקע החלונית (בלי כרטיס/קופסת-אייקון).
        return NavTreeHeader(
          title: 'הערות אישיות',
          count: row.count > 0 ? row.count : null,
          isSelected: _selectedFilter == null,
          // "נקה סינון" לצד השורש כשקיים סינון פעיל (כמו בתוצאות החיפוש).
          onClearFilter: _selectedFilter != null
              ? () => _onFilterChanged(null)
              : null,
          onTap: () => _onFilterChanged(null),
        );
      case _NotesNavRowKind.category:
        final category = row.category!;
        final isSelected = _selectedFilter == category.path;
        final isExpanded = _expansionState[category.path] ?? row.level <= 1;
        return NavTreeGroupCard(
          isGroupStart: row.isGroupStart,
          isGroupEnd: row.isGroupEnd,
          child: KeyedSubtree(
            key: ValueKey(category.path),
            child: NavTreeTile.category(
              title: category.title,
              // level-1: תיקיות עליונות מתחילות ב-0 (השורש הוא כותרת).
              level: row.level - 1,
              isSelected: isSelected,
              isExpanded: isExpanded,
              hasChildren:
                  category.subCategories.isNotEmpty ||
                  category.books.isNotEmpty,
              count: row.count > 0 ? row.count : null,
              onTap: () => _onFilterChanged(category.path),
              onToggleExpand: () {
                setState(() {
                  _expansionState[category.path] = !isExpanded;
                  _notesTree = null;
                });
              },
            ),
          ),
        );
      case _NotesNavRowKind.book:
        return NavTreeGroupCard(
          isGroupStart: row.isGroupStart,
          isGroupEnd: row.isGroupEnd,
          child: KeyedSubtree(
            key: ObjectKey(row.book),
            child: _buildBookTile(row.book!, row.count, row.level - 1),
          ),
        );
      case _NotesNavRowKind.general:
        if (row.count == 0) return const SizedBox.shrink();
        return NavTreeGroupCard(
          isGroupStart: true,
          isGroupEnd: true,
          child: NavTreeTile.book(
            title: personalNotesBookDisplayTitle(PersonalNote.generalBookId),
            level: 0,
            icon: FluentIcons.note_24_regular,
            isSelected: _selectedFilter == PersonalNote.generalBookId,
            count: row.count,
            onTap: () => _onFilterChanged(PersonalNote.generalBookId),
          ),
        );
      case _NotesNavRowKind.missing:
        return _buildMissingNotesTile();
    }
  }

  int _getMissingNotesCount() => _catalog?.missingCount ?? 0;

  int _getNotesCountForBook(String bookTitle) => _bookCounts[bookTitle] ?? 0;

  Widget _buildMissingNotesTile() {
    final count = _getMissingNotesCount();
    if (count == 0) return const SizedBox.shrink();

    final isSelected = _selectedFilter == '__missing__';

    return InkWell(
      onTap: () => _onFilterChanged('__missing__'),
      child: Container(
        padding: const EdgeInsets.only(
          right: 16.0 + 24.0,
          left: 16.0,
          top: 12.0,
          bottom: 12.0,
        ),
        decoration: BoxDecoration(
          color: isSelected
              ? Theme.of(
                  context,
                ).colorScheme.primaryContainer.withValues(alpha: 0.3)
              : null,
          border: Border(
            bottom: BorderSide(
              color: Theme.of(context).dividerColor,
              width: AppTokens.borderHairline,
            ),
          ),
        ),
        child: Row(
          children: [
            Icon(
              FluentIcons.warning_24_regular,
              color: Theme.of(context).colorScheme.primary,
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'הערות ללא מיקום',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
            if (count > 0)
              Text(
                '($count)',
                style: TextStyle(
                  fontSize: 14,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBookTile(Book book, int count, int level) {
    if (count == 0) {
      return const SizedBox.shrink();
    }

    final key = personalNotesBookKey(book);
    final isSelected = _selectedFilter == key;

    return NavTreeTile.book(
      title: book.title,
      level: level,
      isSelected: isSelected,
      count: count > 0 ? count : null,
      onTap: () => _onFilterChanged(key),
    );
  }

  Widget _buildAllNotesList() {
    final displayNotes = [
      for (final hit in _hits)
        _NoteWithBook(
          note: hit.note,
          bookId: hit.note.bookId,
          isMissing: !hit.note.hasLocation && !hit.note.isBookNote,
          snippet: _searchQuery.trim().isEmpty ? null : hit.snippet,
        ),
    ];

    if (displayNotes.isEmpty) {
      if (_isLoadingNotes) return const LoadingIndicator();
      return const OtzariaEmptyState(
        icon: FluentIcons.note_24_regular,
        title: 'אין הערות להצגה',
      );
    }

    // קיבוץ של ספרים סמוכים בלבד שומר על המיון הכרונולוגי בין כל הספרים.
    final groupedNotes = <_NotesGroup>[];
    String? currentBookId;
    List<_NoteWithBook> currentGroup = [];

    for (final note in displayNotes) {
      if (note.bookId != currentBookId) {
        if (currentGroup.isNotEmpty) {
          groupedNotes.add(
            _NotesGroup(bookId: currentBookId!, notes: currentGroup),
          );
        }
        currentBookId = note.bookId;
        currentGroup = [note];
      } else {
        currentGroup.add(note);
      }
    }
    if (currentGroup.isNotEmpty) {
      groupedNotes.add(
        _NotesGroup(bookId: currentBookId!, notes: currentGroup),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        const minCardWidth = 280.0;
        const maxCardsPerRow = 3;
        const spacing = 12.0;
        final availableWidth = constraints.maxWidth - 32;
        int crossAxisCount =
            ((availableWidth + spacing) / (minCardWidth + spacing)).floor();
        crossAxisCount = crossAxisCount.clamp(1, maxCardsPerRow);

        // שורה שטוחה לכל כותרת ולכל שורת כרטיסים, כדי שגם הקבוצות וגם הכרטיסים
        // ייבנו בעצלות. start == null היא כותרת הספר.
        final rows = <({_NotesGroup group, int? start})>[
          for (final group in groupedNotes) ...[
            if (group.bookId != 'all') (group: group, start: null),
            for (var i = 0; i < group.notes.length; i += crossAxisCount)
              (group: group, start: i),
          ],
        ];

        return ListView.builder(
          controller: _contentScrollController,
          padding: const EdgeInsets.all(16.0),
          itemCount: rows.length + ((_page?.hasMore ?? false) ? 1 : 0),
          itemBuilder: (context, index) {
            if (index == rows.length) {
              return Padding(
                padding: const EdgeInsets.all(AppTokens.spaceLG),
                child: Center(
                  child: _isLoadingNotes
                      ? const LoadingIndicator.inline()
                      : ActionButton.neutral(
                          text: context.settingsText('טען תוצאות נוספות'),
                          onPressed: _loadMore,
                        ),
                ),
              );
            }
            final (:group, :start) = rows[index];
            if (start == null) {
              return Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 16),
                child: Row(
                  children: [
                    Icon(
                      FluentIcons.text_align_right_24_regular,
                      color: Theme.of(context).colorScheme.primary,
                      size: 24,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        personalNotesBookDisplayTitle(group.bookId),
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }
            final rowNotes = group.notes.skip(start).take(crossAxisCount);
            // ספר שכל הערותיו נכנסות בשורה אחת פורש אותן לכל הרוחב, בלי
            // משבצות ריקות לצדן (#7982).
            final slots = group.notes.length < crossAxisCount
                ? group.notes.length
                : crossAxisCount;
            final rowHeight =
                (Theme.of(context).materialTapTargetSize ==
                        MaterialTapTargetSize.padded
                    ? _noteCardHeightTouch
                    : _noteCardHeight) +
                (rowNotes.any((entry) => entry.note.tags.isNotEmpty)
                    ? MediaQuery.textScalerOf(context).scale(
                            AppTokens.iconSM + AppTokens.spaceSM,
                          ) +
                          AppTokens.spaceXS
                    : 0);
            return FutureBuilder<List<TocEntry>?>(
              key: ValueKey((group.bookId, group.notes.first.note.id, start)),
              future: _tocFor(group.bookId),
              builder: (context, tocSnapshot) => Padding(
                padding: EdgeInsets.only(top: start == 0 ? 0 : spacing),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var c = 0; c < slots; c++) ...[
                      if (c > 0) const SizedBox(width: spacing),
                      Expanded(
                        child: start + c < group.notes.length
                            ? _buildNoteCard(
                                group.notes[start + c].note,
                                group.notes[start + c].isMissing,
                                height: rowHeight,
                                tableOfContents: tocSnapshot.data,
                                snippet: group.notes[start + c].snippet,
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// באנר המציג את טווח התאריכים הפעיל לסינון, עם אפשרות ניקוי.
  Widget _buildDateFilterBanner() {
    final cs = Theme.of(context).colorScheme;
    final range = _dateRange!;
    final type = context.select<CalendarCubit?, CalendarType>(
      (cubit) => cubit?.state.calendarType ?? CalendarType.combined,
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: cs.secondaryContainer,
        borderRadius: AppTokens.borderRadiusAll,
      ),
      child: Row(
        children: [
          Icon(
            OtzariaIcons.calendar_24_regular,
            size: AppTokens.iconSM,
            color: cs.onSecondaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'מציג הערות מ-${formatNotesFilterDate(range.start, type)} עד ${formatNotesFilterDate(range.end, type)}',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: cs.onSecondaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            tooltip: 'נקה סינון תאריך',
            icon: const Icon(
              FluentIcons.dismiss_24_regular,
              size: AppTokens.iconSM,
            ),
            color: cs.onSecondaryContainer,
            onPressed: _clearDateRange,
          ),
        ],
      ),
    );
  }

  Widget _buildNoteCard(
    PersonalNote note,
    bool isMissing, {
    required double height,
    List<TocEntry>? tableOfContents,
    String? snippet,
  }) {
    final cs = Theme.of(context).colorScheme;
    final displayedDate =
        (_sortOrder.usesCreationDate ? note.createdAt : note.updatedAt)
            .toLocal();
    final hebrewDate = getHebrewDateFormattedAsString(displayedDate);
    final dateLabel = _sortOrder.usesCreationDate ? 'נכתב' : 'עודכן';
    final time =
        '${displayedDate.hour.toString().padLeft(2, '0')}:'
        '${displayedDate.minute.toString().padLeft(2, '0')}';
    // שם הספר כבר מוצג ככותרת הקבוצה, לכן כאן מציגים רק את הדף/העמוד.
    final locationRef = isMissing
        ? null
        : note.pdfAnchor != null
        ? 'עמוד ${note.pdfAnchor!.pageNumber}'
        : personalNoteLocationRef(
            note,
            isPdf: false,
            bookTitle: parsePersonalNotesBookKey(note.bookId).title,
            tableOfContents: tableOfContents,
            includeBookTitle: false,
          );

    final isExpanded = _expandedNoteIds.contains(note.id);
    final contentStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
      height: 1.45,
    );
    // פתוח: הכרטיס גדל לפי כל נוסח ההערה; סגור: גובה השורה ותצוגה מקדימה.
    final card = AppCard(
      onTap: isMissing
          ? () => _repositionMissing(note)
          : () => _viewNote(note, locationRef),
      padding: AppTokens.cardPadding,
      child: Row(
        crossAxisAlignment: isExpanded
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isMissing
                      ? 'הערה ללא מיקום'
                      : note.isGeneralNote
                      ? 'הערה כללית'
                      : note.isBookNote
                      ? 'הערה על הספר'
                      : note.title,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (locationRef != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    locationRef,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: 8),
                if (isExpanded)
                  IgnorePointer(
                    child: PersonalNoteContentView(
                      note: note,
                      interactive: false,
                      textStyle: contentStyle,
                    ),
                  )
                else
                  // מקצרים את התוכן (maxPreviewChars) והכרטיס חותך אותו בגובהו; גובה בלתי מוגבל מונע overflow של התצוגה בתוך החיתוך.
                  Expanded(
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        minHeight: 0,
                        maxHeight: double.infinity,
                        child: IgnorePointer(
                          child: PersonalNoteContentView(
                            note: note,
                            maxPreviewChars: 280,
                            previewText: snippet,
                            interactive: false,
                            textStyle: contentStyle,
                          ),
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                // הכפתורים בטור משלהם, ולכן התאריך מקבל את מלוא רוחב התוכן
                // ולא נחתך במסכים צרים.
                if (note.tags.isNotEmpty) ...[
                  MetaChip(
                    label: note.tags.join(' · '),
                    tooltip: note.tags.join(' · '),
                    icon: FluentIcons.tag_24_regular,
                    size: MetaChipSize.small,
                  ),
                  const SizedBox(height: AppTokens.spaceXS),
                ],
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Tooltip(
                            message: '$dateLabel: $hebrewDate $time',
                            child: MetaChip(
                              icon: OtzariaIcons.calendar_24_regular,
                              label:
                                  _sortOrder ==
                                      PersonalNotesSortOrder.bookLocation
                                  ? hebrewDate
                                  : '$hebrewDate $time',
                            ),
                          ),
                          if (isMissing && note.lastKnownLineNumber != null)
                            MetaChip(
                              icon: FluentIcons.location_24_regular,
                              label: 'שורה קודמת: ${note.lastKnownLineNumber}',
                            ),
                          if (noteEstimatedPlace(note) case final text?)
                            MetaChip(
                              icon: FluentIcons.location_24_regular,
                              label: NotesMessages.notePlaceIsEstimated,
                              tooltip: text,
                            ),
                        ],
                      ),
                    ),
                    // כמו בכרטיס ההערה ליד הספר (NoteTile).
                    AppIconButton(
                      size: AppIconButtonSize.small,
                      tooltip: isExpanded ? 'סגור' : 'פתח',
                      icon: AnimatedRotation(
                        turns: isExpanded ? 0.5 : 0.0,
                        duration: AppMotion.duration(
                          context,
                          AppTokens.animPanelOpacity,
                        ),
                        child: const Icon(FluentIcons.chevron_down_24_regular),
                      ),
                      onPressed: () => setState(() {
                        if (!_expandedNoteIds.remove(note.id)) {
                          _expandedNoteIds.add(note.id);
                        }
                      }),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // אותם כפתורים כמו בכרטיס ההערה ליד הספר (q10 שאלה 25). שטח המגע של
          // ערכת הנושא: 48 במגע (הכרטיס גבוה יותר), צמוד במחשב.
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIconButton(
                  size: AppIconButtonSize.small,
                  tooltip: 'עריכה',
                  icon: const Icon(FluentIcons.edit_24_regular),
                  onPressed: () => _editNote(note),
                ),
                const SizedBox(height: 6),
                if (isMissing)
                  AppIconButton(
                    size: AppIconButtonSize.small,
                    tooltip: note.pdfAnchor != null
                        ? 'פתח PDF לשינוי המיקום'
                        : 'מיקום מחדש',
                    icon: const Icon(FluentIcons.location_24_regular),
                    onPressed: () => _repositionMissing(note),
                  )
                else if (!note.isGeneralNote)
                  AppIconButton(
                    size: AppIconButtonSize.small,
                    tooltip: 'פתח ספר בשורה',
                    icon: const Icon(
                      OtzariaIcons.otzaria_icon_2_page_24_regular,
                    ),
                    onPressed: () => _openNoteInBook(note),
                  ),
                const SizedBox(height: 6),
                AppIconButton(
                  size: AppIconButtonSize.small,
                  tooltip: 'מחיקה',
                  icon: const Icon(FluentIcons.delete_24_regular),
                  onPressed: () => _deleteNote(note),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return isExpanded
        ? ConstrainedBox(
            constraints: BoxConstraints(minHeight: height),
            child: card,
          )
        : SizedBox(height: height, child: card);
  }

  Future<PersonalNote?> _resolveNote(PersonalNote note) async {
    final generation = _notesLoadGeneration;
    final revision = _repository.localSearchRevision;
    try {
      final library = context.read<LibraryBloc>().state.library;
      final notes = await _repository.loadNotes(
        note.bookId,
        categoryId: library == null
            ? null
            : personalNoteSourceBook(library, note)?.categoryId,
      );
      if (!mounted || generation != _notesLoadGeneration) return null;
      final current = notes.where((value) => value.id == note.id).firstOrNull;
      // יישוב מיקום של הערה בספר עשוי להיכתב בלי התראה.
      if (current != note || revision != _repository.localSearchRevision) {
        _scheduleSearch(refreshCatalog: true);
      }
      return current;
    } catch (error) {
      if (mounted) UiSnack.showError(NotesMessages.notesListLoadError(error));
      return null;
    }
  }

  Future<void> _editNote(PersonalNote original) async {
    final note = await _resolveNote(original);
    if (!mounted || note == null) return;
    final library = context.read<LibraryBloc>().state.library;
    final categoryId = library == null
        ? null
        : personalNoteSourceBook(library, note)?.categoryId;
    final draft = await PersonalNoteDraftService().loadDraft(
      bookId: note.bookId,
      categoryId: categoryId,
      noteId: note.id,
    );
    if (!mounted) return;
    final linkableNotes = await _completeSnapshot();
    if (!mounted || linkableNotes == null) return;
    final current = linkableNotes
        .where((value) => value.id == note.id)
        .firstOrNull;
    if (current == null) return;
    await showDialogUntilTornDown<PersonalNoteEditorResult>(
      context: context,
      builder: (context) => PersonalNoteEditorDialog(
        title: 'ערוך הערה',
        initialContent: draft?.content ?? current.content,
        initialContentPlain: draft?.contentPlain ?? current.contentPlain,
        initialContentFormat: draft?.contentFormat ?? current.contentFormat,
        initialTags: draft?.tags ?? current.tags,
        referenceText: current.displayTitle,
        icon: FluentIcons.edit_24_regular,
        bookId: note.bookId,
        categoryId: categoryId,
        draftNoteId: note.id,
        linkableNotes: linkableNotes,
        onSave: (result) => _repository.persistNote(
          bookId: note.bookId,
          categoryId: categoryId,
          noteId: note.id,
          originalNote: current,
          content: result.content,
          contentPlain: result.contentPlain,
          contentFormat: result.contentFormat,
          tags: result.tags,
        ),
      ),
    );
  }

  Future<void> _viewNote(PersonalNote original, String? locationRef) async {
    final note = await _resolveNote(original);
    if (!mounted || note == null) return;
    // כותרת הכרטיס עשויה להיות מלפני יישוב עוגן שזז בעדכון הספרייה.
    if (note.lineNumber != original.lineNumber ||
        note.endLineNumber != original.endLineNumber) {
      locationRef = null;
    }
    await showPersonalNoteViewDialog(
      context,
      note,
      subtitleFor: (shown) => shown.isGeneralNote
          ? null
          : [
              personalNotesBookDisplayTitle(shown.bookId),
              if (shown.id == note.id && locationRef != null) locationRef,
              ?noteEstimatedPlace(shown),
            ].join(' · '),
      onEdit: _editNote,
      onOpenInBook: _openNoteInBook,
      onLinkTap: (source, url) => openNoteLink(
        context,
        url,
        source.bookId,
        (line, {note}) => _openNoteInBook(source, linkedLine: line),
      ),
    );
  }

  Future<void> _addGeneralNote() async {
    const bookId = PersonalNote.generalBookId;
    final draft = await PersonalNoteDraftService().loadDraft(bookId: bookId);
    if (!mounted) return;
    final linkableNotes = await _completeSnapshot();
    if (!mounted || linkableNotes == null) return;
    await showDialogUntilTornDown<PersonalNoteEditorResult>(
      context: context,
      builder: (_) => PersonalNoteEditorDialog(
        title: 'הערה כללית חדשה',
        initialContent: draft?.content ?? '',
        initialContentPlain: draft?.contentPlain,
        initialContentFormat:
            draft?.contentFormat ?? PersonalNoteContentFormat.plain,
        initialTags: draft?.tags ?? const [],
        icon: FluentIcons.note_add_24_regular,
        bookId: bookId,
        linkableNotes: linkableNotes,
        onSave: (result) => _repository.createNote(
          bookId: bookId,
          lineNumber: null,
          content: result.content,
          contentPlain: result.contentPlain,
          contentFormat: result.contentFormat,
          tags: result.tags,
        ),
      ),
    );
  }

  Future<void> _deleteNote(PersonalNote note) async {
    final shouldDelete = await showConfirmationDialog(
      context: context,
      title: 'למחוק את ההערה?',
      content: 'האם למחוק את ההערה לצמיתות?',
      confirmText: 'מחק',
      isDangerous: true,
    );

    if (shouldDelete == true) {
      if (!mounted) return;
      try {
        await _repository.removeNote(noteId: note.id);
        if (mounted) UiSnack.show(NotesMessages.noteDeleted);
      } catch (error) {
        if (mounted) UiSnack.showError(NotesMessages.noteDeleteFailed(error));
      }
    }
  }

  Future<void> _repositionMissing(PersonalNote original) async {
    final note = await _resolveNote(original);
    if (!mounted || note == null) return;
    if (note.hasLocation) {
      await _openNoteInBook(note);
      return;
    }
    if (note.pdfAnchor != null) {
      await _openNoteInBook(note);
      return;
    }
    final result = await showInputDialog(
      context: context,
      title: 'מיקום מחדש של הערה',
      icon: FluentIcons.location_24_regular,
      subtitle: note.lastKnownLineNumber != null
          ? 'שורה קודמת: ${note.lastKnownLineNumber}'
          : null,
      labelText: 'מספר שורה חדש',
      initialValue: (note.lastKnownLineNumber ?? '').toString(),
      keyboardType: TextInputType.number,
    );

    final newLine = result != null ? int.tryParse(result) : null;

    if (newLine != null) {
      if (!mounted) return;
      try {
        await _repository.moveNote(
          bookId: note.bookId,
          noteId: note.id,
          lineNumber: newLine,
        );
        if (mounted) UiSnack.show(NotesMessages.noteMovedToLine(newLine));
      } catch (error) {
        if (mounted) {
          UiSnack.showError(NotesMessages.noteRepositionFailed(error));
        }
      }
    }
  }

  Future<void> _openNoteInBook(PersonalNote original, {int? linkedLine}) async {
    final note = await _resolveNote(original);
    if (!mounted || note == null) return;
    if (linkedLine == null &&
        note.lineNumber == null &&
        note.pdfAnchor == null) {
      UiSnack.show(NotesMessages.noteHasNoLocation);
      return;
    }

    final libraryState = context.read<LibraryBloc>().state;
    final library = libraryState.library;
    if (library == null) {
      UiSnack.show(NotesMessages.libraryNotLoadedYet);
      return;
    }

    final book = personalNoteSourceBook(library, note);
    if (book == null) {
      UiSnack.show(
        NotesMessages.bookNotFound(
          parsePersonalNotesBookKey(note.bookId).title,
        ),
      );
      return;
    }

    if (book is PdfBook) {
      final coordinator = bookOpenCoordinatorOf(context);
      final tab = coordinator.buildTab(
        book,
        linkedLine ?? note.pdfAnchor?.pageNumber ?? note.lineNumber!,
        '',
        ignoreHistory: true,
      ) as PdfBookTab;
      if (note.pdfAnchor case final anchor? when linkedLine == null) {
        tab.requestPersonalNoteNavigation(anchor);
      }
      coordinator.openTab(tab, navigateToPositionIfReused: true);
      return;
    }

    if (linkedLine == null) showEstimatedPlace(note);
    final lineIndex = ((linkedLine ?? note.lineNumber!) - 1).clamp(0, 1 << 30);
    final coordinator = bookOpenCoordinatorOf(context);
    final tab = coordinator.buildTab(
      book,
      lineIndex,
      '',
      ignoreHistory: true,
      selectLine: true,
    ) as TextBookTab;
    tab.highlightLineWhenVisible(lineIndex);
    tab.requestPersonalNotesPane();
    coordinator.openTab(tab);
  }
}

/// תאריך לבאנר סינון ההערות לפי סוג הלוח שבהגדרות.
@visibleForTesting
String formatNotesFilterDate(DateTime date, CalendarType type) {
  final gregorian = '${date.day}/${date.month}/${date.year}';
  return switch (type) {
    CalendarType.gregorian => gregorian,
    CalendarType.hebrew => getHebrewDateFormattedAsString(date),
    CalendarType.combined =>
      '${getHebrewDateFormattedAsString(date)} ($gregorian)',
  };
}

enum _NotesNavRowKind { root, general, category, book, missing }

/// שורה משוטחת בעץ ההערות (לבנייה עצלה ב-ListView.builder).
class _NotesNavRow {
  final _NotesNavRowKind kind;
  final Category? category;
  final Book? book;
  final int level;
  final int count;
  final bool isExpanded;
  bool isGroupStart = false;
  bool isGroupEnd = false;

  _NotesNavRow._({
    required this.kind,
    this.category,
    this.book,
    this.level = 0,
    this.count = 0,
    this.isExpanded = false,
  });

  _NotesNavRow.root(int count)
    : this._(kind: _NotesNavRowKind.root, count: count);

  _NotesNavRow.missing() : this._(kind: _NotesNavRowKind.missing);

  _NotesNavRow.general(int count)
    : this._(kind: _NotesNavRowKind.general, count: count);

  _NotesNavRow.category(
    Category category,
    int level,
    int count,
    bool isExpanded,
  ) : this._(
        kind: _NotesNavRowKind.category,
        category: category,
        level: level,
        count: count,
        isExpanded: isExpanded,
      );

  _NotesNavRow.book(Book book, int level, int count)
    : this._(
        kind: _NotesNavRowKind.book,
        book: book,
        level: level,
        count: count,
      );
}

class _NoteWithBook {
  final PersonalNote note;
  final String bookId;
  final bool isMissing;
  final String? snippet;

  _NoteWithBook({
    required this.note,
    required this.bookId,
    this.isMissing = false,
    this.snippet,
  });
}

class _NotesGroup {
  final String bookId;
  final List<_NoteWithBook> notes;

  _NotesGroup({
    required this.bookId,
    required this.notes,
  });
}
