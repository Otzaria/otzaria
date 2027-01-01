import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/create_personal_note.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentary_pane/commentary_pane_controller.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/utils/ui/commentary_pane_policy.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/widgets/navigation/panel_tab_header.dart';

/// מידות החלונית, והמקום שבו נשמר הרוחב שהמשתמש גרר.
class CommentaryPaneSizing {
  const CommentaryPaneSizing._(this.spec, this._load, this._save);

  /// הרוחב המשותף לחלוניות המפרשים.
  static const shared = CommentaryPaneSizing._(
    SidePaneSpecs.splitView,
    _loadShared,
    _saveShared,
  );

  /// לצד טורי המפרשים, שם החלונית צרה יותר ורוחבה נשמר בנפרד.
  static const besideColumns = CommentaryPaneSizing._(
    SidePaneSpecs.pageShapeSidebar,
    _loadBesideColumns,
    _saveBesideColumns,
  );

  static const _besideColumnsKey = 'page_shape_left_sidebar_width';

  final SidePaneSpec spec;
  final double? Function(BuildContext context) _load;
  final void Function(BuildContext context, double width) _save;

  static double? _loadShared(BuildContext context) =>
      context.read<SettingsBloc>().state.commentaryPaneWidth;

  static void _saveShared(BuildContext context, double width) =>
      context.read<SettingsBloc>().add(UpdateCommentaryPaneWidth(width));

  static double? _loadBesideColumns(BuildContext context) =>
      Settings.getValue<double>(_besideColumnsKey);

  static void _saveBesideColumns(BuildContext context, double width) =>
      Settings.setValue<double>(_besideColumnsKey, width);
}

/// הקורא [reader] וחלונית המפרשים, הקישורים וההערות שלצידו: הידית שפותחת
/// אותה, הלשוניות, שינוי הרוחב והפתיחה האוטומטית. משותף לכל תצוגות הטקסט.
class ReaderCommentaryPane extends StatefulWidget {
  const ReaderCommentaryPane({
    super.key,
    required this.controller,
    required this.reader,
    required this.openBookCallback,
    required this.fontSize,
    this.sizing = CommentaryPaneSizing.shared,
    this.autoOpen = false,
    this.showSplitView = true,
    this.commentaryBuilder,
    this.notesFooter,
    this.onNavigateToLine,
    this.onTabChanged,
    this.onHandleTap,
  });

  final CommentaryPaneController controller;

  /// אינו נבנה מחדש כשהחלונית נפתחת, נסגרת או מחליפה לשונית.
  final Widget reader;
  final void Function(OpenedTab) openBookCallback;
  final double fontSize;
  final CommentaryPaneSizing sizing;

  /// פתיחה לפי ההגדרה "פתיחת חלונית המפרשים", כשלספר יש מפרש שנבחר.
  final bool autoOpen;
  final bool showSplitView;
  final CommentaryContentBuilder? commentaryBuilder;
  final Widget? notesFooter;
  final void Function(int lineNumber, {PersonalNote? note})? onNavigateToLine;
  final ValueChanged<int>? onTabChanged;

  /// ברירת המחדל: פתיחה על לשונית המפרשים.
  final VoidCallback? onHandleTap;

  @override
  State<ReaderCommentaryPane> createState() => _ReaderCommentaryPaneState();
}

class _ReaderCommentaryPaneState extends State<ReaderCommentaryPane>
    implements PersonalNotesPanelVisibility {
  late double? _width = widget.sizing._load(context);
  bool _wasOpen = false;

  // מונח החיפוש מודגש גם במפרשים: ההתאמה יכולה להיות בהערה.
  final _searchQuery = ValueNotifier<String>('');

  CommentaryPaneController get _pane => widget.controller;

  @override
  bool get isPersonalNotesPanelOpen => _pane.isShowing(kNotesTabIndex);

  @override
  void revealPersonalNotesTarget(
    String bookId,
    int? categoryId,
    int lineNumber,
  ) => _pane.showNotesOf(context.read<PersonalNotesBloc>(), (
    bookId: bookId,
    categoryId: categoryId,
    lineNumber: lineNumber,
  ));

  @override
  void initState() {
    super.initState();
    _wasOpen = _pane.isOpen;
    _syncSearchQuery(context.read<TextBookBloc>().state);
    _pane
      ..addView()
      ..addListener(_onPaneChanged);
    // המפרשים אולי נטענו לפני שהמסך נבנה, ואז אין מעבר מצב להאזין לו.
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAutoOpen());
  }

  @override
  void didUpdateWidget(ReaderCommentaryPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller
        ..removeView()
        ..removeListener(_onPaneChanged);
      _pane
        ..addView()
        ..addListener(_onPaneChanged);
      _wasOpen = _pane.isOpen;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAutoOpen());
  }

  @override
  void dispose() {
    _pane
      ..removeView()
      ..removeListener(_onPaneChanged);
    _searchQuery.dispose();
    super.dispose();
  }

  void _onPaneChanged() {
    final opened = _pane.isOpen && !_wasOpen;
    _wasOpen = _pane.isOpen;
    if (!opened || !_pane.isShowing(kCommentaryTabIndex)) return;
    // שימוש במפרשים מדכא את הטיפ שמציע לפתוח אותם. אחרי הפריים: החלונית
    // יכולה להיפתח תוך כדי בנייה.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<TourCubit?>()?.recordInteraction(
        TourInteraction(
          type: TourInteractionType.commentaryUsed,
          primaryValue: _pane.tab?.title,
        ),
      );
    });
  }

  void _syncSearchQuery(TextBookState state) {
    if (state is TextBookLoaded) _searchQuery.value = state.searchText;
  }

  void _maybeAutoOpen() {
    if (!mounted || !widget.autoOpen || _pane.tab?.commentaryPaneOpen != null) {
      return;
    }
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded) return;
    if (shouldAutoOpenCommentaryPane(
      settingEnabled: context.read<SettingsBloc>().state.defaultCommentaryOpen,
      isSupportedMode: widget.showSplitView,
      selectedCommentators: state.activeCommentators,
      availableCommentators: state.commentatorsLoaded
          ? state.availableCommentatorsForAutoOpen
          : null,
      alreadyAutoOpened: _pane.autoOpenSettled,
      paneAlreadyOpen: _pane.isOpen,
    )) {
      _pane.open(kCommentaryTabIndex);
    }
  }

  void _onTabChanged(int index) {
    _pane.selectTab(index);
    widget.onTabChanged?.call(index);
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<TextBookBloc, TextBookState>(
      listenWhen: (previous, current) =>
          previous is! TextBookLoaded ||
          current is! TextBookLoaded ||
          current.activeCommentators.length >
              previous.activeCommentators.length ||
          previous.commentatorsLoaded != current.commentatorsLoaded ||
          previous.searchText != current.searchText ||
          !setEquals(
            previous.unresolvedCommentators,
            current.unresolvedCommentators,
          ),
      listener: (_, state) {
        _syncSearchQuery(state);
        _maybeAutoOpen();
      },
      child: LayoutBuilder(
        builder: (context, constraints) => ListenableBuilder(
          listenable: _pane,
          builder: (context, _) => _buildPane(constraints.maxWidth),
        ),
      ),
    );
  }

  Widget _buildPane(double availableWidth) {
    final spec = widget.sizing.spec;
    final widths = spec.widthsFor(availableWidth, _width);
    return AdaptiveSidePane(
      isOpen: _pane.isOpen,
      alignment: AlignmentDirectional.centerStart,
      paneWidth: widths.paneWidth,
      minPaneWidth: widths.minPaneWidth,
      maxPaneWidth: widths.maxPaneWidth,
      minMainContentWidth: spec.minMainContentWidth,
      isResizable: true,
      onPaneWidthChanged: (width) => _width = width,
      onPaneResizeEnd: () {
        _pane.onReaderWidthChange?.call();
        if (_width case final width?) widget.sizing._save(context, width);
      },
      autoHandleResponsiveVisibility: false,
      scrollbarTopMargin: 0,
      onClose: _pane.close,
      paneContent: _buildPanel(),
      mainContent: Stack(
        fit: StackFit.expand,
        children: [
          widget.reader,
          if (!_pane.isOpen)
            PositionedPanelOpenHandle(
              onTap:
                  widget.onHandleTap ?? () => _pane.open(kCommentaryTabIndex),
            ),
        ],
      ),
    );
  }

  // בלי SelectionArea חיצוני: רשימת המפרשים עוטפת את עצמה, וקינון היה הופך
  // אותה לבלוק אטום שבחירת מקלדת מדלגת עליו.
  Widget _buildPanel() {
    final notesTarget = _pane.notesTarget;
    return TabbedCommentaryPanel(
      openBookCallback: widget.openBookCallback,
      fontSize: widget.fontSize,
      showSearch: true,
      showSplitView: widget.showSplitView,
      tab: _pane.tab,
      isPaneOpen: _pane.isOpen,
      initialTabIndex: _pane.tabIndex,
      onTabChanged: _onTabChanged,
      onClosePane: _pane.close,
      highlightQueryListenable: _searchQuery,
      selectionSyncController: _pane.selectionSync,
      filterRequest: _pane.filterRequest,
      commentaryScrollTarget: _pane.scrollTarget,
      onJumpToCommentator: widget.showSplitView
          ? null
          : _pane.jumpToCommentatorBelow,
      commentaryBuilder: widget.commentaryBuilder,
      onOpenPersonalNote: (link, line) => _pane.showNotesOfLink(
        context.read<PersonalNotesBloc>(),
        link,
        line,
      ),
      notesBookIdOverride: notesTarget?.bookId,
      notesCategoryIdOverride: notesTarget?.categoryId,
      notesFocusLineNumber: notesTarget?.lineNumber,
      notesFooter: widget.notesFooter,
      onNavigateToLine: widget.onNavigateToLine,
    );
  }
}
