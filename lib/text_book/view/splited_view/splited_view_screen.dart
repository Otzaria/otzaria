import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/view/plugin_text_reader.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/commentary_pane/commentary_pane_controller.dart';
import 'package:otzaria/text_book/view/commentary_pane/reader_commentary_pane.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/text_book/widgets/text_book_state_builder.dart';

const _combinedTabKey = 'key-sidebar-tab-index-combined';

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

  @override
  State<SplitedViewScreen> createState() => _SplitedViewScreenState();
}

class _SplitedViewScreenState extends State<SplitedViewScreen> {
  late final CommentaryPaneController _pane = CommentaryPaneController(
    onClosed: _onPaneClosed,
  );

  // מעבר לשונית בונה מחדש את מסך הספר; הקורא נשמר כדי שלא ייבנו מחדש כל
  // השורות הנראות.
  Widget? _reader;
  List<Object?> _readerInputs = const [];

  Widget _memoReader(List<Object?> inputs, Widget Function() build) {
    if (_reader == null || !listEquals(inputs, _readerInputs)) {
      _readerInputs = inputs;
      _reader = build();
    }
    return _reader!;
  }

  @override
  void initState() {
    super.initState();
    _attachPane();
  }

  void _attachPane() {
    // חלונית קישורים/הערות במצב "מפרשים מתחת" אינה משנה את מצב הצד השמור.
    _pane
      ..rememberOpenState = widget.showSplitView
      ..attach(widget.tab);
    if (!_pane.isOpen || widget.initialTabIndex != null) {
      _pane.selectTab(_initialTabIndex());
    }
    if (widget.openInitialTab && widget.initialTabIndex != null) _pane.open();
    // ה-BlocListener לא יראה מעבר למצב שכבר נטען.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeOpenNotesForSearchMatch(),
    );
  }

  @override
  void didUpdateWidget(SplitedViewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tab != widget.tab) {
      _attachPane();
    } else if (oldWidget.showSplitView != widget.showSplitView ||
        oldWidget.initialTabIndex != widget.initialTabIndex ||
        oldWidget.openInitialTab != widget.openInitialTab) {
      _pane
        ..rememberOpenState = widget.showSplitView
        ..selectTab(_initialTabIndex());
      final tabRequested =
          widget.openInitialTab && widget.initialTabIndex != null;
      if (oldWidget.showSplitView && !widget.showSplitView) {
        // שינוי מצב התצוגה מסתיר את החלונית בלי למחוק את בחירת המשתמש.
        _pane.hide();
      } else if (tabRequested &&
          (oldWidget.initialTabIndex != widget.initialTabIndex ||
              !oldWidget.openInitialTab)) {
        _pane.open();
      } else if (!oldWidget.showSplitView && widget.showSplitView) {
        if (tabRequested || (widget.tab.commentaryPaneOpen ?? true)) {
          _pane.open(
            widget.initialTabIndex == null ? kCommentaryTabIndex : null,
          );
        } else {
          _pane.hide();
        }
      }
    }
  }

  int _initialTabIndex() =>
      (widget.initialTabIndex ??
              Settings.getValue<int>(_combinedTabKey) ??
              kCommentaryTabIndex)
          .clamp(0, kSidebarTabCount - 1);

  void _onPaneClosed() {
    final state = context.read<TextBookBloc>().state;
    if (state case TextBookLoaded(searchResultNavigation: final request?)) {
      widget.tab.handledSearchResultRequestId = request.requestId;
    }
    widget.onPaneClosed?.call();
  }

  /// במצב "מפרשים מתחת" המפרשים כבר בטקסט, ולכן נפתחים קישורים, ובלעדיהם הערות.
  void _openFromHandle() {
    final state = context.read<TextBookBloc>().state;
    _pane.open(switch (state) {
      _ when widget.showSplitView => kCommentaryTabIndex,
      TextBookLoaded(:final visibleLinks) when visibleLinks.isNotEmpty =>
        kLinksTabIndex,
      _ => kNotesTabIndex,
    });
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
    _pane.open(kCommentaryTabIndex);
  }

  void _onTabChanged(int index) {
    widget.onSidebarTabChanged?.call(index);
    if (!widget.showSplitView) Settings.setValue<int>(_combinedTabKey, index);
  }

  @override
  void dispose() {
    _pane.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<TextBookBloc, TextBookState>(
      listenWhen: (previous, current) {
        if (previous is TextBookLoaded && current is TextBookLoaded) {
          // טעינה משלימה ניווט שעדיין ממתין לתוכן; בחירה רגילה אינה ניווט חיפוש.
          return previous.content.length != current.content.length ||
              previous.contentVersion != current.contentVersion ||
              previous.searchResultNavigation !=
                  current.searchResultNavigation ||
              previous.searchText != current.searchText;
        }
        return true;
      },
      listener: (_, _) => _maybeOpenNotesForSearchMatch(),
      child: TextBookStateBuilder(
        buildWhen: (previous, current) {
          if (previous is TextBookLoaded && current is TextBookLoaded) {
            return previous.fontSize != current.fontSize ||
                previous.showSplitView != current.showSplitView;
          }
          return true;
        },
        builder: (context, state) {
          return ReaderCommentaryPane(
            controller: _pane,
            openBookCallback: widget.openBookCallback,
            fontSize: state.fontSize,
            autoOpen: true,
            showSplitView: widget.showSplitView,
            onTabChanged: _onTabChanged,
            onHandleTap: _openFromHandle,
            reader: _memoReader(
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
                onPointerDown: (_) => _pane.focusBookNotes(),
                child: PluginTextReader(
                  key: ValueKey(widget.tab),
                  tab: widget.tab,
                  nativeReader: CombinedView(
                    data: widget.content,
                    textSize: state.fontSize,
                    openBookCallback: widget.openBookCallback,
                    openLeftPaneTab: widget.openLeftPaneTab,
                    onSelectedTextChanged: widget.onSelectedTextChanged,
                    selectionSyncController: _pane.selectionSync,
                    showCommentaryAsExpansionTiles: !widget.showSplitView,
                    tab: widget.tab,
                    onOpenPersonalNotes: _pane.showBookNotes,
                    onOpenCommentaryPersonalNote: (link, line) =>
                        _pane.showNotesOfLink(
                          context.read<PersonalNotesBloc>(),
                          link,
                          line,
                        ),
                    onOpenCommentatorsPane: _pane.showCommentary,
                    commentatorJumpRequests: _pane.commentatorJumpBelow,
                    onCommentaryPaneScrollRequested:
                        (title, linkKey, sourceLine) =>
                            _pane.scrollToCommentary(
                              title,
                              linkKey: linkKey,
                              sourceLine: sourceLine,
                            ),
                    onOpenCommentatorsPaneWithFilter:
                        _pane.showCommentatorsFilter,
                    onOpenLinksPane: () => _pane.open(kLinksTabIndex),
                    isCommentatorsTabActive: () =>
                        _pane.isShowing(kCommentaryTabIndex),
                    isLinksTabActive: () => _pane.isShowing(kLinksTabIndex),
                    isPersonalNotesTabActive: () =>
                        _pane.isShowing(kNotesTabIndex),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
