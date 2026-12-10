import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/view/plugin_text_reader.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/utils/create_personal_note.dart';
import 'package:otzaria/personal_notes/utils/open_personal_notes_target.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/selection/selection_sync_controller.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/text_book/widgets/text_book_state_builder.dart';
import 'package:otzaria/utils/ui/commentary_pane_policy.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/widgets/navigation/panel_tab_header.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/models/commentary_scroll_request.dart';
import 'package:otzaria/text_book/view/strategies/text_book_view_strategy.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';

class SplitedViewScreen extends StatefulWidget {
  const SplitedViewScreen({
    super.key,
    required this.content,
    required this.openBookCallback,
    required this.searchTextController,
    required this.openLeftPaneTab,
    this.onSelectedTextChanged,
    required this.tab,
    this.initialTabIndex,
    this.openInitialTab = true,
    required this.showSplitView,
    this.onSidebarTabChanged,
    this.onPaneClosed,
    this.readerChrome,
  });

  final List<String> content;
  final void Function(OpenedTab) openBookCallback;
  final TextEditingValue searchTextController;
  final void Function(int, {String? searchText}) openLeftPaneTab;
  final void Function(String? text, int? lineIndex, int? column)?
  onSelectedTextChanged;
  final TextBookTab tab;
  final int? initialTabIndex;
  // בחירה שההורה זוכר אינה בהכרח בקשת פתיחה חדשה.
  final bool openInitialTab;
  final bool showSplitView;
  final ValueChanged<int>? onSidebarTabChanged;
  final VoidCallback? onPaneClosed;

  /// הסרגל וחלונית הניווט מעל עמודת הטקסט בלבד: חלונית המפרשים לצדם בכל
  /// הגובה, וכותרתה באותה שורה של פקדי הטקסט.
  final ReaderColumnChrome? readerChrome;

  @override
  State<SplitedViewScreen> createState() => _SplitedViewScreenState();
}

class _SplitedViewScreenState extends State<SplitedViewScreen>
    implements PersonalNotesPanelVisibility {
  bool _paneOpen = false;
  // סגירה ידנית או פתיחה אוטומטית מונעות פתיחה מאוחרת באותה טעינה.
  bool _didAutoOpenCommentary = false;
  // מונח החיפוש להדגשה בטאב המפרשים (התוצאה שנחתה בהערה).
  late final ValueNotifier<String> _searchHighlightNotifier;
  int? _currentTabIndex;

  @override
  bool get isPersonalNotesPanelOpen =>
      _paneOpen && _currentTabIndex == kNotesTabIndex;
  String? _notesBookIdOverride;
  int? _notesCategoryIdOverride;
  int? _notesFocusLineNumber;
  late double _leftPaneWidth;
  final ValueNotifier<String?> _savedSelectedText = ValueNotifier<String?>(
    null,
  ); // טקסט נבחר לתפריט הקשר
  final SelectionSyncController _selectionSyncController =
      SelectionSyncController();
  final ValueNotifier<int> _openFilterRequest = ValueNotifier<int>(0);
  final ValueNotifier<int> _openCommentatorsFilterNotifier = ValueNotifier<int>(
    0,
  );
  final ValueNotifier<int> _closeCommentatorsFilterNotifier =
      ValueNotifier<int>(0);

  /// יעד הגלילה בפאנל המפרשים, מלחיצה על עוגן-אות בטקסט הראשי. הפאנל
  /// והטקסט הם שני תת-עצים נפרדים תחת AdaptiveSidePane, ולכן הבקשה עוברת
  /// דרך המסך הזה ולא בקריאה ישירה.
  final ValueNotifier<CommentaryScrollRequest?> _commentaryScrollTarget =
      ValueNotifier<CommentaryScrollRequest?>(null);
  int _commentaryScrollRequestId = 0;

  // הקורא אינו תלוי במצב החלונית: פתיחה, סגירה ומעבר לשונית לא בונים מחדש
  // את כל השורות הנראות.
  Widget? _reader;
  List<Object?> _readerInputs = const [];

  Widget _memoReader(List<Object?> inputs, Widget Function() build) {
    if (_reader == null || !listEquals(inputs, _readerInputs)) {
      _readerInputs = inputs;
      _reader = build();
    }
    return _reader!;
  }

  /// רושם בקשת גלילה חדשה. מזהה עולה — לחיצה חוזרת על אותו עוגן חייבת
  /// להיחשב בקשה חדשה, אחרת הערך זהה ואין הודעה.
  void _requestCommentaryScroll(
    String title,
    String? linkKey,
    int? sourceLine,
  ) {
    _commentaryScrollTarget.value = CommentaryScrollRequest(
      title: title,
      linkKey: linkKey,
      sourceLine: sourceLine,
      requestId: ++_commentaryScrollRequestId,
    );
  }

  @override
  void initState() {
    super.initState();
    _searchHighlightNotifier = ValueNotifier<String>(widget.tab.searchText);
    _restorePaneState();
    // טען את רוחב הפאנל מההגדרות
    _leftPaneWidth = context.read<SettingsBloc>().state.commentaryPaneWidth;
    widget.tab.toggleCommentatorsPaneNotifier.addListener(
      _onToggleCommentatorsPaneRequest,
    );
    widget.tab.openNotesTabNotifier.addListener(_onOpenNotesTabRequest);
    widget.tab.commentaryPaneRequest.addListener(_maybeAutoOpenCommentaryPane);
    // אם המפרשים כבר נטענו עד שהמסך נבנה — ה-BlocListener לא יראה מעבר,
    // לכן בודקים גם פעם אחת אחרי ה-frame הראשון.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeAutoOpenCommentaryPane();
      _maybeOpenNotesForSearchMatch();
    });
  }

  void _restorePaneState() {
    _paneOpen = widget.showSplitView && widget.tab.commentaryPaneOpen == true;
    _currentTabIndex = widget.initialTabIndex == null && _paneOpen
        ? kCommentaryTabIndex
        : _getInitialTabIndex();
    if (widget.openInitialTab && widget.initialTabIndex != null) {
      _setPaneOpen(true);
    }
  }

  void _setPaneOpen(bool open) {
    _paneOpen = open;
    // חלונית קישורים/הערות במצב "מפרשים מתחת" אינה משנה את מצב הצד השמור.
    if (widget.showSplitView) {
      widget.tab.commentaryPaneOpen = open;
    }
  }

  /// פתיחת חלונית ההערות מקיצור מקלדת.
  void _onOpenNotesTabRequest() {
    if (!mounted) return;
    setState(() {
      _setPaneOpen(true);
      _currentTabIndex = kNotesTabIndex;
      _notesBookIdOverride = null;
      _notesCategoryIdOverride = null;
      _notesFocusLineNumber = null;
    });
  }

  /// קיצור מקלדת: פותח וסוגר את החלונית כולה. הפתיחה מציגה את הלשונית
  /// שהייתה פתוחה בה בפעם הקודמת (מפרשים, קישורים או הערות).
  void _onToggleCommentatorsPaneRequest() {
    if (!mounted) return;
    if (_paneOpen) {
      _closePane();
      return;
    }
    final tabIndex = _currentTabIndex ?? kCommentaryTabIndex;
    if (tabIndex == kCommentaryTabIndex) {
      // רישום interaction של TourCubit לפני הפתיחה — בעקבי עם השאר
      // המסלולים שפותחים את חלונית המפרשים (ע' text_book_screen).
      context.read<TourCubit>().recordInteraction(
        TourInteraction(
          type: TourInteractionType.commentaryUsed,
          primaryValue: widget.tab.title,
        ),
      );
    }
    setState(() {
      _setPaneOpen(true);
      _currentTabIndex = tabIndex;
    });
  }

  @override
  void didUpdateWidget(SplitedViewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tab != widget.tab) {
      oldWidget.tab.toggleCommentatorsPaneNotifier.removeListener(
        _onToggleCommentatorsPaneRequest,
      );
      widget.tab.toggleCommentatorsPaneNotifier.addListener(
        _onToggleCommentatorsPaneRequest,
      );
      oldWidget.tab.commentaryPaneRequest.removeListener(
        _maybeAutoOpenCommentaryPane,
      );
      widget.tab.commentaryPaneRequest.addListener(
        _maybeAutoOpenCommentaryPane,
      );
      oldWidget.tab.openNotesTabNotifier.removeListener(_onOpenNotesTabRequest);
      widget.tab.openNotesTabNotifier.addListener(_onOpenNotesTabRequest);
      _didAutoOpenCommentary = false;
      _restorePaneState();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybeAutoOpenCommentaryPane();
        _maybeOpenNotesForSearchMatch();
      });
    } else if (oldWidget.showSplitView != widget.showSplitView ||
        oldWidget.initialTabIndex != widget.initialTabIndex ||
        oldWidget.openInitialTab != widget.openInitialTab) {
      setState(() {
        _currentTabIndex = _getInitialTabIndex();
        if (oldWidget.showSplitView && !widget.showSplitView) {
          // שינוי מצב התצוגה מסתיר את החלונית בלי למחוק את בחירת המשתמש.
          _paneOpen = false;
        } else if (widget.openInitialTab &&
            widget.initialTabIndex != null &&
            (oldWidget.initialTabIndex != widget.initialTabIndex ||
                !oldWidget.openInitialTab)) {
          _setPaneOpen(true);
        } else if (!oldWidget.showSplitView && widget.showSplitView) {
          _setPaneOpen(
            widget.openInitialTab && widget.initialTabIndex != null
                ? true
                : widget.tab.commentaryPaneOpen ?? true,
          );
          if (_paneOpen && widget.initialTabIndex == null) {
            _currentTabIndex = kCommentaryTabIndex;
          }
        }
      });
    }
  }

  int _getInitialTabIndex() {
    // קביעת הטאב הראשוני
    // הטאבים בטור השמאלי: 0=מפרשים, 1=קישורים, 2=הערות אישיות
    if (widget.initialTabIndex != null) {
      debugPrint('DEBUG: Using initialTabIndex: ${widget.initialTabIndex}');
      // וידוא שהאינדקס תקף (0-2)
      return widget.initialTabIndex!.clamp(0, kSidebarTabCount - 1);
    } else {
      // ברירת מחדל - מפרשים (0)
      final saved = Settings.getValue<int>('key-sidebar-tab-index-combined');
      debugPrint('DEBUG: saved: $saved, returning: ${saved ?? 0}');
      // וידוא שהערך השמור תקף (0-2)
      return (saved ?? 0).clamp(0, kSidebarTabCount - 1);
    }
  }

  ({double paneWidth, double minPaneWidth, double maxPaneWidth})
  _calculatePaneWidths(double availableWidth) {
    const spec = SidePaneSpecs.splitView;
    final minPaneWidth = spec.minPaneWidth;
    final minTextWidth = spec.dragLeavesForMain!;
    final maxPaneWidth = (availableWidth * spec.maxPaneFraction!).clamp(
      minPaneWidth,
      double.infinity,
    );
    // נדחס אם אין מספיק מקום לטקסט, אבל לא עולה על 75%
    final effectiveMax = ((availableWidth - minTextWidth).clamp(
      minPaneWidth,
      maxPaneWidth,
    ));
    final paneWidth = _leftPaneWidth.clamp(minPaneWidth, effectiveMax);

    return (
      paneWidth: paneWidth,
      minPaneWidth: minPaneWidth,
      maxPaneWidth: maxPaneWidth,
    );
  }

  void _closePane() {
    _didAutoOpenCommentary = true;
    final state = context.read<TextBookBloc>().state;
    if (state case TextBookLoaded(searchResultNavigation: final request?)) {
      widget.tab.handledSearchResultRequestId = request.requestId;
    }
    setState(() => _setPaneOpen(false));
    widget.onPaneClosed?.call();
  }

  void _togglePane() {
    if (!_paneOpen) {
      // פתיחת הטור - בחר את הטאב הנכון
      _openPaneWithSmartTab();
    } else {
      // סגירת הטור
      _closePane();
    }
  }

  // פונקציה ציבורית לפתיחה/סגירה מבחוץ

  void _openPaneWithSmartTab() {
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded) {
      _openPane();
      return;
    }

    int targetTab;

    if (widget.showSplitView) {
      // מצב "מפרשים בצד" - תמיד פתח על מפרשים
      targetTab = kCommentaryTabIndex;
    } else {
      // מצב "מפרשים מתחת הטקסט" - פתח קישורים (אם יש)
      final hasLinks = state.visibleLinks.isNotEmpty;
      if (hasLinks) {
        targetTab = kLinksTabIndex;
      } else {
        targetTab = kNotesTabIndex;
      }
    }

    setState(() {
      _setPaneOpen(true);
      _currentTabIndex = targetTab;
    });
  }

  void _openPane() {
    if (!_paneOpen) {
      setState(() {
        _setPaneOpen(true);
      });
    }
  }

  /// פותח את החלונית מבקשה מפורשת, או פעם אחת לפי הגדרת הפתיחה האוטומטית.
  void _maybeAutoOpenCommentaryPane() {
    if (!mounted) return;
    final request = widget.tab.commentaryPaneRequest;
    if (!request.value && widget.tab.commentaryPaneOpen != null) return;
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded) return;
    if (!request.value &&
        !shouldAutoOpenCommentaryPane(
          settingEnabled: context
              .read<SettingsBloc>()
              .state
              .defaultCommentaryOpen,
          isSupportedMode: widget.showSplitView,
          selectedCommentators: state.activeCommentators,
          availableCommentators: state.commentatorsLoaded
              ? state.availableCommentatorsForAutoOpen
              : null,
          alreadyAutoOpened: _didAutoOpenCommentary,
          paneAlreadyOpen: _paneOpen,
        )) {
      return;
    }
    _didAutoOpenCommentary = true;
    setState(() {
      _setPaneOpen(true);
      _currentTabIndex = kCommentaryTabIndex;
    });
    if (request.value) {
      _closeCommentatorsFilterNotifier.value++;
      request.value = false;
    }
    // פתיחה אוטומטית נחשבת כ"שימוש במפרשים" — מדכאת את טיפ "כדאי לפתוח מפרשים".
    context.read<TourCubit>().recordInteraction(
      TourInteraction(
        type: TourInteractionType.commentaryUsed,
        primaryValue: widget.tab.title,
      ),
    );
  }

  /// חושף התאמה בהערה פעם אחת לכל יעד חיפוש, גם באותה שורה.
  void _maybeOpenNotesForSearchMatch() {
    if (!mounted || !widget.showSplitView) return;
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded) return;
    final request = state.searchResultNavigation;
    if (request == null) return;
    final requestId = request.requestId;
    if (widget.tab.handledSearchResultRequestId == requestId) return;
    if (request.isInitial && widget.tab.commentaryPaneOpen == false) {
      widget.tab.handledSearchResultRequestId = requestId;
      return;
    }
    final idx = request.line;
    final query = state.searchText;
    if (query.trim().isEmpty || idx < 0 || idx >= state.content.length) {
      widget.tab.handledSearchResultRequestId = requestId;
      return;
    }
    if (!state.isContentLineLoaded(idx)) return;
    widget.tab.handledSearchResultRequestId = requestId;
    if (!queryMatchesInlineNoteOnly(
      state.content[idx],
      query,
      wholeWord: state.searchWholeWord,
      dbNotes: state.bookNotes.notesAt(idx),
      searchOptions: state.searchOptions,
      alternativeWords: state.alternativeWords,
      spacingValues: state.spacingValues,
      isFuzzy: state.searchMode == SearchMode.fuzzy,
      searchDistance: state.searchDistance,
      matchPolicy: state.matchPolicy,
    )) {
      return;
    }

    if (!state.activeCommentators.contains(kNotesCommentatorTitle)) {
      context.read<TextBookBloc>().add(
        UpdateCommentators(
          [...state.activeCommentators, kNotesCommentatorTitle],
        ),
      );
    }
    setState(() {
      _setPaneOpen(true);
      _currentTabIndex = kCommentaryTabIndex;
    });
  }

  void _openCommentaryPersonalNote(Link link, int lineNumber) {
    final bookId = personalNotesBookKeyFor(
      utils.getTitleFromPath(link.path2),
      link.targetSource,
    );
    revealPersonalNotesTarget(bookId, link.targetCategoryId, lineNumber);
  }

  @override
  void revealPersonalNotesTarget(
    String bookId,
    int? categoryId,
    int lineNumber,
  ) {
    openPersonalNotesTarget(
      context.read<PersonalNotesBloc>(),
      bookId: bookId,
      categoryId: categoryId,
      lineNumber: lineNumber,
    );
    setState(() {
      _notesBookIdOverride = bookId;
      _notesCategoryIdOverride = categoryId;
      _notesFocusLineNumber = lineNumber;
      _setPaneOpen(true);
      _currentTabIndex = kNotesTabIndex;
    });
  }

  void _focusMainBookNotes() {
    if (_notesBookIdOverride == null ||
        !_paneOpen ||
        _currentTabIndex != kNotesTabIndex) {
      return;
    }
    setState(() {
      _notesBookIdOverride = null;
      _notesCategoryIdOverride = null;
      _notesFocusLineNumber = null;
    });
  }

  @override
  void dispose() {
    widget.tab.toggleCommentatorsPaneNotifier.removeListener(
      _onToggleCommentatorsPaneRequest,
    );
    widget.tab.openNotesTabNotifier.removeListener(_onOpenNotesTabRequest);
    widget.tab.commentaryPaneRequest.removeListener(
      _maybeAutoOpenCommentaryPane,
    );
    _searchHighlightNotifier.dispose();
    _savedSelectedText.dispose();
    _selectionSyncController.dispose();
    _openFilterRequest.dispose();
    _openCommentatorsFilterNotifier.dispose();
    _closeCommentatorsFilterNotifier.dispose();
    _commentaryScrollTarget.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<TextBookBloc, TextBookState>(
      listenWhen: (previous, current) {
        if (previous is TextBookLoaded && current is TextBookLoaded) {
          // טעינה משלימה ניווט שעדיין ממתין לתוכן; בחירה רגילה אינה ניווט חיפוש.
          return current.activeCommentators.length >
                  previous.activeCommentators.length ||
              previous.commentatorsLoaded != current.commentatorsLoaded ||
              !setEquals(
                previous.unresolvedCommentators,
                current.unresolvedCommentators,
              ) ||
              previous.content.length != current.content.length ||
              previous.contentVersion != current.contentVersion ||
              previous.searchResultNavigation !=
                  current.searchResultNavigation ||
              previous.searchText != current.searchText;
        }
        return true;
      },
      listener: (context, state) {
        // כשמפרשים נטענים בפתיחה (ברירת מחדל/שמורים) — פתח את הפאנל אוטומטית
        // אם ההגדרה דולקת.
        _maybeAutoOpenCommentaryPane();
        _maybeOpenNotesForSearchMatch();
        if (state is TextBookLoaded &&
            _searchHighlightNotifier.value != state.searchText) {
          _searchHighlightNotifier.value = state.searchText;
        }
      },
      child: TextBookStateBuilder(
        buildWhen: (previous, current) {
          if (previous is TextBookLoaded && current is TextBookLoaded) {
            return previous.fontSize != current.fontSize ||
                previous.showSplitView != current.showSplitView;
          }
          return true;
        },
        builder: (context, state) {
          final chrome = widget.readerChrome;
          final isCompact = AppDensity.of(context).isCompact;
          final barHeight = AppTopBar.barHeight(isCompact);
          final wrapReader = chrome?.wrapReader ?? _unwrapped;
          return ListenableBuilder(
            listenable: chrome?.navWidth ?? const _NoChanges(),
            builder: (context, _) => LayoutBuilder(
              builder: (context, constraints) {
                final availableWidth = constraints.maxWidth;
                // חלונית הניווט שדוחקת קודמת למפרשים, כמו כשעטפה אותם.
                final navPushWidth =
                    chrome?.navPushWidthFor(availableWidth) ?? 0;
                final paneWidths = _calculatePaneWidths(
                  availableWidth - navPushWidth,
                );

                return AdaptiveSidePane(
                  isOpen: _paneOpen,
                  alignment: AlignmentDirectional.centerStart,
                  paneWidth: paneWidths.paneWidth,
                  minMainContentWidth:
                      SidePaneSpecs.splitView.minMainContentWidth +
                      navPushWidth,
                  // כותרת החלונית ממורכזת בשורת הסרגל; כשהחלונית מכסה את הטקסט
                  // היא מתחילה מתחת לסרגל, כדי שפקדי הטקסט יישארו פעילים.
                  wideTopGap: chrome == null
                      ? null
                      : (barHeight - AppTokens.panelTabHeight) / 2,
                  mainContentTopInset: chrome == null ? 0 : barHeight,
                  onClose: _closePane,
                  paneContent: wrapReader(
                    ValueListenableBuilder<String?>(
                      valueListenable: _savedSelectedText,
                      // אין SelectionArea חיצוני כאן: CommentaryListBase (בתוך
                      // TabbedCommentaryPanel) עוטף את הרשימה ב-SelectionArea יחיד
                      // משלו. קינון היה הופך את תוכן המפרשים ל"בלוק אטום" שבחירת
                      // מקלדת (Shift+חץ) מדלגת עליו.
                      child: TabbedCommentaryPanel(
                        fontSize: state.fontSize,
                        openBookCallback: widget.openBookCallback,
                        showSearch: true,
                        highlightQueryListenable: _searchHighlightNotifier,
                        selectionSyncController: _selectionSyncController,
                        openFilterRequest: _openFilterRequest,
                        onClosePane: _togglePane,
                        initialTabIndex: _currentTabIndex,
                        showSplitView: widget.showSplitView,
                        tab: widget.tab,
                        openCommentatorsFilterNotifier:
                            _openCommentatorsFilterNotifier,
                        closeCommentatorsFilterNotifier:
                            _closeCommentatorsFilterNotifier,
                        onOpenPersonalNote: _openCommentaryPersonalNote,
                        notesBookIdOverride: _notesBookIdOverride,
                        notesCategoryIdOverride: _notesCategoryIdOverride,
                        notesFocusLineNumber: _notesFocusLineNumber,
                        commentaryScrollTarget: _commentaryScrollTarget,
                        isPaneOpen: _paneOpen,
                        onTabChanged: (index) {
                          debugPrint(
                            'DEBUG: Tab changed to $index, showSplitView: ${widget.showSplitView}',
                          );
                          setState(() {
                            _currentTabIndex = index;
                          });
                          widget.onSidebarTabChanged?.call(index);
                          if (!widget.showSplitView) {
                            debugPrint(
                              'DEBUG: Saving tab $index to combined settings',
                            );
                            Settings.setValue<int>(
                              'key-sidebar-tab-index-combined',
                              index,
                            );
                          } else {
                            debugPrint(
                              'DEBUG: NOT saving tab (split view mode)',
                            );
                          }
                        },
                      ),
                      builder: (context, selectedText, child) => child!,
                    ),
                  ),
                  mainContent: _textColumn(
                    chrome,
                    availableWidth,
                    wrapReader(
                      Stack(
                        children: [
                          _memoReader(
                            [
                              widget.tab,
                              widget.content,
                              state.fontSize,
                              widget.showSplitView,
                              widget.openBookCallback,
                              widget.openLeftPaneTab,
                              widget.onSelectedTextChanged,
                            ],
                            () => Listener(
                              onPointerDown: (_) => _focusMainBookNotes(),
                              child: PluginTextReader(
                                key: ValueKey(widget.tab),
                                tab: widget.tab,
                                nativeReader: CombinedView(
                                  data: widget.content,
                                  textSize: state.fontSize,
                                  openBookCallback: widget.openBookCallback,
                                  openLeftPaneTab: widget.openLeftPaneTab,
                                  onSelectedTextChanged:
                                      widget.onSelectedTextChanged,
                                  selectionSyncController:
                                      _selectionSyncController,
                                  showCommentaryAsExpansionTiles:
                                      !widget.showSplitView,
                                  tab: widget.tab,
                                  onOpenPersonalNotes: () {
                                    setState(() {
                                      _notesBookIdOverride = null;
                                      _notesCategoryIdOverride = null;
                                      _notesFocusLineNumber = null;
                                      _setPaneOpen(true);
                                      _currentTabIndex = kNotesTabIndex;
                                    });
                                  },
                                  onOpenCommentaryPersonalNote:
                                      _openCommentaryPersonalNote,
                                  onOpenCommentatorsPane: () {
                                    setState(() {
                                      _setPaneOpen(true);
                                    });
                                    // אחרי שהחלונית סיימה להיפתח.
                                    Future.delayed(
                                      AppMotion.duration(
                                        context,
                                        AppTokens.animPanelSlide,
                                      ),
                                      () {
                                        if (!mounted) return;
                                        _closeCommentatorsFilterNotifier
                                            .value++;
                                        setState(() {
                                          _currentTabIndex =
                                              kCommentaryTabIndex;
                                        });
                                      },
                                    );
                                  },
                                  onCommentaryPaneScrollRequested:
                                      _requestCommentaryScroll,
                                  onOpenCommentatorsPaneWithFilter: () {
                                    setState(() {
                                      _setPaneOpen(true);
                                      _currentTabIndex = kCommentaryTabIndex;
                                    });
                                    _openCommentatorsFilterNotifier.value++;
                                    WidgetsBinding.instance
                                        .addPostFrameCallback((
                                          _,
                                        ) {
                                          if (!mounted) return;
                                          _openFilterRequest.value++;
                                        });
                                  },
                                  onOpenLinksPane: () {
                                    setState(() {
                                      _setPaneOpen(true);
                                      _currentTabIndex = kLinksTabIndex;
                                    });
                                  },
                                  isCommentatorsTabActive: () =>
                                      _paneOpen &&
                                      _currentTabIndex == kCommentaryTabIndex,
                                  isLinksTabActive: () =>
                                      _paneOpen &&
                                      _currentTabIndex == kLinksTabIndex,
                                  isPersonalNotesTabActive: () =>
                                      _paneOpen &&
                                      _currentTabIndex == kNotesTabIndex,
                                ),
                              ),
                            ),
                          ),
                          if (!_paneOpen)
                            PositionedPanelOpenHandle(onTap: _togglePane),
                        ],
                      ),
                    ),
                  ),
                  isResizable: true,
                  minPaneWidth: paneWidths.minPaneWidth,
                  maxPaneWidth: paneWidths.maxPaneWidth,
                  onPaneWidthChanged: (nextWidth) {
                    _leftPaneWidth = nextWidth;
                  },
                  onPaneResizeEnd: () {
                    context.read<SettingsBloc>().add(
                      UpdateCommentaryPaneWidth(_leftPaneWidth),
                    );
                  },
                  autoHandleResponsiveVisibility: false,
                  scrollbarTopMargin: 0,
                );
              },
            ),
          );
        },
      ),
    );
  }
}

Widget _unwrapped(Widget child) => child;

Widget _textColumn(
  ReaderColumnChrome? chrome,
  double totalWidth,
  Widget text,
) => chrome == null ? text : chrome.withTopBar(text, totalWidth);

/// [Listenable] שלא משתנה לעולם, כשאין חלונית ניווט מחוץ לתצוגה.
class _NoChanges implements Listenable {
  const _NoChanges();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
