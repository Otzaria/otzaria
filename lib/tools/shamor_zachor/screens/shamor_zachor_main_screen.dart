import 'dart:async';

import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:logging/logging.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:collection/collection.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/messages/tools_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';

import '../providers/shamor_zachor_data_provider.dart';
import '../providers/shamor_zachor_progress_provider.dart';
import '../widgets/error_boundary.dart';
import '../shamor_zachor_widget.dart';
import '../widgets/shamor_zachor_sidebar.dart';
import '../widgets/category_books_grid.dart';
import '../widgets/add_books_to_tracking_dialog.dart';
import '../models/book_model.dart';
import '../models/error_model.dart';
import 'book_detail_screen.dart';

import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/shortcuts/current_window_search_activator.dart';
import 'package:otzaria/widgets/misc/tool_ui_helpers.dart';
import 'package:otzaria/widgets/layout/tool_scaffold.dart';

/// Main screen for Shamor Zachor with Split View (Sidebar + Content)
class ShamorZachorMainScreen extends StatefulWidget {
  final ShamorZachorFocusController? focusController;

  const ShamorZachorMainScreen({super.key, this.focusController});

  @override
  State<ShamorZachorMainScreen> createState() => _ShamorZachorMainScreenState();
}

class _ShamorZachorMainScreenState extends State<ShamorZachorMainScreen>
    with AutomaticKeepAliveClientMixin {
  static final Logger _logger = Logger('ShamorZachorMainScreen');
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _windowFocusNode = FocusNode(skipTraversal: true);
  final ScrollController _contentScrollController = ScrollController();

  // Navigation State
  String? _selectedCategoryName; // Display name (e.g. Zeraim)
  String? _selectedTopLevelName; // Key (e.g. Mishnah)
  BookCategory? _selectedCategoryObject;
  String? _selectedBookCategory;
  String? _selectedBookName;
  BookDetails? _selectedBookDetails;
  String _searchQuery = ''; // Search query from top bar
  String _selectedFilter = 'in_progress'; // in_progress, completed, all

  /// מפתח שמירת מצב הצגת/הסתרת הסרגל בין הפעלות
  static const String _sidebarVisibleKey = 'sz:sidebar_visible';
  bool _isSidebarVisible = true;
  double _sidebarWidth = 300.0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _logger.info('Initialized ShamorZachorMainScreen (Split View)');
    _isSidebarVisible =
        Settings.getValue<bool>(_sidebarVisibleKey, defaultValue: true) ?? true;
    widget.focusController?.bind(_focusWindow);

    WidgetsBinding.instance.addPostFrameCallback((_) => _focusWindow());

    // Ensure data is loaded when screen is first displayed
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;

      // Load data provider first
      final dataProvider = context.read<ShamorZachorDataProvider>();
      final progressProvider = context.read<ShamorZachorProgressProvider>();

      await dataProvider.ensureLoaded();

      if (!mounted) return;

      // Then load progress provider (depends on the data provider)
      await progressProvider.ensureLoaded();

      if (mounted) {
        _notifyTitleChange();
      }
    });
  }

  @override
  void didUpdateWidget(covariant ShamorZachorMainScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusController != widget.focusController) {
      oldWidget.focusController?.unbind(_focusWindow);
      widget.focusController?.bind(_focusWindow);
    }
  }

  void _navigateToBook(String category, String book, BookDetails details) {
    _logger.info(
      '_navigateToBook called: category=$category, book=$book, bookId=${details.id}',
    );

    setState(() {
      // בחירת הרשימה נשמרת כמות שהיא — אליה חוזרים מהספר.
      _selectedBookCategory = category;
      _selectedBookName = book;
      _selectedBookDetails = details;
    });
    _notifyTitleChange();
  }

  void _onCategorySelected(
    String name,
    BookCategory category,
    String topLevelName,
  ) {
    setState(() {
      _selectedCategoryName = name;
      _selectedCategoryObject = category;
      _selectedTopLevelName = topLevelName;

      _selectedBookName = null;
      _selectedBookDetails = null;
      _searchQuery = ''; // Clear search when selecting a category
    });
    _searchController.clear();
    _notifyTitleChange();
  }

  void _onSearchChanged(String query) {
    setState(() {
      _searchQuery = query;
      // Clear selection when searching
      if (query.length >= 2) {
        _selectedCategoryName = null;
        _selectedCategoryObject = null;
        _selectedTopLevelName = null;
        _selectedBookName = null;
        _selectedBookDetails = null;
      }
    });
    _notifyTitleChange();
  }

  void _focusSearchField() {
    if (!mounted || !_searchFocusNode.canRequestFocus) return;
    _searchFocusNode.requestFocus();
  }

  void _focusWindow() {
    if (!mounted || !_windowFocusNode.canRequestFocus) return;
    _windowFocusNode.requestFocus();
  }

  /// מעדכן ושומר את מצב הצגת/הסתרת הסרגל כך שיישמר להפעלות הבאות
  void _setSidebarVisible(bool visible) {
    setState(() {
      _isSidebarVisible = visible;
    });
    Settings.setValue<bool>(_sidebarVisibleKey, visible);
  }

  void _closeBookDetails() {
    setState(() {
      _selectedBookName = null;
      _selectedBookDetails = null;
    });
    _notifyTitleChange();
  }

  void _notifyTitleChange() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        String title;
        if (_selectedBookName != null) {
          title = 'שמור וזכור - $_selectedBookName';
        } else if (_selectedCategoryName != null) {
          title = 'שמור וזכור - $_selectedCategoryName';
        } else {
          title = 'שמור וזכור';
        }

        final ancestorWidget = context
            .findAncestorWidgetOfExactType<ShamorZachorWidget>();
        if (ancestorWidget != null && ancestorWidget.onTitleChanged != null) {
          ancestorWidget.onTitleChanged!(title);
        }
      }
    });
  }

  /// מחזור בין הסינונים: in_progress -> completed -> all -> in_progress
  void _cycleFilter() {
    _onFilterChanged(switch (_selectedFilter) {
      'in_progress' => 'completed',
      'completed' => 'all',
      'all' => 'in_progress',
      _ => 'in_progress',
    });
  }

  void _onFilterChanged(String value) {
    setState(() {
      _selectedFilter = value;
      // שינוי הסינון חוזר לרשימת הספרים גם אם ספר פתוח כעת
      _selectedBookName = null;
      _selectedBookDetails = null;
    });
    _notifyTitleChange();
  }

  /// בונה את שורת הסינון: [בתהליך | הושלם] [+ הוספה] [הכל].
  /// הבורר מפוצל לשניים כדי למקם את לחצן ההוספה בין "הושלם" ל"הכל".
  Widget _buildFilterControls() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: AppSegmentedControl<String>(
            options: const [
              SegmentOption<String>(
                value: 'in_progress',
                label: 'בתהליך',
                icon: OtzariaIcons.book_progress_24_regular,
              ),
              SegmentOption<String>(
                value: 'completed',
                label: 'הושלם',
                icon: FluentIcons.checkmark_circle_24_regular,
              ),
            ],
            currentValue: _selectedFilter,
            onChanged: _onFilterChanged,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: AppIconButton(
            tooltip: 'הוסף ספרים למעקב',
            size: AppIconButtonSize.medium,
            fill: AppIconButtonFill.tonal,
            onPressed: _openAddBooksDialog,
            icon: const Icon(FluentIcons.add_24_regular),
          ),
        ),
        AppSegmentedControl<String>(
          options: const [
            SegmentOption<String>(
              value: 'all',
              label: 'הכל',
              icon: FluentIcons.library_24_regular,
            ),
          ],
          currentValue: _selectedFilter,
          onChanged: _onFilterChanged,
        ),
      ],
    );
  }

  Future<void> _openAddBooksDialog() async {
    final dataProvider = context.read<ShamorZachorDataProvider>();
    await showAddBooksToTrackingDialog(
      context: context,
      dataProvider: dataProvider,
    );
  }

  bool _isTextFieldFocused() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    return context.widget is EditableText ||
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// רכיב ממוקד שמופעל ברווח (כותרת סדר, כפתור). מקש הרווח שייך לו ולא
  /// לגלילת החלון.
  bool _isActivatableFocused() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    return Actions.maybeFind<ActivateIntent>(context)?.isEnabled(
          const ActivateIntent(),
        ) ??
        false;
  }

  KeyEventResult _handleWindowKeyEvent(FocusNode node, KeyEvent event) {
    if (_isTextFieldFocused()) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.space &&
        _isActivatableFocused()) {
      // הלחיצה עצמה מפעילה את הרכיב; חזרות של מקש מוחזק לא מפעילות שוב.
      return event is KeyRepeatEvent
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.escape ||
        event.logicalKey == LogicalKeyboardKey.backspace) {
      if (_selectedBookName != null && _selectedBookDetails != null) {
        _closeBookDetails();
        return KeyEventResult.handled;
      }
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

  BookCategory? _findCategoryByName(
    BookCategory category,
    String categoryName,
  ) {
    if (category.name == categoryName) {
      return category;
    }

    for (final subCategory
        in category.subcategories ?? const <BookCategory>[]) {
      final match = _findCategoryByName(subCategory, categoryName);
      if (match != null) {
        return match;
      }
    }

    return null;
  }

  BookCategory? _resolveSelectedCategory(
    ShamorZachorDataProvider dataProvider,
  ) {
    final selectedCategoryName = _selectedCategoryName;
    final selectedTopLevelName = _selectedTopLevelName;

    if (selectedCategoryName == null || selectedTopLevelName == null) {
      return _selectedCategoryObject;
    }

    if (selectedTopLevelName == 'all_books_virtual') {
      return dataProvider.allBooksCategory;
    }

    final topLevelCategory = dataProvider.allBookData[selectedTopLevelName];
    if (topLevelCategory == null) {
      return _selectedCategoryObject;
    }

    if (selectedCategoryName == selectedTopLevelName) {
      return topLevelCategory;
    }

    return _findCategoryByName(topLevelCategory, selectedCategoryName) ??
        _selectedCategoryObject;
  }

  /// פותח את הספר הרשמי [bookId] בשורת המקור [line] (או ספר PDF שבמעקב
  /// בעמוד [line]), ומסכת בבלי לפי הגדרת פורמט הבבלי.
  Future<void> _openBookAt(int bookId, int line) async {
    final library = context.read<LibraryBloc>().state.library;
    if (library == null) {
      UiSnack.showError(ToolsMessages.libraryStillLoading);
      return;
    }
    // מפתח שלילי הוא ספר PDF שבמעקב, ו-[line] הוא מספר העמוד. ספר שבמעקב נפתח
    // גם כשהספרייה הוציאה אותו מהעץ, ולכן getIndexableBooks.
    final Book? book = bookId < 0
        ? await context.read<ShamorZachorDataProvider>().findTrackedPdf(
            bookId,
            library.getIndexableBooks().whereType<PdfBook>(),
          )
        : library.getIndexableBooks().whereType<TextBook>().firstWhereOrNull(
            (b) => b.source.isOfficial && b.id == bookId,
          );
    if (!mounted) return;
    if (book == null) {
      UiSnack.showError(
        bookId < 0
            ? LibraryMessages.categoryOrBookNotFound([_selectedBookName ?? ''])
            : LibraryMessages.bookNotFoundById(bookId),
      );
      return;
    }
    if (book is TextBook &&
        await openLibraryBookPerTalmudBavliFormat(
          context,
          book,
          line,
          navigateToPositionIfReused: true,
        )) {
      return;
    }
    if (!mounted) return;
    openBook(
      context,
      book,
      line,
      '',
      explicitIndex: true,
      navigateToPositionIfReused: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final cycleFilterShortcutSetting = context.select(
      (SettingsBloc bloc) =>
          bloc.state.shortcuts['key-shortcut-shamor-zachor-cycle-filter'] ??
          ShortcutValidator
              .defaultShortcuts['key-shortcut-shamor-zachor-cycle-filter'] ??
          'ctrl+s',
    );

    return CallbackShortcuts(
      bindings: {
        ShortcutHelper.activatorFromShortcut(
              cycleFilterShortcutSetting,
              mapCtrlToMeta: false,
            ) ??
            const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
          if (_isTextFieldFocused()) return;
          _cycleFilter();
        },
        currentWindowSearchActivator(context, mapCtrlToMeta: false): () {
          _focusSearchField();
        },
      },
      // מעל ה-Focus כי ממנו Ctrl+חצים מחפשים בקר. התוכן יורש אותו, הסרגל לא.
      child: PrimaryScrollController(
        controller: _contentScrollController,
        automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
        child: Focus(
          focusNode: _windowFocusNode,
          autofocus: true,
          onKeyEvent: _handleWindowKeyEvent,
          child: ErrorBoundary(
            child:
                Consumer2<
                  ShamorZachorDataProvider,
                  ShamorZachorProgressProvider
                >(
                  builder: (context, dataProvider, progressProvider, child) {
                    final loading =
                        dataProvider.isLoading || progressProvider.isLoading;
                    final failed =
                        dataProvider.error != null ||
                        progressProvider.error != null;
                    final libraryMissing =
                        dataProvider.error?.type ==
                        ShamorZachorErrorType.libraryMissing;

                    return Scaffold(
                      backgroundColor: Colors.transparent,
                      body: LayoutBuilder(
                        builder: (context, constraints) {
                          final screenWidth = constraints.maxWidth;
                          const secondaryRowBelow = 900.0;
                          final useSecondaryRow =
                              screenWidth < secondaryRowBelow;
                          final filterControl = ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 460),
                            child: _buildFilterControls(),
                          );
                          final narrowFilterControl = _buildFilterControls();

                          return ToolScaffold(
                            centerContent: false,
                            loading: loading,
                            loadError: libraryMissing
                                ? CommonMessages.libraryMissing
                                : failed
                                ? 'שגיאה בטעינת הנתונים'
                                : null,
                            onRetry: () async {
                              if (dataProvider.error != null) {
                                await dataProvider.loadAllData();
                              }
                              if (!context.mounted) {
                                return;
                              }
                              if (progressProvider.error != null) {
                                await progressProvider.retry();
                              }
                            },
                            topBar: AppTopBar(
                              leadingItems: [
                                AppTopBarItem(
                                  widget: NavPanelToggleButton(
                                    isOpen: _isSidebarVisible,
                                    onToggle: () =>
                                        _setSidebarVisible(!_isSidebarVisible),
                                  ),
                                ),
                              ],
                              center: Row(
                                children: [
                                  if (!useSecondaryRow) ...[
                                    filterControl,
                                    const SizedBox(width: 16),
                                  ],
                                  Expanded(
                                    child: AppTopBarField(
                                      child: OtzariaSearchField(
                                        icon: OtzariaIcons
                                            .search_in_library_24_regular,
                                        controller: _searchController,
                                        focusNode: _searchFocusNode,
                                        hintText: 'חפש...',
                                        onChanged: _onSearchChanged,
                                        onSubmitted: (_) => _focusWindow(),
                                        onClear: () => _onSearchChanged(''),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              secondaryRow: useSecondaryRow
                                  ? Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 6,
                                      ),
                                      child: Align(
                                        alignment:
                                            AlignmentDirectional.centerStart,
                                        child: narrowFilterControl,
                                      ),
                                    )
                                  : null,
                            ),
                            body: loading || failed
                                ? const SizedBox.shrink()
                                : _buildMainContent(dataProvider),
                          );
                        },
                      ),
                    );
                  },
                ),
          ),
        ),
      ),
    );
  }

  Widget _buildMainContent(ShamorZachorDataProvider dataProvider) {
    // Default Selection Logic: 'All Books'
    BookCategory? currentCategoryObject = _resolveSelectedCategory(
      dataProvider,
    );
    String? currentCategoryName = _selectedCategoryName;
    String? currentTopLevelName = _selectedTopLevelName;

    if (currentCategoryObject == null && currentCategoryName == null) {
      currentCategoryName = 'כל הספרים';
      currentTopLevelName = 'all_books_virtual';
      currentCategoryObject = dataProvider.allBooksCategory;
    }

    return NavSidePanel(
      isOpen: _isSidebarVisible,
      alignment: AlignmentDirectional.centerEnd,
      paneWidth: _sidebarWidth,
      minMainContentWidth: SidePaneSpecs.shamorZachor.minMainContentWidth,
      onClose: () => _setSidebarVisible(false),
      onOpen: () => _setSidebarVisible(true),
      isResizable: true,
      minPaneWidth: SidePaneSpecs.shamorZachor.minPaneWidth,
      maxPaneWidth: SidePaneSpecs.shamorZachor.maxPaneWidth,
      onPaneWidthChanged: (nextWidth) {
        _sidebarWidth = nextWidth;
      },
      paneContent: PrimaryScrollController.none(
        child: ShamorZachorSidebar(
          onCategorySelected: _onCategorySelected,
          selectedCategoryName: currentTopLevelName == 'all_books_virtual'
              ? 'all_books_virtual'
              : _selectedCategoryName,
        ),
      ),
      mainContent: _selectedBookName != null && _selectedBookDetails != null
          ? Builder(
              builder: (context) {
                _logger.info(
                  'Creating BookDetailScreen: bookName=$_selectedBookName, bookId=${_selectedBookDetails!.id}',
                );

                return KeyedSubtree(
                  key: ValueKey(
                    'Book_${_selectedBookCategory}_$_selectedBookName',
                  ),
                  child: BookDetailScreen(
                    topLevelCategoryKey: _selectedBookCategory!,
                    bookName: _selectedBookName!,
                    bookId: _selectedBookDetails!.id,
                    bookDetails: _selectedBookDetails!,
                    onBack: _closeBookDetails,
                    onOpenLine: switch (_selectedBookDetails!.id) {
                      final bookId? => (line) => unawaited(
                        _openBookAt(bookId, line),
                      ),
                      null => null,
                    },
                  ),
                );
              },
            )
          : _searchQuery.length >= 2
          ? _buildSearchResults(dataProvider)
          : CategoryBooksGrid(
              categoryName: currentCategoryName,
              category: currentCategoryObject,
              topLevelName: currentTopLevelName,
              onBookSelected: _navigateToBook,
              selectedFilter: _selectedFilter,
            ),
    );
  }

  Widget _buildSearchResults(ShamorZachorDataProvider dataProvider) {
    final results = dataProvider.searchBooks(_searchQuery);

    return CategoryBooksGrid(
      categoryName: 'תוצאות חיפוש',
      searchResults: results,
      topLevelName: 'search_results',
      onBookSelected: _navigateToBook,
      selectedFilter: _selectedFilter,
    );
  }

  @override
  void dispose() {
    widget.focusController?.unbind(_focusWindow);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _windowFocusNode.dispose();
    _contentScrollController.dispose();
    super.dispose();
  }
}
