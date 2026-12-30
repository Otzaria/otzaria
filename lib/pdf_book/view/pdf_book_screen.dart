import 'package:otzaria/core/external_link_launcher.dart';
import 'package:otzaria/navigation/side_panels/content_covered.dart';
import 'package:otzaria/widgets/navigation/book_view_fit_action.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/pdf_book/view/book_view_turn_button.dart';
import 'package:otzaria/core/windowing/window_fullscreen_top_bar.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/messages/common_messages.dart';

import 'dart:io';

import 'package:otzaria/bookmarks/view/book_bookmarks_action.dart';
import 'package:otzaria/book_common/view/parallel_editions_action.dart';
import 'package:otzaria/plugins/utils/reader_plugin_toolbar_actions.dart';
import 'package:otzaria/book_common/utils/commentators_menu.dart';

import 'dart:math';
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/core/messages/pdf_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/utils/centered_text_search_session.dart';
import 'package:otzaria/pdf_book/utils/pdf_chapter_outline.dart';
import 'package:otzaria/pdf_book/utils/pdf_color_filter.dart';
import 'package:otzaria/pdf_book/utils/pdf_commentary_visibility.dart';
import 'package:otzaria/pdf_book/utils/pdf_font_fallback.dart';
import 'package:otzaria/pdf_book/utils/pdf_horizontal_arrow.dart';
import 'package:otzaria/pdf_book/utils/pdf_link_range_index.dart';
import 'package:otzaria/pdf_book/utils/pdf_links_window.dart';
import 'package:otzaria/pdf_book/highlights/pdf_page_highlights.dart';
import 'package:otzaria/pdf_book/utils/pdf_plugin_menu_entries.dart';
import 'package:otzaria/pdf_book/utils/pdf_personal_note_anchor.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/services/marker_reader_layer.dart';
import 'package:otzaria/marker/view/pdf/marker_pdf.dart';
import 'package:otzaria/marker/view/reader/marker_reader_menu.dart';
import 'package:otzaria/marker/view/reader/marker_toolbar_action.dart';
import 'package:otzaria/plugins/utils/plugin_context_menu_entries.dart';
import 'package:otzaria/pdf_book/utils/pdf_scroll_physics_provider.dart';
import 'package:otzaria/pdf_book/utils/pdf_text_selection_actions.dart';
import 'package:otzaria/pdf_book/utils/pdf_viewport_geometry.dart';
import 'package:otzaria/user_content_import/services/user_links_loader.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/book_common/view/book_source_dialog.dart';
import 'package:otzaria/book_common/utils/default_commentators.dart';
import 'package:otzaria/utils/ui/commentary_pane_policy.dart';
import 'package:otzaria/models/links.dart' as otz_links;
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_event.dart' as pdf_events;
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/pdf_book/utils/pdf_spread_layout.dart';
import 'package:otzaria/pdf_book/utils/pdf_render_scale.dart';
import 'package:otzaria/pdf_book/utils/pdf_viewer_lifecycle_policy.dart';
import 'package:otzaria/pdf_book/utils/pdf_image_budget.dart';
import 'package:otzaria/pdf_book/utils/pdf_book_layout.dart';
import 'package:otzaria/pdf_book/utils/pdf_context_menu_builders.dart';
import 'package:otzaria/pdf_book/utils/pdf_rendering_policy.dart';
import 'package:otzaria/pdf_book/utils/pdf_search_index_restorer.dart';
import 'package:otzaria/pdf_book/utils/trackpad_axis_lock.dart';
import 'package:otzaria/pdf_book/utils/trackpad_fling.dart';
import 'package:otzaria/pdf_book/utils/trackpad_pan_recognizer.dart';
import 'package:otzaria/widgets/misc/app_cursors.dart';
import 'package:otzaria/pdf_book/view/widgets/open_url_confirmation.dart';
import 'package:otzaria/pdf_book/view/page_turn_geometry.dart';
import 'package:otzaria/pdf_book/view/pdf_page_number_display.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/services/parallel_editions_service.dart';
import 'package:otzaria/pdf_book/view/pdf_external_matches_bar.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/services/plugin_highlight_reveal_service.dart';
import 'package:otzaria/plugins/services/plugin_in_book_search_service.dart';
import 'package:otzaria/tabs/models/external_book_matches.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_changes.dart';
import 'package:otzaria/personal_notes/utils/create_personal_note.dart';
import 'package:otzaria/personal_notes/utils/open_personal_notes_target.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/text_display/models/text_display_slot.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/widgets/navigation/reader_nav_center.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/text_book/utils/reader_menu_entries.dart';
import 'package:otzaria/utils/text/global_search_helper.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:pdfrx/pdfrx.dart';

import 'pdf_search_screen.dart';

import 'pdf_outlines_screen.dart';

import 'package:otzaria/widgets/dialogs/password_dialog.dart';

import 'pdf_thumbnails_screen.dart';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/utils/file/page_converter.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:otzaria/plugins/utils/plugin_toolbar_actions.dart';
import 'package:otzaria/widgets/navigation/book_view_actions.dart';

import 'pdf_zoom_bar.dart';

import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/pdf_book/view/pdf_scrollbar.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/tour/tour_target_keys.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/models/pdf_headings.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/utils/commentator_group_builder.dart';
import 'package:otzaria/printing/printing_helpers.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/pdf_book/utils/pdf_shortcut_bindings.dart';
import 'package:otzaria/pdf_book/models/pdf_reading_location.dart';
import 'package:otzaria/pdf_book/models/pdf_book_render_observation.dart';
import 'package:otzaria/book_common/view/reading_history_tooltip.dart';
import 'package:otzaria/book_common/view/reader_book_title.dart';
import 'package:otzaria/pdf_book/view/widgets/pdf_navigation_back_scope.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/utils/link_helpers.dart';
import 'package:otzaria/widgets/navigation/panel_tab_header.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';

export 'package:otzaria/pdf_book/utils/pdf_book_layout.dart';
export 'package:otzaria/pdf_book/utils/pdf_context_menu_builders.dart';
export 'package:otzaria/pdf_book/utils/pdf_viewer_lifecycle_policy.dart';
export 'package:otzaria/pdf_book/utils/pdf_viewport_geometry.dart';
export 'package:otzaria/pdf_book/utils/pdf_rendering_policy.dart';

class PdfBookScreen extends StatefulWidget {
  final PdfBookTab tab;
  final bool isInCombinedView;

  /// מספר חלוניות ה-PDF בטאב — קובע את חלקו של ה-viewer בתקציב הזיכרון.
  final int pdfPaneCount;

  /// מקור חלונות הקישורים; בבדיקות — כדי לספור קריאות.
  @visibleForTesting
  final TextBookRepository? linksRepository;

  const PdfBookScreen({
    super.key,
    required this.tab,
    this.isInCombinedView = false,
    this.pdfPaneCount = 1,
    this.linksRepository,
  });

  /// תצפית נקודתית לכלי מדידה: אינה רושמת מאזין, מרנדרת או שומרת תמונות.
  /// [context] יכול להיות המסך עצמו או ילד שלו.
  static PdfBookRenderObservation? renderObservationOf(BuildContext context) {
    if (!context.mounted) return null;
    final state =
        context is StatefulElement && context.state is _PdfBookScreenState
        ? context.state as _PdfBookScreenState
        : context.findAncestorStateOfType<_PdfBookScreenState>();
    return state?._renderObservation();
  }

  @override
  State<PdfBookScreen> createState() => _PdfBookScreenState();
}

/// המקום המינימלי לקורא כדי שחלונית הניווט תידחק ליד התוכן. מתחת לזה היא
/// נפתחת כ-overlay.
final double _kNavMinMainContentWidth =
    SidePaneSpecs.pdfReaderNav.minMainContentWidth;

class _PdfBookScreenState extends State<PdfBookScreen>
    with
        AutomaticKeepAliveClientMixin,
        TickerProviderStateMixin,
        WidgetsBindingObserver {
  AppLifecycleState? _appLifecycleState;
  final _snapshotBudgetEntries = <ui.Image, PdfImageCacheEntry>{};

  /// האם חיצי הניווט נכנסו לסרגל בפריסה האחרונה. כשלא, הם בראש "עוד".
  final _navPlacement = ReaderNavPlacement();
  final _thumbnailCache = createPdfThumbnailCache();
  static const int _defaultPdfLineRange = 50;

  /// צל העמוד — מוגדר במפורש (ולא נשען על ברירת המחדל של pdfrx) כי הצילום
  /// המורכב מראש חייב לצייר בדיוק את אותו צל, אחרת הוא צץ בסיום האנימציה.
  // ui-lint: allow UIL-030 — צל הנייר של עמוד PDF הוא תוכן (JX-05, q10 Q11)
  static const BoxShadow _pageDropShadow = BoxShadow(
    color: Colors.black54,
    blurRadius: 4,
    spreadRadius: 2,
    offset: Offset(2, 2),
  );
  static const double _verticalScrollbarGutter = AppTokens.scrollbarGutter;
  static const double _horizontalScrollbarGutter = 10.0;
  static const double _scrollbarGutterGap = 4.0;
  static const int _kCommentaryTabIndex = 0;
  static const int _kLinksTabIndex = 1;
  static const int _kPersonalNotesTabIndex = 2;
  static const double _kRightPaneNarrowWidth = 250;

  @override
  bool get wantKeepAlive => true;

  late final PdfViewerController pdfController;
  late final PdfBookBloc _bloc;
  late final PdfPageHighlights _highlights;

  /// בהירות הערכה מה-build האחרון; ציור העמודים אינו קורא ל-Theme.
  Brightness _brightness = Brightness.light;
  String? _resolvedPdfPath;
  // שומרים הפניה קבועה לאותו ניסיון פתיחה, כי pdfrx משווה זהות אחרי await.
  late PdfDocumentRef _pdfDocumentRef;
  final _pdfFontReloadViewport = PdfFontReloadViewport();
  PdfDocumentListenable? _failedPdfDocument;
  PdfTextSearchSession? textSearcher;
  TabController? _leftPaneTabController;

  /// פעולות החיפוש של לשוניות החלונית — מוזנות לסרגל שבסרגל העליון.
  final NavPanelSearchHost _searchHost = NavPanelSearchHost();
  int _currentLeftPaneTabIndex = 0;

  /// לשונית "סימניות בספר זה" קיימת רק כשיש לספר הזה סימניות (#4453).
  bool _hasBookmarks = false;
  StreamSubscription<BookmarkState>? _bookmarksSub;
  WorkspaceScope _bookmarkScope = WorkspaceScope.all;

  /// לשונית החיפוש נבחרה בפתיחת הספר (מתוצאת חיפוש) ולא בהקשה של המשתמש.
  bool _searchTabAutoSelected = false;
  bool _didResolveDependencies = false;
  final FocusNode _searchFieldFocusNode = FocusNode();
  final FocusNode _navigationFieldFocusNode = FocusNode();
  final FocusNode _pdfViewFocusNode = FocusNode();
  late final FocusRepository _focusRepository;
  late final _pdfTextSelectionActions = PdfTextSelectionActions(
    widget.tab.pdfViewerController,
    isActive: () => mounted && _isPdfVisible,
  );
  final GlobalKey _pdfViewportBoundaryKey = GlobalKey();
  final _searchViewKey = GlobalKey<PdfBookSearchViewState>();
  final GlobalKey<AppContextMenuRegionState> _pdfContextMenuKey = GlobalKey();
  final PersonalNotesRepository _personalNotesRepository =
      PersonalNotesRepository();
  StreamSubscription<String>? _personalNotesSubscription;
  List<PersonalNote> _pdfPointNotes = const [];
  late final _pdfNoteDocumentIds = pdfPersonalNoteDocumentIds(widget.tab.book);
  int _pdfNotesLoadGeneration = 0;
  int _pdfNoteNavigationGeneration = 0;
  int _pdfDocumentSession = 0;
  bool _personalNoteViewerReady = false;
  bool _isChoosingPersonalNotePoint = false;
  PersonalNote? _noteToReanchor;
  PdfNoteAnchor? _focusedPersonalNoteAnchor;
  final _pdfNotePageLookup = PdfNotePageLookup();
  List<int> _lastVisiblePdfNotePages = const [];
  bool _visiblePdfNotesRefreshScheduled = false;
  late final StreamSubscription<SettingsState> _settingsSub;
  StreamSubscription<LibraryState>? _libraryReloadSub;
  late final AnimationController _pageTurnController;

  // גלילה רציפה בחיצים: צעד ללחיצה, ומהירות קבועה בהחזקה.
  static const double _arrowScrollStep = 100.0;
  static const double _arrowScrollSpeed = 500.0;
  static const int _arrowScrollHoldDelayMicros = 100000;
  static const int _arrowScrollMaxTickMicros = 50000;
  Timer? _scrollTimer;
  LogicalKeyboardKey? _continuousScrollKey;
  final _horizontalPageTurnKeys = <LogicalKeyboardKey>{};
  int? _scrollAnchorPage;
  int? _lockedSpreadStartPage;
  ui.Image? _pageTurnSnapshot;
  ui.Image? _pageTurnTargetSnapshot;
  _BookPageTurnTransition? _pageTurnTransition;
  bool _isPageTurnInProgress = false;

  // דפדוף אינטראקטיבי בגרירה מקצה הדף. בזמן גרירה ערך ה-controller הוא
  // ה-progress עצמו (ליניארי, צמוד לאצבע) — בלי עקומת ההאטה של קליק.
  bool _isInteractivePageTurn = false;
  _BookPageTurnDirection? _hoveredTurnEdge;
  final ValueNotifier<int> _pageTurnUi = ValueNotifier<int>(0);

  /// עדכון כותרת/מטא-דאטה שנדחה כי הגיע בזמן אנימציית דפדוף.
  bool _pageTurnDeferredMetadataUpdate = false;
  int _interactiveTurnToken = 0;
  double _interactiveDragDx = 0;
  double _interactivePageWidth = 1;
  _BookPageTurnDirection? _interactiveDirection;
  int? _interactiveTargetPage;
  bool _pdfViewerSuspended = false;
  bool _bookHasCommentaryLinks = false;

  /// בלי ספר טקסט מלווה (למשל PDF אישי) אין לספר מפרשים בכלל (issue #7150).
  bool _hasCompanionTextBook = true;

  final PdfPaneToggleAnchor _paneToggleAnchor = PdfPaneToggleAnchor();
  final _openingNavPaneSizeDelegate = PdfOpeningNavPaneSizeDelegateProvider();
  bool _leftPaneUsesPushLayout = false;
  final _navPeek = NavPanelPeekController();
  final _scrollPhysicsProvider = StoppablePdfScrollPhysicsProvider();
  bool _rightPaneUsesPushLayout = false;
  // הרוחב החי מצויר בחלונית עצמה; ה-bloc מתעדכן רק בסוף הגרירה.
  double? _draggedLeftPaneWidth;
  double? _draggedRightPaneWidth;

  /// מה לחיצה על כפתור ההתאמה תעשה: true = עמוד שלם, false = לרוחב. רק
  /// הכפתור מאזין, ורק כשהערך מתחלף.
  final ValueNotifier<bool> _nextFitIsPage = ValueNotifier(false);

  /// טווח המטמון האנכי לפי גובה העמוד בזום הנוכחי; רק הצפיין מאזין.
  final ValueNotifier<double> _verticalCacheExtent = ValueNotifier(1);

  /// מצב יד — גרירת עכבר גוללת את הדף במקום לסמן טקסט (issue #916).
  bool _isHandMode =
      Settings.getValue<bool>(SettingsRepository.keyPdfHandMode) ?? false;

  final ValueNotifier<int?> _handDragPointer = ValueNotifier(null);

  void _toggleHandMode() {
    _handDragPointer.value = null;
    setState(() => _isHandMode = !_isHandMode);
    Settings.setValue<bool>(SettingsRepository.keyPdfHandMode, _isHandMode);
  }

  void _releaseHandCursor(PointerEvent event) {
    if (mounted && _handDragPointer.value == event.pointer) {
      _handDragPointer.value = null;
    }
  }

  // FIFO queue of page-turns that came in while another was already running.
  // Each click gets its own animation; rapid clicks accumulate and play in
  // order, instead of being collapsed into a single animation toward the
  // latest target.
  final List<_PendingBookPageTurn> _pendingPageTurns = [];

  PdfBookRenderObservation _renderObservation() {
    final controller = widget.tab.pdfViewerController;
    final ready = mounted && controller.isReady;
    final layoutReady = ready && pdfReadyLayoutOrNull(controller) != null;
    final bookView = mounted && _isBookViewModeActive();
    return PdfBookRenderObservation(
      visible: mounted && _isPdfVisible,
      bookView: bookView,
      layoutReady: layoutReady,
      viewerState: ready
          ? controller.visibleRenderState.value.name
          : 'detached',
      visiblePages: List.unmodifiable(
        layoutReady && bookView
            ? _currentSpreadPages(
                controller,
                controller.viewSize,
              ).map((page) => page.pageNumber)
            : const <int>[],
      ),
      hasTransitionOverlay:
          _pageTurnSnapshot != null && _pageTurnTransition != null,
      pageTurnActive: _isPageTurnInProgress || _isInteractivePageTurn,
      animationRunning: _pageTurnController.isAnimating,
      queuedTurns: _pendingPageTurns.length,
    );
  }

  // Tracks left/right arrow keys that have fired KeyRepeatEvent so we can
  // distinguish a held key (drain queue on release) from a short tap (let
  // its queued turn play out).
  final Set<LogicalKeyboardKey> _heldArrowKeys = {};

  // הגלגלת מסיימת מחווה בהפסקת האירועים; pan מקבל סיום מפורש,
  // ולכן כל מסלול צריך נעילת ציר נפרדת.
  final TrackpadAxisLock _trackpadAxisLock = TrackpadAxisLock();
  final TrackpadAxisLock _trackpadPanAxisLock = TrackpadAxisLock();

  /// המחווה הנוכחית כללה זום (Ctrl): דגימות המהירות שלה אינן גלילה.
  bool _trackpadPanZoomed = false;
  bool _trackpadPanShiftedToHorizontal = false;
  late final _trackpadFling = TrackpadFling(
    onDelta: _scrollPhysicsProvider.pan,
    onInterrupt: _scrollPhysicsProvider.stop,
  );

  // תמונות עמודים לפי תחילת כפולה; צילום החלון מורכב מהן בעת דפדוף.
  final Map<int, _PdfSpreadCacheEntry> _spreadCache = {};

  final _spreadRenders =
      <int, ({Future<void> future, PdfPageRenderPriority priority})>{};
  final Map<int, PdfPageRenderCancellationToken> _spreadCancellationTokens = {};
  int? _lastPrerenderTriggeredSpread;

  // תור סדרתי מגביל את שיא הזיכרון גם כשדפדוף מהיר מוסיף הרבה בקשות.
  Future<void> _spreadPrerenderQueue = Future.value();
  final Set<(int, int)> _queuedSpreadPrerenders = {};

  /// כפולות רחוקות מהנוכחית מעבר לטווח הזה לא מרונדרות ומפונות מהמטמון.
  /// בעמודים: ±כפולה אחת — בדיוק מה ש-[_schedulePrerenderForAdjacentSpreads] מרנדר.
  static const int _kSpreadKeepRange = 2;

  /// כיוון הדפדוף האחרון — קובע איזו כפולה שכנה תרונדר ראשונה.
  _BookPageTurnDirection _lastTurnDirection = _BookPageTurnDirection.next;
  int _spreadCacheGeneration = 0;

  // Tracks the most recent page-turn target we *initiated* (animation started
  // or queued). next/prev navigation reads this instead of
  // `controller.pageNumber` while a goToPage is in flight, so rapid clicks
  // advance from the last-known intent rather than the stale viewer state.
  // Cleared in `_onPdfViewerControllerUpdate` once the controller's spread
  // catches up.
  int? _lastInitiatedTargetPage;
  // Target of the page-turn currently being animated (NOT including queued
  // ones). Set when an animation starts, cleared after its goToPage settles.
  // When we drop the held-key queue, `_lastInitiatedTargetPage` snaps back
  // to this so the next click advances from where this animation will land.
  int? _inFlightAnimationTarget;

  // Local UI state that syncs with Bloc
  int _rightPaneInitialTabIndex = 0;
  int _currentRightPaneTabIndex = 0;

  final ValueNotifier<int> _openFilterRequest = ValueNotifier<int>(0);

  // קבוצות מפרשים לסדר בתפריט
  List<CommentatorGroup> _commentatorGroups = [];
  Set<String> _commentatorGroupTitles = const {};
  Map<String, BookSource> _commentatorGroupSources = const {};
  int _commentatorGroupsLoadGeneration = 0;

  final ValueNotifier<int> _openPdfFilterNotifier = ValueNotifier<int>(0);

  /// המקור היחיד שמדווח על החלפת עמוד. מאזיני ה-controller מקבלים רק שינוי
  /// מטריצה, ו-pageNumber מתעדכן רק ב-build שאחריו — ולכן הם קוראים ערך ישן.
  final ValueNotifier<int?> _pageNumberNotifier = ValueNotifier<int?>(null);
  final ValueNotifier<int> _pageEditRequests = ValueNotifier<int>(0);

  // Named listeners for proper cleanup
  late final VoidCallback _leftPaneTabControllerListener;
  late final VoidCallback _showLeftPaneListener;

  // מהדורות מקבילות ללחצן המובנה (מהדורת טקסט + היברובוקס מקומיות).
  List<ParallelEdition> _parallelEditions = const [];
  bool _resolvedParallelEditions = false;
  late final VoidCallback _toggleNavPaneListener;
  late final VoidCallback _toggleCommentatorsPaneListener;
  late final VoidCallback _toggleTextViewListener;

  void _onSearchQueryChanged() {
    final query = widget.tab.searchController.text;
    if (query != widget.tab.searchText) _searchIndexRestorer.discard();
    if (query.isEmpty || _searchViewKey.currentState != null) {
      return;
    }
    _leftPaneTabController!.index = _searchTabIndex;
    setState(() {});
  }

  void _ensureSearchTabIsActive() {
    _setLeftPaneVisibility(true);
    if (_leftPaneTabController != null &&
        _leftPaneTabController!.index != _searchTabIndex) {
      _leftPaneTabController!.animateTo(_searchTabIndex);
    }
    _searchFieldFocusNode.requestFocus();
  }

  void _setLeftPaneVisibility(bool show) {
    final current = _bloc.state;
    if (current is PdfBookLoaded && current.showLeftPane == show) {
      return;
    }
    _openingNavPaneSizeDelegate.cancel();
    _prepareViewportTopAnchor(changesReaderWidth: _leftPaneUsesPushLayout);
    _bloc.add(pdf_events.ToggleLeftPane(show));
  }

  void _setRightPaneVisibility(bool show) {
    if (!show) {
      _didAutoOpenCommentary = true;
      _availableCommentatorsForAutoOpen = null;
    }
    final current = _bloc.state;
    if (current is PdfBookLoaded && current.showRightPane == show) {
      return;
    }
    _openingNavPaneSizeDelegate.cancel();
    _prepareViewportTopAnchor(changesReaderWidth: _rightPaneUsesPushLayout);
    _bloc.add(pdf_events.ToggleRightPane(show: show));
  }

  /// שומר את קו הראש של התצוגה לפני שינוי רוחב הקורא. מדיניות השינוי-גודל
  /// של pdfrx מעגנת את המרכז, ובזום שגדל התוצאה שנוּוט אליה נדחקת מהמסך.
  void _prepareViewportTopAnchor({required bool changesReaderWidth}) {
    if (!changesReaderWidth) {
      _paneToggleAnchor.prepare(changesReaderWidth: false);
      return;
    }
    final controller = widget.tab.pdfViewerController;
    if (!controller.isReady || controller.layout.pageLayouts.isEmpty) {
      _paneToggleAnchor.prepare(changesReaderWidth: false);
      return;
    }
    _paneToggleAnchor.prepare(
      changesReaderWidth: true,
      docTop: controller.visibleRect.top,
      viewSize: controller.viewSize,
    );
  }

  /// מחזיר את קו הראש שנשמר ב-[_prepareViewportTopAnchor], בזום שכבר נקבע
  /// על ידי מדיניות שינוי-הגודל (issue #1023).
  void _restoreViewportTopAnchor(
    PdfViewerController controller,
    Size? oldViewSize,
  ) {
    final anchorDocTop = _paneToggleAnchor.consume(
      oldViewSize: oldViewSize,
      newViewSize: controller.viewSize,
      isBookView: _isBookViewModeActive(),
    );
    if (anchorDocTop == null) return;
    // pdfrx מזהיר לא לשנות את המטריצה בתוך ה-callback — הוא נקרא תוך כדי build.
    Future.microtask(() {
      if (!mounted || !controller.isReady) return;
      controller.goTo(
        controller.calcMatrixFor(
          pdfTopAnchoredCenter(
            anchorDocTop: anchorDocTop,
            currentCenter: controller.centerPosition,
            viewSize: controller.viewSize,
            zoom: controller.currentZoom,
          ),
        ),
        duration: Duration.zero,
      );
    });
  }

  /// מזרים pan דרך נעילת הציר והפיזיקה של הגלגלת, עם תנועה 1:1 וזום ב-Ctrl.
  void _handleTrackpadPanDelta(Offset panDelta, Offset globalPosition) {
    final Offset scrollDelta;
    if (HardwareKeyboard.instance.isControlPressed) {
      _trackpadPanAxisLock.reset();
      _trackpadPanZoomed = true;
      scrollDelta = -panDelta;
    } else {
      scrollDelta = _trackpadPanAxisLock.applyDelta(-panDelta);
      if (scrollDelta == Offset.zero) {
        return;
      }
      // pdfrx מנתב גלילה אנכית טהורה לאופקית כש-Shift לחוץ.
      _trackpadPanShiftedToHorizontal =
          scrollDelta.dx == 0 && HardwareKeyboard.instance.isShiftPressed;
    }
    widget.tab.pdfViewerController.handlePointerSignalEvent(
      PointerScrollEvent(
        kind: PointerDeviceKind.trackpad,
        position: globalPosition,
        scrollDelta: scrollDelta,
      ),
    );
  }

  /// הרמת האצבעות: החלקה בהמשך התנועה, על הציר הנעול אם יש (#3491).
  void _handleTrackpadPanEnd(Offset velocity) {
    final axis = _trackpadPanAxisLock.lockedAxis;
    _trackpadPanAxisLock.reset();
    final zoomed = _trackpadPanZoomed;
    final shiftedToHorizontal = _trackpadPanShiftedToHorizontal;
    _trackpadPanZoomed = false;
    _trackpadPanShiftedToHorizontal = false;
    if (zoomed ||
        HardwareKeyboard.instance.isControlPressed ||
        velocity == Offset.zero ||
        !_isPdfVisible) {
      return;
    }
    _trackpadFling.start(this, switch ((shiftedToHorizontal, axis)) {
      (true, _) => Offset(velocity.dy, 0),
      (false, Axis.vertical) => Offset(0, velocity.dy),
      (false, Axis.horizontal) => Offset(velocity.dx, 0),
      (false, null) => velocity,
    });
  }

  late final PdfSearchIndexRestorer _searchIndexRestorer;

  void _onTextSearcherUpdated() {
    final searcher = textSearcher;
    widget.tab.searchText = widget.tab.searchController.text;
    widget.tab.pdfSearchPageHighlight = searcher is CenteredTextSearchSession
        ? searcher.pageHighlightAnchor
        : null;
    if (searcher != null) {
      final restoreIndex = _searchIndexRestorer.onSearcherUpdate(
        session: searcher.searchSession,
        isSearching: searcher.isSearching,
        isSearchComplete: searcher.isSearchComplete,
        matchCount: searcher.matches.length,
        hasCurrentMatch:
            searcher.currentIndex != null ||
            (searcher is CenteredTextSearchSession &&
                searcher.hasPendingSearchNavigation),
      );
      if (restoreIndex != null) {
        unawaited(searcher.goToMatchOfIndex(restoreIndex));
      }
    }
    // בלי setState: ה-searcher מודיע אחרי כל עמוד, ורשימת התוצאות מאזינה לו בעצמה.
    // שחזור ממתין מחזיק את האינדקס השמור; null כאן היה מוחק אותו מה-session.
    if (!_searchIndexRestorer.isPending) {
      widget.tab.pdfSearchCurrentMatchIndex = searcher?.isSearchComplete == true
          ? searcher?.currentIndex
          : null;
    }
  }

  @override
  void initState() {
    super.initState();
    MarkerReaderLayer.ensureRegistered();
    WidgetsBinding.instance.addObserver(this);
    _appLifecycleState = WidgetsBinding.instance.lifecycleState;
    // ה-listener ב-build יורה רק על שינוי; המצב ההתחלתי נקבע כאן, אחרת חלונית
    // שנפתחה כלא-פעילה הייתה מורשית לתפוס פוקוס עד השינוי הראשון.
    _pdfViewFocusNode.canRequestFocus = _isActivePane(
      context.read<TabsBloc>().state,
    );
    // מעבר לכרטיסייה ממקד את הצופה, כדי שהקיצורים יעבדו בלי קליק נוסף.
    _focusRepository = FocusRepository.of(context);
    _focusRepository.registerTabContentFocusRequester(widget.tab, () {
      if (mounted) _pdfViewFocusNode.requestFocus();
    });
    _pageTurnController = AnimationController(
      vsync: this,
      duration: AppMotion.controller(AppMotion.pageTurn),
    );
    if (widget.tab.pageNumber < 1) {
      widget.tab.pageNumber = 1;
    }
    _initialPageNumber = widget.tab.pageNumber;
    // pageNumber כבר כולל את היעד הממתין.
    widget.tab.takePendingPageJump();
    pdfController = PdfViewerController();
    widget.tab.pdfViewerController = pdfController;
    _highlights = PdfPageHighlights(
      book: widget.tab.book,
      viewer: pdfController,
      brightness: () => _brightness,
    );
    PluginHighlightRevealService.instance.addListener(_revealHighlight);
    _searchIndexRestorer = PdfSearchIndexRestorer(
      widget.tab.pdfSearchCurrentMatchIndex,
    );

    final settingsBloc = context.read<SettingsBloc>();
    final initialGlobalLayoutMode = settingsBloc.state.pdfBookViewByDefault
        ? PdfLayoutMode.bookView
        : PdfLayoutMode.regularView;
    final savedMode = widget.tab.savedLayoutMode;
    // גם ללא הגדרות פר-ספר, מצב שמור בטאב שמסכים עם ברירת המחדל ברמת
    // ספר/רגיל נשמר — כך כיוון הזוגות שורד שחזור טאבים.
    final initialLayoutMode = settingsBloc.state.enablePerBookSettings
        ? (savedMode ?? initialGlobalLayoutMode)
        : (savedMode != null &&
                  savedMode.isBookView == initialGlobalLayoutMode.isBookView
              ? savedMode
              : initialGlobalLayoutMode);

    if (!settingsBloc.state.enablePerBookSettings) {
      widget.tab.savedLayoutMode = initialLayoutMode;
    }

    _bloc = PdfBookBloc(
      tab: widget.tab,
      initialState: PdfBookInitial(
        book: widget.tab.book,
        initialPageNumber: widget.tab.pageNumber,
        searchText: widget.tab.searchText,
        searchOptions: widget.tab.searchOptions,
        alternativeWords: widget.tab.alternativeWords,
        spacingValues: widget.tab.spacingValues,
        searchMode: widget.tab.searchMode,
        searchDistance: widget.tab.searchDistance,
        matchPolicy: widget.tab.matchPolicy,
        layoutMode: initialLayoutMode,
      ),
      zoomAnimator: _scrollPhysicsProvider,
    );

    _loadInitialLayoutMode();

    // רענון ספרייה עשוי להוסיף מהדורות מקבילות — מאתרים מחדש כדי שהכפתור
    // יופיע בלי לפתוח את הטאב מחדש. עץ בלי LibraryBloc (בדיקות) מוותר.
    try {
      final libraryBloc = context.read<LibraryBloc>();
      var previousLibraryState = libraryBloc.state;
      _libraryReloadSub = libraryBloc.stream.listen((libState) {
        final completed = LibraryState.reloadCompleted(
          previousLibraryState,
          libState,
        );
        previousLibraryState = libState;
        if (!completed || !mounted) return;
        _resolvedParallelEditions = false;
        unawaited(_resolveParallelEditions());
      });
    } on ProviderNotFoundException {
      // בדיקות widget בונות את המסך בלי LibraryBloc.
    }

    // הגדרת ערכים התחלתיים מ-Settings
    var previousSortOrder = settingsBloc.state.bookSortOrder;
    _settingsSub = settingsBloc.stream.listen((state) {
      if (previousSortOrder != state.bookSortOrder) {
        previousSortOrder = state.bookSortOrder;
        unawaited(_refreshCommentatorGroups());
      }
      _bloc.add(pdf_events.UpdateSidebarWidth(state.sidebarWidth));
      _bloc.add(pdf_events.UpdateRightPaneWidth(state.commentaryPaneWidth));

      if (!state.enablePerBookSettings) {
        final currentLayoutMode = switch (_bloc.state) {
          PdfBookInitial initial => initial.layoutMode,
          PdfBookLoaded loaded => loaded.layoutMode,
          _ => null,
        };

        // ההשוואה ברמת ספר/רגיל בלבד — ברירת המחדל הגלובלית היא בוליאנית,
        // והשוואה מדויקת הייתה דורסת את כיוון הזוגות (bookViewNoCover) שנבחר.
        if (currentLayoutMode != null &&
            currentLayoutMode.isBookView != state.pdfBookViewByDefault) {
          _lockedSpreadStartPage = null;
          _bloc.add(
            pdf_events.SetLayoutMode(
              state.pdfBookViewByDefault
                  ? PdfLayoutMode.bookView
                  : PdfLayoutMode.regularView,
            ),
          );
        }
      }
    });

    pdfController.addListener(_onPdfViewerControllerUpdate);
    _watchBookBookmarks();
    if (widget.tab.searchText.isNotEmpty) {
      _currentLeftPaneTabIndex = _searchTabIndex;
      _searchTabAutoSelected = true;
    } else {
      _currentLeftPaneTabIndex = _navTabIndex;
    }

    _leftPaneTabController = TabController(
      length: _leftPaneTabCount,
      vsync: this,
      initialIndex: _currentLeftPaneTabIndex,
      animationDuration: AppMotion.tabSwitch,
    );
    // ה-listener נורה רק על שינוי, ובלי סימון מיידי סרגל החיפוש מושבת
    // (issue #1063). לשונית אוטומטית נסמכת ב-didChangeDependencies, שם ידוע הרוחב.
    if (!_searchTabAutoSelected) {
      _searchHost.activeTab = _leftPaneTabController!.index;
    }

    // טעינת headings וlinks
    _loadPdfHeadingsAndLinks();

    // טעינת המפרשים הפעילים משותפת למוכנות הצופה ולטעינת הקישורים.
    unawaited(_initialCommentators);

    // הגדרת Bloc לטיפול בקיום הקובץ ושאר מצבים
    _bloc.add(const pdf_events.LoadPdfDocument());

    // הגדרת listeners עם שמות לצורך הסרה נכונה ב-dispose
    _leftPaneTabControllerListener = () {
      // בחירה של המשתמש — מכאן והלאה השדה רשאי למקד את עצמו.
      _searchTabAutoSelected = false;
      _searchHost.activeTab = _leftPaneTabController!.index;
      if (_currentLeftPaneTabIndex != _leftPaneTabController!.index) {
        setState(() {
          _currentLeftPaneTabIndex = _leftPaneTabController!.index;
        });
        if (widget.tab.showLeftPane.value) {
          _focusActiveLeftPaneSearchField();
        } else {
          // אם חלונית הצד סגורה, החזר focus ל-PDF
          _pdfViewFocusNode.requestFocus();
        }
      }
    };
    _leftPaneTabController!.addListener(_leftPaneTabControllerListener);
    widget.tab.searchController.addListener(_onSearchQueryChanged);

    _showLeftPaneListener = () {
      // החלונית חייבת להיבנות פתוחה לפני ש-ExcludeFocus יאפשר למקד שדה.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (widget.tab.showLeftPane.value) {
          _focusActiveLeftPaneSearchField();
        } else {
          _pdfViewFocusNode.requestFocus();
        }
      });
    };
    widget.tab.showLeftPane.addListener(_showLeftPaneListener);

    // קיצור Ctrl+Shift+L: טוגל לחלונית הניווט השמאלית.
    _toggleNavPaneListener = () {
      final current = _bloc.state;
      if (current is PdfBookLoaded) {
        _setLeftPaneVisibility(!current.showLeftPane);
      }
    };
    widget.tab.toggleNavPaneNotifier.addListener(_toggleNavPaneListener);

    // קיצור Ctrl+Shift+C: פותח וסוגר את הפאנל הימני כולו. הפתיחה מציגה את
    // הלשונית שהייתה פתוחה בו בפעם הקודמת.
    _toggleCommentatorsPaneListener = () {
      final current = _bloc.state;
      if (current is! PdfBookLoaded) return;
      if (current.showRightPane) {
        _setRightPaneVisibility(false);
        return;
      }
      if (_currentRightPaneTabIndex == _kCommentaryTabIndex) {
        // בדומה ל-_openCommentaryPane: רישום interaction של TourCubit לפני
        // הפתיחה, כדי שטור/אונבורדינג ידע שהמשתמש השתמש במפרשים.
        _recordCommentaryOpenedIfNeeded();
      }
      setState(() => _rightPaneInitialTabIndex = _currentRightPaneTabIndex);
      _setRightPaneVisibility(true);
    };
    widget.tab.toggleCommentatorsPaneNotifier.addListener(
      _toggleCommentatorsPaneListener,
    );

    // קיצור Ctrl+Shift+P: מעבר למהדורת הטקסט — אותה פעולה כמו כפתור הטקסט.
    _toggleTextViewListener = () => _handleTextButtonPress(context);
    widget.tab.toggleTextViewNotifier.addListener(_toggleTextViewListener);
    widget.tab.personalNoteNavigationRequests.addListener(
      _onPersonalNoteNavigationRequested,
    );
    _personalNotesSubscription = PersonalNotesChanges.stream.listen((bookId) {
      if (bookId == personalNotesBookKey(widget.tab.book)) {
        unawaited(_loadPdfPointNotes());
      }
    });
  }

  /// ממקד שדה ראשוני רק בחלונית פתוחה ובמסך רחב.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bookmarkScope = WorkspaceScope.of(context, listen: true);
    final bookmarks = context.read<BookmarkBloc?>();
    if (bookmarks != null) _updateBookBookmarks(bookmarks.state);
    final isFirstResolution = !_didResolveDependencies;
    _didResolveDependencies = true;
    if (!NavPanelSearch.shouldMarkActiveTab(
      context,
      autoSelected: _searchTabAutoSelected,
    )) {
      return;
    }
    _searchHost.activeTab = _leftPaneTabController!.index;
    if (isFirstResolution && NavPanelSearch.isWide(context)) {
      _focusActiveLeftPaneSearchField();
    }
  }

  void _focusActiveLeftPaneSearchField() {
    if (!widget.tab.showLeftPane.value ||
        !TickerMode.valuesOf(context).enabled ||
        !_isActivePane(context.read<TabsBloc>().state) ||
        isContentCovered(context)) {
      return;
    }
    final index = _leftPaneTabController!.index;
    if (index == _searchTabIndex) {
      _searchFieldFocusNode.requestFocus();
    } else if (!NavPanelSearch.isWide(context)) {
      return;
    } else if (index == _navTabIndex) {
      _navigationFieldFocusNode.requestFocus();
    } else if (_hasBookmarks && index == 0) {
      _searchHost.openCollapsibleSearch(index);
    }
  }

  // הסימניות באינדקס 0 (ימין ב-RTL) כשהן קיימות, ושאר הלשוניות זזות באחד.
  int get _navTabIndex => _hasBookmarks ? 1 : 0;
  int get _searchTabIndex => _navTabIndex + 1;
  int get _pagesTabIndex => _navTabIndex + 2;
  int get _leftPaneTabCount => _pagesTabIndex + 1;

  void _watchBookBookmarks() {
    final bloc = context.read<BookmarkBloc?>();
    if (bloc == null) return;
    _bookmarkScope = WorkspaceScope.of(context);
    _hasBookmarks = _hasVisibleBookmarks(bloc.state);
    _bookmarksSub = bloc.stream.listen(_updateBookBookmarks);
  }

  bool _hasVisibleBookmarks(BookmarkState state) {
    final identity = bookIdentity(widget.tab.book);
    return state.bookmarks.any(
      (bookmark) =>
          _bookmarkScope.isVisible(bookmark.workspaceId) &&
          bookIdentity(bookmark.book) == identity,
    );
  }

  void _updateBookBookmarks(BookmarkState state) {
    if (!mounted) return;
    final has = _hasVisibleBookmarks(state);
    if (has == _hasBookmarks) return;
    final previous = _leftPaneTabController!;
    final wasShowing = _hasBookmarks && previous.index == 0;
    setState(() {
      _hasBookmarks = has;
      final index = wasShowing ? _navTabIndex : previous.index + (has ? 1 : -1);
      previous.removeListener(_leftPaneTabControllerListener);
      _leftPaneTabController = TabController(
        length: _leftPaneTabCount,
        vsync: this,
        initialIndex: index.clamp(0, _leftPaneTabCount - 1),
        animationDuration: AppMotion.tabSwitch,
      )..addListener(_leftPaneTabControllerListener);
      _currentLeftPaneTabIndex = _leftPaneTabController!.index;
      previous.dispose();
    });
    if (NavPanelSearch.shouldMarkActiveTab(
      context,
      autoSelected: _searchTabAutoSelected,
    )) {
      _searchHost.activeTab = _currentLeftPaneTabIndex;
    }
    if (wasShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusActiveLeftPaneSearchField();
      });
    }
  }

  Future<void> _loadInitialLayoutMode() async {
    final enablePerBookSettings =
        Settings.getValue<bool>(SettingsRepository.keyEnablePerBookSettings) ??
        false;
    final pdfBookViewByDefault =
        Settings.getValue<bool>(SettingsRepository.keyPdfBookViewByDefault) ??
        false;

    PdfLayoutMode layoutMode = pdfBookViewByDefault
        ? PdfLayoutMode.bookView
        : PdfLayoutMode.regularView;
    final saved = widget.tab.savedLayoutMode;
    if (saved != null && saved.isBookView == layoutMode.isBookView) {
      layoutMode = saved;
    }

    if (enablePerBookSettings && saved == null) {
      final settings = await _loadPerBookSettings();
      if (settings?.layoutMode != null) {
        layoutMode = settings!.layoutMode!;
      }
    }

    if (mounted) {
      widget.tab.savedLayoutMode = layoutMode;
      // אחרי Loaded המצב נקבע ב-LoadPerBookSettings יחד עם הזום השמור.
      if (_bloc.state is! PdfBookLoaded) {
        _bloc.add(pdf_events.SetLayoutMode(layoutMode));
      }
    }
  }

  ({int startLine, int endLine})? _getCurrentPdfLinesRange() {
    final currentLine = widget.tab.currentTextLineNumber;
    if (currentLine == null) {
      return null;
    }

    final int startLine = currentLine;
    final int endLine =
        widget.tab.currentTextLineNumberEnd ?? startLine + _defaultPdfLineRange;

    return (startLine: startLine, endLine: endLine);
  }

  /// מחזיר את טווח עמודי הספירייד עבור עמוד נתון.
  /// בתצוגה רגילה — עמוד יחיד. בתצוגת ספר — שני עמודים (למעט עמוד 1 הבודד,
  /// או עמוד אחרון במסמך עם מספר עמודים זוגי).
  ({int startPage, int endPageExclusive}) _spreadPageRangeFor(int pageNumber) {
    final controller = widget.tab.pdfViewerController;
    final int? totalPages = controller.isReady ? controller.pageCount : null;
    return pdfSpreadPageRange(
      pageNumber,
      bookView: _isBookViewModeActive(),
      coverPage: _hasCoverPage(),
      totalPages: totalPages,
    );
  }

  Future<({int start, int? end, bool mapped})> _resolveTextLineNumberForPage(
    int pageNumber, {
    String? resolvedTitle,
  }) async {
    final outline = widget.tab.outline.value ?? const <PdfOutlineNode>[];
    final range = _spreadPageRangeFor(pageNumber);
    if (outline.isNotEmpty) {
      final textRange = await pdfTextLineRangeForPageRange(
        startPage: range.startPage,
        endPageExclusive: range.endPageExclusive,
        resolveTextIndex: (pdfPage) =>
            pdfToTextPage(widget.tab.book, outline, pdfPage),
        isActive: () => mounted,
      );
      if (textRange != null) {
        return (start: textRange.start, end: textRange.end, mapped: true);
      }
    }

    final title =
        resolvedTitle ??
        referenceFromPageNumber(
          range.startPage,
          outline,
          widget.tab.book.title,
        );
    if (widget.tab.pdfHeadings != null && title.isNotEmpty) {
      final lineNumber = widget.tab.pdfHeadings!.getLineNumberForHeading(title);
      if (lineNumber != null) {
        return (start: lineNumber, end: null, mapped: true);
      }
    }

    return (start: range.startPage, end: null, mapped: false);
  }

  ({
    List<PdfOutlineNode>? outline,
    String bookTitle,
    PdfPageReferenceLookup lookup,
  })?
  _pageTitleLookup;

  /// מחזיר שני ערכי כותרת לעמוד נתון:
  /// - [single] משמש כמפתח לחיפוש בכותרות (תמיד עמוד יחיד)
  /// - [display] משמש להצגה למשתמש (שני עמודי הספירייד בתצוגת ספר, אם הם שונים)
  ({String single, String display}) _titlesForPage(int pageNumber) {
    final outline = widget.tab.outline.value;
    final bookTitle = widget.tab.book.title;
    var cached = _pageTitleLookup;
    if (cached == null ||
        !identical(cached.outline, outline) ||
        cached.bookTitle != bookTitle) {
      cached = (
        outline: outline,
        bookTitle: bookTitle,
        lookup: PdfPageReferenceLookup(outline, bookTitle),
      );
      _pageTitleLookup = cached;
    }

    final range = _spreadPageRangeFor(pageNumber);
    final firstTitle = cached.lookup.referenceAt(range.startPage);
    final spans = range.endPageExclusive - range.startPage > 1;
    if (!spans) {
      return (single: firstTitle, display: firstTitle);
    }
    final secondTitle = cached.lookup.referenceAt(range.startPage + 1);
    final display = pdfCombineSpreadTitles(firstTitle, secondTitle);
    final single = firstTitle.isEmpty ? secondTitle : firstTitle;
    return (single: single, display: display);
  }

  List<otz_links.Link>? _contextLinkSource;
  PdfLinkRangeIndex? _contextLinkIndex;

  ({List<String> commentators, List<otz_links.Link> links})
  _getRelevantContent() {
    final range = _getCurrentPdfLinesRange();
    if (range == null) return (commentators: const [], links: const []);

    final source = widget.tab.links;
    if (!identical(source, _contextLinkSource)) {
      _contextLinkSource = source;
      _contextLinkIndex = PdfLinkRangeIndex(source);
    }
    return pdfPageMenuContent(
      _contextLinkIndex!.overlapping(range.startLine, range.endLine),
      startLine: range.startLine,
      endLine: range.endLine,
    );
  }

  void _recordCommentaryOpenedIfNeeded() {
    if (_getRelevantContent().commentators.isNotEmpty) {
      context.read<TourCubit>().recordInteraction(
        TourInteraction(
          type: TourInteractionType.commentaryUsed,
          primaryValue: widget.tab.title,
        ),
      );
    }
  }

  void _openCommentaryPane() {
    _recordCommentaryOpenedIfNeeded();
    setState(() {
      _rightPaneInitialTabIndex = _kCommentaryTabIndex;
      _currentRightPaneTabIndex = _kCommentaryTabIndex;
    });
    _setRightPaneVisibility(true);
  }

  void _openLinksPane() {
    setState(() {
      _rightPaneInitialTabIndex = _kLinksTabIndex;
      _currentRightPaneTabIndex = _kLinksTabIndex;
    });
    _setRightPaneVisibility(true);
  }

  // פותחת את חלונית ההערות האישיות.
  // אם הייתה סגורה — נפתחת ב-narrow (רוחב מינימלי).
  // אם הייתה פתוחה — נשארת ברוחב הנוכחי ועוברת לטאב הערות.
  void _openPersonalNotesPane() {
    final current = _bloc.state;
    final isOpen = current is PdfBookLoaded && current.showRightPane;
    setState(() {
      _rightPaneInitialTabIndex = _kPersonalNotesTabIndex;
      _currentRightPaneTabIndex = _kPersonalNotesTabIndex;
    });
    if (!isOpen) {
      _bloc.add(const pdf_events.UpdateRightPaneWidth(_kRightPaneNarrowWidth));
    }
    _setRightPaneVisibility(true);
  }

  void _maybeRegisterPdfCommentaryOpportunity() {
    if (_linksLoading) {
      return;
    }

    if (!_bookHasCommentaryLinks) {
      return;
    }

    final currentState = _bloc.state;
    if (currentState is! PdfBookLoaded) {
      return;
    }

    final tourCubit = context.read<TourCubit>();
    if (tourCubit.hasRegisteredCommentaryOpportunity) {
      return;
    }

    if (_getRelevantContent().commentators.isEmpty) {
      return;
    }

    tourCubit.recordInteraction(
      TourInteraction(
        type: TourInteractionType.commentaryAvailable,
        primaryValue: widget.tab.title,
      ),
    );
  }

  void _setActiveCommentators(List<String> updated) {
    applyPdfCommentatorSelection(
      activeCommentators: widget.tab.activeCommentators,
      updated: updated.toSet(),
      onChanged: _saveActiveCommentators,
      onOpenPane: _openCommentaryPane,
    );
  }

  void _openCommentatorsFilter() {
    _openCommentaryPane();
    _openPdfFilterNotifier.value++;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _openFilterRequest.value++;
    });
  }

  List<AppContextMenuEntry> _buildPdfContextMenuEntries(
    BuildContext menuContext,
    Offset tapPosition,
  ) {
    final (commentators: relevantCommentators, links: relevantLinks) =
        _getRelevantContent();

    final isRightPaneClosed = switch (_bloc.state) {
      PdfBookLoaded(showRightPane: final isShown) => !isShown,
      _ => true,
    };
    final isCommentatorsTabActive =
        !isRightPaneClosed && _currentRightPaneTabIndex == _kCommentaryTabIndex;
    final isLinksTabActive =
        !isRightPaneClosed && _currentRightPaneTabIndex == _kLinksTabIndex;
    // The PDF shows commentaries only in the side pane, never inline.
    final shouldShowOpenPaneEntry = shouldShowOpenCommentatorsPaneEntry(
      hasSelectedCommentators: widget.tab.activeCommentators.isNotEmpty,
      showCommentaryAsExpansionTiles: false,
      isCommentatorsTabActive: isCommentatorsTabActive,
    );

    final shouldShowSelectEntry = shouldShowSelectCommentatorsEntry(
      hasOpenCommentatorsPaneWithFilterCallback: true,
      isCommentatorsTabActive: isCommentatorsTabActive,
    );

    List<AppContextMenuEntry> buildCommentatorChildren() =>
        buildCommentatorsContextMenuChildren(
          sortOrder: context.read<SettingsBloc>().state.bookSortOrder,
          getActiveCommentators: () => widget.tab.activeCommentators,
          availableCommentators: relevantCommentators,
          commentatorGroups: _commentatorGroups,
          // Every change opens the pane, as the PDF has no inline commentaries.
          onCommentatorsChanged: (updated, {required isAdding}) =>
              _setActiveCommentators(updated),
          onOpenPane: shouldShowOpenPaneEntry ? _openCommentaryPane : null,
          onSelectMultiple: shouldShowSelectEntry
              ? _openCommentatorsFilter
              : null,
          showAllLabel: 'הצג את כל המפרשים',
          keepPaneEntriesWithoutCommentators: true,
        );

    final showOpenLinksPaneEntry = shouldShowOpenLinksPaneEntry(
      hasLinks: relevantLinks.isNotEmpty,
      isLinksTabActive: isLinksTabActive,
    );

    final hasTextSelection = _hasPdfTextSelection();
    final selectedText = hasTextSelection
        ? _pdfTextSelectionActions.selectedTextSnapshot ??
              widget
                  .tab
                  .pdfViewerController
                  .textSelectionDelegate
                  .selectedTextIfLoaded
        : null;
    final selection = selectedText == null
        ? null
        : ReaderMenuSelection(selectedText);
    // שומרים את נקודת הלחיצה לפני שהתפריט או עורך ההערה משנים את התצוגה.
    final noteAnchor = _pdfNoteAnchorAtGlobalPosition(tapPosition);

    return buildPdfContextMenuEntries(
        commentatorChildrenBuilder: buildCommentatorChildren,
        hasRelevantCommentators: relevantCommentators.isNotEmpty,
        canSelectCommentators: _hasCompanionTextBook && shouldShowSelectEntry,
        linksEntry: buildPdfLinksContextMenuEntry(
          relevantLinks: relevantLinks,
          showOpenLinksPaneEntry: showOpenLinksPaneEntry,
          onOpenLinksPane: _openLinksPane,
          onOpenLink: (link) => _openLinkTarget(menuContext, link),
        ),
        hasTextSelection: hasTextSelection,
        selection: selection,
        canCopySelection: hasTextSelection && _isPdfCopyAllowed(),
        onSearchInBook: _ensureSearchTabIsActive,
        onSearchAllBooks: () => _searchAllBooksFromSelection(selection),
        onCopySelection: () => unawaited(_copyPdfTextSelection()),
        onAddBookmark: () => _handleBookmarkPress(menuContext),
        onAddNote: () => _handleAddNotePress(
          menuContext,
          anchor: noteAnchor,
          selectedText: selectedText,
        ),
      )
      ..insertMarker(
        buildPdfMarkerEntries(
          context: menuContext,
          pages: _highlights,
          tapPosition: tapPosition,
          hasSelection: hasTextSelection,
          refOf: (page) => pdfPageRef(widget.tab, page),
          isNotesPanelOpen: _isPersonalNotesPaneOpen,
          openNotes: _openPersonalNotesPane,
        ),
      )
      ..addAll(
        _pdfPluginEntries(
          menuContext,
          tapPosition,
          hasSelection: hasTextSelection,
          loadedText: selectedText,
        ),
      );
  }

  List<AppContextMenuEntry> _pdfPluginEntries(
    BuildContext menuContext,
    Offset tapPosition, {
    required bool hasSelection,
    required String? loadedText,
  }) {
    if (!hasPluginContextMenuItems) return const [];
    final pageNumber = _menuPageNumber(tapPosition, hasSelection: hasSelection);
    // נקבע עכשיו: עד הלחיצה הבחירה כבר עשויה להתאפס.
    final selection = hasSelection ? _highlights.selection : null;
    return buildPdfPluginMenuEntries(
      book: widget.tab.book,
      pageNumber: pageNumber,
      refOf: (page) => pdfPageRef(widget.tab, page),
      hasSelection: hasSelection,
      loadedText: loadedText,
      readSelectedText: () async => await _readPdfTextSelection() ?? '',
      copyAllowed: _isPdfCopyAllowed(),
      menuContext: menuContext,
      sourceRanges: selection == null
          ? null
          : () => _highlights.sourceRanges(selection),
      clicked: hasSelection
          ? null
          : withoutMarkerPieces(_highlights.clickedAt(tapPosition)),
    );
  }

  /// העמוד שעליו נפתח התפריט: עמוד תחילת הבחירה, אחרת העמוד שמתחת לסמן —
  /// בתצוגת ספר שני עמודים גלויים, והנוכחי אינו בהכרח זה שנלחץ.
  int _menuPageNumber(Offset globalPosition, {required bool hasSelection}) {
    final current = _pageNumberNotifier.value ?? widget.tab.pageNumber;
    final controller = widget.tab.pdfViewerController;
    if (!controller.isReady) return current;
    try {
      final selectionPage = hasSelection
          ? controller
                .textSelectionDelegate
                .textSelectionPointRange
                ?.start
                .text
                .pageNumber
          : null;
      if (selectionPage != null) return selectionPage;
      final local = controller.globalToLocal(globalPosition);
      if (local == null) return current;
      return controller
              .getPdfPageHitTestResult(
                local,
                useDocumentLayoutCoordinates: false,
              )
              ?.page
              .pageNumber ??
          current;
    } catch (_) {
      // חריגה כאן הייתה מפילה את תפריט ההקשר כולו, גם בלי פריט תוסף מוצג.
      return current;
    }
  }

  Future<void> _copyPdfTextSelection({bool keepSelection = false}) =>
      _showPdfTextActionResult(
        _pdfTextSelectionActions.copy(keepSelection: keepSelection),
        errorMessage: CommonMessages.textCopyError,
      );

  Future<String?> _readPdfTextSelection({
    bool requireCopyPermission = true,
  }) async {
    try {
      return await _pdfTextSelectionActions.readSelectedText(
        requireCopyPermission: requireCopyPermission,
      );
    } catch (_) {
      if (mounted && _isPdfVisible) {
        UiSnack.showError(PdfMessages.textSelectionFailed);
      }
      return null;
    }
  }

  void _onPdfTextSelectionChanged(PdfTextSelection _) =>
      _pdfTextSelectionActions.discardStaleSnapshot();

  Future<void> _selectAllPdfText() => _showPdfTextActionResult(
    _pdfTextSelectionActions.selectAll(),
    errorMessage: PdfMessages.textSelectionFailed,
  );

  Future<void> _showPdfTextActionResult(
    Future<PdfTextActionResult> action, {
    required String errorMessage,
  }) async {
    final result = await action;
    if (!mounted || !_isPdfVisible) return;
    switch (result) {
      case PdfTextActionResult.copied:
        UiSnack.show(CommonMessages.textCopied);
      case PdfTextActionResult.loading:
        UiSnack.show(PdfMessages.textSelectionLoading);
      case PdfTextActionResult.failed:
        UiSnack.showError(errorMessage);
      case PdfTextActionResult.none:
        break;
    }
  }

  /// פתיחת יעד קישור מתפריט ההקשר. יעד השייך לתלמוד בבלי נפתח כ-PDF
  /// בדף הממופה בהתאם להגדרת פורמט הפתיחה.
  Future<void> _openLinkTarget(
    BuildContext menuContext,
    otz_links.Link link,
  ) async {
    final textBook = TextBook(
      id: link.targetBookId,
      title: utils.getTitleFromPath(link.path2),
      source: link.targetSource,
      categoryId: link.targetCategoryId,
      fileType: link.targetFileType,
    );
    final textIndex = link.index2 - 1;
    final pdfTarget = await resolveTalmudBavliPdfTarget(textBook, textIndex);
    if (!menuContext.mounted) return;
    if (pdfTarget != null) {
      openBook(
        menuContext,
        pdfTarget.book,
        pdfTarget.page,
        '',
        ignoreHistory: true,
        requiresStableLayout: true,
        insertAdjacent: true,
        navigateToPositionIfReused: true,
      );
      return;
    }
    openBook(
      menuContext,
      textBook,
      textIndex,
      '',
      explicitIndex: true,
      insertAdjacent: true,
      navigateToPositionIfReused: true,
    );
  }

  /// מפעיל את החיפוש כשיש בחירת טקסט; ב-PDF סרוק הפעולה מנוטרלת.
  bool _hasPdfTextSelection() {
    final controller = widget.tab.pdfViewerController;
    if (!controller.isReady) return false;
    return controller.textSelectionDelegate.hasSelectedText;
  }

  bool _isPdfCopyAllowed() {
    final controller = widget.tab.pdfViewerController;
    return controller.isReady && controller.textSelectionDelegate.isCopyAllowed;
  }

  /// [loadedSelection] נקראת בפתיחת התפריט; null אם נדרשת טעינת עמודי ביניים.
  Future<void> _searchAllBooksFromSelection(
    ReaderMenuSelection? loadedSelection,
  ) async {
    final controller = widget.tab.pdfViewerController;
    if (!controller.isReady) return;
    final selection = loadedSelection;
    final rawText = selection == null
        ? await _readPdfTextSelection(requireCopyPermission: false)
        : null;
    if (!mounted || !_isPdfVisible || (selection == null && rawText == null)) {
      return;
    }
    openGlobalSearch(
      context,
      (selection ?? ReaderMenuSelection(rawText)).cleaned,
      insertAdjacent: true,
    );
  }

  /// צבע הרקע שמועבר ל-[PdfViewerParams.backgroundColor].
  Color _pdfViewerBgColor() => AppSurfaces.readerBackground(context);

  PdfViewerParams _buildPdfViewerParams(PdfLayoutMode layoutMode) {
    if (layoutMode.isBookView) {
      _openingNavPaneSizeDelegate.cancel();
      _lockedSpreadStartPage ??= pdfSpreadStartPage(
        widget.tab.pageNumber,
        coverPage: layoutMode.hasCoverPage,
      );
    }

    return PdfViewerParams(
      isVisible: _isPdfVisible,
      calculateInitialPageNumber: _initialViewerPage,
      imageCacheBudget: pdfSharedImageBudget,
      // מאזיני ה-controller קוראים את מספר העמוד לפני שהוא מתעדכן, ובפריים
      // האחרון של קפיצה הכותרת והניווט היו נשארים על עמוד ביניים.
      onPageChanged: (pageNumber) {
        if (!mounted ||
            !pdfController.isReady ||
            pdfController.pageNumber != pageNumber) {
          return;
        }
        final searcher = textSearcher;
        if (searcher is CenteredTextSearchSession) {
          searcher.onDisplayedPageChanged(pageNumber);
        }
        _pageNumberNotifier.value = pageNumber;
        _onPdfViewerControllerUpdate();
      },
      layoutStrategy: layoutMode.isBookView
          ? BookViewLayout(hasCover: layoutMode.hasCoverPage)
          : const SequentialPagesLayout(),
      calculateCurrentPageNumber: pdfCurrentPageCalculatorFor(layoutMode),
      normalizeMatrix: layoutMode.isBookView
          ? (matrix, viewSize, layout, controller) {
              if (_isPageTurnInProgress) {
                return matrix;
              }
              return _normalizeBookViewMatrix(
                matrix: matrix,
                viewSize: viewSize,
                layout: layout,
                controller: controller,
              );
            }
          : null,
      onViewSizeChanged: (viewSize, oldViewSize, controller) {
        // גלילת גלגלת שעדיין מאנימצת מחזיקה יעד בזום הישן — עוצרים לפני
        // שהזום החדש מקבל ממנה translation שגוי (issue #1258).
        _scrollPhysicsProvider.stop();
        _restoreViewportTopAnchor(controller, oldViewSize);
        _updateNextFit();
        _updateVerticalCacheExtent();
      },
      enableKeyboardNavigation: false,
      scrollByArrowKey: 25.0,
      // ברירת המחדל של pdfrx היא 0.2; 1.0 זז כמו גלגלת בספר טקסט.
      scrollByMouseWheel: 1.0,
      textSelectionParams: PdfTextSelectionParams(
        enabled: !_isHandMode && !_isChoosingPersonalNotePoint,
        onTextSelectionChange: _onPdfTextSelectionChanged,
      ),
      // נעילת הציר מתבצעת ב-TrackpadPanRecognizer; PanAxis נועל גם אלכסונים.
      panAxis: PanAxis.free,
      interactionDelegateProvider: _scrollPhysicsProvider,
      onDocumentLoadFinished: (documentRef, succeeded) {
        if (!mounted || !identical(documentRef, _pdfDocumentRef)) return;
        _failedPdfDocument = succeeded ? null : documentRef.resolveListenable();
        _bloc.add(
          pdf_events.SetLoadingState(
            isLoading: false,
            succeeded: succeeded,
            error: _failedPdfDocument?.error,
          ),
        );
      },
      backgroundColor: _pdfViewerBgColor(),
      pageImageColorFilter: pdfPageColorFilter(Theme.of(context).brightness),
      pageDropShadow: _pageDropShadow,
      sizeDelegateProvider: layoutMode.isBookView
          ? pdfSizeDelegateProviderForLayoutMode(layoutMode)
          : _openingNavPaneSizeDelegate,
      maxImageBytesCachedOnMemory: pdfImageCacheBytesForPanes(
        widget.pdfPaneCount,
      ),
      horizontalCacheExtent: 0,
      verticalCacheExtent: layoutMode.isBookView
          ? 2
          : _verticalCacheExtent.value,
      // האריחים החדים ממתינים לעצירת הגלילה; בזמן התנועה מוצגת התצוגה המקדימה,
      // והמעבד פנוי להכין את העמוד הבא במקום אריחים שיוחלפו בפריים הבא.
      behaviorControlParams: const PdfViewerBehaviorControlParams(
        partialImageLoadingDelay: Duration(milliseconds: 120),
      ),
      pageAnchor: PdfPageAnchor.top, // עיגון לראש הדף
      getPageRenderingScale: pdfPreviewRenderingScaleFor,
      onGeneralTap: (tapContext, _, details) {
        if (_isChoosingPersonalNotePoint &&
            details.type == PdfViewerGeneralTapType.tap) {
          final hit = widget.tab.pdfViewerController.getPdfPageHitTestResult(
            details.documentPosition,
            useDocumentLayoutCoordinates: true,
          );
          final anchor = pdfNoteAnchorFromHit(
            hit,
            documentId: pdfPersonalNoteDocumentId(widget.tab.book),
          );
          if (anchor == null) {
            UiSnack.show(NotesMessages.pdfNotePointUnavailable);
          } else {
            unawaited(_completePersonalNotePointSelection(anchor));
          }
          return true;
        }
        if (details.type == PdfViewerGeneralTapType.secondaryTap) {
          return true;
        }
        if (details.type == PdfViewerGeneralTapType.longPress) {
          final renderBox = tapContext.findRenderObject();
          final globalPosition = renderBox is RenderBox
              ? renderBox.localToGlobal(details.localPosition)
              : details.localPosition;
          // לחיצה ארוכה של ה-PDF מגיעה ממגע: התפריט נפתח לצד האצבע.
          _pdfContextMenuKey.currentState?.openMenuAt(
            globalPosition,
            kind: PointerDeviceKind.touch,
          );
          return true;
        }
        return false;
      },
      onKey: (params, key, isRealKeyPress) {
        // הפוקוס החיצוני מטפל גם בחזרות ובשחרור, כולל ביטול תור הדפדוף.
        if (_isPageTurnKey(key)) return false;
        final keyboard = HardwareKeyboard.instance;
        // צירופי Ctrl, כולל Ctrl+C ו-Ctrl+A, מטופלים בפוקוס החיצוני.
        if (keyboard.isAltPressed ||
            keyboard.isControlPressed ||
            keyboard.isMetaPressed) {
          return false;
        }
        return null;
      },
      viewerOverlayBuilder: (context, size, handleLinkTap) => [
        _viewerInputOverlay,
        _buildBookViewViewportMask(size),
        _buildBookViewStackDecoration(context, size),
        if (_isChoosingPersonalNotePoint) _buildPersonalNotePointPrompt(),
      ],
      pageOverlaysBuilder: _buildPersonalNoteMarkers,
      loadingBannerBuilder: (context, bytesDownloaded, totalBytes) => Center(
        child: CircularProgressIndicator(
          value: totalBytes != null ? bytesDownloaded / totalBytes : null,
          backgroundColor: Theme.of(
            context,
          ).colorScheme.surfaceContainerHighest,
        ),
      ),
      // קישורים מצוירים על הקנבס: ווידג'ט לכל קישור נבנה מחדש בכל פריים גלילה.
      matchTextColor: AppSurfaces.pdfSearchHit(Theme.of(context).colorScheme),
      activeMatchTextColor: AppSurfaces.pdfSearchHitCurrent(
        Theme.of(context).colorScheme,
      ),
      linkHandlerParams: PdfLinkHandlerParams(
        onLinkTap: _onPdfLinkTap,
        linkColor: Colors.transparent,
        linkHoverColor: AppSurfaces.pdfLinkHover(Theme.of(context).colorScheme),
      ),
      pagePaintCallbacks: [
        ?textSearcher?.pageTextMatchPaintCallback,
        _highlights.paint,
      ],
      onDocumentChanged: (document) {
        if (!mounted) return;
        _initialPageNumber ??=
            _pendingPageTurns.lastOrNull?.targetPage ??
            (_isInteractivePageTurn ? null : _inFlightAnimationTarget) ??
            _lastInitiatedTargetPage ??
            (document == null
                ? null
                : _pdfFontReloadViewport.initialPage(
                    document,
                    pdfController,
                  )) ??
            widget.tab.pageNumber;
        _personalNoteViewerReady = false;
        _pdfDocumentSession++;
        widget.tab.currentTextLinePageNumber = null;
        _openingNavPaneSizeDelegate.cancel();
        _pdfNoteNavigationGeneration++;
        _focusedPersonalNoteAnchor = null;
        final wasChoosingPoint = _isChoosingPersonalNotePoint;
        _isChoosingPersonalNotePoint = false;
        _noteToReanchor = null;
        if (wasChoosingPoint) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() {});
          });
        }
        _pdfTextSelectionActions.releaseSelectedTextSnapshot();
        _pdfTextSelectionActions.cancel();
        _pageTurnController.stop(canceled: false);
        _abortInteractivePageTurn();
        _pendingPageTurns.clear();
        _disposeAllSpreadCache();
        _thumbnailCache.clear();
        if (document == null) {
          _pdfFontReloadViewport.detach();
          widget.tab.documentRef.value = null;
          widget.tab.outline.value = null;
        } else {
          _bloc.add(const pdf_events.LoadProgressed(documentOpened: true));
        }
      },
      onViewerReady: (document, controller) async {
        if (!mounted ||
            !controller.isReady ||
            !identical(controller.document, document)) {
          return;
        }
        final session = ++_pdfDocumentSession;
        bool currentSession() =>
            mounted &&
            session == _pdfDocumentSession &&
            controller.isReady &&
            identical(controller.document, document);
        _personalNoteViewerReady = false;
        final replacementPage = _pdfFontReloadViewport.initialPage(
          document,
          controller,
        );
        if (replacementPage == null &&
            !_searchFieldFocusNode.hasFocus &&
            !_navigationFieldFocusNode.hasFocus) {
          _pdfViewFocusNode.requestFocus();
        }
        // onViewerReady עשוי לירות שוב (טעינה מחדש/retry) — משחררים את
        // ה-searcher הקודם לפני יצירת חדש כדי לא להדליף listener וזיכרון.
        textSearcher?.removeListener(_onTextSearcherUpdated);
        textSearcher?.dispose();
        _searchIndexRestorer.resetSession();
        setState(() {
          textSearcher =
              CenteredTextSearchSession(
                  pdfController,
                  contextLength: 160,
                  initialPageHighlight: widget.tab.pdfSearchPageHighlight,
                )
                ..isActive = _isPdfVisible
                ..addListener(_onTextSearcherUpdated);
        });

        final totalPages = document.pages.length;
        final pendingJump = widget.tab.takePendingPageJump();
        // בלי זה דפדוף או רענון הבאים היו חוזרים ליעד שקדם לקפיצה.
        if (pendingJump != null) _lastInitiatedTargetPage = null;
        final initialTargetPage =
            (pendingJump ??
                    _initialPageNumber ??
                    replacementPage ??
                    widget.tab.pageNumber)
                .clamp(1, totalPages);
        final restoredViewport = _pdfFontReloadViewport.restore(
          document,
          controller,
          targetPage: initialTargetPage,
        );

        // בטעינה מחדש מספר העמוד עשוי להתעדכן לפני המטריצה.
        // מעגנים לפני פרסום המסמך כדי לשמור על זום וניווט עקביים.
        final pageLayouts = controller.layout.pageLayouts;
        if (!restoredViewport && initialTargetPage <= pageLayouts.length) {
          if (!layoutMode.isBookView && initialTargetPage > 1) {
            controller.value = controller.calcMatrixFor(
              pdfTopAnchoredCenter(
                anchorDocTop: pageLayouts[initialTargetPage - 1].top,
                currentCenter: controller.centerPosition,
                viewSize: controller.viewSize,
                zoom: controller.currentZoom,
              ),
            );
            if (_leftPaneUsesPushLayout &&
                _bloc.state is! PdfBookLoaded &&
                widget.tab.showLeftPane.value) {
              final readerWidth = context.size?.width;
              final sidebarWidth = Settings.getValue<double>(
                SettingsRepository.keySidebarWidth,
                defaultValue: 300,
              )!;
              // חלונית הניווט נצמדת לקצוות, לכן הדחיקה שווה לרוחב החלונית.
              _openingNavPaneSizeDelegate.preserveOpeningPage(
                pageNumber: initialTargetPage,
                finalWidth: controller.viewSize.width - sidebarWidth,
                isOpening: () =>
                    currentSession() &&
                    _leftPaneUsesPushLayout &&
                    widget.tab.showLeftPane.value &&
                    context.size?.width == readerWidth,
              );
            }
          } else if (layoutMode.isBookView ||
              controller.pageNumber != initialTargetPage) {
            await _positionPageWithSpreadLock(
              controller,
              initialTargetPage,
              duration: Duration.zero,
            );
          }
        }
        if (!currentSession()) return;
        _initialPageNumber = null;
        widget.tab.pageNumber = initialTargetPage;

        final documentRef = controller.documentRef;
        widget.tab.documentRef.value = documentRef;
        unawaited(_loadPdfPointNotes());

        // שולחים DocumentReady מיד כדי לשחרר את ה-UI. טעינת ה-outline
        // ו-resolve של titles/line-numbers הם פעולות כבדות (DB+PDF
        // bookmarks) ונדחקות לרקע — outline מתעדכן ב-tab.outline
        // וב-state בעדכון שני, ו-titles מתעדכנים ב-ValueNotifier.
        _bloc.add(
          pdf_events.DocumentReady(
            documentRef: documentRef,
            totalPages: totalPages,
          ),
        );

        unawaited(
          _loadOutlineAndTitlesInBackground(
            document: document,
            documentRef: documentRef,
            targetPage: initialTargetPage,
            totalPages: totalPages,
          ),
        );

        if (!currentSession()) return;
        if (replacementPage == null) {
          await _initialCommentators;
          if (!currentSession()) return;
          if (widget.tab.showLeftPane.value) {
            _setLeftPaneVisibility(true);
          } else {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (currentSession()) {
                _pdfViewFocusNode.requestFocus();
              }
            });
          }
        }
        _personalNoteViewerReady = true;
        _onPersonalNoteNavigationRequested();
        _revealHighlight();
      },
    );
  }

  /// קלט הגלילה ותפריט ההקשר מעל הצפיין. נבנה פעם אחת: pdfrx קורא ל-builder
  /// בכל פריים גלילה, ומזהי מחוות חדשים בכל פריים הם עבודה לשווא.
  late final Widget _viewerInputOverlay = Positioned.fill(
    child: AppContextMenuRegion(
      key: _pdfContextMenuKey,
      menuBuilder: _buildPdfContextMenuEntries,
      child: _PdfScrollOnlyListener(
        onPointerSignal: (event) {
          final adjusted = _trackpadAxisLock.apply(
            event,
            isControlPressed: HardwareKeyboard.instance.isControlPressed,
          );
          widget.tab.pdfViewerController.handlePointerSignalEvent(adjusted);
        },
        // בדסקטופ, גלילה בשתי אצבעות על לוח מגע מדויק מגיעה כמחוות
        // PointerPanZoom שעוקפות את מסלול אירועי הגלילה - נתבעות
        // כאן כדי שנעילת הציר החכמה תחול גם עליהן (issue #969).
        child: Platform.isAndroid || Platform.isIOS
            ? const SizedBox.expand()
            : RawGestureDetector(
                behavior: HitTestBehavior.translucent,
                gestures: {
                  TrackpadPanRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                        TrackpadPanRecognizer
                      >(
                        () => TrackpadPanRecognizer(
                          onPanDelta: _handleTrackpadPanDelta,
                          onPanEnd: _handleTrackpadPanEnd,
                          onPanZoomEvent: (event) {
                            final controller = widget.tab.pdfViewerController;
                            if (controller.isReady) {
                              controller.handlePointerPanZoomEvent(event);
                            }
                          },
                          canPanHorizontally: () =>
                              widget.tab.canPanHorizontally,
                        ),
                        (recognizer) {},
                      ),
                },
                child: const SizedBox.expand(),
              ),
      ),
    ),
  );

  void _onPdfLinkTap(PdfLink link) {
    if (link.url != null) {
      navigateToUrl(link.url!);
    } else if (link.dest != null) {
      _preparePdfJump(link.dest!.pageNumber);
      widget.tab.pdfViewerController.goToDest(link.dest);
    }
  }

  PdfDocumentRef _createDocumentRef(String path) {
    return PdfFontFallback.documentRef(
      path,
      initialPageNumber: widget.tab.pageNumber,
      // תמיד progressive: pdfrx מציג את העמוד הראשון מיד במקום
      // להמתין למטא-דאטה של כל העמודים.
      useProgressiveLoading: true,
      onPreparationProgress: () {
        if (mounted && _resolvedPdfPath == path) {
          _bloc.add(const pdf_events.LoadPreparationProgressed());
        }
      },
      passwordProvider: () async {
        if (!mounted || _resolvedPdfPath != path) return null;
        _bloc.add(const pdf_events.LoadWatchdogPaused());
        final password = await passwordDialog(context);
        if (mounted) _bloc.add(const pdf_events.LoadProgressed());
        return password;
      },
    );
  }

  /// אותו מצב שהבלוק בוחר בהצלחה מאוחרת, כדי שהצפיין לא ייבנה מחדש.
  PdfLayoutMode get _layoutModeBehindErrorOverlay =>
      widget.tab.savedLayoutMode ?? PdfLayoutMode.regularView;

  Widget _buildPdfViewerFromFile() {
    return BlocBuilder<PdfBookBloc, PdfBookState>(
      bloc: _bloc,
      buildWhen: (prev, curr) {
        PdfLayoutMode? layoutModeFor(PdfBookState state) {
          if (state is PdfBookInitial) return state.layoutMode;
          if (state is PdfBookLoading) return state.layoutMode;
          if (state is PdfBookLoaded) return state.layoutMode;
          if (state is PdfBookError && !state.autoRetry) {
            return _layoutModeBehindErrorOverlay;
          }
          return null;
        }

        return layoutModeFor(prev) != layoutModeFor(curr);
      },
      builder: (context, state) {
        if (!pdfViewerStaysMountedFor(state) || _resolvedPdfPath == null) {
          // גם בלי צפיין (למשל קובץ חסר) הצומת מחובר, כדי שמעבר לכרטיסייה
          // ימקד אותה והקיצורים (Ctrl+W) לא יאבדו.
          return Focus(
            focusNode: _pdfViewFocusNode,
            child: const SizedBox.shrink(),
          );
        }

        final layoutMode = switch (state) {
          PdfBookInitial initial => initial.layoutMode,
          PdfBookLoading loading => loading.layoutMode,
          PdfBookLoaded loaded => loaded.layoutMode,
          _ => _layoutModeBehindErrorOverlay,
        };

        return Focus(
          focusNode: _pdfViewFocusNode,
          autofocus: false,
          onFocusChange: (hasFocus) {
            if (!hasFocus) {
              _pdfTextSelectionActions.cancel();
              _stopHorizontalScroll();
            }
          },
          onKeyEvent: (FocusNode node, KeyEvent event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape &&
                _isChoosingPersonalNotePoint) {
              _cancelPersonalNotePointSelection();
              return KeyEventResult.handled;
            }
            if (event is KeyDownEvent) {
              _pdfTextSelectionActions.cancel();
              _horizontalPageTurnKeys.remove(event.logicalKey);
            }
            if (event is KeyDownEvent || event is KeyRepeatEvent) {
              final keyboard = HardwareKeyboard.instance;
              for (final (key, travel) in [
                (
                  ShortcutValidator.previousPdfLocationKey,
                  _returnToPreviousLocation,
                ),
                (ShortcutValidator.nextPdfLocationKey, _goForwardLocation),
              ]) {
                if (ShortcutHelper.matchesShortcut(
                  event,
                  ShortcutValidator.getShortcutValue(key) ?? '',
                  includeRepeats: true,
                )) {
                  if (event is KeyDownEvent) travel();
                  return KeyEventResult.handled;
                }
              }
              final key = event.logicalKey;
              if (!_noModifiers &&
                  (key == LogicalKeyboardKey.arrowLeft ||
                      key == LogicalKeyboardKey.arrowRight) &&
                  _configurableBindings().keys.any(
                    (activator) => activator.accepts(event, keyboard),
                  )) {
                return KeyEventResult.ignored;
              }
            }
            if (event is KeyDownEvent) {
              final printShortcut =
                  ShortcutValidator.getShortcutValue(
                    ShortcutValidator.printKey,
                  ) ??
                  '';
              if (ShortcutHelper.matchesShortcut(event, printShortcut)) {
                _handlePrintPress(context);
                return KeyEventResult.handled;
              }
              // העתקת קישורים — קיצורים אופציונליים. ב-PDF "קישור למקטע" מעתיק
              // קישור לעמוד הנוכחי (אותו מפתח כמו קישור-למקטע בספר טקסט).
              final copyBookLinkShortcut =
                  ShortcutValidator.getShortcutValue(
                    ShortcutValidator.copyBookLinkKey,
                  ) ??
                  '';
              final copyPageLinkShortcut =
                  ShortcutValidator.getShortcutValue(
                    ShortcutValidator.copySectionLinkKey,
                  ) ??
                  '';
              if (copyBookLinkShortcut.isNotEmpty &&
                  ShortcutHelper.matchesShortcut(event, copyBookLinkShortcut)) {
                final bookId = widget.tab.book.id;
                if (bookId == null) {
                  UiSnack.showError(PdfMessages.directLinkUnavailableForBook);
                } else {
                  copyLinkToClipboard(
                    buildPdfBookLink(bookId, source: widget.tab.book.source),
                  );
                }
                return KeyEventResult.handled;
              }
              if (copyPageLinkShortcut.isNotEmpty &&
                  ShortcutHelper.matchesShortcut(event, copyPageLinkShortcut)) {
                final bookId = widget.tab.book.id;
                if (bookId == null) {
                  UiSnack.showError(PdfMessages.directLinkUnavailableForBook);
                } else {
                  final page =
                      widget.tab.pdfViewerController.pageNumber ??
                      widget.tab.pageNumber;
                  copyLinkToClipboard(
                    buildPdfPageLink(
                      bookId,
                      page,
                      source: widget.tab.book.source,
                    ),
                  );
                }
                return KeyEventResult.handled;
              }
              final isCopyShortcut = ShortcutHelper.matchesShortcut(
                event,
                'ctrl+c',
              );
              final isSelectAllShortcut = ShortcutHelper.matchesShortcut(
                event,
                'ctrl+a',
              );
              if (isCopyShortcut || isSelectAllShortcut) {
                // גם Ctrl+C/A ניתנים להגדרה כחיפוש, שקודם לברירות המחדל.
                if (!ShortcutHelper.shouldIgnoreWhileEditing(event) &&
                    ShortcutHelper.matchesShortcut(
                      event,
                      ShortcutValidator.getShortcutValue(
                            ShortcutValidator.currentWindowSearchKey,
                          ) ??
                          '',
                    )) {
                  _ensureSearchTabIsActive();
                  return KeyEventResult.handled;
                }
                // קיצורי הקורא המוגדרים מטופלים במעטפת החיצונית.
                if (_configurableBindings().keys.any(
                  (activator) =>
                      activator.accepts(event, HardwareKeyboard.instance),
                )) {
                  return KeyEventResult.ignored;
                }
                // pdfrx מעביר צירופי Ctrl למעטפת גם כשהפוקוס בתוכו.
                if (isCopyShortcut) {
                  unawaited(_copyPdfTextSelection(keepSelection: true));
                } else {
                  unawaited(_selectAllPdfText());
                }
                return KeyEventResult.handled;
              }
              final key = event.logicalKey;
              if (_isHorizontalArrow(key)) {
                if (_noModifiers && _horizontalArrowTravel(key) > 0) {
                  _startContinuousScroll(key);
                  return KeyEventResult.handled;
                }
                _horizontalPageTurnKeys.add(key);
              }
              if (_isNextPageKey(key)) {
                _goNextPage();
                return KeyEventResult.handled;
              } else if (_isPreviousPageKey(event.logicalKey)) {
                _goPreviousPage();
                return KeyEventResult.handled;
              } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                _startContinuousScroll(LogicalKeyboardKey.arrowUp);
                return KeyEventResult.handled;
              } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                _startContinuousScroll(LogicalKeyboardKey.arrowDown);
                return KeyEventResult.handled;
              }
            } else if (event is KeyRepeatEvent) {
              // רק לחיצה שהתחילה בדפדוף יכולה להוסיף דפדופים בהחזקה.
              if (_isHorizontalArrow(event.logicalKey) &&
                  !_horizontalPageTurnKeys.contains(event.logicalKey)) {
                return KeyEventResult.handled;
              }
              if (_isNextPageKey(event.logicalKey)) {
                _heldArrowKeys.add(event.logicalKey);
                _goNextPage();
                return KeyEventResult.handled;
              } else if (_isPreviousPageKey(event.logicalKey)) {
                _heldArrowKeys.add(event.logicalKey);
                _goPreviousPage();
                return KeyEventResult.handled;
              } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                _startContinuousScroll(LogicalKeyboardKey.arrowUp);
                return KeyEventResult.handled;
              } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                _startContinuousScroll(LogicalKeyboardKey.arrowDown);
                return KeyEventResult.handled;
              }
            } else if (event is KeyUpEvent) {
              final key = event.logicalKey;
              final pageTurn = _isPageTurnKey(key);
              if (!HardwareKeyboard.instance.isLogicalKeyPressed(key)) {
                if (key == _continuousScrollKey) _stopContinuousScroll();
                _horizontalPageTurnKeys.remove(key);
                // שחרור אחרי החזקה מבטל את התור; לחיצות קצרות שומרות את הדפדוף שלהן.
                if (pageTurn &&
                    _heldArrowKeys.remove(key) &&
                    _pendingPageTurns.isNotEmpty) {
                  _pendingPageTurns.clear();
                  // הלחיצה הבאה תמשיך מיעד האנימציה הפעילה.
                  _lastInitiatedTargetPage = _inFlightAnimationTarget;
                }
              }
              return pageTurn ||
                      key == LogicalKeyboardKey.arrowUp ||
                      key == LogicalKeyboardKey.arrowDown
                  ? KeyEventResult.handled
                  : KeyEventResult.ignored;
            }
            return KeyEventResult.ignored;
          },
          child: _pdfViewerSuspended
              ? const SizedBox.expand()
              : Listener(
                  onPointerDown: (event) {
                    _pdfTextSelectionActions.cancel();
                    if (_isHandMode &&
                        event.kind == PointerDeviceKind.mouse &&
                        event.buttons & kPrimaryButton != 0) {
                      _handDragPointer.value = event.pointer;
                    }
                  },
                  onPointerMove: (event) {
                    if (event.buttons & kPrimaryButton == 0) {
                      _releaseHandCursor(event);
                    }
                  },
                  onPointerUp: _releaseHandCursor,
                  onPointerCancel: _releaseHandCursor,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      _pdfViewFocusNode.requestFocus();
                    },
                    child: ValueListenableBuilder<int?>(
                      valueListenable: _handDragPointer,
                      builder: (context, pointer, viewer) => MouseRegion(
                        cursor: !_isHandMode
                            ? MouseCursor.defer
                            : pointer != null
                            ? AppCursors.grabbingOf(context)
                            : AppCursors.grabOf(context),
                        child: viewer,
                      ),
                      child: ValueListenableBuilder<double>(
                        valueListenable: _verticalCacheExtent,
                        builder: (context, _, _) => PdfViewer(
                          _pdfDocumentRef,
                          controller: widget.tab.pdfViewerController,
                          initialPageNumber: widget.tab.pageNumber < 1
                              ? 1
                              : widget.tab.pageNumber,
                          params: _buildPdfViewerParams(layoutMode),
                        ),
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }

  // ============ Book view spread helpers ============

  bool _isBookViewModeActive() {
    final state = _bloc.state;
    return state is PdfBookLoaded && state.layoutMode.isBookView;
  }

  /// האם העמוד הראשון עומד לבדו בתצוגת הספר הפעילה.
  bool _hasCoverPage() => switch (_bloc.state) {
    PdfBookInitial s => s.layoutMode.hasCoverPage,
    PdfBookLoading s => s.layoutMode.hasCoverPage,
    PdfBookLoaded s => s.layoutMode.hasCoverPage,
    _ => true,
  };

  int _spreadStartPageFor(int pageNumber) =>
      pdfSpreadStartPage(pageNumber, coverPage: _hasCoverPage());

  Rect? _spreadRectForPageLayout(PdfPageLayout layout, int spreadStartPage) {
    final pageLayouts = layout.pageLayouts;
    if (pageLayouts.isEmpty || spreadStartPage - 1 >= pageLayouts.length) {
      return null;
    }
    final rightPageRect = pageLayouts[spreadStartPage - 1];

    if (_hasCoverPage() && spreadStartPage == 1) {
      return Rect.fromLTWH(
        0,
        rightPageRect.top,
        layout.documentSize.width,
        rightPageRect.height,
      );
    }
    if (spreadStartPage >= pageLayouts.length) {
      return rightPageRect;
    }
    return rightPageRect.expandToInclude(pageLayouts[spreadStartPage]);
  }

  Rect? _currentSpreadRect(PdfViewerController controller) {
    if (!_isBookViewModeActive()) return null;
    final layout = pdfReadyLayoutOrNull(controller);
    if (layout == null) return null;
    final currentPage = controller.pageNumber ?? widget.tab.pageNumber;
    final spreadStartPage =
        _lockedSpreadStartPage ?? _spreadStartPageFor(currentPage);
    return _spreadRectForPageLayout(layout, spreadStartPage);
  }

  Rect? _currentVerticalScrollbarBounds(PdfViewerController controller) {
    if (!controller.isReady) return null;
    if (_isBookViewModeActive()) {
      return _currentSpreadRect(controller);
    }
    // תצוגה רגילה - החזר את גבולות המסמך המלא
    final layout = pdfReadyLayoutOrNull(controller);
    if (layout == null) return null;
    final pageLayouts = layout.pageLayouts;
    if (pageLayouts.isEmpty) return null;
    return Rect.fromLTRB(
      0,
      pageLayouts.first.top,
      layout.documentSize.width,
      pageLayouts.last.bottom,
    );
  }

  Rect? _currentSpreadViewportRect(PdfViewerController controller) {
    final spreadRect = _currentSpreadRect(controller);
    if (spreadRect == null) return null;
    final viewportRect = pdfSpreadTurnViewportRect(
      controller.value,
      spreadRect,
    );
    if (viewportRect.width <= 0 || viewportRect.height <= 0) return null;
    return viewportRect;
  }

  Rect? _visibleSpreadViewportRect(
    PdfViewerController controller,
    Size viewportSize,
  ) {
    final spreadRect = _currentSpreadRect(controller);
    if (spreadRect == null) return null;
    return pdfSpreadVisibleViewportRect(
      controller.value,
      spreadRect,
      viewportSize,
    );
  }

  Widget _buildBookViewViewportMask(Size viewportSize) {
    if (!_isBookViewModeActive()) return const SizedBox.shrink();
    final spreadViewportRect = _visibleSpreadViewportRect(
      widget.tab.pdfViewerController,
      viewportSize,
    );
    if (spreadViewportRect == null) return const SizedBox.shrink();

    return Positioned.fill(
      child: IgnorePointer(
        child: CustomPaint(
          painter: _BookViewViewportMaskPainter(
            spreadViewportRect,
            color: pdfPageColor(Theme.of(context).brightness),
          ),
        ),
      ),
    );
  }

  /// [matrix] ו-[spreadStartPageOverride] מאפשרים לחשב עבור מצב עתידי (הצילום
  /// המורכב מראש), ולא רק עבור המצב החי.
  List<_VisibleBookPage> _currentSpreadPages(
    PdfViewerController controller,
    Size viewportSize, {
    Matrix4? matrix,
    int? spreadStartPageOverride,
  }) {
    if (!controller.isReady || !_isBookViewModeActive()) return const [];

    final currentPage = controller.pageNumber ?? widget.tab.pageNumber;
    final spreadStartPage =
        spreadStartPageOverride ??
        _lockedSpreadStartPage ??
        _spreadStartPageFor(currentPage);
    final effectiveMatrix = matrix ?? controller.value;
    final totalPages = controller.pageCount;
    final hasCover = _hasCoverPage();
    final pageNumbers = <int>[
      spreadStartPage,
      if ((!hasCover || spreadStartPage > 1) && spreadStartPage < totalPages)
        spreadStartPage + 1,
    ];

    final viewportBounds = Offset.zero & viewportSize;
    final pages = <_VisibleBookPage>[];

    final pageLayouts = controller.layout.pageLayouts;

    for (final pageNumber in pageNumbers) {
      // מיקום שמור עלול להצביע מחוץ למסמך הנטען (עמוד ממסמך אחר) — אותה
      // שמירת טווח שקיימת ב-[_spreadRectForPageLayout].
      if (pageNumber - 1 >= pageLayouts.length) continue;
      final pageRect = MatrixUtils.transformRect(
        effectiveMatrix,
        pageLayouts[pageNumber - 1],
      );
      if (!pageRect.overlaps(viewportBounds)) continue;

      final isLeftPage =
          (hasCover && spreadStartPage == 1) ||
          pageNumber == spreadStartPage + 1;
      final outerStackPages = isLeftPage
          ? totalPages - pageNumber
          : pageNumber - 1;

      pages.add(
        _VisibleBookPage(
          pageNumber: pageNumber,
          viewportRect: pageRect,
          isLeftPage: isLeftPage,
          outerStackPages: outerStackPages,
        ),
      );
    }

    return pages;
  }

  Widget _buildBookViewStackDecoration(
    BuildContext context,
    Size viewportSize,
  ) {
    if (!_isBookViewModeActive()) return const SizedBox.shrink();

    final visiblePages = _currentSpreadPages(
      widget.tab.pdfViewerController,
      viewportSize,
    );
    if (visiblePages.isEmpty) return const SizedBox.shrink();

    final colorScheme = Theme.of(context).colorScheme;
    return Positioned.fill(
      child: IgnorePointer(
        child: CustomPaint(
          painter: _BookSpreadPainter(
            pages: visiblePages,
            pageEdgeColor: colorScheme.outlineVariant,
            stackColor: colorScheme.surfaceContainerHighest,
            stackShadowColor: colorScheme.shadow.withValues(alpha: 0.18),
            spineColor: colorScheme.outline.withValues(alpha: 0.28),
          ),
        ),
      ),
    );
  }

  Widget _buildBookViewTurnButtons(BuildContext context, Size viewportSize) {
    if (!_isBookViewModeActive() || !widget.tab.pdfViewerController.isReady) {
      return const SizedBox.shrink();
    }

    final currentPage = widget.tab.pdfViewerController.pageNumber ?? 1;
    final totalPages = widget.tab.pdfViewerController.pageCount;
    final canGoPrevious = _spreadStartPageFor(currentPage) > 1;
    final canGoNext =
        pdfSpreadPageRange(
          currentPage,
          bookView: true,
          coverPage: _hasCoverPage(),
          totalPages: totalPages,
        ).endPageExclusive <=
        totalPages;
    final buttonSize = min(72.0, max(48.0, viewportSize.shortestSide * 0.10));
    final horizontalPadding = min(28.0, viewportSize.width * 0.018);
    final controller = widget.tab.pdfViewerController;
    // viewSize, כמו layout, עדיין null עד הפריסה הראשונה של ה-viewer.
    final spreadRect = pdfReadyLayoutOrNull(controller) == null
        ? null
        : _visibleSpreadViewportRect(controller, controller.viewSize);
    const dragZoneWidth = 48.0;

    return SizedBox.expand(
      child: Stack(
        children: [
          if (spreadRect != null && canGoNext)
            Positioned(
              left: spreadRect.left - dragZoneWidth / 2,
              top: spreadRect.top,
              width: dragZoneWidth,
              height: spreadRect.height,
              child: _buildPageTurnDragZone(_BookPageTurnDirection.next),
            ),
          if (spreadRect != null && canGoPrevious)
            Positioned(
              left: spreadRect.right - dragZoneWidth / 2,
              top: spreadRect.top,
              width: dragZoneWidth,
              height: spreadRect.height,
              child: _buildPageTurnDragZone(_BookPageTurnDirection.previous),
            ),
          if (canGoPrevious)
            _buildBookViewTurnButtonSlot(
              context: context,
              direction: _BookPageTurnDirection.previous,
              gutter: viewportSize.width - (spreadRect?.right ?? 0),
              isLeftSide: false,
              buttonSize: buttonSize,
              edgePadding: horizontalPadding,
              dragZoneWidth: dragZoneWidth,
              icon: FluentIcons.chevron_left_24_regular,
              tooltip: 'הפוך דף אחורה',
              onPressed: _goPreviousPage,
            ),
          if (canGoNext)
            _buildBookViewTurnButtonSlot(
              context: context,
              direction: _BookPageTurnDirection.next,
              gutter: spreadRect?.left ?? 0,
              isLeftSide: true,
              buttonSize: buttonSize,
              edgePadding: horizontalPadding,
              dragZoneWidth: dragZoneWidth,
              icon: FluentIcons.chevron_right_24_regular,
              tooltip: 'הפוך דף קדימה',
              onPressed: _goNextPage,
            ),
          // בזמן גרירה המצביע יוצא מרצועת האחיזה — שכבה על כל השטח שומרת
          // את סמן הגרירה עד לשחרור.
          if (_isInteractivePageTurn)
            Positioned.fill(
              child: MouseRegion(
                cursor: AppCursors.grabbingOf(context),
                opaque: false,
              ),
            ),
        ],
      ),
    );
  }

  void _setHoveredTurnEdge(_BookPageTurnDirection? edge) {
    if (_hoveredTurnEdge == edge || !mounted) return;
    _updatePageTurnUi(() => _hoveredTurnEdge = edge);
  }

  /// חץ דפדוף אחד. כשיש רווח בין הכפולה לקצה התצוגה הוא יושב שם וגלוי תמיד;
  /// כשהכפולה ממלאה את הרוחב הוא נסוג אל מעל העמוד ומופיע רק בריחוף.
  Widget _buildBookViewTurnButtonSlot({
    required BuildContext context,
    required _BookPageTurnDirection direction,
    required double gutter,
    required bool isLeftSide,
    required double buttonSize,
    required double edgePadding,
    required double dragZoneWidth,
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    final placement = bookViewTurnButtonPlacement(
      gutter: gutter,
      buttonSize: buttonSize,
      edgePadding: edgePadding,
      dragZoneWidth: dragZoneWidth,
    );
    // במגע אין ריחוף — שם הלחצן נשאר גלוי גם כשהוא מעל העמוד.
    final hoverGated =
        !placement.fitsBesideSpread && !Platform.isAndroid && !Platform.isIOS;
    final isVisible = !hoverGated || _hoveredTurnEdge == direction;
    final inset = placement.inset;
    final button = IgnorePointer(
      ignoring: !isVisible,
      child: AnimatedOpacity(
        opacity: isVisible ? 1.0 : 0.0,
        duration: AppMotion.duration(context, AppTokens.animFast),
        // דהייה אל 0 מנתקת את הסמנטיקה באמצע אנימציה ושוברת את עץ הנגישות.
        alwaysIncludeSemantics: true,
        child: BookViewTurnButton(
          icon: icon,
          tooltip: tooltip,
          size: buttonSize,
          onPressed: onPressed,
        ),
      ),
    );

    if (!hoverGated) {
      return Positioned(
        top: 0,
        bottom: 0,
        left: isLeftSide ? inset : null,
        right: isLeftSide ? null : inset,
        child: Center(child: button),
      );
    }

    // הלחצן יושב על העמוד — רק רצועת הקצה שסביבו חושפת אותו,
    // כדי שריחוף באמצע הספר לא יקפיץ אותו בזמן קריאה.
    return Positioned(
      top: 0,
      bottom: 0,
      left: isLeftSide ? 0 : null,
      right: isLeftSide ? null : 0,
      width: inset * 2 + buttonSize,
      child: MouseRegion(
        opaque: false,
        onEnter: (_) => _setHoveredTurnEdge(direction),
        onExit: (_) => _setHoveredTurnEdge(null),
        child: Center(child: button),
      ),
    );
  }

  /// רצועת אחיזה שקופה בקצה החיצוני של עמוד — גרירה אופקית ממנה מדפדפת;
  /// שאר המחוות (בחירת טקסט, פאן, קליק) ממשיכות לעבור אל ה-viewer שמתחת.
  Widget _buildPageTurnDragZone(_BookPageTurnDirection direction) {
    return MouseRegion(
      cursor: _isInteractivePageTurn
          ? AppCursors.grabbingOf(context)
          : AppCursors.grabOf(context),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) => _onPageTurnDragStart(direction),
        onHorizontalDragUpdate: _onPageTurnDragUpdate,
        onHorizontalDragEnd: _onPageTurnDragEnd,
        onHorizontalDragCancel: () => _onPageTurnDragEnd(DragEndDetails()),
      ),
    );
  }

  Widget _buildPageTurnOverlay(BuildContext context) {
    final snapshot = _pageTurnSnapshot;
    final transition = _pageTurnTransition;

    if (snapshot == null || transition == null) {
      return const SizedBox.shrink();
    }

    final colorScheme = Theme.of(context).colorScheme;

    // Two-layer overlay:
    // 1. Full-viewport background: draws the snapshot everywhere EXCEPT the
    //    already-revealed portion of the spread (so new pages show through there).
    // 2. Spread-rect animation overlay: draws the curl + unrevealed snapshot.
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _pageTurnController,
              builder: (context, child) {
                final progress = _pageTurnPaintProgress;
                return CustomPaint(
                  painter: _BookPageTurnBackgroundPainter(
                    snapshot: snapshot,
                    targetSnapshot: _pageTurnTargetSnapshot,
                    spreadRect: transition.viewportRect,
                    progress: progress,
                    direction: transition.direction,
                    shadowColor: colorScheme.shadow,
                    edgeColor: colorScheme.outlineVariant,
                  ),
                );
              },
            ),
          ),
        ),
        Positioned.fromRect(
          rect: transition.viewportRect,
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _pageTurnController,
              builder: (context, child) {
                final progress = _pageTurnPaintProgress;

                return CustomPaint(
                  size: transition.viewportRect.size,
                  painter: _BookPageTurnPainter(
                    snapshot: snapshot,
                    targetSnapshot: _pageTurnTargetSnapshot,
                    snapshotViewportRect: transition.viewportRect,
                    viewportLogicalSize: transition.viewportLogicalSize,
                    progress: progress,
                    direction: transition.direction,
                    pageBackColor: colorScheme.surface,
                    shadowColor: colorScheme.shadow,
                    edgeColor: colorScheme.outlineVariant,
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  int _dominantPageForRect(
    Rect rect,
    List<Rect> pageLayouts,
    int fallbackPage,
  ) {
    var bestPage = fallbackPage;
    var bestArea = 0.0;
    for (var i = 0; i < pageLayouts.length; i++) {
      final intersection = rect.intersect(pageLayouts[i]);
      final area = intersection.width <= 0 || intersection.height <= 0
          ? 0.0
          : intersection.width * intersection.height;
      if (area > bestArea) {
        bestArea = area;
        bestPage = i + 1;
      }
    }
    return bestPage;
  }

  Matrix4 _normalizeBookViewMatrix({
    required Matrix4 matrix,
    required Size viewSize,
    required PdfPageLayout layout,
    required PdfViewerController? controller,
  }) {
    if (controller == null || !controller.isReady) return matrix;

    if (_scrollAnchorPage != null) {
      final anchoredSpreadStartPage = _spreadStartPageFor(_scrollAnchorPage!);
      _lockedSpreadStartPage = anchoredSpreadStartPage;
      return _clampMatrixToSpread(
        matrix: matrix,
        viewSize: viewSize,
        layout: layout,
        controller: controller,
        spreadStartPage: anchoredSpreadStartPage,
      );
    }

    final currentPage = controller.pageNumber ?? widget.tab.pageNumber;
    final candidateVisibleRect = matrix.calcVisibleRect(viewSize);

    var spreadStartPage =
        _lockedSpreadStartPage ?? _spreadStartPageFor(currentPage);
    var spreadRect = _spreadRectForPageLayout(layout, spreadStartPage);

    // layout עדיין לא כולל את הדפים הנדרשים (טעינה פרוגרסיבית) — לא נחסום
    if (spreadRect == null) return matrix;

    if (!candidateVisibleRect.overlaps(spreadRect)) {
      final targetPage = _dominantPageForRect(
        candidateVisibleRect,
        layout.pageLayouts,
        currentPage,
      );
      spreadStartPage = _spreadStartPageFor(targetPage);
      spreadRect = _spreadRectForPageLayout(layout, spreadStartPage);
      if (spreadRect == null) return matrix;
    }

    _lockedSpreadStartPage = spreadStartPage;

    return _clampMatrixToSpread(
      matrix: matrix,
      viewSize: viewSize,
      layout: layout,
      controller: controller,
      spreadStartPage: spreadStartPage,
    );
  }

  Matrix4 _clampMatrixToSpread({
    required Matrix4 matrix,
    required Size viewSize,
    required PdfPageLayout layout,
    required PdfViewerController controller,
    required int spreadStartPage,
  }) {
    final candidateVisibleRect = matrix.calcVisibleRect(viewSize);
    final spreadRect = _spreadRectForPageLayout(layout, spreadStartPage);

    // layout עדיין לא כולל את הדפים הנדרשים (טעינה פרוגרסיבית) — לא נחסום
    if (spreadRect == null) return matrix;

    final newZoom = matrix.zoom;
    final halfWidth = viewSize.width / 2 / newZoom;
    final halfHeight = viewSize.height / 2 / newZoom;

    final minCenterX = spreadRect.left + halfWidth;
    final maxCenterX = spreadRect.right - halfWidth;
    final minCenterY = spreadRect.top + halfHeight;
    final maxCenterY = spreadRect.bottom - halfHeight;

    final targetCenterX = minCenterX <= maxCenterX
        ? candidateVisibleRect.center.dx
              .clamp(minCenterX, maxCenterX)
              .toDouble()
        : spreadRect.center.dx;
    final targetCenterY = minCenterY <= maxCenterY
        ? candidateVisibleRect.center.dy
              .clamp(minCenterY, maxCenterY)
              .toDouble()
        : spreadRect.center.dy;

    // כשאין תיקון ממשי חובה להחזיר את המטריצה המקורית: calcMatrixFor מייצר
    // מטריצה שונה-במקצת (עיגול צף) בכל פריים, וההבדל הזעיר מניע לולאת
    // repaint אינסופית (~48fps) בזמן מנוחה בתצוגת ספר.
    if ((targetCenterX - candidateVisibleRect.center.dx).abs() < 0.1 &&
        (targetCenterY - candidateVisibleRect.center.dy).abs() < 0.1) {
      return matrix;
    }

    return controller.calcMatrixFor(
      Offset(targetCenterX, targetCenterY),
      zoom: newZoom,
      viewSize: viewSize,
    );
  }

  /// מרכז-X של יעד הניווט: כשהזום מציג רק חלק מהזוג, המיקוד הוא על עמוד
  /// היעד עצמו (מוצמד לגבולות הזוג); כשכל הזוג נראה — מרכז הזוג.
  double _spreadTargetCenterX(
    PdfViewerController controller,
    Rect spreadRect,
    int focusPage,
  ) {
    final pageLayouts = controller.layout.pageLayouts;
    final visibleWidth = controller.visibleRect.width;
    if (focusPage < 1 ||
        focusPage > pageLayouts.length ||
        spreadRect.width <= visibleWidth) {
      return spreadRect.center.dx;
    }
    final halfWidth = visibleWidth / 2;
    return pageLayouts[focusPage - 1].center.dx.clamp(
      spreadRect.left + halfWidth,
      spreadRect.right - halfWidth,
    );
  }

  /// [duration] — Duration.zero מתחת לשכבת הדפדוף: שם האנימציה מוסתרת, ורק מעכבת.
  Future<void> _goToPageWithSpreadLock(
    int pageNumber, {
    Duration duration = const Duration(milliseconds: 200),
  }) async {
    final controller = widget.tab.pdfViewerController;
    if (!controller.isReady || controller.pageNumber == null) {
      // הניווט המאוחר גובר על קפיצה שעוד ממתינה.
      widget.tab.takePendingPageJump();
      _initialPageNumber = pageNumber;
      return;
    }
    final session = _pdfDocumentSession;
    await _positionPageWithSpreadLock(
      controller,
      pageNumber,
      duration: duration,
    );
    if (mounted &&
        session == _pdfDocumentSession &&
        !_pdfViewFocusNode.hasFocus) {
      _pdfViewFocusNode.requestFocus();
    }
  }

  Future<void> _positionPageWithSpreadLock(
    PdfViewerController controller,
    int pageNumber, {
    required Duration duration,
  }) async {
    final totalPages = controller.pageCount;
    final safePage = pageNumber.clamp(1, totalPages);

    if (_isBookViewModeActive()) {
      // Capture current spread BEFORE updating _lockedSpreadStartPage, because
      // _currentSpreadRect reads _lockedSpreadStartPage to find the spread rect.
      final currentSpreadRect = _currentSpreadRect(controller);
      _lockedSpreadStartPage = _spreadStartPageFor(safePage);

      // Calculate the target matrix directly so we jump to the correct vertical
      // position in one shot — avoiding a flash-to-top that would occur if we
      // called goToPage and then corrected afterwards.
      final newSpreadRect = _spreadRectForPageLayout(
        controller.layout,
        _lockedSpreadStartPage!,
      );
      if (currentSpreadRect != null &&
          newSpreadRect != null &&
          currentSpreadRect.height > 0 &&
          newSpreadRect.height > 0) {
        final targetCenterY = spreadTargetCenterY(
          currentSpreadRect: currentSpreadRect,
          newSpreadRect: newSpreadRect,
          visibleRect: controller.visibleRect,
        );

        final targetCenterX = _spreadTargetCenterX(
          controller,
          newSpreadRect,
          safePage,
        );
        // דרך אותו clamp שהנרמול יחיל ברגע שהאנימציה משתחררת — אחרת גובה
        // זוג שונה מקודמו מקבל תיקון מיד בסיום, וזה נראה כקפיצה.
        await controller
            .goTo(
              _clampMatrixToSpread(
                matrix: controller.calcMatrixFor(
                  Offset(targetCenterX, targetCenterY),
                  zoom: controller.value.zoom,
                  viewSize: controller.viewSize,
                ),
                viewSize: controller.viewSize,
                layout: controller.layout,
                controller: controller,
                spreadStartPage: _lockedSpreadStartPage!,
              ),
              duration: duration,
            )
            .timeout(const Duration(seconds: 3), onTimeout: () {});
        return;
      }
    }

    // During progressive PDF loading, pdfrx may wait indefinitely for the
    // viewport to settle while new tiles keep arriving. Time out the await so
    // page-turn state cannot deadlock the navigation flow.
    //
    // goToPage() resets zoom to fit-page when the user has zoomed in beyond
    // fit-page level. Preserve zoom by computing the target matrix explicitly.
    // safePage נגזר מ-pageCount, וב-טעינה הדרגתית pageLayouts יכול להיות קצר ממנו
    // (גם ריק) — אז נופלים ל-goToPage הבטוח, אחרת אינדוקס מחוץ-לטווח יקרוס.
    if (controller.layout.pageLayouts.length < safePage) {
      await controller
          .goToPage(pageNumber: safePage, duration: duration)
          .timeout(const Duration(seconds: 3), onTimeout: () {});
    } else {
      final page = controller.layout.pageLayouts[safePage - 1];
      final halfViewHeight =
          controller.viewSize.height / 2 / controller.value.zoom;
      await controller
          .goTo(
            controller.calcMatrixFor(
              page.topCenter.translate(0, halfViewHeight),
            ),
            duration: duration,
          )
          .timeout(const Duration(seconds: 3), onTimeout: () {});
    }
  }

  Future<({ui.Image image, Size viewportLogicalSize})?>
  _capturePdfViewportSnapshot() async {
    final boundaryContext = _pdfViewportBoundaryKey.currentContext;
    if (boundaryContext == null) {
      return null;
    }

    final renderObject = boundaryContext.findRenderObject();
    if (renderObject is! RenderRepaintBoundary || renderObject.size.isEmpty) {
      return null;
    }

    var needsPaint = false;
    assert(() {
      needsPaint = renderObject.debugNeedsPaint;
      return true;
    }());

    if (needsPaint) {
      for (var attempt = 0; attempt < 2; attempt++) {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) {
          return null;
        }

        needsPaint = false;
        assert(() {
          needsPaint = renderObject.debugNeedsPaint;
          return true;
        }());

        if (!needsPaint) {
          break;
        }
      }

      if (needsPaint) {
        return null;
      }
    }

    final pixelRatio = pdfSpreadSnapshotPixelRatio(
      viewSize: renderObject.size,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    try {
      final image = await _createBudgetedSnapshot(
        (renderObject.size.width * pixelRatio).ceil(),
        (renderObject.size.height * pixelRatio).ceil(),
        () => renderObject.toImage(pixelRatio: pixelRatio),
      );
      if (image == null) return null;
      return (image: image, viewportLogicalSize: renderObject.size);
    } catch (error, stackTrace) {
      debugPrint('Failed to capture PDF snapshot: $error\n$stackTrace');
      return null;
    }
  }

  Future<ui.Image?> _createBudgetedSnapshot(
    int width,
    int height,
    Future<ui.Image> Function() create,
  ) async {
    final reservation = pdfSharedImageBudget.tryReserve(width * height * 12);
    if (reservation == null) return null;
    final generation = _spreadCacheGeneration;
    try {
      final image = await create();
      if (!mounted || !_isPdfVisible || generation != _spreadCacheGeneration) {
        image.dispose();
        return null;
      }
      final entry = reservation.commit(
        retainedBytes: image.width * image.height * 8,
        isPinned: true,
        onEvict: () {
          _snapshotBudgetEntries.remove(image);
          if (identical(_pageTurnSnapshot, image)) _pageTurnSnapshot = null;
          if (identical(_pageTurnTargetSnapshot, image)) {
            _pageTurnTargetSnapshot = null;
          }
          image.dispose();
          scheduleMicrotask(() {
            if (mounted) _pageTurnUi.value++;
          });
        },
      );
      if (entry == null) {
        image.dispose();
        return null;
      }
      _snapshotBudgetEntries[image] = entry;
      return image;
    } finally {
      reservation.dispose();
    }
  }

  void _disposeBudgetedSnapshot(ui.Image? image) {
    if (image == null) return;
    final entry = _snapshotBudgetEntries.remove(image);
    if (entry == null) return;
    entry.dispose();
    image.dispose();
  }

  void _disposePageTurnSnapshot() {
    _disposeBudgetedSnapshot(_pageTurnSnapshot);
    _pageTurnSnapshot = null;
    _disposeBudgetedSnapshot(_pageTurnTargetSnapshot);
    _pageTurnTargetSnapshot = null;
  }

  /// מצב שכבת הדפדוף וחיצי הריחוף נבנה מחדש לבדו — setState היה בונה את
  /// כל המסך, כולל חלונית המפרשים, כמה פעמים בכל דפדוף.
  void _updatePageTurnUi(VoidCallback update) {
    update();
    if (mounted) _pageTurnUi.value++;
  }

  void _clearPageTurnOverlay() {
    _disposePageTurnSnapshot();
    _pageTurnTransition = null;
    if (_pageTurnDeferredMetadataUpdate) {
      _pageTurnDeferredMetadataUpdate = false;
      // במיקרוטסק — נקרא מתוך עדכון השכבה, באמצע המעבר בין הכפולות.
      scheduleMicrotask(() {
        if (mounted) _onPdfViewerControllerUpdate();
      });
    }
  }

  Future<void> _processPendingPageTurnIfNeeded() async {
    if (_pendingPageTurns.isEmpty || !mounted || !_isPdfVisible) {
      return;
    }

    final pending = _pendingPageTurns.removeAt(0);
    await _animateBookPageTurn(
      targetPage: pending.targetPage,
      direction: pending.direction,
    );
  }

  /// לחיצה בכיוון ההפוך מרוקנת את תור הדפדופים הממתינים (כמו שחרור מקש
  /// מוחזק): הכוונה חוזרת ליעד האנימציה שבאוויר, והיעד ההפוך מחושב ממנו.
  void _dropOppositePendingTurns(_BookPageTurnDirection direction) {
    if (!shouldDropPendingPageTurns(
      pendingDirections: _pendingPageTurns.map((t) => t.direction),
      incomingDirection: direction,
    )) {
      return;
    }
    _pendingPageTurns.clear();
    _lastInitiatedTargetPage = _inFlightAnimationTarget;
  }

  // ============================================================
  // Interactive edge-drag page turn
  // ============================================================

  double get _pageTurnPaintProgress => _isInteractivePageTurn
      ? _pageTurnController.value
      : Curves.easeOutCubic.transform(_pageTurnController.value);

  int? _nextSpreadTargetPage() {
    final basePage = _effectiveCurrentPageForNavigation();
    final focus = pdfNextSpreadFocusPage(
      basePage,
      widget.tab.pdfViewerController.pageCount,
      coverPage: _hasCoverPage(),
    );
    return focus == basePage ? null : focus;
  }

  int? _previousSpreadTargetPage() {
    final basePage = _effectiveCurrentPageForNavigation();
    final focus = pdfPreviousSpreadFocusPage(
      basePage,
      coverPage: _hasCoverPage(),
    );
    return focus == basePage ? null : focus;
  }

  Future<void> _onPageTurnDragStart(_BookPageTurnDirection direction) async {
    final controller = widget.tab.pdfViewerController;
    if (!mounted || !controller.isReady || !_isBookViewModeActive()) return;
    if (_isPageTurnInProgress || _pageTurnController.isAnimating) return;

    final targetPage = direction == _BookPageTurnDirection.next
        ? _nextSpreadTargetPage()
        : _previousSpreadTargetPage();
    if (targetPage == null) return;

    final spreadRect = _currentSpreadViewportRect(controller);
    if (spreadRect == null) return;

    _isPageTurnInProgress = true;
    _isInteractivePageTurn = true;
    _lastTurnDirection = direction;
    final token = ++_interactiveTurnToken;
    _interactiveDirection = direction;
    _interactiveTargetPage = targetPage;
    _interactiveDragDx = 0;
    _interactivePageWidth = max(1.0, spreadRect.width / 2);
    _inFlightAnimationTarget = targetPage;
    _pageTurnController.value = 0;

    // הצילום נלכד תוך כדי שהאצבע כבר זזה; עדכוני הגרירה מצטברים ב-controller
    // וה-overlay מופיע ישר ב-progress הנכון ברגע שהצילום מוכן.
    final captureResult = await _capturePdfViewportSnapshot();
    if (!mounted || token != _interactiveTurnToken) {
      _disposeBudgetedSnapshot(captureResult?.image);
      return;
    }
    if (captureResult == null) {
      _abortInteractivePageTurn();
      return;
    }

    _updatePageTurnUi(() {
      _disposePageTurnSnapshot();
      _pageTurnSnapshot = captureResult.image;
      _pageTurnTransition = _BookPageTurnTransition(
        direction: direction,
        viewportRect: spreadRect,
        viewportLogicalSize: captureResult.viewportLogicalSize,
      );
    });

    final targetSpreadStartPage = _spreadStartPageFor(targetPage);
    // הרינדור רץ בזמן שהאצבע גוררת, כך שבשחרור היעד כבר מוכן ברוב המקרים.
    if (!_isSpreadCachedSharpEnough(targetSpreadStartPage)) {
      await _renderSpreadPagesIntoCache(
        targetSpreadStartPage,
        priority: PdfPageRenderPriority.high,
      );
      if (!mounted || token != _interactiveTurnToken) return;
    }
    if (_isSpreadCachedSharpEnough(targetSpreadStartPage)) {
      final composed = await _composeCachedSpreadSnapshot(
        targetSpreadStartPage,
        focusPage: targetPage,
        sourceSnapshot: captureResult,
      );
      if (!mounted || token != _interactiveTurnToken || composed == null) {
        _disposeBudgetedSnapshot(composed);
        return;
      }
      _updatePageTurnUi(() {
        _disposeBudgetedSnapshot(_pageTurnTargetSnapshot);
        _pageTurnTargetSnapshot = composed;
      });
    }
  }

  void _onPageTurnDragUpdate(DragUpdateDetails details) {
    if (!_isInteractivePageTurn) return;
    _interactiveDragDx += details.delta.dx;
    final sign = _interactiveDirection == _BookPageTurnDirection.next
        ? 1.0
        : -1.0;
    _pageTurnController.value = pageTurnDragProgress(
      dragDx: _interactiveDragDx,
      directionSign: sign,
      pageWidth: _interactivePageWidth,
    );
  }

  Future<void> _onPageTurnDragEnd(DragEndDetails details) async {
    if (!_isInteractivePageTurn) return;

    final direction = _interactiveDirection;
    final targetPage = _interactiveTargetPage;
    if (direction == null ||
        targetPage == null ||
        _pageTurnTransition == null) {
      // גרירה קצרצרה שהסתיימה לפני שהצילום הוכן — ביטול שקט.
      _abortInteractivePageTurn();
      return;
    }

    final sign = direction == _BookPageTurnDirection.next ? 1.0 : -1.0;
    final velocity = details.velocity.pixelsPerSecond.dx * sign;
    final progress = _pageTurnController.value;

    final commit = shouldCommitPageTurn(velocity: velocity, progress: progress);
    final token = _interactiveTurnToken;

    try {
      if (!commit) {
        final duration = AppMotion.duration(
          context,
          Duration(milliseconds: max(80, (250 * progress).round())),
        );
        await _pageTurnController.animateBack(
          0.0,
          duration: duration,
          curve: Curves.easeOutCubic,
        );
        return;
      }

      _lastInitiatedTargetPage = targetPage;
      final flingBoost = (velocity / 3000).clamp(0.0, 1.0);
      final duration = AppMotion.duration(
        context,
        Duration(
          milliseconds: max(
            100,
            (420 * (1.0 - progress) * (1.0 - 0.5 * flingBoost)).round(),
          ),
        ),
      );

      if (_pageTurnTargetSnapshot != null) {
        final navigationFuture = _goToPageWithSpreadLock(
          targetPage,
          duration: Duration.zero,
        ).catchError((Object _) {});
        await _pageTurnController.animateTo(
          1.0,
          duration: duration,
          curve: Curves.easeOutCubic,
        );
        await navigationFuture;
      } else {
        if (!await _goToPageAndCaptureTarget(targetPage)) return;

        await _pageTurnController.animateTo(
          1.0,
          duration: duration,
          curve: Curves.easeOutCubic,
        );
      }
    } finally {
      if (token == _interactiveTurnToken) {
        _abortInteractivePageTurn();
        await _processPendingPageTurnIfNeeded();
      }
    }
  }

  /// ניווט ל-[targetPage] ולכידת כפולת היעד אחרי ההתייצבות. בזמן ההיפוך
  /// הצילום מצויר באזור שנחשף, כך שהעמוד החדש נראה מרונדר מהפריים הראשון
  /// ולא כאריחים שנטענים. מחזיר false אם המסך נסגר בדרך.
  Future<bool> _goToPageAndCaptureTarget(int targetPage) async {
    final generation = _spreadCacheGeneration;
    if (!_isPdfGenerationCurrent(generation)) return false;
    await _goToPageWithSpreadLock(targetPage, duration: Duration.zero);
    if (!_isPdfGenerationCurrent(generation)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 90));
    if (!_isPdfGenerationCurrent(generation)) return false;

    final targetCaptureResult = await _capturePdfViewportSnapshot();
    if (_isPdfGenerationCurrent(generation) && targetCaptureResult != null) {
      _updatePageTurnUi(() {
        _disposeBudgetedSnapshot(_pageTurnTargetSnapshot);
        _pageTurnTargetSnapshot = targetCaptureResult.image;
      });
      await WidgetsBinding.instance.endOfFrame;
    } else {
      _disposeBudgetedSnapshot(targetCaptureResult?.image);
    }
    return _isPdfGenerationCurrent(generation);
  }

  /// מנקה את מצב הגרירה האינטראקטיבית ואת ה-overlay, ומבטל המשכים תלויים.
  void _abortInteractivePageTurn() {
    _interactiveTurnToken++;
    _isInteractivePageTurn = false;
    _interactiveDirection = null;
    _interactiveTargetPage = null;
    _isPageTurnInProgress = false;
    _inFlightAnimationTarget = null;
    if (mounted) {
      _updatePageTurnUi(_clearPageTurnOverlay);
    } else {
      _clearPageTurnOverlay();
    }
  }

  // ============================================================
  // Spread pre-render cache
  // ============================================================

  List<int> _pagesInSpread(int spreadStartPage) {
    final controller = widget.tab.pdfViewerController;
    if (!controller.isReady) return const [];
    final totalPages = controller.pageCount;
    if (spreadStartPage < 1 || spreadStartPage > totalPages) return const [];
    if (_hasCoverPage() && spreadStartPage == 1) return const [1];
    return spreadStartPage + 1 <= totalPages
        ? [spreadStartPage, spreadStartPage + 1]
        : [spreadStartPage];
  }

  /// משתמש בכפולה חדה שכבר נשמרה, או מצטרף לרינדור שלה אם הוא בתהליך.
  Future<void> _renderSpreadPagesIntoCache(
    int spreadStartPage, {
    PdfPageRenderPriority priority = PdfPageRenderPriority.low,
  }) {
    if (_isSpreadCachedSharpEnough(spreadStartPage)) return Future.value();
    final running = _spreadRenders[spreadStartPage];
    if (running != null) {
      if (priority != PdfPageRenderPriority.high ||
          running.priority == PdfPageRenderPriority.high) {
        return running.future;
      }
      _spreadCancellationTokens[spreadStartPage]?.cancel();
    }
    final generation = _spreadCacheGeneration;
    final render = running == null
        ? _renderSpreadPagesNow(spreadStartPage, priority: priority)
        : running.future.then((_) async {
            if (!_isPdfGenerationCurrent(generation)) return;
            await _renderSpreadPagesNow(spreadStartPage, priority: priority);
          });
    _spreadRenders[spreadStartPage] = (future: render, priority: priority);
    render.whenComplete(() {
      if (identical(_spreadRenders[spreadStartPage]?.future, render)) {
        _spreadRenders.remove(spreadStartPage);
      }
    });
    return render;
  }

  Future<void> _renderSpreadPagesNow(
    int spreadStartPage, {
    required PdfPageRenderPriority priority,
  }) async {
    final controller = widget.tab.pdfViewerController;
    if (!controller.isReady || !_isPdfVisible) return;
    final document = controller.document;
    final generation = _spreadCacheGeneration;
    final pageNumbers = _pagesInSpread(spreadStartPage);
    if (pageNumbers.isEmpty) return;
    final renderScale = _requiredSpreadRenderScale(controller);
    final pages = [
      for (final number in pageNumbers) document.pages[number - 1],
    ];
    bool isCurrent() =>
        _isPdfGenerationCurrent(generation) &&
        controller.isReady &&
        identical(controller.document, document) &&
        _spreadPagesAreCurrent(document, pages) &&
        renderScale >= _requiredSpreadRenderScale(controller) &&
        (priority == PdfPageRenderPriority.high ||
            _isSpreadNeeded(spreadStartPage));
    if (!isCurrent()) return;
    final estimatedBytes = pages.fold<int>(
      0,
      (bytes, page) =>
          bytes +
          (page.width * renderScale).ceil() *
              (page.height * renderScale).ceil() *
              12,
    );
    final reservation = pdfSharedImageBudget.tryReserve(
      estimatedBytes,
      keepNeeded: priority != PdfPageRenderPriority.high,
    );
    if (reservation == null) return;
    final pageImages = <int, ui.Image>{};
    PdfPageRenderCancellationToken? activeToken;
    try {
      for (final page in pages) {
        if (!isCurrent()) return;
        final token = activeToken = page.createCancellationToken();
        _spreadCancellationTokens[spreadStartPage] = token;
        final pdfImage = await page.render(
          fullWidth: page.width * renderScale,
          fullHeight: page.height * renderScale,
          backgroundColor: AppColors.pageWhite.toARGB32(),
          flags: PdfPageRenderFlags.limitedImageCache,
          cancellationToken: token,
          priority: priority,
        );
        if (pdfImage == null) return;
        try {
          if (!isCurrent() || token.isCanceled) return;
          final image = await pdfImage.createImage();
          if (!isCurrent() || token.isCanceled) {
            image.dispose();
            return;
          }
          pageImages[page.pageNumber] = image;
        } finally {
          pdfImage.dispose();
        }
      }
      if (!isCurrent()) return;
      final entry = _PdfSpreadCacheEntry(
        document: document,
        pages: pages,
        pageImages: Map.of(pageImages),
        renderScale: renderScale,
        isNeeded: _isSpreadNeeded(spreadStartPage),
      );
      entry.budgetEntry = reservation.commit(
        isNeeded: entry.isNeeded,
        retainedBytes: pageImages.values.fold<int>(
          0,
          (bytes, image) => bytes + image.width * image.height * 8,
        ),
        onEvict: () {
          if (identical(_spreadCache[spreadStartPage], entry)) {
            _spreadCache.remove(spreadStartPage);
          }
          entry.dispose();
        },
      );
      if (entry.budgetEntry == null) return;
      _spreadCache.remove(spreadStartPage)?.dispose();
      _spreadCache[spreadStartPage] = entry;
      pageImages.clear();
    } catch (error, stackTrace) {
      debugPrint(
        'Spread pre-render failed for $spreadStartPage: $error\n$stackTrace',
      );
    } finally {
      if (identical(_spreadCancellationTokens[spreadStartPage], activeToken)) {
        _spreadCancellationTokens.remove(spreadStartPage);
      }
      _disposeImageMap(pageImages);
      reservation.dispose();
    }
  }

  double _requiredSpreadRenderScale(PdfViewerController controller) =>
      pdfSpreadPageRenderScale(
        zoom: controller.currentZoom,
        snapshotPixelRatio: pdfSpreadSnapshotPixelRatio(
          viewSize: controller.viewSize,
          devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
        ),
      );

  /// כפולה שמורה חדה מספיק לזום הנוכחי; אחרי הגדלת זום היא מרונדרת מחדש.
  bool _isSpreadCachedSharpEnough(int spreadStartPage) {
    final entry = _spreadCache[spreadStartPage];
    if (entry == null) return false;
    final controller = widget.tab.pdfViewerController;
    if (!controller.isReady ||
        !identical(controller.document, entry.document) ||
        !_spreadPagesAreCurrent(entry.document, entry.pages)) {
      _spreadCache.remove(spreadStartPage)?.dispose();
      return false;
    }
    final sharpEnough =
        entry.renderScale >= _requiredSpreadRenderScale(controller);
    entry.setNeeded(sharpEnough && _isSpreadNeeded(spreadStartPage));
    return sharpEnough;
  }

  bool _spreadPagesAreCurrent(PdfDocument document, List<PdfPage> pages) =>
      pages.every(
        (page) =>
            page.pageNumber <= document.pages.length &&
            identical(document.pages[page.pageNumber - 1], page),
      );

  bool _isSpreadNeeded(int spread) {
    final controller = widget.tab.pdfViewerController;
    if (!_isPdfVisible || !_isBookViewModeActive() || !controller.isReady) {
      return false;
    }
    final current = _spreadStartPageFor(controller.pageNumber ?? 1);
    return (spread - current).abs() <= _kSpreadKeepRange ||
        (_inFlightAnimationTarget != null &&
            spread == _spreadStartPageFor(_inFlightAnimationTarget!)) ||
        (_interactiveTargetPage != null &&
            spread == _spreadStartPageFor(_interactiveTargetPage!));
  }

  void _disposeImageMap(Map<int, ui.Image> images) {
    for (final image in images.values) {
      image.dispose();
    }
    images.clear();
  }

  /// מרכיב צילום חלון מתמונות חדות ועדכניות, במטריצת יעד הניווט.
  Future<ui.Image?> _composeCachedSpreadSnapshot(
    int spreadStartPage, {
    int? focusPage,
    required ({ui.Image image, Size viewportLogicalSize}) sourceSnapshot,
  }) async {
    if (!_isSpreadCachedSharpEnough(spreadStartPage)) return null;
    final entry = _spreadCache[spreadStartPage];
    if (entry == null || entry.pageImages.isEmpty) return null;

    final controller = widget.tab.pdfViewerController;
    if (!controller.isReady) return null;
    final generation = _spreadCacheGeneration;
    final sourceMatrix = controller.value.clone();

    final layout = controller.layout;
    final pageLayouts = layout.pageLayouts;
    final viewSize = controller.viewSize;
    if (viewSize.width <= 0 || viewSize.height <= 0) return null;

    final newSpreadRect = _spreadRectForPageLayout(layout, spreadStartPage);
    if (newSpreadRect == null) return null;

    // אותה מטריצת יעד כמו בניווט, כדי שהצילום והצפיין יציגו באותו מקום.
    final currentSpreadRect = _currentSpreadRect(controller);
    final zoom = sourceMatrix.zoom;

    final targetCenterY =
        currentSpreadRect != null &&
            currentSpreadRect.height > 0 &&
            newSpreadRect.height > 0
        ? spreadTargetCenterY(
            currentSpreadRect: currentSpreadRect,
            newSpreadRect: newSpreadRect,
            visibleRect: controller.visibleRect,
          )
        : newSpreadRect.center.dy;

    final targetMatrix = _clampMatrixToSpread(
      matrix: controller.calcMatrixFor(
        Offset(
          _spreadTargetCenterX(
            controller,
            newSpreadRect,
            focusPage ?? spreadStartPage,
          ),
          targetCenterY,
        ),
        zoom: zoom,
        viewSize: viewSize,
      ),
      viewSize: viewSize,
      layout: layout,
      controller: controller,
      spreadStartPage: spreadStartPage,
    );

    final width = sourceSnapshot.image.width;
    final height = sourceSnapshot.image.height;
    final viewportSize = sourceSnapshot.viewportLogicalSize;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    // הצילומים מכסים את אותה שכבה, אבל הצפיין אינו מצייר בתעלת הגלילה.
    final canvasRect = Offset.zero & viewSize;
    canvas.scale(width / viewportSize.width, height / viewportSize.height);
    canvas.clipRect(canvasRect, doAntiAlias: false);

    // רק תוכן העמודים עובר את מסנן המצב הכהה, כמו בצפיין החי.
    final brightness = Theme.of(context).brightness;

    canvas.drawRect(canvasRect, Paint()..color = _pdfViewerBgColor());

    // צל העמוד וציור העמודים במרחב המסמך — בדיוק כפי ש-pdfrx עושה, כך
    // שהטשטוש וההיסט מתקנים את עצמם לפי הזום.
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..colorFilter = pdfPageColorFilter(brightness);
    final shadowPaint = _pageDropShadow.toPaint()..style = PaintingStyle.fill;
    canvas.save();
    canvas.transform(targetMatrix.storage);
    for (final pageNum in entry.pageImages.keys) {
      final pageIdx = pageNum - 1;
      if (pageIdx < 0 || pageIdx >= pageLayouts.length) continue;

      final pageDocRect = pageLayouts[pageIdx];
      canvas.drawRect(
        pageDocRect
            .translate(_pageDropShadow.offset.dx, _pageDropShadow.offset.dy)
            .inflate(_pageDropShadow.spreadRadius),
        shadowPaint,
      );

      final pageImage = entry.pageImages[pageNum]!;
      canvas.drawImageRect(
        pageImage,
        Rect.fromLTWH(
          0,
          0,
          pageImage.width.toDouble(),
          pageImage.height.toDouble(),
        ),
        pageDocRect,
        paint,
      );
    }
    canvas.restore();

    final spreadViewportRect = MatrixUtils.transformRect(
      targetMatrix,
      newSpreadRect,
    ).intersect(canvasRect);
    if (spreadViewportRect.width > 0 && spreadViewportRect.height > 0) {
      _BookViewViewportMaskPainter(
        spreadViewportRect,
        color: pdfPageColor(brightness),
      ).paint(canvas, viewSize);
    }

    // קישוט עובי הספר — בלעדיו הוא "צץ" רק בסיום האנימציה, ועובי הערימות
    // המשתנה בין הזוגות נקרא כקפיצה של עומק.
    final decorationPages = _currentSpreadPages(
      controller,
      viewSize,
      matrix: targetMatrix,
      spreadStartPageOverride: spreadStartPage,
    );
    if (decorationPages.isNotEmpty) {
      final colorScheme = Theme.of(context).colorScheme;
      _BookSpreadPainter(
        pages: decorationPages,
        pageEdgeColor: colorScheme.outlineVariant,
        stackColor: colorScheme.surfaceContainerHighest,
        stackShadowColor: colorScheme.shadow.withValues(alpha: 0.18),
        spineColor: colorScheme.outline.withValues(alpha: 0.28),
      ).paint(canvas, viewSize);
    }

    final picture = recorder.endRecording();
    entry.budgetEntry?.touch(isPinned: true);
    try {
      final snapshot = await _createBudgetedSnapshot(
        width,
        height,
        () => picture.toImage(width, height),
      );
      if (!_isPdfGenerationCurrent(generation) ||
          !controller.isReady ||
          !identical(_spreadCache[spreadStartPage], entry) ||
          !identical(controller.layout, layout) ||
          controller.viewSize != viewSize ||
          controller.value != sourceMatrix ||
          !_isSpreadCachedSharpEnough(spreadStartPage)) {
        _disposeBudgetedSnapshot(snapshot);
        return null;
      }
      return snapshot;
    } finally {
      picture.dispose();
      entry.budgetEntry?.touch(isPinned: false);
    }
  }

  /// מתזמן כפולות סמוכות פעם אחת לכל מיקום, תוך שחרור עבודה שהתיישנה.
  void _schedulePrerenderForAdjacentSpreads() {
    if (!_isPdfVisible || !_isBookViewModeActive()) return;
    final controller = widget.tab.pdfViewerController;
    if (!controller.isReady) return;

    final currentPage = controller.pageNumber ?? 1;
    final currentSpread = _spreadStartPageFor(currentPage);
    _evictUnneededSpreadCache();

    if (_lastPrerenderTriggeredSpread == currentSpread &&
        _isSpreadCachedSharpEnough(currentSpread)) {
      return;
    }
    _lastPrerenderTriggeredSpread = currentSpread;

    // לפי תחילת הכפולה בפועל: עם עמוד שער ±2 מהכפולה הראשונה אינו תחילת כפולה.
    final next = pdfNextSpreadFocusPage(
      currentSpread,
      controller.pageCount,
      coverPage: _hasCoverPage(),
    );
    final previousLastPage = pdfPreviousSpreadFocusPage(
      currentSpread,
      coverPage: _hasCoverPage(),
    );
    final previous = previousLastPage == null
        ? null
        : _spreadStartPageFor(previousLastPage);
    // התור סדרתי: הכפולה בכיוון הקריאה קודמת. הנוכחית אחרונה — מקור הדפדוף
    // נלכד מהצפיין החי, והיא נדרשת רק כיעד של דפדוף חזרה.
    final forward = _lastTurnDirection == _BookPageTurnDirection.previous
        ? previous
        : next;
    final backward = forward == next ? previous : next;
    for (final spread in [forward, backward, currentSpread]) {
      if (spread != null) _enqueueSpreadPrerender(spread);
    }
  }

  /// מוסיף כפולה לתור הסדרתי. בעת הביצוע (שעשוי להתעכב מאחורי כפולות
  /// קודמות) הרלוונטיות נבדקת שוב — אם המשתמש כבר דפדף הלאה, מדלגים.
  void _enqueueSpreadPrerender(int spread) {
    final generation = _spreadCacheGeneration;
    final request = (generation, spread);
    if (!_queuedSpreadPrerenders.add(request)) return;
    _spreadPrerenderQueue = _spreadPrerenderQueue
        .then((_) async {
          // הבעלות נשארת עד סוף הרינדור, ולא רק בזמן ההמתנה בתור.
          try {
            if (!mounted ||
                !_isPdfVisible ||
                generation != _spreadCacheGeneration ||
                !_isBookViewModeActive()) {
              return;
            }
            final controller = widget.tab.pdfViewerController;
            if (!controller.isReady) return;
            final currentSpread = _spreadStartPageFor(
              controller.pageNumber ?? 1,
            );
            if ((spread - currentSpread).abs() > _kSpreadKeepRange) return;
            await _renderSpreadPagesIntoCache(spread);
          } finally {
            _queuedSpreadPrerenders.remove(request);
          }
        })
        .catchError((Object e, StackTrace s) {
          _queuedSpreadPrerenders.remove(request);
          debugPrint('Spread pre-render queue error for $spread: $e\n$s');
        });
  }

  void _evictUnneededSpreadCache() {
    for (final render in _spreadRenders.entries) {
      if (render.value.priority != PdfPageRenderPriority.high &&
          !_isSpreadNeeded(render.key)) {
        _spreadCancellationTokens[render.key]?.cancel();
      }
    }
    if (_spreadCache.isEmpty) return;
    final controller = widget.tab.pdfViewerController;
    final requiredScale = _requiredSpreadRenderScale(controller);
    final toRemove = <int>[];
    for (final cached in _spreadCache.entries) {
      final entry = cached.value;
      if (!_isSpreadNeeded(cached.key) ||
          !identical(controller.document, entry.document) ||
          !_spreadPagesAreCurrent(entry.document, entry.pages)) {
        toRemove.add(cached.key);
      } else {
        entry.setNeeded(entry.renderScale >= requiredScale);
      }
    }
    for (final spread in toRemove) {
      _spreadCache.remove(spread)?.dispose();
    }
  }

  void _disposeAllSpreadCache() {
    _spreadCacheGeneration++;
    for (final entry in _spreadCache.values) {
      entry.dispose();
    }
    _spreadCache.clear();
    for (final token in _spreadCancellationTokens.values) {
      token.cancel();
    }
    _spreadCancellationTokens.clear();
    _spreadRenders.clear();
    _queuedSpreadPrerenders.clear();
    _lastPrerenderTriggeredSpread = null;
    _lastInitiatedTargetPage = null;
    _inFlightAnimationTarget = null;
  }

  Future<void> _animateBookPageTurn({
    required int targetPage,
    required _BookPageTurnDirection direction,
  }) async {
    final generation = _spreadCacheGeneration;
    if (!_isPdfGenerationCurrent(generation) ||
        !widget.tab.pdfViewerController.isReady) {
      return;
    }

    if (_isBookViewModeActive() &&
        (_pageTurnController.isAnimating || _isPageTurnInProgress)) {
      // Animation in flight: queue FIFO. Must run BEFORE the same-page check —
      // controller.pageNumber lags mid-flight and would swallow a reverse turn.
      _pendingPageTurns.add(
        _PendingBookPageTurn(targetPage: targetPage, direction: direction),
      );
      return;
    }

    final currentPage = widget.tab.pdfViewerController.pageNumber ?? 1;
    if (targetPage == currentPage) {
      return;
    }

    if (!_isBookViewModeActive()) {
      await _goToPageWithSpreadLock(targetPage);
      return;
    }

    // Set the flag BEFORE any goToPage call so that the normalizeMatrix
    // callback is disabled for the entire duration. Without this, when
    // currentSpreadViewportRect is null (layout not ready during progressive
    // loading), goToPage hangs because normalization keeps fighting it.
    _isPageTurnInProgress = true;
    _inFlightAnimationTarget = targetPage;
    _lastTurnDirection = direction;

    try {
      final currentSpreadViewportRect = _currentSpreadViewportRect(
        widget.tab.pdfViewerController,
      );

      if (currentSpreadViewportRect == null) {
        await _goToPageWithSpreadLock(targetPage);
        return;
      }

      final captureResult = await _capturePdfViewportSnapshot();

      if (!_isPdfGenerationCurrent(generation)) {
        _disposeBudgetedSnapshot(captureResult?.image);
        return;
      }
      if (captureResult == null) {
        await _goToPageWithSpreadLock(targetPage);
        return;
      }

      // Reset to 0 before setState so that when the AnimatedBuilder first
      // paints the overlay it uses progress=0 (full snapshot, no hole).
      // Without this, a previous completed animation leaves the controller
      // at 1.0, punching a full-spread hole in the snapshot and exposing
      // the loading tiles underneath before the animation even starts.
      _pageTurnController.reset();
      final transition = _BookPageTurnTransition(
        direction: direction,
        viewportRect: currentSpreadViewportRect,
        viewportLogicalSize: captureResult.viewportLogicalSize,
      );
      _updatePageTurnUi(() {
        _disposePageTurnSnapshot();
        _pageTurnSnapshot = captureResult.image;
        _pageTurnTransition = transition;
      });

      // Wait for the overlay frame to actually paint before jumping to the
      // new page. Without this, goToPage fires while the snapshot is still
      // scheduled (not yet on screen) and the new PDF tiles appear
      // underneath a blank overlay.
      await WidgetsBinding.instance.endOfFrame;
      if (!_isPdfGenerationCurrent(generation)) return;

      final targetSpreadStartPage = _spreadStartPageFor(targetPage);
      // יעד חסר או שנשמר בזום נמוך יותר מרונדר בעדיפות של פעולת המשתמש.
      if (!_isSpreadCachedSharpEnough(targetSpreadStartPage)) {
        await _renderSpreadPagesIntoCache(
          targetSpreadStartPage,
          priority: PdfPageRenderPriority.high,
        );
        if (!_isPdfGenerationCurrent(generation)) return;
      }
      final composed = await _composeCachedSpreadSnapshot(
        targetSpreadStartPage,
        focusPage: targetPage,
        sourceSnapshot: captureResult,
      );
      if (!_isPdfGenerationCurrent(generation)) {
        _disposeBudgetedSnapshot(composed);
        return;
      }

      if (composed != null) {
        _updatePageTurnUi(() {
          _disposeBudgetedSnapshot(_pageTurnTargetSnapshot);
          _pageTurnTargetSnapshot = composed;
        });
        await WidgetsBinding.instance.endOfFrame;
        if (!_isPdfGenerationCurrent(generation)) return;

        // הצילום מכסה את הניווט; הדפדוף הבא ממתין גם לנחיתה בצפיין החי.
        final navigationFuture = _goToPageWithSpreadLock(
          targetPage,
          duration: Duration.zero,
        ).catchError((Object _) {});

        // הקלט יכול לשנות את התור בזמן הכנת התמונה וההמתנה לפריים.
        _pageTurnController.duration = pdfQueuedPageTurnDuration(
          AppMotion.pageTurn,
          _pendingPageTurns.length,
          reduced: mounted && AppMotion.reduced(context),
        );
        await _pageTurnController.forward(from: 0);
        await navigationFuture;
      } else {
        // הרינדור נכשל או בוטל — חוזרים לזרימה הסדרתית מהצפיין החי.
        if (!await _goToPageAndCaptureTarget(targetPage)) return;

        _pageTurnController.duration = pdfQueuedPageTurnDuration(
          AppMotion.pageTurn,
          _pendingPageTurns.length,
          reduced: mounted && AppMotion.reduced(context),
        );
        await _pageTurnController.forward(from: 0);
      }
    } finally {
      if (generation == _spreadCacheGeneration) {
        _isPageTurnInProgress = false;
        _inFlightAnimationTarget = null;
        if (mounted) {
          _updatePageTurnUi(_clearPageTurnOverlay);
        } else {
          _clearPageTurnOverlay();
        }
        await _processPendingPageTurnIfNeeded();
      }
    }
  }

  /// שומר את בחירת המפרשים פר-ספר (תמיד, ללא תלות ב-enablePerBookSettings),
  /// כדי שתיטען בכל פתיחה. בחירה ריקה נשמרת אף היא (המשתמש ביטל את הכל).
  Future<void> _saveActiveCommentators() async {
    final settings = PdfBookPerBookSettings(
      activeCommentators: List.from(widget.tab.activeCommentators),
    );
    await settings.save(widget.tab.book);
  }

  /// קאש של הגדרות לפי-ספר לאורך חיי המסך. נטען פעם אחת ומשותף לכל
  /// מוקדי הפתיחה (מצב תצוגה, מפרשים פעילים, zoom) כדי למנוע 3 קריאות
  /// קובץ כפולות בכל פתיחת PDF.
  Future<PdfBookPerBookSettings?>? _perBookSettingsFuture;

  Future<PdfBookPerBookSettings?> _loadPerBookSettings() {
    return _perBookSettingsFuture ??= PdfBookPerBookSettings.load(
      widget.tab.book,
    );
  }

  /// טוען את בחירת המפרשים השמורה פר-ספר (תמיד, ללא תלות ב-enablePerBookSettings).
  late final Future<void> _initialCommentators = _loadActiveCommentators();

  Future<void> _loadActiveCommentators() async {
    final initialSelection = Set.of(widget.tab.activeCommentators);
    final settings = await _loadPerBookSettings();
    if (mounted &&
        settings?.activeCommentators != null &&
        setEquals(initialSelection, widget.tab.activeCommentators)) {
      widget.tab.activeCommentators.clear();
      widget.tab.activeCommentators.addAll(settings!.activeCommentators!);
    }
  }

  /// בוחר אוטומטית את מפרשי ברירת המחדל של הספר בפתיחה (כמו בכרטיסיית הטקסט),
  /// כל עוד אין בחירה פר-ספר שמורה ואין מפרשים פעילים. [available] = המפרשים
  /// הזמינים מתוך ה-links של הספר.
  Future<void> _applyDefaultCommentatorsIfNeeded(List<String> available) async {
    if (available.isEmpty || widget.tab.activeCommentators.isNotEmpty) return;

    final settings = await _loadPerBookSettings();
    final selection = await DefaultCommentators.resolveAutoSelection(
      widget.tab.book,
      availableCommentators: available,
      savedSelection: settings?.activeCommentators,
    );
    if (!mounted ||
        selection == null ||
        widget.tab.activeCommentators.isNotEmpty) {
      return;
    }
    setState(() => widget.tab.activeCommentators.addAll(selection));
  }

  // סגירה ידנית או פתיחה אוטומטית מונעות פתיחה מאוחרת באותה טעינה.
  bool _didAutoOpenCommentary = false;
  Set<String>? _availableCommentatorsForAutoOpen;
  Future<void>? _autoOpenAvailabilityLoad;

  bool get _mayResolveAutoOpen {
    if (!mounted ||
        _didAutoOpenCommentary ||
        widget.tab.activeCommentators.isEmpty ||
        !context.read<SettingsBloc>().state.defaultCommentaryOpen) {
      return false;
    }
    final state = _bloc.state;
    return state is! PdfBookLoaded || !state.showRightPane;
  }

  Future<void> _resolveAutoOpenAvailability(
    TextBook textBook,
    List<otz_links.Link> links,
    List<otz_links.LinkTargetSummary>? summaryTargets,
  ) async {
    final visibility = await PdfCommentaryVisibility.current();
    if (!_mayResolveAutoOpen) return;
    final available = {
      for (final link in links)
        if (LinkTypes.isDependentTextLink(link.connectionType) &&
            visibility.allowsLink(link))
          utils.getTitleFromPath(link.path2),
      if (summaryTargets != null)
        for (final target in summaryTargets)
          if (LinkTypes.isDependentTextLink(target.connectionType) &&
              visibility.allowsSummary(target, textBook.source))
            utils.getTitleFromPath(target.targetTitle),
    };
    // סיכום המסד אינו כולל קישורי משתמש שמחוץ לחלון הטעון.
    if (summaryTargets != null &&
        !widget.tab.activeCommentators.any(available.contains)) {
      final userTargets = await loadResolvedUserCommentatorTargets(
        bookTitle: textBook.title,
        bookCategoryId: textBook.categoryId,
        source: textBook.source,
      );
      if (!_mayResolveAutoOpen) return;
      for (final target in userTargets) {
        final title = utils.getTitleFromPath(target.title);
        if (visibility.allowsTarget(title, target.source, target.categoryId)) {
          available.add(title);
        }
      }
    }
    _availableCommentatorsForAutoOpen = available;
    _maybeAutoOpenCommentaryPane();
  }

  /// ההכרעה ממתינה גם לזמינות המפרשים וגם ל־PdfBookLoaded, שמטפל בפתיחה.
  void _maybeAutoOpenCommentaryPane() {
    if (!mounted) return;
    final pdfState = _bloc.state;
    final available = _availableCommentatorsForAutoOpen;
    if (pdfState is! PdfBookLoaded || available == null) return;
    _availableCommentatorsForAutoOpen = null;
    if (!shouldAutoOpenCommentaryPane(
      settingEnabled: context.read<SettingsBloc>().state.defaultCommentaryOpen,
      isSupportedMode: true,
      selectedCommentators: widget.tab.activeCommentators,
      availableCommentators: available,
      alreadyAutoOpened: _didAutoOpenCommentary,
      paneAlreadyOpen: pdfState.showRightPane,
    )) {
      return;
    }
    _didAutoOpenCommentary = true;
    _setRightPaneVisibility(true);
    // פתיחה אוטומטית נחשבת כ"שימוש במפרשים" — מדכאת את טיפ "כדאי לפתוח מפרשים".
    _recordCommentaryOpenedIfNeeded();
  }

  Future<void> _loadCommentatorGroups(
    Set<String> commentatorsSet, {
    required TextBook textBook,
    required List<otz_links.Link> loadedLinks,
    List<otz_links.LinkTargetSummary>? summaryTargets,
    Map<String, BookSource> sourceByTitle = const {},
  }) async {
    _commentatorGroupTitles = Set.unmodifiable(commentatorsSet);
    _commentatorGroupSources = Map.unmodifiable(sourceByTitle);
    // ודא שבחירה שמורה הוחלה לפני קביעת ברירת מחדל והפתיחה האוטומטית.
    await _initialCommentators;
    if (!mounted) return;
    final commentators = commentatorsSet.toList();
    await _applyDefaultCommentatorsIfNeeded(commentators);
    if (!mounted) return;
    if (_mayResolveAutoOpen) {
      unawaited(
        _autoOpenAvailabilityLoad ??=
            _resolveAutoOpenAvailability(
              textBook,
              loadedLinks,
              summaryTargets,
            ).onError<Object>((error, stackTrace) {
              debugPrint(
                'Failed to resolve PDF commentary availability: $error',
              );
            }),
      );
    }
    await _refreshCommentatorGroups();
  }

  Future<void> _refreshCommentatorGroups() async {
    final generation = ++_commentatorGroupsLoadGeneration;
    final commentators = _commentatorGroupTitles.toList();
    final sourceByTitle = _commentatorGroupSources;
    final baseCommentators = await DefaultCommentators.getBaseCommentators(
      widget.tab.book,
    );
    if (!mounted || generation != _commentatorGroupsLoadGeneration) return;
    final groups = await groupCommentatorsByEra(
      commentators,
      sortOrder: context.read<SettingsBloc>().state.bookSortOrder,
      source: widget.tab.book.source,
      sourceByTitle: sourceByTitle,
      baseCommentators: baseCommentators,
    );
    if (!mounted || generation != _commentatorGroupsLoadGeneration) return;
    setState(() {
      _commentatorGroups = groups;
    });
  }

  /// טוען את ה-outline ואת ה-titles ברקע, מבלי לחסום את onViewerReady.
  /// outline נטען ראשון כי resolve של titles ו-line-numbers נסמך עליו.
  /// בסוף נשלח DocumentReady שני עם ה-outline כדי לעדכן את ה-state.
  Future<void> _loadOutlineAndTitlesInBackground({
    required PdfDocument document,
    required PdfDocumentRef documentRef,
    required int targetPage,
    required int totalPages,
  }) async {
    try {
      final outline = await document.loadOutline();
      if (!mounted) return;
      widget.tab.outline.value = outline;
      unawaited(_loadChapterStarts());
      _bloc.add(
        pdf_events.DocumentReady(
          documentRef: documentRef,
          outline: outline,
          totalPages: totalPages,
        ),
      );
    } catch (e, stackTrace) {
      debugPrint('❌ Failed to load PDF outline: $e\n$stackTrace');
    }

    // אם המשתמש כבר ניווט מ-targetPage לעמוד אחר לפני שטעינת ה-outline
    // הסתיימה, אין טעם לכתוב metadata של עמוד ישן — `_onPdfViewerControllerUpdate`
    // כבר טיפל בעמוד החדש, ועדכון נוסף ידרוס אותו.
    if (!mounted || !_isPageStillCurrent(targetPage)) return;
    final titles = _titlesForPage(targetPage);
    widget.tab.currentTitle.value = titles.display;
    final resolved = await _resolveTextLineNumberForPage(
      targetPage,
      resolvedTitle: titles.single,
    );
    if (!mounted || !_isPageStillCurrent(targetPage)) return;
    widget.tab.currentTextLineNumber = resolved.start;
    widget.tab.currentTextLineNumberEnd = resolved.end;
    widget.tab.currentTextLinePageNumber = resolved.mapped ? targetPage : null;
    unawaited(_refreshLinksWindow());
    _pageDataRevision.value++;
  }

  Future<void> _loadChapterStarts() async {
    if (_chapterStartsRequested || !isTalmudBavliBook(widget.tab.book)) {
      return;
    }
    _chapterStartsRequested = true;
    try {
      final starts = await loadPdfChapterStarts(
        widget.tab.book,
        outline: widget.tab.outline.value,
      );
      if (mounted) _chapterStarts.value = starts;
    } catch (e, stackTrace) {
      debugPrint('❌ Failed to load PDF chapters: $e\n$stackTrace');
    }
  }

  /// ה-outline לחלונית הניווט, מקובץ לפי פרקים. נשמר בין בניות כי OutlineView
  /// שומר את מצב ההרחבה לפי זהות הצמתים.
  List<PdfOutlineNode>? _navigationOutline(List<PdfOutlineNode>? outline) {
    final chapters = _chapterStarts.value;
    if (outline == null || chapters.isEmpty) return outline;
    if (!identical(outline, _groupedOutlineSource) ||
        !identical(chapters, _groupedOutlineChapters)) {
      _groupedOutlineSource = outline;
      _groupedOutlineChapters = chapters;
      _groupedOutline = groupPdfOutlineByChapters(outline, chapters);
    }
    return _groupedOutline;
  }

  /// בודק אם [page] עדיין רלוונטי — האם המשתמש לא ניווט הלאה.
  /// במצב ספר ההשוואה ברמת ה-spread (עמוד 3 נחשב כ-spread שמתחיל ב-2).
  bool _isPageStillCurrent(int page) {
    final controller = widget.tab.pdfViewerController;
    final viewerPage = controller.isReady
        ? (controller.pageNumber ?? widget.tab.pageNumber)
        : widget.tab.pageNumber;
    if (_isBookViewModeActive()) {
      return _spreadStartPageFor(page) == _spreadStartPageFor(viewerPage);
    }
    return page == viewerPage;
  }

  Future<void> _loadPdfHeadingsAndLinks() async {
    final bookTitle = widget.tab.book.title;
    final categoryId = widget.tab.book.categoryId;
    final filePath = widget.tab.book.filePath;

    try {
      // טעינת headings מה-DB
      final headings = await PdfHeadings.loadFromDatabase(
        bookTitle,
        categoryId: categoryId,
        filePath: filePath,
        preferSource: widget.tab.book.source,
      );
      if (!mounted) return;
      if (headings != null) {
        widget.tab.pdfHeadings = headings;
      }

      // טעינת links: לספרי מסד נטענים רק סיכום מפרשים קל + חלון קישורים
      // סביב המיקום הנוכחי (ראה PdfLinksWindowPolicy); לספרים אחרים נשמרת
      // הטעינה המלאה.
      final library = await DataRepository.instance.library;
      if (!mounted) return;

      final textBook =
          library.getCompanionBook(widget.tab.book, TextBook) as TextBook?;
      _hasCompanionTextBook = textBook != null;

      if (textBook != null) {
        final provider = LibraryProviderManager.instance.getProviderForBook(
          textBook.title,
          categoryId: textBook.categoryId,
          fileType: textBook.fileType ?? 'txt',
        );
        if ((provider is DatabaseLibraryProvider ||
                textBook.source.isAttached) &&
            textBook.categoryId != null) {
          _linksTextBook = textBook;
        } else {
          final loadedLinks = await textBook.links
            ..sort((a, b) => a.index1.compareTo(b.index1));
          if (!mounted) return;
          widget.tab.setLinksForSource(loadedLinks, sourceBook: textBook);
          widget.tab.linksAreComplete = true;
          CommentaryService.preloadEras(
            loadedLinks
                .where((l) => !LinkTypes.isDependentTextLink(l.connectionType))
                .map((l) => utils.getTitleFromPath(l.path2)),
          );
          final commentators = {
            for (final link in loadedLinks)
              if (LinkTypes.isDependentTextLink(link.connectionType))
                utils.getTitleFromPath(link.path2),
          };
          _bookHasCommentaryLinks = commentators.isNotEmpty;
          await _loadCommentatorGroups(
            commentators,
            textBook: textBook,
            loadedLinks: loadedLinks,
            sourceByTitle: {
              for (final link in loadedLinks)
                utils.getTitleFromPath(link.path2): link.targetSource,
            },
          );
        }
      }

      final currentPage = widget.tab.pdfViewerController.isReady
          ? (widget.tab.pdfViewerController.pageNumber ?? widget.tab.pageNumber)
          : widget.tab.pageNumber;
      final session = _pdfDocumentSession;
      final currentTitles = _titlesForPage(currentPage);
      if (!mounted) return;
      widget.tab.currentTitle.value = currentTitles.display;
      final resolved = await _resolveTextLineNumberForPage(
        currentPage,
        resolvedTitle: currentTitles.single,
      );
      if (!mounted) return;
      if (session == _pdfDocumentSession &&
          widget.tab.pageNumber == currentPage) {
        widget.tab.currentTextLineNumber = resolved.start;
        widget.tab.currentTextLineNumberEnd = resolved.end;
        widget.tab.currentTextLinePageNumber = resolved.mapped
            ? currentPage
            : null;
        await _refreshLinksWindow();
        if (!mounted) return;
      }

      if (mounted) {
        _linksLoading = false;
        widget.tab.linksLoadingNotifier.value = false;
        _maybeRegisterPdfCommentaryOpportunity();
        setState(() {});
      }
    } catch (e, stackTrace) {
      debugPrint(
        '📚 [PDF-DEBUG] ERROR in _loadPdfHeadingsAndLinks: $e\n$stackTrace',
      );
      if (mounted) {
        _linksLoading = false;
        widget.tab.linksLoadingNotifier.value = false;
        setState(() {});
      }
    }
  }

  @override
  void dispose() {
    PluginHighlightRevealService.instance.removeListener(_revealHighlight);
    _highlights.dispose();
    _pdfFontReloadViewport.detach();
    _navPeek.dispose();
    _pdfNotesLoadGeneration++;
    _pdfNoteNavigationGeneration++;
    _pdfDocumentSession++;
    _personalNotesSubscription?.cancel();
    widget.tab.personalNoteNavigationRequests.removeListener(
      _onPersonalNoteNavigationRequested,
    );
    _pdfTextSelectionActions.releaseSelectedTextSnapshot();
    _pdfTextSelectionActions.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _nextFitIsPage.dispose();
    _trackpadFling.stop();
    _pageTurnController.stop(canceled: false);
    _stopContinuousScroll();
    _disposePageTurnSnapshot();
    _disposeAllSpreadCache();
    _thumbnailCache.dispose();
    _pendingPageTurns.clear();
    _pageTurnController.dispose();
    _pageTurnUi.dispose();
    textSearcher?.removeListener(_onTextSearcherUpdated);
    textSearcher?.dispose();
    textSearcher = null;
    _pageMetadataTimer?.cancel();
    _pageDataRevision.dispose();
    _chapterStarts.dispose();
    pdfController.removeListener(_onPdfViewerControllerUpdate);
    _leftPaneTabController?.removeListener(_leftPaneTabControllerListener);
    widget.tab.searchController.removeListener(_onSearchQueryChanged);
    widget.tab.showLeftPane.removeListener(_showLeftPaneListener);
    widget.tab.toggleNavPaneNotifier.removeListener(_toggleNavPaneListener);
    widget.tab.toggleCommentatorsPaneNotifier.removeListener(
      _toggleCommentatorsPaneListener,
    );
    widget.tab.toggleTextViewNotifier.removeListener(_toggleTextViewListener);
    _leftPaneTabController?.dispose();
    _bookmarksSub?.cancel();
    _searchHost.dispose();
    _openFilterRequest.dispose();
    _pageNumberNotifier.dispose();
    _pageEditRequests.dispose();
    _verticalCacheExtent.dispose();
    _handDragPointer.dispose();
    _searchFieldFocusNode.dispose();
    _navigationFieldFocusNode.dispose();
    _focusRepository.unregisterTabContentFocusRequester(widget.tab);
    _pdfViewFocusNode.dispose();
    _settingsSub.cancel();
    _libraryReloadSub?.cancel();
    _bloc.close();
    _openPdfFilterNotifier.dispose();

    // לא מוחקים את הקובץ הזמני - הוא משותף בין tabs
    // הקבצים יימחקו אוטומטית כשהמערכת תנקה את temp directory

    super.dispose();
  }

  Future<void> _resetPerBookSettings() async {
    _bloc.add(const pdf_events.ResetPerBookSettings());
    widget.tab.activeCommentators.clear();
    if (mounted) {
      UiSnack.show(PdfMessages.perBookSettingsReset);
    }
  }

  // מצב התצוגה האחרון שנצפה ב-BlocListener, לזיהוי מעבר בין מצבים.
  PdfLayoutMode? _lastObservedLayoutMode;
  int _lastComputedForPage = -1;

  /// פתרון מספר השורה והקישורים ניגש ל-DB — נדחה עד שהגלילה נרגעת.
  static const Duration _kPageMetadataDebounce = Duration(milliseconds: 150);
  Timer? _pageMetadataTimer;
  int? _initialPageNumber; // שמירת מספר העמוד ההתחלתי

  // pdfrx פותח טעינה מחדש באותו מפתח בעמוד ההתחלתי; onDocumentChanged כבר קבע את היעד.
  int? _initialViewerPage(PdfDocument document, PdfViewerController viewer) =>
      widget.tab.pendingPageJump ??
      _pdfFontReloadViewport.initialPage(document, viewer) ??
      _initialPageNumber;

  bool _linksLoading = true; // true עד שטעינת הקישורים מסתיימת

  /// טווח השורות והקישורים של העמוד הנוכחי השתנו — בונה מחדש רק את חלונית המפרשים.
  final _pageDataRevision = ValueNotifier<int>(0);

  // פרקי הש"ס לחלונית הניווט; tab.outline נשאר כמו בקובץ, כי מיפוי העמודים נשען עליו.
  final _chapterStarts = ValueNotifier<List<PdfChapterStart>>(const []);
  bool _chapterStartsRequested = false;
  List<PdfOutlineNode>? _groupedOutlineSource;
  List<PdfChapterStart>? _groupedOutlineChapters;
  List<PdfOutlineNode>? _groupedOutline;

  // מסלול חלון-הקישורים (ספרי מסד): tab.links מחזיק רק חלון שורות סביב
  // המיקום הנוכחי ומתרענן בדפדוף — ראה PdfLinksWindowPolicy.
  TextBook? _linksTextBook; // לא-null רק כשמסלול החלון פעיל
  int? _linksWindowStart; // 1-based, כולל
  int? _linksWindowEnd;
  int _linksWindowRequestId = 0;
  // החלון שבטעינה: שני מסלולי הפתיחה ביקשו אותו חלון פעמיים.
  ({int startLine, int endLine, Future<void> load})? _linksWindowPending;
  late final TextBookRepository _linksRepository =
      widget.linksRepository ??
      TextBookRepository(fileSystem: FileSystemData.instance);

  /// טוען חלון קישורים חדש אם הטווח הנוכחי מתקרב לקצה החלון הטעון.
  Future<void> _refreshLinksWindow() async {
    final textBook = _linksTextBook;
    if (textBook == null || widget.tab.linksAreComplete) return;
    final range = _getCurrentPdfLinesRange();
    if (range == null) return;

    final pending = _linksWindowPending;
    final window = PdfLinksWindowPolicy.nextWindow(
      rangeStart: range.startLine,
      rangeEnd: range.endLine,
      loadedStart: pending?.startLine ?? _linksWindowStart,
      loadedEnd: pending?.endLine ?? _linksWindowEnd,
    );
    if (window == null) return pending?.load;
    final load = _loadLinksWindow(textBook, window);
    _linksWindowPending = (
      startLine: window.startLine,
      endLine: window.endLine,
      load: load,
    );
    return load;
  }

  Future<void> _loadLinksWindow(
    TextBook textBook,
    ({int startLine, int endLine}) window,
  ) async {
    final requestId = ++_linksWindowRequestId;
    late final List<otz_links.Link> loaded;
    try {
      loaded = await _linksRepository.getBookLinksInRange(
        textBook,
        startIndex: window.startLine - 1,
        endIndex: window.endLine - 1,
      );
      if (!mounted ||
          requestId != _linksWindowRequestId ||
          widget.tab.linksAreComplete) {
        return;
      }
      // סיכום וקבוצות נשמרים יחד עם החלון הראשון; כשל משאיר את כולם לטעינה חוזרת.
      if (_linksWindowStart == null) {
        final summary = await DatabaseLibraryProvider.instance
            .getBookLinkTargetsSummary(
              textBook.title,
              textBook.categoryId!,
              source: textBook.source,
            );
        if (!mounted || requestId != _linksWindowRequestId || summary == null) {
          return;
        }
        CommentaryService.preloadEras({
          for (final target in summary.targets)
            if (!LinkTypes.isDependentTextLink(target.connectionType))
              utils.getTitleFromPath(target.targetTitle),
        });
        final commentators = {
          for (final target in summary.targets)
            if (LinkTypes.isDependentTextLink(target.connectionType))
              utils.getTitleFromPath(target.targetTitle),
        };
        _bookHasCommentaryLinks = commentators.isNotEmpty;
        await _loadCommentatorGroups(
          commentators,
          textBook: textBook,
          loadedLinks: loaded,
          summaryTargets: summary.targets,
          sourceByTitle: {
            for (final target in summary.targets)
              utils.getTitleFromPath(target.targetTitle): ?target.targetSource,
          },
        );
        if (!mounted ||
            requestId != _linksWindowRequestId ||
            widget.tab.linksAreComplete) {
          return;
        }
      }
    } catch (e, stackTrace) {
      debugPrint('Failed to load PDF links window: $e\n$stackTrace');
      return;
    } finally {
      if (requestId == _linksWindowRequestId) _linksWindowPending = null;
    }
    // הצרכנים (פאנל מפרשים, תפריט הקשר) מסתמכים על מיון לפי index1.
    loaded.sort((a, b) => a.index1.compareTo(b.index1));
    // דפדוף בזמן טעינה מוקדמת עשוי לצאת מהחלון הישן ולהצטרף לטעינה.
    final shownRange = _getCurrentPdfLinesRange();
    final shownRangeCovered =
        shownRange != null &&
        _linksWindowStart != null &&
        _linksWindowEnd != null &&
        shownRange.startLine >= _linksWindowStart! &&
        shownRange.endLine <= _linksWindowEnd!;
    widget.tab.setLinksForSource(loaded, sourceBook: textBook);
    _linksWindowStart = window.startLine;
    _linksWindowEnd = window.endLine;
    if (!shownRangeCovered) _pageDataRevision.value++;
    _maybeRegisterPdfCommentaryOpportunity();
  }

  void _onPdfViewerControllerUpdate() async {
    if (!widget.tab.pdfViewerController.isReady) return;
    _refreshVisiblePersonalNotePages();
    _updateNextFit();
    _updateVerticalCacheExtent();

    // Keep adjacent-spread pre-renders warm so page-turn animations can
    // open the cached snapshot instantly without waiting on goToPage + tile
    // loading. Cheap & idempotent — guarded by `_lastPrerenderTriggeredSpread`.
    _schedulePrerenderForAdjacentSpreads();

    final newZoom = widget.tab.pdfViewerController.value.zoom;
    // לפני Loaded זה ההתאמה-לרוחב הראשונית של pdfrx; כתיבתה דרסה את הזום
    // שנשמר בטאב לפני ש-LoadPerBookSettings הספיק לשחזר אותו.
    if (_bloc.state is PdfBookLoaded) widget.tab.savedZoom = newZoom;

    // Sync wheel/pinch zoom into BLoC so toolbar buttons start from the
    // current zoom, and show the zoom bar just like the toolbar buttons do.
    final currentState = _bloc.state;
    if (currentState is PdfBookLoaded &&
        (currentState.zoom - newZoom).abs() > 0.001) {
      _bloc.add(pdf_events.UpdateZoom(newZoom));
      _bloc.add(const pdf_events.SetShowZoomBar(true));
    }

    final newPage = widget.tab.pdfViewerController.pageNumber;
    if (newPage == null) return;

    if (_lastInitiatedTargetPage case final target?) {
      if (target == newPage ||
          (_isBookViewModeActive() &&
              _spreadStartPageFor(target) == _spreadStartPageFor(newPage))) {
        _lastInitiatedTargetPage = null;
      }
    }
    // אם זו הפעם הראשונה וה-pageNumber המקורי גדול מ-1, לא נעדכן
    // (כי אנחנו עדיין ממתינים לקפיצה לעמוד הנכון)
    if (_initialPageNumber != null && _initialPageNumber! > 1 && newPage == 1) {
      return; // לא נאפס כדי להמשיך לחסום
    }

    // בדפדוף עם צילום מוכן הניווט רץ במקביל לאנימציה, ולכן הכותרת הייתה
    // מתחלפת לפני שהדפים מתחלפים על המסך. נדחה לסיום האנימציה.
    if (_pageTurnTransition != null) {
      _pageTurnDeferredMetadataUpdate = true;
      return;
    }

    if (newPage == widget.tab.pageNumber) return;
    widget.tab.pageNumber = newPage;
    _lastComputedForPage = newPage;

    widget.tab.currentTitle.value = _titlesForPage(newPage).display;

    _pageMetadataTimer?.cancel();
    final session = _pdfDocumentSession;
    _pageMetadataTimer = Timer(
      _kPageMetadataDebounce,
      () => _resolvePageMetadata(newPage, session),
    );
  }

  Future<void> _resolvePageMetadata(int page, int session) async {
    bool isCurrent() =>
        mounted &&
        session == _pdfDocumentSession &&
        page == _lastComputedForPage;
    if (!isCurrent()) return;
    final tourCubit = context.read<TourCubit>();
    final titles = _titlesForPage(page);
    // ה-outline עשוי להגיע אחרי מעבר העמוד; מחשבים שוב כשהגלילה נרגעת.
    widget.tab.currentTitle.value = titles.display;
    final resolved = await _resolveTextLineNumberForPage(
      page,
      resolvedTitle: titles.single,
    );
    if (!isCurrent()) return;
    widget.tab.currentTextLineNumber = resolved.start;
    widget.tab.currentTextLineNumberEnd = resolved.end;
    widget.tab.currentTextLinePageNumber = resolved.mapped ? page : null;
    unawaited(_refreshLinksWindow());
    _maybeRegisterPdfCommentaryOpportunity();
    tourCubit.recordInteraction(
      TourInteraction(
        type: TourInteractionType.readerPositionChanged,
        primaryValue: widget.tab.title,
      ),
    );
    _pageDataRevision.value++;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    _brightness = Theme.of(context).brightness;

    return BlocProvider.value(
      value: _bloc,
      child: BlocListener<TabsBloc, TabsState>(
        // חסימה במקום אחד: לתצוגת ה-PDF יש עשרות מסלולים שמבקשים פוקוס
        // (ריחוף, גלגלת, טעינת מסמך), וכולם חטפו את המקלדת מהחלונית שנקראה.
        listenWhen: (previous, current) =>
            _isActivePane(previous) != _isActivePane(current),
        listener: (context, state) {
          _pdfViewFocusNode.canRequestFocus = _isActivePane(state);
          if (!_isActivePane(state)) _pdfTextSelectionActions.cancel();
        },
        child: BlocListener<TabsBloc, TabsState>(
          listenWhen: (previous, current) =>
              _isShown(previous) != _isShown(current),
          listener: (context, state) {
            if (!_isShown(state)) _releaseImagesWhileHidden();
            textSearcher?.isActive = _isPdfVisible;
            setState(() {});
          },
          child: BlocListener<PdfBookBloc, PdfBookState>(
            listener: _onBlocStateChanged,
            child: _buildContent(context),
          ),
        ),
      ),
    );
  }

  bool _isActivePane(TabsState state) =>
      identical(state.activePane, widget.tab);

  /// מוצג בטאב הנוכחי — גם כחלונית שאינה פעילה בטאב מפוצל.
  bool _isShown(TabsState state) {
    final current = state.currentTab;
    return current != null &&
        leafPanes(current).any((pane) => identical(pane, widget.tab));
  }

  bool get _isPdfVisible =>
      _isShown(context.read<TabsBloc>().state) &&
      _appLifecycleState != AppLifecycleState.hidden &&
      _appLifecycleState != AppLifecycleState.paused &&
      _appLifecycleState != AppLifecycleState.detached;

  bool _isPdfGenerationCurrent(int generation) =>
      mounted && _isPdfVisible && generation == _spreadCacheGeneration;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appLifecycleState = state;
    if (!_isPdfVisible) _releaseImagesWhileHidden();
    textSearcher?.isActive = _isPdfVisible;
    setState(() {});
  }

  @override
  void didHaveMemoryPressure() {
    _pdfTextSelectionActions.releaseSelectedTextSnapshot();
    _pageTurnController.stop(canceled: false);
    _abortInteractivePageTurn();
    _pendingPageTurns.clear();
    _disposeAllSpreadCache();
    _thumbnailCache.clear();
    textSearcher?.releaseCachedText();
    if (pdfController.isReady) {
      pdfController.releaseCachedResources(keepVisible: _isPdfVisible);
    }
    pdfSharedImageBudget.clear();
  }

  void _releaseImagesWhileHidden() {
    _pdfTextSelectionActions.cancel();
    _pdfTextSelectionActions.releaseSelectedTextSnapshot();
    _trackpadFling.stop();
    _scrollPhysicsProvider.stop();
    _stopContinuousScroll();
    _pageTurnController.stop(canceled: false);
    _abortInteractivePageTurn();
    _pendingPageTurns.clear();
    _disposeAllSpreadCache();
    _thumbnailCache.clear();
    textSearcher?.isActive = false;
    textSearcher?.releaseCachedText();
    if (pdfController.isReady) {
      pdfController.releaseCachedResources(keepVisible: false);
    }
  }

  void _onBlocStateChanged(BuildContext context, PdfBookState state) {
    if (state is PdfBookLoaded) _maybeAutoOpenCommentaryPane();
    final mode = switch (state) {
      PdfBookInitial s => s.layoutMode,
      PdfBookLoading s => s.layoutMode,
      PdfBookLoaded s => s.layoutMode,
      _ => null,
    };
    if (mode == null) return;
    final previous = _lastObservedLayoutMode;
    _lastObservedLayoutMode = mode;
    if (shouldRecomputeLineRangeOnLayoutModeChange(previous, mode)) {
      _stopHorizontalScroll();
      _pageTurnController.stop(canceled: false);
      _abortInteractivePageTurn();
      _pendingPageTurns.clear();
      // ההיפוך משנה את הרכב הזוגות — ספריידים שרונדרו מראש כבר לא תקפים.
      _disposeAllSpreadCache();
      _recomputeTextLineRangeForCurrentPage();
    }
  }

  /// מחשב מחדש את הכותרת וטווח השורות של העמוד הנוכחי לפי מצב התצוגה הפעיל.
  /// נדרש אחרי מעבר בין מצבים, כי הטווח תלוי במצב (ספירייד מול עמוד יחיד)
  /// ואחרת טווח המפרשים המוצג נשאר של המצב הקודם.
  Future<void> _recomputeTextLineRangeForCurrentPage() async {
    final session = _pdfDocumentSession;
    final currentPage = widget.tab.pdfViewerController.isReady
        ? (widget.tab.pdfViewerController.pageNumber ?? widget.tab.pageNumber)
        : widget.tab.pageNumber;
    final titles = _titlesForPage(currentPage);
    if (!mounted) return;
    widget.tab.currentTitle.value = titles.display;
    final resolved = await _resolveTextLineNumberForPage(
      currentPage,
      resolvedTitle: titles.single,
    );
    if (!mounted ||
        session != _pdfDocumentSession ||
        widget.tab.pageNumber != currentPage) {
      return;
    }
    widget.tab.currentTextLineNumber = resolved.start;
    widget.tab.currentTextLineNumberEnd = resolved.end;
    widget.tab.currentTextLinePageNumber = resolved.mapped ? currentPage : null;
    unawaited(_refreshLinksWindow());
    _pageDataRevision.value++;
  }

  /// חיפוש-בתוך-ספר דרך ספק חיצוני (תוסף): זמין רק לספר עם זהות חיצונית
  /// שספק רשום עבורה. מחזיר null כשאין — ושדה החיפוש בסרגל ההתאמות מוסתר.
  Future<ExternalBookMatches?> Function(String query)?
  _externalMatchesProviderSearch() {
    final external = PluginBookIdentity.externalOf(widget.tab.book);
    if (external == null) return null;
    final service = PluginInBookSearchService.instance;
    if (!service.hasProvider(external.provider)) return null;
    return (query) => service.search(
      provider: external.provider,
      externalId: external.id,
      query: query,
    );
  }

  Widget _buildContent(BuildContext context) => PdfNavigationBackScope(
    bloc: _bloc,
    onBack: _returnToPreviousLocation,
    child: BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (previous, current) => previous.shortcuts != current.shortcuts,
      builder: (context, _) => _buildShortcutScope(context),
    ),
  );

  Widget _buildShortcutScope(BuildContext context) {
    final content = CallbackShortcuts(
      bindings: _configurableBindings(),
      child: Scaffold(
        body: AppTopBarLayout(
          children: [
            BlocSelector<PdfBookBloc, PdfBookState, bool>(
              bloc: _bloc,
              selector: (state) => state is PdfBookLoaded,
              builder: (context, loaded) => ListenableBuilder(
                // ההיסטוריה והמתאר: "קדימה" מופיע רק כשיש לאן להתקדם.
                listenable: Listenable.merge([
                  widget.tab.showLeftPane,
                  widget.tab.navigationHistory,
                  widget.tab.outline,
                ]),
                builder: (context, _) {
                  final showLeftPane = widget.tab.showLeftPane.value;
                  final isCompact = AppDensity.of(context).isCompact;
                  final touch = BarButton.isTouch(context);
                  return AppTopBar(
                    minCenterWidth: ReaderNavCenter.minTitleWidth,
                    // "קדימה" שאין לו מקום ליד "חזרה" עובר לתפריט "עוד ⋮" של
                    // פעולות הסיום, כמו שהיה לפני שעבר לצד "חזרה".
                    mergeFoldedIntoTrailingMenu: true,
                    // ...וגם כשלידו לא היה נשאר לשדה מספר הדף רוחב נגיעה:
                    // החיצים במרכז קודמים לשדה, והוא היה נדחק לאפס (#7665).
                    centerFitsBesideFoldable: widget.isInCombinedView
                        ? null
                        : (centerWidth) => ReaderNavCenter.afterTitleFits(
                            centerWidth,
                            kMinInteractiveDimension,
                            isCompact: isCompact,
                            touch: touch,
                          ),
                    leadingItems: [
                      AppTopBarItem(
                        widget: NavPanelToggleButton(
                          key: TourTargetsScope.enabledOf(context)
                              ? TourTargetKeys.of(context).pdfBookNavigation
                              : null,
                          isOpen: showLeftPane,
                          peek: _navPeek,
                          onToggle: () => _setLeftPaneVisibility(!showLeftPane),
                        ),
                      ),
                      AppTopBarItem(widget: _buildHistoryBackButton()),
                      ?_buildHistoryForwardItem(context, loaded: loaded),
                    ],
                    center: _buildPdfCenter(context),
                    trailingItems: [
                      AppTopBarItem(
                        flexible: true,
                        widget: _buildPdfActions(context),
                      ),
                    ],
                  );
                },
              ),
            ),
            // עמודי התאמה ממנוע חיפוש חיצוני (תוסף): סרגל ניווט בין המופעים.
            PdfExternalMatchesBar(
              tab: widget.tab,
              onNavigateToPage: _jumpToPage,
              onProviderSearch: _externalMatchesProviderSearch(),
            ),
            Expanded(
              child: BlocBuilder<PdfBookBloc, PdfBookState>(
                buildWhen: (prev, curr) {
                  if (prev is PdfBookLoaded && curr is PdfBookLoaded) {
                    return prev.showLeftPane != curr.showLeftPane ||
                        prev.sidebarWidth != curr.sidebarWidth ||
                        prev.showRightPane != curr.showRightPane ||
                        prev.rightPaneWidth != curr.rightPaneWidth;
                  }
                  return true;
                },
                builder: (context, state) {
                  final leftPaneWidth = state is PdfBookLoaded
                      ? state.sidebarWidth
                      : 300.0;
                  final rightPaneWidth = state is PdfBookLoaded
                      ? state.rightPaneWidth
                      : 300.0;
                  final showLeftPane = state is PdfBookLoaded
                      ? state.showLeftPane
                      : false;
                  final showRightPane = state is PdfBookLoaded
                      ? state.showRightPane
                      : false;
                  // כל חלונית מנוהלת בנפרד, כמו בספרי טקסט: חלונית הניווט
                  // (NavSidePanel) עוטפת את חלונית המפרשים, שעוטפת את הקורא.
                  return NavSidePanel(
                    peek: _navPeek,
                    maintainState: widget.tab.searchController.text.isNotEmpty,
                    isOpen:
                        showLeftPane &&
                        (!_isChoosingPersonalNotePoint ||
                            _leftPaneUsesPushLayout),
                    alignment: AlignmentDirectional.centerEnd,
                    paneWidth: leftPaneWidth,
                    minMainContentWidth: _kNavMinMainContentWidth,
                    onClose: () => _setLeftPaneVisibility(false),
                    isResizable: true,
                    minPaneWidth: SidePaneSpecs.pdfReaderNav.minPaneWidth,
                    maxPaneWidth: SidePaneSpecs.pdfReaderNav.maxPaneWidth,
                    autoHandleResponsiveVisibility: false,
                    onLayoutModeChanged: (usesPushLayout) {
                      if (_isChoosingPersonalNotePoint &&
                          _leftPaneUsesPushLayout != usesPushLayout) {
                        setState(
                          () => _leftPaneUsesPushLayout = usesPushLayout,
                        );
                      } else {
                        _leftPaneUsesPushLayout = usesPushLayout;
                      }
                    },
                    onPaneWidthChanged: (nextWidth) {
                      _openingNavPaneSizeDelegate.cancel();
                      _draggedLeftPaneWidth = nextWidth;
                    },
                    onPaneResizeEnd: () {
                      final current = _bloc.state;
                      final width = _draggedLeftPaneWidth;
                      _draggedLeftPaneWidth = null;
                      if (width != null) {
                        _bloc.add(pdf_events.UpdateSidebarWidth(width));
                      }
                      if (current is PdfBookLoaded) {
                        context.read<SettingsBloc>().add(
                          UpdateSidebarWidth(width ?? current.sidebarWidth),
                        );
                      }
                    },
                    paneContent: BlocSelector<TabsBloc, TabsState, bool>(
                      selector: _isActivePane,
                      builder: (context, isActivePane) =>
                          ValueListenableBuilder<bool>(
                            valueListenable: _navPeek,
                            builder: (context, peeking, _) {
                              final visible = showLeftPane || peeking;
                              return ExcludeFocus(
                                excluding: !visible || !isActivePane,
                                child: TickerMode(
                                  enabled: visible,
                                  child: _buildLeftPaneContent(visible),
                                ),
                              );
                            },
                          ),
                    ),
                    mainContent: AdaptiveSidePane(
                      isOpen:
                          showRightPane &&
                          (!_isChoosingPersonalNotePoint ||
                              _rightPaneUsesPushLayout),
                      alignment: AlignmentDirectional.centerStart,
                      paneWidth: rightPaneWidth,
                      minMainContentWidth:
                          SidePaneSpecs.pdfReaderCommentary.minMainContentWidth,
                      onClose: () => _setRightPaneVisibility(false),
                      isResizable: true,
                      minPaneWidth:
                          SidePaneSpecs.pdfReaderCommentary.minPaneWidth,
                      maxPaneWidth:
                          SidePaneSpecs.pdfReaderCommentary.maxPaneWidth,
                      autoHandleResponsiveVisibility: false,
                      onLayoutModeChanged: (usesPushLayout) {
                        if (_isChoosingPersonalNotePoint &&
                            _rightPaneUsesPushLayout != usesPushLayout) {
                          setState(
                            () => _rightPaneUsesPushLayout = usesPushLayout,
                          );
                        } else {
                          _rightPaneUsesPushLayout = usesPushLayout;
                        }
                      },
                      onPaneWidthChanged: (nextWidth) {
                        _draggedRightPaneWidth = nextWidth;
                      },
                      onPaneResizeEnd: () {
                        final current = _bloc.state;
                        final width = _draggedRightPaneWidth;
                        _draggedRightPaneWidth = null;
                        if (width != null) {
                          _bloc.add(pdf_events.UpdateRightPaneWidth(width));
                        }
                        if (current is PdfBookLoaded) {
                          context.read<SettingsBloc>().add(
                            UpdateCommentaryPaneWidth(
                              width ?? current.rightPaneWidth,
                            ),
                          );
                        }
                      },
                      paneContent: _buildRightPaneContent(),
                      mainContent: _buildReaderMainContent(),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (ShortcutHelper.shouldIgnoreWhileEditing(event)) {
          return KeyEventResult.ignored;
        }
        final shortcut = ShortcutValidator.getShortcutValue(
          ShortcutValidator.currentWindowSearchKey,
        );
        if (ShortcutHelper.matchesShortcut(event, shortcut ?? '')) {
          _ensureSearchTabIsActive();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: content,
    );
  }

  Widget _buildReaderMainContent() {
    return BlocListener<PdfBookBloc, PdfBookState>(
      listenWhen: (prev, curr) =>
          (prev is PdfBookError && !prev.autoRetry && curr is PdfBookLoading) ||
          (curr is PdfBookError &&
              curr.autoRetry &&
              !(prev is PdfBookError && prev.autoRetry)) ||
          (curr is PdfBookLoading && curr.book.path != _resolvedPdfPath),
      listener: (context, state) {
        if (state is PdfBookLoading) {
          final path = state.book.path;
          if (path != _resolvedPdfPath) {
            setState(() {
              _resolvedPdfPath = path;
              _pdfDocumentRef = _createDocumentRef(path);
              _failedPdfDocument = null;
            });
            return;
          }
          final failedDocument = _failedPdfDocument;
          // resolveListenable יוצר רשומה במטמון גם כשהצפיין טרם נרשם אליה.
          if (failedDocument != null && failedDocument.error != null) {
            unawaited(failedDocument.load(forceReload: true));
          }
          return;
        }
        // retry אוטומטי שקט — בדיוק כמו לחיצה על "נסה שוב"
        final path = _resolvedPdfPath;
        if (path != null) {
          setState(() => _pdfDocumentRef = _createDocumentRef(path));
        }
        _bloc.add(const pdf_events.RetryLoad());
      },
      child: Stack(
        children: [
          Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                key: _pdfViewportBoundaryKey,
                child: Stack(
                  children: [
                    // תעלה לפס הגלילה האנכי (מימין בכל כיוון, כמו הפס), כדי
                    // שלא יכסה את הדף.
                    Row(
                      textDirection: TextDirection.ltr,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: _buildPdfViewerFromFile()),
                        const SizedBox(width: _verticalScrollbarGutter),
                      ],
                    ),
                    BlocBuilder<PdfBookBloc, PdfBookState>(
                      buildWhen: (prev, curr) {
                        if (prev is PdfBookLoaded && curr is PdfBookLoaded) {
                          return prev.isLoading != curr.isLoading ||
                              prev.loadSucceeded != curr.loadSucceeded;
                        }
                        return true;
                      },
                      builder: (context, state) {
                        // בזמן auto-retry נשאר הספינר על המסך
                        if (state is PdfBookError && !state.autoRetry) {
                          return const SizedBox.shrink();
                        }
                        if (state is PdfBookError ||
                            state is! PdfBookLoaded ||
                            state.isLoading) {
                          // RepaintBoundary סביב הספינר בלבד: בלי הבידוד
                          // כל טיק שלו מרסטר מחדש את כל שכבת ה-viewport.
                          final isSlow =
                              state is PdfBookLoading && state.isSlow;
                          return Positioned.fill(
                            child: ColoredBox(
                              color: pdfPageColor(Theme.of(context).brightness),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const RepaintBoundary(
                                      child: CircularProgressIndicator(),
                                    ),
                                    if (isSlow) ...[
                                      const SizedBox(height: 16),
                                      Text(
                                        'הקובץ נפתח לאט (קובץ גדול או כונן '
                                        'איטי) — הטעינה נמשכת…',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurface,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          );
                        }
                        if (!state.loadSucceeded) {
                          return const Positioned.fill(
                            child: OtzariaErrorState(
                              title: CommonMessages.pdfLoadFailed,
                              icon: FluentIcons.document_error_24_regular,
                            ),
                          );
                        }
                        return const SizedBox.shrink();
                      },
                    ),
                  ],
                ),
              ),
              BlocBuilder<PdfBookBloc, PdfBookState>(
                buildWhen: (prev, curr) {
                  final prevShow = prev is PdfBookError && !prev.autoRetry;
                  final currShow = curr is PdfBookError && !curr.autoRetry;
                  return prevShow != currShow;
                },
                builder: (context, state) {
                  // הצג כפתור רק כשהכישלון הוא "אמיתי" (לא auto-retry)
                  if (state is! PdfBookError || state.autoRetry) {
                    return const SizedBox.shrink();
                  }
                  return Positioned.fill(
                    child: ColoredBox(
                      color: Theme.of(context).colorScheme.surface,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              state.message,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 16),
                            ActionButton.recommended(
                              text: 'נסה שוב',
                              icon: FluentIcons.arrow_clockwise_24_regular,
                              onPressed: () {
                                _bloc.add(const pdf_events.RetryLoad());
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
              ValueListenableBuilder<int>(
                valueListenable: _pageTurnUi,
                builder: (context, _, _) => _buildPageTurnOverlay(context),
              ),
              // הלחצנים מעל שכבת האנימציה ומחוץ ל-boundary המצולם — כדי
              // שיישארו גלויים ולחיצים גם בזמן דפדוף.
              ListenableBuilder(
                listenable: Listenable.merge([
                  widget.tab.pdfViewerController,
                  _pageTurnUi,
                ]),
                builder: (context, _) => LayoutBuilder(
                  builder: (context, constraints) =>
                      _buildBookViewTurnButtons(context, constraints.biggest),
                ),
              ),
              ValueListenableBuilder<List<PdfOutlineNode>?>(
                valueListenable: widget.tab.outline,
                builder: (context, outline, _) => RepaintBoundary(
                  child: ValueListenableBuilder<int>(
                    valueListenable: _pageTurnUi,
                    builder: (context, _, _) => PdfScrollbar(
                      controller: widget.tab.pdfViewerController,
                      orientation: ScrollbarOrientation.right,
                      trackThickness: _verticalScrollbarGutter,
                      thumbMinSize: 50.0,
                      scrollBoundsBuilder: _currentVerticalScrollbarBounds,
                      freezeThumb: _pageTurnTransition != null,
                      onNavigationStarted: _rememberPdfScrollbarLocation,
                      outline: outline,
                      bookTitle: widget.tab.book.title,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: _verticalScrollbarGutter + _scrollbarGutterGap,
                bottom: 0,
                child: RepaintBoundary(
                  child: PdfHorizontalScrollbar(
                    controller: widget.tab.pdfViewerController,
                    onNavigationStarted: _rememberPdfScrollbarLocation,
                    trackThickness: _horizontalScrollbarGutter,
                  ),
                ),
              ),
            ],
          ),
          BlocBuilder<PdfBookBloc, PdfBookState>(
            buildWhen: (prev, curr) {
              if (prev is PdfBookLoaded && curr is PdfBookLoaded) {
                return prev.showRightPane != curr.showRightPane;
              }
              return true;
            },
            builder: (context, state) {
              if (state is! PdfBookLoaded || state.showRightPane) {
                return const SizedBox.shrink();
              }
              return PositionedPanelOpenHandle(onTap: _openCommentaryPane);
            },
          ),
          BlocBuilder<PdfBookBloc, PdfBookState>(
            buildWhen: (prev, curr) {
              if (prev is PdfBookLoaded && curr is PdfBookLoaded) {
                return prev.showZoomBar != curr.showZoomBar ||
                    prev.zoom != curr.zoom;
              }
              return true;
            },
            builder: (context, state) {
              final showZoomBar = state is PdfBookLoaded && state.showZoomBar;
              if (!showZoomBar || !widget.tab.pdfViewerController.isReady) {
                return const SizedBox.shrink();
              }
              return Positioned(
                top: 16,
                left: 0,
                right: 0,
                child: Center(
                  child: PdfZoomBar(
                    currentZoom: state.zoom,
                    onZoomIn: _zoomIn,
                    onZoomOut: _zoomOut,
                    onResetZoom: _resetZoom,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildLeftPaneContent(bool isVisible) {
    return NavPanelSearchScope(
      host: _searchHost,
      child: Column(
        children: [
          NavPanelTabHeader(
            controller: _leftPaneTabController!,
            leadingTab: _hasBookmarks
                ? (
                    icon: FluentIcons.bookmark_multiple_24_regular,
                    iconFilled: null,
                    label: context.settingsText('סימניות בספר זה'),
                  )
                : null,
            tabs: const [
              (
                icon: OtzariaIcons.list_24_regular,
                iconFilled: OtzariaIcons.list_24_filled,
                label: 'ניווט',
              ),
              (
                icon: FluentIcons.search_24_regular,
                iconFilled: FluentIcons.search_24_filled,
                label: 'חיפוש',
              ),
              (
                icon: FluentIcons.document_multiple_24_regular,
                iconFilled: FluentIcons.document_multiple_24_filled,
                label: 'דפים',
              ),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _leftPaneTabController,
              children: [
                if (_hasBookmarks)
                  NavPanelSearchSlot(
                    key: const ValueKey('bookmarks-navigation'),
                    index: 0,
                    child: BookmarkView(
                      bookFilter: widget.tab.book,
                      onOpenPosition: (page) => unawaited(_jumpToPage(page)),
                      onOpened: () {
                        if (!_leftPaneUsesPushLayout) {
                          _setLeftPaneVisibility(false);
                        }
                      },
                      useNavigationSearch: true,
                    ),
                  ),
                // מפתחות: הוספת הסימניות בראש לא תעביר מצב בין הלשוניות.
                NavPanelSearchSlot(
                  key: const ValueKey('outline-navigation'),
                  index: _navTabIndex,
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      widget.tab.outline,
                      _chapterStarts,
                    ]),
                    builder: (context, child) => OutlineView(
                      book: widget.tab.book,
                      outline: _navigationOutline(widget.tab.outline.value),
                      title: widget.tab.book.title,
                      controller: widget.tab.pdfViewerController,
                      focusNode: _navigationFieldFocusNode,
                      isPaneOpen: isVisible,
                      onNavigateToPage: _jumpFromNavPane,
                    ),
                  ),
                ),
                NavPanelSearchSlot(
                  key: const ValueKey('search-navigation'),
                  index: _searchTabIndex,
                  child: ValueListenableBuilder(
                    valueListenable: widget.tab.documentRef,
                    builder: (context, documentRef, child) => child!,
                    child: textSearcher != null
                        ? PdfBookSearchView(
                            key: _searchViewKey,
                            textSearcher: textSearcher!,
                            searchController: widget.tab.searchController,
                            focusNode: _searchFieldFocusNode,
                            outline: widget.tab.outline.value,
                            bookTitle: widget.tab.book.title,
                            bookTopics: widget.tab.book.topics,
                            bookCategoryPath: widget.tab.book.categoryPath,
                            bookId: widget.tab.book.id,
                            source: widget.tab.book.source,
                            externalLibraryId:
                                widget.tab.book.externalLibraryId,
                            pdfFilePath: _resolvedPdfPath,
                            initialSearchOptions: widget.tab.searchOptions,
                            initialAlternativeWords:
                                widget.tab.alternativeWords,
                            initialSpacingValues: widget.tab.spacingValues,
                            initialSearchMode: widget.tab.searchMode,
                            initialSearchDistance: widget.tab.searchDistance,
                            initialMatchPolicy: widget.tab.matchPolicy,
                            initialSearchOrigin: widget.tab.searchOrigin,
                            initialSearchTemplate: widget.tab.searchTemplate,
                            incomingSearchConfiguration:
                                widget.tab.incomingSearchConfiguration,
                            onSearchResultNavigated: _onSearchResultNavigated,
                            onNavigationStarted: _preparePdfJump,
                            takeCenterMatchPage:
                                widget.tab.takeCenterSearchMatchPage,
                          )
                        : LoadingIndicator(
                            strokeWidth: 3,
                            icon: OtzariaIcons.book_open_medium_24_regular,
                            message: context.settingsText('טוען את הספר'),
                          ),
                  ),
                ),
                NavPanelSearchSlot(
                  key: const ValueKey('pages-navigation'),
                  index: _pagesTabIndex,
                  child: ValueListenableBuilder(
                    valueListenable: widget.tab.documentRef,
                    builder: (context, documentRef, child) => child!,
                    child: ThumbnailsView(
                      documentRef: widget.tab.documentRef.value,
                      controller: widget.tab.pdfViewerController,
                      onNavigateToPage: _jumpFromNavPane,
                      shownPagesFor: _spreadPageRangeFor,
                      thumbnailCache: _thumbnailCache,
                      isPaneOpen:
                          _isPdfVisible &&
                          isVisible &&
                          _currentLeftPaneTabIndex == _pagesTabIndex,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRightPaneContent() {
    // תוכן המפרשים בחלונית מגיע מספר ה-DB המלווה ולכן נושא ניקוד/פיסוק.
    // ה-BlocBuilder מחיל את הגדרת התצוגה של המשתמש גם על חלונית פתוחה.
    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (prev, curr) =>
          prev.textDisplayPolicy != curr.textDisplayPolicy ||
          prev.commentatorsFontSize != curr.commentatorsFontSize,
      builder: (context, settingsState) => ValueListenableBuilder<int>(
        valueListenable: _pageDataRevision,
        builder: (context, _, _) {
          // חלונית שנסגרה נשארת בעץ; בלי זה כל דפדוף טוען ובונה את מפרשי העמוד.
          final state = _bloc.state;
          final isOpen = state is PdfBookLoaded && state.showRightPane;
          if (!isOpen && _closedCommentaryPanel != null) {
            return _closedCommentaryPanel!;
          }
          return _closedCommentaryPanel = _buildCommentaryPanel(settingsState);
        },
      ),
    );
  }

  Widget? _closedCommentaryPanel;

  Widget _buildCommentaryPanel(SettingsState settingsState) {
    // המפרשים אינם תנ"ך, ולכן החרגות התנ"ך אינן חלות עליהם.
    final policy = settingsState.textDisplayPolicy;
    return PdfCommentaryPanel(
      onReanchorNote: _beginPersonalNoteReanchor,
      visiblePdfPages: _visiblePersonalNotePages(),
      openFilterRequest: _openFilterRequest,
      tab: widget.tab,
      linksCount: widget.tab.links.length,
      linksLoading: _linksLoading,
      displayProfile: policy.resolve(TextDisplaySlot.commentaryDisplay),
      copyDisplayProfile: policy.resolve(
        TextDisplaySlot.commentaryDisplay.copyWith(channel: TextChannel.copy),
      ),
      openBookCallback: (tab) => openPreparedTab(
        context,
        tab,
        insertAdjacent: true,
        navigateToPositionIfReused: true,
      ),
      fontSize: settingsState.commentatorsFontSize,
      onClose: () {
        _setRightPaneVisibility(false);
      },
      initialTabIndex: _rightPaneInitialTabIndex,
      // נקרא רק בזמן פעולה (תפריט הקשר, הוספת הערה, קיצורים) — לא בבנייה.
      onTabChanged: (index) => _currentRightPaneTabIndex = index,
      openFilterNotifier: _openPdfFilterNotifier,
    );
  }

  Map<ShortcutActivator, VoidCallback> _configurableBindings() =>
      pdfReadingShortcutBindings(
        zoomIn: _zoomIn,
        zoomOut: _zoomOut,
        resetZoom: _resetZoom,
        fitView: _toggleFitMode,
        previousLocation: _returnToPreviousLocation,
        nextLocation: _goForwardLocation,
        nextMatch: () => _navigateSearchMatch(forward: true),
        previousMatch: () => _navigateSearchMatch(forward: false),
        goToPage: () => _pageEditRequests.value++,
      );

  void _rememberPdfLocation({bool keepForward = false}) {
    final location = PdfReadingLocation.capture(widget.tab.pdfViewerController);
    if (location == null) return;
    _bloc.add(
      pdf_events.RememberPdfLocation(location, keepForward: keepForward),
    );
  }

  /// פס הגלילה הוא גלילה ולא קפיצה: מסלול הקדימה נשמר (issue #7279).
  void _rememberPdfScrollbarLocation() =>
      _rememberPdfLocation(keepForward: true);

  void _preparePdfJump(int pageNumber) {
    _rememberPdfLocation();
    if (_isBookViewModeActive()) {
      _lockedSpreadStartPage = _spreadStartPageFor(pageNumber);
    }
  }

  Future<void> _jumpToPage(int pageNumber) {
    _rememberPdfLocation();
    if (pdfController.isReady) {
      _lastInitiatedTargetPage = pageNumber.clamp(1, pdfController.pageCount);
    }
    return _goToPageWithSpreadLock(pageNumber);
  }

  /// מעבר מחלונית הניווט: חלונית שמכסה את הדף נסגרת, ודוחקת נשארת (DD-26).
  Future<void> _jumpFromNavPane(int pageNumber) {
    final jump = _jumpToPage(pageNumber);
    if (!_leftPaneUsesPushLayout) _setLeftPaneVisibility(false);
    return jump;
  }

  void _onSearchResultNavigated() {
    if (_leftPaneUsesPushLayout) {
      _ensureSearchTabIsActive();
    } else {
      _setLeftPaneVisibility(false);
    }
  }

  void _navigateSearchMatch({required bool forward}) {
    if (widget.tab.searchController.text.trim().isEmpty) return;
    final searchView = _searchViewKey.currentState;
    if (searchView != null) {
      searchView.navigateSearchMatch(forward: forward);
      return;
    }
    widget.tab.takeCenterSearchMatchPage();
    final searcher = textSearcher;
    if (searcher == null) return;
    if (searcher is CenteredTextSearchSession) {
      searcher.navigateSearchMatch(
        forward: forward,
        beforeNavigate: _preparePdfJump,
      );
      return;
    }
    final index = forward
        ? (searcher.currentIndex ?? -1) + 1
        : (searcher.currentIndex ?? searcher.matches.length) - 1;
    if (index < 0 || index >= searcher.matches.length) return;
    _preparePdfJump(searcher.matches[index].pageNumber);
    unawaited(searcher.goToMatchOfIndex(index));
  }

  void _returnToPreviousLocation() => _travelToLocation(
    widget.tab.navigationHistory.last,
    pdf_events.ReturnToPreviousPdfLocation.new,
  );

  void _goForwardLocation() => _travelToLocation(
    widget.tab.navigationHistory.next,
    pdf_events.GoForwardPdfLocation.new,
  );

  void _travelToLocation(
    PdfReadingLocation? location,
    pdf_events.PdfBookEvent Function(PdfReadingLocation? current) event,
  ) {
    if (location == null || _isPageTurnInProgress) return;
    _pendingPageTurns.clear();
    _lastInitiatedTargetPage = location.pageNumber;
    _lockedSpreadStartPage = _spreadStartPageFor(location.pageNumber);
    _bloc.add(
      event(PdfReadingLocation.capture(widget.tab.pdfViewerController)),
    );
  }

  String _describePage(BuildContext context, int page) {
    final heading = referenceFromPageNumber(
      page,
      widget.tab.outline.value ?? const <PdfOutlineNode>[],
      widget.tab.book.title,
    );
    return heading.isNotEmpty
        ? heading
        : context.settingsText('עמוד {page}', args: {'page': page});
  }

  void _zoomIn() {
    _bloc.add(const pdf_events.ZoomIn());
  }

  void _zoomOut() {
    _bloc.add(const pdf_events.ZoomOut());
  }

  void _resetZoom() {
    _bloc.add(const pdf_events.ResetZoom());
  }

  /// העמוד (או הכפולה) המוצג, והזום שמתאים אותו לרוחב ולעמוד שלם.
  ({Rect shown, ({double width, double page}) fits, bool toPage})?
  _fitTargets() {
    final controller = widget.tab.pdfViewerController;
    final layout = pdfReadyLayoutOrNull(controller);
    if (layout == null) return null;
    final page = controller.pageNumber ?? widget.tab.pageNumber;
    final shown = _isBookViewModeActive()
        ? _spreadRectForPageLayout(layout, _spreadStartPageFor(page))
        : (page >= 1 && page <= layout.pageLayouts.length
              ? layout.pageLayouts[page - 1]
              : null);
    if (shown == null || shown.isEmpty) return null;

    final fits = pdfFitZooms(
      shown: shown,
      viewSize: controller.viewSize,
      margin: layout.margin,
    );
    return (
      shown: shown,
      fits: fits,
      toPage: pdfNextFitIsPage(
        zoom: _scrollPhysicsProvider.zoomTarget ?? controller.currentZoom,
        widthZoom: fits.width,
      ),
    );
  }

  void _updateNextFit() {
    final targets = _fitTargets();
    if (targets != null) _nextFitIsPage.value = targets.toPage;
  }

  void _updateVerticalCacheExtent() {
    final controller = widget.tab.pdfViewerController;
    if (!controller.isReady || _isBookViewModeActive()) return;
    final layouts = controller.layout.pageLayouts;
    if (layouts.isEmpty) return;
    final index = ((controller.pageNumber ?? 1) - 1).clamp(
      0,
      layouts.length - 1,
    );
    final page = layouts[index];
    final gapBefore = index > 0 ? page.top - layouts[index - 1].bottom : 0.0;
    final gapAfter = index + 1 < layouts.length
        ? layouts[index + 1].top - page.bottom
        : 0.0;
    _verticalCacheExtent.value = pdfVerticalCacheExtent(
      pageStride: page.height + max(gapBefore, gapAfter),
      visibleHeight: controller.visibleRect.height,
    );
  }

  void _toggleFitMode() {
    final targets = _fitTargets();
    if (targets == null) return;
    final controller = widget.tab.pdfViewerController;
    final (:shown, :fits, :toPage) = targets;
    // לרוחב שומרים את גובה הקריאה; עמוד שלם ממורכז.
    _bloc.add(
      pdf_events.FitZoom(
        zoom: toPage ? fits.page : fits.width,
        center: toPage
            ? shown.center
            : Offset(shown.center.dx, controller.centerPosition.dy),
        animate: true,
      ),
    );
  }

  /// Returns the page that next/prev navigation should treat as the user's
  /// current position. When a navigation is in flight (cache-hit path runs
  /// goToPage in parallel with the animation, so `controller.pageNumber`
  /// lags), prefer the latest target we already initiated. Without this,
  /// rapid double-clicks compute the same target twice (controller still
  /// reports the pre-click page) and the second click animates without
  /// advancing the page.
  int _effectiveCurrentPageForNavigation() {
    final controller = widget.tab.pdfViewerController;
    return _lastInitiatedTargetPage ?? (controller.pageNumber ?? 1);
  }

  static bool _isPageTurnKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowLeft ||
      key == LogicalKeyboardKey.arrowRight ||
      key == LogicalKeyboardKey.pageDown ||
      key == LogicalKeyboardKey.pageUp;

  // PageDown/PageUp עם צירוף שייכים לקיצורים (Alt+PageDown לכותרת הבאה).
  static bool get _noModifiers {
    final keyboard = HardwareKeyboard.instance;
    return !keyboard.isShiftPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isMetaPressed;
  }

  static bool _isHorizontalArrow(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowLeft ||
      key == LogicalKeyboardKey.arrowRight;

  double _horizontalArrowTravel(LogicalKeyboardKey key) {
    final controller = widget.tab.pdfViewerController;
    final layout = pdfReadyLayoutOrNull(controller);
    if (layout == null || _isBookViewModeActive()) return 0;
    final pageIndex = (controller.pageNumber ?? widget.tab.pageNumber) - 1;
    if (pageIndex < 0 || pageIndex >= layout.pageLayouts.length) return 0;
    return pdfHorizontalArrowTravel(
      visibleRect: controller.visibleRect,
      pageRect: layout.pageLayouts[pageIndex],
      towardLeft: key == LogicalKeyboardKey.arrowLeft,
    );
  }

  void _scrollHorizontalArrow(LogicalKeyboardKey key, double pixels) {
    final controller = widget.tab.pdfViewerController;
    final remaining = _horizontalArrowTravel(key);
    if (remaining == 0) return;
    final movement = min(pixels / controller.currentZoom, remaining);
    final dx = key == LogicalKeyboardKey.arrowLeft ? -movement : movement;
    unawaited(
      controller.goTo(
        controller.calcMatrixFor(controller.centerPosition.translate(dx, 0)),
        duration: Duration.zero,
      ),
    );
  }

  static bool _isNextPageKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowLeft ||
      (key == LogicalKeyboardKey.pageDown && _noModifiers);

  static bool _isPreviousPageKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowRight ||
      (key == LogicalKeyboardKey.pageUp && _noModifiers);

  void _goNextPage() {
    if (!_isPdfVisible || !widget.tab.pdfViewerController.isReady) return;

    final isBookViewMode = _isBookViewModeActive();
    if (isBookViewMode) {
      _dropOppositePendingTurns(_BookPageTurnDirection.next);
    }
    final basePage = _effectiveCurrentPageForNavigation();
    final totalPages = widget.tab.pdfViewerController.pageCount;
    final int nextPage;
    if (isBookViewMode) {
      final focus = _nextSpreadTargetPage();
      if (focus == null) return;
      nextPage = focus;
    } else {
      nextPage = min(basePage + 1, totalPages);
    }

    if (nextPage == basePage) {
      return;
    }

    // Record the user-initiated target so the next click computes its own
    // target relative to this one — even if controller.pageNumber hasn't
    // updated yet (parallel goToPage in cache-hit flow).
    _lastInitiatedTargetPage = nextPage;

    if (isBookViewMode) {
      _animateBookPageTurn(
        targetPage: nextPage,
        direction: _BookPageTurnDirection.next,
      );
      return;
    }

    _goToPageWithSpreadLock(nextPage);
  }

  void _goPreviousPage() {
    if (!_isPdfVisible || !widget.tab.pdfViewerController.isReady) return;

    final isBookViewMode = _isBookViewModeActive();
    if (isBookViewMode) {
      _dropOppositePendingTurns(_BookPageTurnDirection.previous);
    }
    final basePage = _effectiveCurrentPageForNavigation();
    final int prevPage;
    if (isBookViewMode) {
      final focus = _previousSpreadTargetPage();
      if (focus == null) return;
      prevPage = focus;
    } else {
      prevPage = max(basePage - 1, 1);
    }

    if (prevPage == basePage) {
      return;
    }

    _lastInitiatedTargetPage = prevPage;

    if (isBookViewMode) {
      _animateBookPageTurn(
        targetPage: prevPage,
        direction: _BookPageTurnDirection.previous,
      );
      return;
    }

    _goToPageWithSpreadLock(prevPage);
  }

  void _startContinuousScroll(LogicalKeyboardKey key) {
    final controller = widget.tab.pdfViewerController;
    if (!controller.isReady || _isPageTurnInProgress) return;
    final horizontal = _isHorizontalArrow(key);
    final previous = _continuousScrollKey;
    if (previous != null) {
      if (previous == key || (!horizontal && !_isHorizontalArrow(previous))) {
        return;
      }
      _stopContinuousScroll();
    }
    _continuousScrollKey = key;
    if (horizontal) {
      _scrollPhysicsProvider.stop();
    } else {
      // ניווט פעיל יזיז את המטריצה ויבטל את הגלילה של ה-delegate.
      unawaited(controller.goTo(controller.value, duration: Duration.zero));
      _captureScrollAnchor();
    }
    void scroll(double pixels) {
      if (horizontal) {
        _scrollHorizontalArrow(key, pixels);
      } else {
        final dy = key == LogicalKeyboardKey.arrowUp ? pixels : -pixels;
        _scrollPhysicsProvider.pan(Offset(0, dy));
      }
    }

    scroll(_arrowScrollStep);

    // תנועה רציפה לפי הזמן שעבר; הלחיצה הראשונה כבר כיסתה את ה-100ms הראשונות.
    final clock = Stopwatch()..start();
    var scrolledUntilMicros = _arrowScrollHoldDelayMicros;
    _scrollTimer = Timer.periodic(const Duration(milliseconds: 16), (timer) {
      if (!mounted || !widget.tab.pdfViewerController.isReady) {
        _stopContinuousScroll();
        return;
      }

      if (!HardwareKeyboard.instance.logicalKeysPressed.contains(key) ||
          (horizontal &&
              (!_pdfViewFocusNode.hasFocus ||
                  !_noModifiers ||
                  _isBookViewModeActive()))) {
        _stopContinuousScroll();
        return;
      }
      if (!_pdfViewFocusNode.hasFocus) _pdfViewFocusNode.requestFocus();

      final nowMicros = clock.elapsedMicroseconds;
      // בזמן דפדוף אין נרמול לכפולה, וגלילה מתחת לשכבת הדפדוף לא תינעל.
      if (_isPageTurnInProgress) {
        scrolledUntilMicros = max(scrolledUntilMicros, nowMicros);
        _scrollAnchorPage = null;
        return;
      }
      if (nowMicros <= scrolledUntilMicros) return;
      if (!horizontal) {
        _scrollAnchorPage ??= widget.tab.pdfViewerController.pageNumber ?? 1;
      }
      // משליכים את רוב הזמן שעבר אם הממשק נתקע, כדי למנוע קפיצה בגלילה.
      final elapsedMicros = min(
        nowMicros - scrolledUntilMicros,
        _arrowScrollMaxTickMicros,
      );
      scrolledUntilMicros = nowMicros;
      scroll(_arrowScrollSpeed * elapsedMicros / 1e6);
    });
  }

  void _stopHorizontalScroll() {
    final key = _continuousScrollKey;
    if (key != null && _isHorizontalArrow(key)) _stopContinuousScroll();
  }

  void _stopContinuousScroll() {
    final key = _continuousScrollKey;
    _scrollTimer?.cancel();
    _scrollTimer = null;
    _continuousScrollKey = null;
    _scrollAnchorPage = null;

    if (key != null &&
        !_isHorizontalArrow(key) &&
        mounted &&
        !_pdfViewFocusNode.hasFocus) {
      _pdfViewFocusNode.requestFocus();
    }
  }

  void _captureScrollAnchor() {
    if (!widget.tab.pdfViewerController.isReady) return;
    _scrollAnchorPage = widget.tab.pdfViewerController.pageNumber ?? 1;
  }

  Future<void> navigateToUrl(Uri url) async {
    if (await shouldOpenUrl(context, url)) {
      await launchExternalUrl(url);
    }
  }

  Future<bool> shouldOpenUrl(BuildContext context, Uri url) async {
    final result = await showOpenUrlConfirmation(context, url);

    if (mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _pdfViewFocusNode.requestFocus();
        }
      });
    }

    return result;
  }

  Widget _buildHistoryBackButton() =>
      BlocSelector<PdfBookBloc, PdfBookState, bool>(
        bloc: _bloc,
        selector: (state) => state is PdfBookLoaded,
        builder: (context, loaded) => ListenableBuilder(
          listenable: Listenable.merge([
            widget.tab.navigationHistory,
            widget.tab.outline,
          ]),
          builder: (context, _) {
            final page = loaded
                ? widget.tab.navigationHistory.last?.pageNumber
                : null;
            return BarButton.icon(
              key: const ValueKey('pdf-back-location'),
              tooltip: historyTooltip(
                context,
                page == null ? '' : _describePage(context, page),
                'חזרה למיקום הקודם',
                'חזרה אל {place}',
              ),
              icon: FluentIcons.bookmark_24_regular,
              compact: AppDensity.of(context).isCompact,
              onPressed: page == null ? null : _returnToPreviousLocation,
            );
          },
        ),
      );

  /// "קדימה" צמוד ל"חזרה", כמו בדפדפן, ומופיע רק כשיש לאן להתקדם. בחלונית
  /// שאין בה מקום לידו הוא עובר ל"עוד ⋮" (ראו [AppTopBar.mergeFoldedIntoTrailingMenu]).
  AppTopBarItem? _buildHistoryForwardItem(
    BuildContext context, {
    required bool loaded,
  }) {
    final page = loaded ? widget.tab.navigationHistory.next?.pageNumber : null;
    if (page == null) return null;
    final tooltip = historyTooltip(
      context,
      _describePage(context, page),
      'מעבר קדימה',
      'מעבר קדימה אל {place}',
    );
    return AppTopBarItem(
      priority: AppTopBarPriority.normal,
      menuAction: AppTopBarMenuAction(
        label: tooltip,
        icon: FluentIcons.arrow_right_24_regular,
        onPressed: _goForwardLocation,
      ),
      widget: BarButton.icon(
        key: const ValueKey('pdf-forward-location'),
        tooltip: tooltip,
        icon: FluentIcons.arrow_right_24_regular,
        compact: AppDensity.of(context).isCompact,
        onPressed: _goForwardLocation,
      ),
    );
  }

  Widget _buildPdfActions(BuildContext context) {
    final tourKeys = TourTargetKeys.of(context);
    return ListenableBuilder(
      // גם [_nextFitIsPage]: בחלון צר "התאם" נמצא בתפריט "עוד", ופריט התפריט
      // הוא נתון קבוע. הוא מתחלף רק כשההתאמה הבאה מתחלפת, לא בכל פריים זום.
      listenable: Listenable.merge([
        readerPluginToolbarListenable(context),
        markerToolbarListenable(widget.tab.book.title),
        _nextFitIsPage,
      ]),
      builder: (context, _) => ResponsiveActionBar(
        key: const ValueKey('pdf_actions'),
        absorbTopBarFolds: true,
        overflowMenuOffset: const Offset(0, 8),
        overflowButtonKey: TourTargetsScope.enabledOf(context)
            ? tourKeys.pdfBookOverflow
            : null,
        menuItemKeysByTooltip: TourTargetsScope.enabledOf(context)
            ? {
                'סימניות בספר זה': tourKeys.pdfBookOverflowBookmark,
                'חיפוש': tourKeys.pdfBookOverflowSearch,
                'הדפס': tourKeys.pdfBookOverflowPrint,
              }
            : null,
        actions: [
          ..._buildDisplayOrderPdfActions(context),
          ...buildReaderPluginActions(
            context,
            tab: widget.tab,
            pluginContext: 'reader-pdf',
          ),
        ],
        alwaysInMenu: mergeOrderedMenuActions(
          _buildAlwaysInMenuPdfActions(context),
          buildReaderPluginOverflowActions(
            context,
            tab: widget.tab,
            pluginContext: 'reader-pdf',
          ),
        ),
        // בתצוגה משולבת תמיד; אחרת רק כשארבעת החיצים לא נכנסו לסרגל.
        menuHeaderActions: _buildNavigationActions(),
        menuHeaderActionsVisible: widget.isInCombinedView
            ? null
            : () => !_navPlacement.arrowsInBar,
      ),
    );
  }

  List<ActionButtonData> _buildDisplayOrderPdfActions(BuildContext context) {
    final isCompact = AppDensity.of(context).isCompact;
    unawaited(_resolveParallelEditions());
    return [
      // מהדורה מקבילה — המובנית (מהדורת טקסט) כפעולה ראשית, ומהדורות
      // נוספות (היברובוקס מקומיות) בחץ שלצידה.
      if (_parallelEditions.isNotEmpty) _buildParallelEditionsAction(context),
      ActionButtonData.simple(
        icon: FluentIcons.open_24_regular,
        tooltip: 'פתח כרטיסיית מפרשים',
        onPressed: _hasCompanionTextBook
            ? () => context.read<TabsBloc>().add(
                AddTab(PdfCommentatorsTab.of(widget.tab), insertAdjacent: true),
              )
            : null,
        compact: isCompact,
        actionId: ToolbarActionId.openCommentatorsTab,
      ),
      ActionButtonData(
        widget: BlocBuilder<PdfBookBloc, PdfBookState>(
          bloc: _bloc,
          // בלי סינון נבנה מחדש בכל פריים של זום.
          buildWhen: (prev, curr) =>
              (prev is PdfBookLoaded) != (curr is PdfBookLoaded) ||
              (prev is PdfBookLoaded &&
                  curr is PdfBookLoaded &&
                  prev.layoutMode != curr.layoutMode),
          builder: (context, state) {
            if (state is! PdfBookLoaded) return const SizedBox.shrink();
            return _buildLayoutModeDropdown(context, state);
          },
        ),
        icon: OtzariaIcons.book_open_medium_lines_24_regular,
        tooltip: 'מצב תצוגה',
        actionId: ToolbarActionId.viewMode,
        onPressed: null,
      ),
      ActionButtonData.simple(
        key: TourTargetsScope.enabledOf(context)
            ? TourTargetKeys.of(context).pdfBookSearch
            : null,
        icon: FluentIcons.search_24_regular,
        tooltip: 'חיפוש',
        onPressed: _ensureSearchTabIsActive,
        compact: isCompact,
        actionId: ToolbarActionId.search,
      ),
      ?buildMarkerToolbarAction(
        bookTitle: widget.tab.book.title,
        bookUid: markerBookUidOf(widget.tab.book),
        compact: isCompact,
        pdf: true,
      ),
      if (!Platform.isAndroid && !Platform.isIOS)
        ActionButtonData.simple(
          icon: _isHandMode
              ? FluentIcons.hand_left_24_filled
              : FluentIcons.hand_left_24_regular,
          tooltip: _isHandMode
              ? 'מצב יד פעיל — לחץ לחזרה לסימון טקסט'
              : 'מצב יד — גלילה בגרירת העכבר',
          selected: _isHandMode,
          onPressed: _toggleHandMode,
          compact: isCompact,
          actionId: ToolbarActionId.handMode,
        ),
      ActionButtonData.simple(
        icon: FluentIcons.zoom_in_24_regular,
        tooltip: 'הגדל את התצוגה',
        onPressed: _zoomIn,
        compact: isCompact,
        actionId: ToolbarActionId.zoomIn,
      ),
      ActionButtonData.simple(
        icon: FluentIcons.zoom_out_24_regular,
        tooltip: 'הקטן את התצוגה',
        onPressed: _zoomOut,
        compact: isCompact,
        actionId: ToolbarActionId.zoomOut,
      ),
      _buildFitModeAction(isCompact),
      // מסך מלא — בטלפון בלבד (q12 Q8). גם בכרטיסייה מפוצלת: לכל חלונית
      // סרגל משלה, ואין סרגל משותף שיציע אותה במקומן.
      ?buildMobileFullscreenAction(context, compact: isCompact),
    ];
  }

  /// כפתור ההתאמה מציג את ההתאמה שלחיצה תבצע (#2988). הסרגל אינו נבנה מחדש
  /// בכל שינוי זום: הכפתור מאזין ל-[_nextFitIsPage] בעצמו, והסרגל נבנה מחדש
  /// רק כשההתאמה הבאה מתחלפת (בשביל הפריט בתפריט "עוד").
  ActionButtonData _buildFitModeAction(bool isCompact) {
    return buildBookViewFitAction(
      nextIsPage: _nextFitIsPage.value,
      onPressed: _toggleFitMode,
      compact: isCompact,
    );
  }

  /// פריטי תפריט "עוד פעולות" עם משקל מיון קבוע לכל פריט, כדי שפריטי
  /// תוספים עם `order` ישתבצו ביניהם באופן יציב (הדפסה = 60 בכל המסכים).
  List<(int, ActionButtonData)> _buildAlwaysInMenuPdfActions(
    BuildContext context,
  ) {
    final isCompact = AppDensity.of(context).isCompact;
    final onPrint = _resolvedPdfPath == null
        ? null
        : () => _handlePrintPress(context);
    return [
      (
        10,
        ActionButtonData(
          widget: BarButton.icon(
            tooltip: 'הצג הערות אישיות',
            icon: FluentIcons.note_24_regular,
            compact: isCompact,
            onPressed: _openPersonalNotesPane,
          ),
          icon: FluentIcons.note_24_regular,
          tooltip: 'הצג הערות אישיות',
          onPressed: _openPersonalNotesPane,
        ),
      ),
      (
        20,
        ActionButtonData.simple(
          icon: FluentIcons.note_add_24_regular,
          tooltip: 'הוסף הערה לעמוד זה',
          onPressed: () => _handleAddNotePress(context),
          compact: isCompact,
        ),
      ),
      // הצגת סימניות הספר (הוספת סימניה עברה לתפריט ההקשר בעמוד)
      (
        30,
        buildBookBookmarksAction(
          context,
          book: widget.tab.book,
          compact: isCompact,
          tourKey: TourTargetsScope.enabledOf(context)
              ? TourTargetKeys.of(context).pdfBookBookmark
              : null,
        ),
      ),
      if (!widget.isInCombinedView &&
          context.read<SettingsBloc>().state.enablePerBookSettings)
        (
          40,
          ActionButtonData.simple(
            icon: FluentIcons.arrow_reset_24_regular,
            tooltip: 'אפס הגדרות ספר זה',
            onPressed: _resetPerBookSettings,
            compact: isCompact,
          ),
        ),
      if (!widget.isInCombinedView)
        (
          60,
          ActionButtonData.simple(
            key: TourTargetsScope.enabledOf(context)
                ? TourTargetKeys.of(context).pdfBookPrint
                : null,
            icon: FluentIcons.print_24_regular,
            tooltip: 'הדפס',
            onPressed: onPrint,
            compact: isCompact,
          ),
        ),
      // העתק קישור ישיר
      (
        70,
        ActionButtonData(
          widget: const SizedBox.shrink(),
          icon: OtzariaIcons.link_24_regular,
          tooltip: widget.tab.book.id != null
              ? 'העתק קישור ישיר'
              : 'העתק קישור ישיר (לא זמין לספר זה)',
          onPressed: null,
          submenuItems: widget.tab.book.id != null
              ? () {
                  final bookId = widget.tab.book.id!;
                  return [
                    ActionButtonData(
                      widget: const SizedBox.shrink(),
                      icon: OtzariaIcons.link_book_24_regular,
                      tooltip: 'העתק קישור ישיר לספר זה',
                      onPressed: () => copyLinkToClipboard(
                        buildPdfBookLink(
                          bookId,
                          source: widget.tab.book.source,
                        ),
                      ),
                    ),
                    ActionButtonData(
                      widget: const SizedBox.shrink(),
                      icon: OtzariaIcons.link_document_24_regular,
                      tooltip: 'העתק קישור ישיר לעמוד זה',
                      onPressed: () {
                        final page =
                            widget.tab.pdfViewerController.pageNumber ??
                            widget.tab.pageNumber;
                        copyLinkToClipboard(
                          buildPdfPageLink(
                            bookId,
                            page,
                            source: widget.tab.book.source,
                          ),
                        );
                      },
                    ),
                  ];
                }()
              : null,
        ),
      ),
      if (!widget.isInCombinedView)
        (
          80,
          ActionButtonData.simple(
            icon: OtzariaIcons.book_information_24_regular,
            tooltip: 'אודות הספר',
            onPressed: () => showBookDetailsDialog(context, widget.tab.book),
            compact: isCompact,
          ),
        ),
      if (widget.isInCombinedView)
        (
          90,
          ActionButtonData(
            widget: const SizedBox.shrink(),
            icon: FluentIcons.more_horizontal_24_regular,
            tooltip: 'פעולות נוספות',
            onPressed: null,
            submenuItems: [
              if (context.read<SettingsBloc>().state.enablePerBookSettings)
                ActionButtonData(
                  widget: const SizedBox.shrink(),
                  icon: FluentIcons.arrow_reset_24_regular,
                  tooltip: 'אפס הגדרות ספר זה',
                  onPressed: () => _resetPerBookSettings(),
                ),
              ActionButtonData(
                widget: const SizedBox.shrink(),
                icon: FluentIcons.print_24_regular,
                tooltip: 'הדפס',
                onPressed: onPrint,
              ),
              ActionButtonData(
                widget: const SizedBox.shrink(),
                icon: OtzariaIcons.book_information_24_regular,
                tooltip: 'אודות הספר',
                onPressed: () =>
                    showBookDetailsDialog(context, widget.tab.book),
              ),
            ],
          ),
        ),
    ];
  }

  /// פעולות הניווט לשורה שבראש תפריט ה-"..." — בתצוגה מפוצלת, וכשארבעת
  /// החיצים לא נכנסים במרכז הסרגל ([_buildPdfCenter], [ReaderNavPlacement]).
  List<ActionButtonData> _buildNavigationActions() {
    return buildBookViewNavigationActions(
      firstAction: buildBookViewFirstNavigationAction(
        widget: const SizedBox.shrink(),
        tooltip:
            'תחילת הספר (${ShortcutHelper.formatShortcutForDisplay('ctrl+home')})',
        onPressed: () => _jumpToPage(1),
      ),
      previousAction: buildBookViewPreviousNavigationAction(
        widget: const SizedBox.shrink(),
        tooltip: 'הקודם',
        onPressed: _goPreviousPage,
      ),
      nextAction: buildBookViewNextNavigationAction(
        widget: const SizedBox.shrink(),
        tooltip: 'הבא',
        onPressed: _goNextPage,
      ),
      lastAction: buildBookViewLastNavigationAction(
        widget: const SizedBox.shrink(),
        tooltip:
            'סוף הספר (${ShortcutHelper.formatShortcutForDisplay('ctrl+end')})',
        onPressed: () => _jumpToPage(widget.tab.pdfViewerController.pageCount),
      ),
    );
  }

  /// אזור המרכז של הסרגל העליון — כותרת + כפתורי ניווט (בתצוגה רגילה).
  /// בתצוגה משולבת: כותרת בלבד, ניווט עובר לתפריט overflow.
  Widget _buildPdfCenter(BuildContext context) {
    final title = ValueListenableBuilder<String>(
      valueListenable: widget.tab.currentTitle,
      builder: (context, value, child) {
        // אין כותרת מיקום, או שהיחידה היא שם הספר (שמוסר ממנה) — שם הספר לבדו.
        String displayTitle = value.isEmpty ? widget.tab.book.title : value;
        if (value.isNotEmpty && !value.contains(widget.tab.book.title)) {
          displayTitle = '${widget.tab.book.title}, $value';
        }
        return ReaderBookTitle(
          title: displayTitle,
          bookTitle: widget.tab.book.title,
        );
      },
    );

    if (widget.isInCombinedView) {
      return title;
    }

    return ReaderNavCenter(
      placement: _navPlacement,
      title: title,
      prevMajorTooltip:
          'תחילת הספר (${ShortcutHelper.formatShortcutForDisplay('ctrl+home')})',
      prevMinorTooltip: 'הקודם',
      nextMinorTooltip: 'הבא',
      nextMajorTooltip:
          'סוף הספר (${ShortcutHelper.formatShortcutForDisplay('ctrl+end')})',
      prevMajorIcon: FluentIcons.arrow_previous_24_filled,
      nextMajorIcon: FluentIcons.arrow_next_24_filled,
      onPrevMajor: () => _jumpToPage(1),
      onPrevMinor: _goPreviousPage,
      onNextMinor: _goNextPage,
      onNextMajor: () => _jumpToPage(widget.tab.pdfViewerController.pageCount),
      afterTitle: PageNumberDisplay(
        controller: widget.tab.pdfViewerController,
        pageNumberNotifier: _pageNumberNotifier,
        onNavigateToPage: _jumpToPage,
        editRequests: _pageEditRequests,
      ),
    );
  }

  /// מהדורות מקבילות ללחצן המובנה: המובנית ראשונה, אחריה היברובוקס מקומיות.
  /// נפתרות פעם אחת ובעצלנות — `getCompanionBook` יקר (~300ms קטלוג מלא).
  Future<void> _resolveParallelEditions() async {
    if (_resolvedParallelEditions) return;
    _resolvedParallelEditions = true;
    try {
      final editions = await ParallelEditionsService.find(widget.tab.book);
      if (!mounted) return;
      setState(() => _parallelEditions = editions);
    } catch (e) {
      debugPrint('שגיאה בפתרון מהדורות מקבילות: $e');
    }
  }

  ActionButtonData _buildParallelEditionsAction(BuildContext context) =>
      buildParallelEditionsAction(
        editions: _parallelEditions,
        compact: AppDensity.of(context).isCompact,
        companionIcon: OtzariaIcons.document_column_24_regular,
        companionTooltip: 'פתח בתצוגת טקסט',
        companionMenuSuffix: 'מהדורת טקסט (אוצריא)',
        onOpen: (edition) => _openParallelEdition(context, edition),
      );

  void _openParallelEdition(BuildContext context, ParallelEdition edition) {
    // המהדורה המובנית עוברת המרת עמוד (עמוד PDF → שורת טקסט); מהדורת
    // היברובוקס נפתחת מתחילת הספר — אין לה מיפוי עמודים.
    if (edition.isCompanion) {
      unawaited(_handleTextButtonPress(context));
      return;
    }
    openBook(
      context,
      edition.book,
      edition.book is PdfBook ? 1 : 0,
      '',
      ignoreHistory: true,
      requiresStableLayout: true,
      insertAdjacent: true,
    );
  }

  Future<void> _handleTextButtonPress(BuildContext context) async {
    final currentPage = widget.tab.pdfViewerController.isReady
        ? widget.tab.pdfViewerController.pageNumber ?? 1
        : widget.tab.pageNumber;
    widget.tab.pageNumber = currentPage;
    final currentOutline = widget.tab.outline.value ?? [];

    final library = await DataRepository.instance.library;
    final textBook = library.getCompanionBook(widget.tab.book, TextBook);
    if (textBook == null) return;

    if (!context.mounted) return;

    final index = await pdfToTextPage(
      widget.tab.book,
      currentOutline,
      currentPage,
    );

    if (!context.mounted) return;

    if (index == null) {
      UiSnack.show(PdfMessages.textLocationNotFound);
    }
    openBook(
      context,
      textBook,
      index,
      '',
      ignoreHistory: true,
      insertAdjacent: true,
      navigateToPositionIfReused: true,
    );
  }

  void _handleBookmarkPress(BuildContext context) {
    if (!mounted) return;
    int index = widget.tab.pdfViewerController.isReady
        ? (widget.tab.pdfViewerController.pageNumber ?? 1)
        : 1;

    String ref;
    final outline = widget.tab.outline.value;
    if (outline != null && outline.isNotEmpty) {
      final heading = _findHeadingForPage(outline, index);
      if (heading != null) {
        ref = '${widget.tab.title} $heading — עמוד $index';
      } else {
        ref = '${widget.tab.title} עמוד $index';
      }
    } else {
      ref = '${widget.tab.title} עמוד $index';
    }

    try {
      bool bookmarkAdded = context.read<BookmarkBloc>().addBookmark(
        ref: ref,
        book: widget.tab.book,
        index: index,
        workspaceId: activeWorkspaceIdOf(context),
      );
      if (mounted) {
        UiSnack.show(
          bookmarkAdded
              ? NotesMessages.bookmarkAdded
              : NotesMessages.bookmarkAlreadyExists,
        );
      }
    } catch (e) {
      debugPrint('Error adding bookmark: $e');
      if (mounted) {
        UiSnack.show(NotesMessages.bookmarkAddError);
      }
    }

    if (mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _pdfViewFocusNode.requestFocus();
        }
      });
    }
  }

  String? _findHeadingForPage(List<PdfOutlineNode> outline, int page) {
    PdfOutlineNode? bestMatch;

    void searchNodes(List<PdfOutlineNode> nodes) {
      for (final node in nodes) {
        final nodePage = node.dest?.pageNumber;
        if (nodePage != null && nodePage <= page) {
          if (bestMatch == null ||
              nodePage > (bestMatch!.dest?.pageNumber ?? 0)) {
            bestMatch = node;
          }
          if (node.children.isNotEmpty) {
            searchNodes(node.children);
          }
        }
      }
    }

    searchNodes(outline);
    return bestMatch?.title;
  }

  List<int> _visiblePersonalNotePages() {
    final controller = widget.tab.pdfViewerController;
    final layout = pdfReadyLayoutOrNull(controller);
    if (layout == null) return const [];
    return _pdfNotePageLookup.visiblePages(
      layout,
      controller.visibleRect,
      spread: _isBookViewModeActive()
          ? _spreadPageRangeFor(
              _pageNumberNotifier.value ?? widget.tab.pageNumber,
            )
          : null,
    );
  }

  void _refreshVisiblePersonalNotePages() {
    final pages = _visiblePersonalNotePages();
    if (listEquals(pages, _lastVisiblePdfNotePages)) return;
    _lastVisiblePdfNotePages = pages;
    if (_visiblePdfNotesRefreshScheduled) return;
    _visiblePdfNotesRefreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visiblePdfNotesRefreshScheduled = false;
      if (mounted) _pageDataRevision.value++;
    });
  }

  Future<void> _loadPdfPointNotes() async {
    final generation = ++_pdfNotesLoadGeneration;
    try {
      final notes = await _personalNotesRepository.loadStoredNotes(
        personalNotesBookKey(widget.tab.book),
      );
      if (!mounted || generation != _pdfNotesLoadGeneration) return;
      setState(() {
        _pdfPointNotes = notes
            .where((note) => note.pdfAnchor != null && note.hasLocation)
            .toList();
      });
    } catch (error) {
      debugPrint('PDF note markers could not be refreshed: $error');
    }
  }

  PdfNoteAnchor? _pdfNoteAnchorAtGlobalPosition(Offset position) {
    final controller = widget.tab.pdfViewerController;
    if (!controller.isReady) return null;
    try {
      final local = controller.globalToLocal(position);
      if (local == null) return null;
      return pdfNoteAnchorFromHit(
        controller.getPdfPageHitTestResult(
          local,
          useDocumentLayoutCoordinates: false,
        ),
        documentId: pdfPersonalNoteDocumentId(widget.tab.book),
      );
    } catch (_) {
      return null;
    }
  }

  bool _personalNoteMatchesDocument(PdfNoteAnchor anchor) =>
      anchor.documentId != null
      ? _pdfNoteDocumentIds.contains(anchor.documentId)
      : pdfPersonalNoteAnchorMatchesBook(
          anchor,
          widget.tab.book,
          library: context.read<LibraryBloc?>()?.state.library,
        );

  bool _isPersonalNotesPaneOpen() {
    final state = _bloc.state;
    return state is PdfBookLoaded &&
        state.showRightPane &&
        _currentRightPaneTabIndex == _kPersonalNotesTabIndex;
  }

  /// מעבר להדגשה שתוסף ביקש להבליט, כמו בספר טקסט.
  void _revealHighlight() {
    if (!mounted || !_personalNoteViewerReady) return;
    final highlight = PluginHighlightRevealService.instance.highlightIn(
      widget.tab.book,
    );
    if (highlight == null) return;
    unawaited(
      _highlights.anchorOf(highlight).then((anchor) async {
        if (anchor != null) await _centerOnAnchor(anchor);
      }),
    );
  }

  /// מרכוז נקודה בעמוד, כמו להערה אישית: נעילת הכפולה ואז המעבר אליה.
  Future<void> _centerOnAnchor(PdfNoteAnchor anchor) async {
    final generation = ++_pdfNoteNavigationGeneration;
    bool active() => mounted && generation == _pdfNoteNavigationGeneration;
    final controller = widget.tab.pdfViewerController;
    if (!active() ||
        !controller.isReady ||
        anchor.pageNumber > controller.pageCount) {
      return;
    }
    _rememberPdfLocation();
    try {
      await _goToPageWithSpreadLock(anchor.pageNumber, duration: Duration.zero);
      if (!active()) return;
      await navigateToPdfNoteAnchor(controller, anchor, isActive: active);
    } catch (_) {
      // המעבר לעמוד כבר נעשה; מרכוז שנכשל אינו שגיאה למשתמש.
    }
  }

  Future<void> _handleAddNotePress(
    BuildContext context, {
    PdfNoteAnchor? anchor,
    String? selectedText,
  }) async {
    if (anchor == null) {
      setState(() {
        _noteToReanchor = null;
        _isChoosingPersonalNotePoint = true;
      });
      _pdfViewFocusNode.requestFocus();
      return;
    }
    await createPersonalNote(
      this.context,
      isNotesPanelOpen: _isPersonalNotesPaneOpen(),
      bookId: personalNotesBookKey(widget.tab.book),
      categoryId: widget.tab.book.categoryId,
      lineNumber: anchor.pageNumber,
      referenceText: 'עמוד ${anchor.pageNumber}',
      selectedText: selectedText,
      pdfAnchor: anchor,
      openNotesPanel: _openPersonalNotesPane,
      repository: _personalNotesRepository,
    );
  }

  Future<void> _beginPersonalNoteReanchor(PersonalNote note) async {
    setState(() {
      _noteToReanchor = note;
      _isChoosingPersonalNotePoint = true;
    });
    _pdfViewFocusNode.requestFocus();
  }

  void _cancelPersonalNotePointSelection() {
    setState(() {
      _noteToReanchor = null;
      _isChoosingPersonalNotePoint = false;
    });
  }

  Future<void> _completePersonalNotePointSelection(PdfNoteAnchor anchor) async {
    final note = _noteToReanchor;
    _cancelPersonalNotePointSelection();
    if (note == null) {
      await _handleAddNotePress(context, anchor: anchor);
      return;
    }
    try {
      await _personalNotesRepository.moveNote(
        bookId: note.bookId,
        noteId: note.id,
        categoryId: widget.tab.book.categoryId,
        lineNumber: anchor.pageNumber,
        pdfAnchor: anchor,
      );
      if (!mounted) return;
      setState(() => _focusedPersonalNoteAnchor = anchor);
      UiSnack.showSuccess(NotesMessages.noteRepositioned);
    } catch (error) {
      if (mounted) UiSnack.showError(NotesMessages.noteRepositionFailed(error));
    }
  }

  Widget _buildPersonalNotePointPrompt() => PositionedDirectional(
    top: 12,
    start: 12,
    end: 12,
    child: Center(
      child: AppCard(
        margin: const EdgeInsets.all(AppTokens.spaceXS),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              const Text(NotesMessages.choosePdfNotePoint),
              ActionButton.neutral(
                text: 'ביטול',
                icon: FluentIcons.dismiss_24_regular,
                onPressed: _cancelPersonalNotePointSelection,
              ),
            ],
          ),
        ),
      ),
    ),
  );

  List<Widget> _buildPersonalNoteMarkers(
    BuildContext context,
    Rect pageRect,
    PdfPage page,
  ) {
    if (!page.isLoaded) return const [];
    final colors = Theme.of(context).colorScheme;
    return [
      for (final note in _pdfPointNotes)
        if (note.pdfAnchor!.pageNumber == page.pageNumber &&
            _personalNoteMatchesDocument(note.pdfAnchor!))
          Builder(
            builder: (context) {
              final anchor = note.pdfAnchor!;
              final offset = pdfNoteAnchorDocumentPosition(
                anchor,
                page: page,
                pageRect: Offset.zero & pageRect.size,
              );
              final selected = anchor == _focusedPersonalNoteAnchor;
              void openNote() {
                if (_isChoosingPersonalNotePoint) return;
                setState(() => _focusedPersonalNoteAnchor = anchor);
                _openPersonalNotesPane();
                final bloc = context.read<PersonalNotesBloc>();
                openPersonalNotesTarget(
                  bloc,
                  bookId: note.bookId,
                  categoryId: widget.tab.book.categoryId,
                  lineNumber: note.lineNumber!,
                  pdfAnchor: anchor,
                );
              }

              // ui-lint: allow UIL-021 — עוגן ההערה מחושב בקואורדינטות הפיזיות של דף ה-PDF, ללא תלות בשפת הממשק (DD-20, §6.1).
              return Positioned(
                key: ValueKey('pdf-note-${note.id}'),
                left: offset.dx - 12,
                top: offset.dy - 12,
                width: 24,
                height: 24,
                child: PdfOverlayInteractionRegion(
                  onTap: (_) {
                    if (_isChoosingPersonalNotePoint) return false;
                    openNote();
                    return true;
                  },
                  child: Semantics(
                    button: true,
                    label: note.contentPlain,
                    onTap: openNote,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: selected
                            ? colors.primary
                            : colors.primaryContainer,
                        shape: BoxShape.circle,
                        border: Border.all(color: colors.primary, width: 2),
                      ),
                      child: Icon(
                        FluentIcons.note_24_regular,
                        size: AppTokens.iconSM,
                        color: selected
                            ? colors.onPrimary
                            : colors.onPrimaryContainer,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
    ];
  }

  void _onPersonalNoteNavigationRequested() {
    final controller = widget.tab.pdfViewerController;
    if (!mounted || !_personalNoteViewerReady || !controller.isReady) return;
    final anchor = widget.tab.takePersonalNoteNavigationRequest();
    if (anchor == null) return;
    unawaited(_navigateToPersonalNoteAnchor(anchor));
  }

  Future<void> _navigateToPersonalNoteAnchor(PdfNoteAnchor anchor) async {
    final generation = ++_pdfNoteNavigationGeneration;
    bool active() => mounted && generation == _pdfNoteNavigationGeneration;
    final controller = widget.tab.pdfViewerController;
    if (!_personalNoteMatchesDocument(anchor) ||
        anchor.pageNumber > controller.pageCount) {
      UiSnack.showError(NotesMessages.pdfNoteLocationUnavailable);
      return;
    }
    _rememberPdfLocation();
    try {
      final state = _bloc.state;
      final paneWasOpen = state is PdfBookLoaded && state.showRightPane;
      _openPersonalNotesPane();
      openPersonalNotesTarget(
        context.read<PersonalNotesBloc>(),
        bookId: personalNotesBookKey(widget.tab.book),
        categoryId: widget.tab.book.categoryId,
        lineNumber: anchor.pageNumber,
        pdfAnchor: anchor,
      );
      if (!paneWasOpen) {
        // פתיחת הפאנל משנה את רוחב המציג; מרכזים רק לאחר סיום ההנפשה.
        await WidgetsBinding.instance.endOfFrame;
        if (!active()) return;
        await Future<void>.delayed(AppTokens.animPanelSlide);
        if (!active()) return;
        await WidgetsBinding.instance.endOfFrame;
        if (!active()) return;
      }
      await _goToPageWithSpreadLock(anchor.pageNumber, duration: Duration.zero);
      if (!active()) return;
      final navigated = await navigateToPdfNoteAnchor(
        controller,
        anchor,
        isActive: active,
      );
      if (!active()) return;
      if (navigated) {
        setState(() => _focusedPersonalNoteAnchor = anchor);
      } else {
        UiSnack.showError(NotesMessages.pdfNoteLocationUnavailable);
      }
    } catch (_) {
      if (active()) UiSnack.showError(NotesMessages.pdfNoteLocationUnavailable);
    }
  }

  Future<void> _handlePrintPress(BuildContext context) async {
    final path = _resolvedPdfPath;
    if (!context.mounted || path == null) return;
    context.read<TourCubit>().recordInteraction(
      TourInteraction(type: TourInteractionType.printUsed),
    );
    final currentPage = widget.tab.pdfViewerController.isReady
        ? (widget.tab.pdfViewerController.pageNumber ?? widget.tab.pageNumber)
        : widget.tab.pageNumber;
    final currentLayoutMode = switch (_bloc.state) {
      PdfBookLoading loading => loading.layoutMode,
      PdfBookLoaded loaded => loaded.layoutMode,
      _ => PdfLayoutMode.regularView,
    };
    final initialPrintPage = resolveInitialPdfPrintPage(
      currentPage: currentPage,
      layoutMode: currentLayoutMode,
    );
    // pdfrx מנהל worker יחיד: PdfViewer פעיל ורסטור התצוגה המקדימה תוקעים
    // זה את זה, ולכן המציג מנותק כל עוד מסך ההדפסה פתוח.
    setState(() => _pdfViewerSuspended = true);
    await showDialogUntilTornDown(
      context: context,
      barrierDismissible: false,
      builder: (_) => PrintingScreen(
        data: Future.value(''),
        bookId: widget.tab.book.title,
        pdfFilePath: path,
        initialPage: initialPrintPage,
        isBookView: currentLayoutMode.isBookView,
        pdfOutline: widget.tab.outline.value ?? [],
      ),
    );
    if (mounted) {
      setState(() => _pdfViewerSuspended = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pdfViewFocusNode.requestFocus();
      });
    }
  }

  Widget _buildLayoutModeDropdown(BuildContext context, PdfBookLoaded state) {
    final isBookViewMode = state.layoutMode.isBookView;
    final iconData = isBookViewMode
        ? OtzariaIcons.book_open_medium_lines_24_regular
        : OtzariaIcons.book_24_regular;

    return AppPopupMenuButton<PdfLayoutMode>(
      tooltip: 'בחר מצב תצוגה',
      iconData: iconData,
      icon: Icon(iconData),
      position: PopupMenuPosition.under,
      onSelected: (layoutMode) {
        if (layoutMode == state.layoutMode) return;
        _lockedSpreadStartPage = null;

        final settingsBloc = context.read<SettingsBloc>();
        if (!settingsBloc.state.enablePerBookSettings) {
          settingsBloc.add(UpdatePdfBookViewByDefault(layoutMode.isBookView));
        }

        _bloc.add(pdf_events.SetLayoutMode(layoutMode));
      },
      initialValue: state.layoutMode,
      entries: [
        const AppMenuEntry(
          value: PdfLayoutMode.regularView,
          label: 'תצוגה רגילה',
          icon: OtzariaIcons.book_24_regular,
        ),
        AppMenuEntry(
          // בחירה חוזרת בתצוגת ספר משמרת את כיוון הזוגות שנבחר.
          value: isBookViewMode ? state.layoutMode : PdfLayoutMode.bookView,
          label: 'תצוגת ספר',
          icon: OtzariaIcons.book_open_medium_lines_24_regular,
        ),
        if (isBookViewMode)
          AppMenuEntry(
            value: state.layoutMode.hasCoverPage
                ? PdfLayoutMode.bookViewNoCover
                : PdfLayoutMode.bookView,
            label: state.layoutMode.hasCoverPage
                ? 'היפוך כיוון: התחלת הספר מימין (ללא עמוד ריק)'
                : 'היפוך כיוון: התחלת הספר משמאל (עם עמוד ריק)',
            icon: FluentIcons.arrow_swap_24_regular,
          ),
      ],
    );
  }
}

// ============================================================
// Helper classes for book view spread visualization
// ============================================================

enum _BookPageTurnDirection { next, previous }

class _PendingBookPageTurn {
  final int targetPage;
  final _BookPageTurnDirection direction;

  const _PendingBookPageTurn({
    required this.targetPage,
    required this.direction,
  });
}

class _BookPageTurnTransition {
  final _BookPageTurnDirection direction;
  final Rect viewportRect;
  final Size viewportLogicalSize;

  const _BookPageTurnTransition({
    required this.direction,
    required this.viewportRect,
    required this.viewportLogicalSize,
  });
}

/// תמונות כפולה ובעלותן; זהות העמודים פוסלת תוכן שהוחלף או הוזז.
class _PdfSpreadCacheEntry {
  final PdfDocument document;
  final List<PdfPage> pages;
  final Map<int, ui.Image> pageImages;
  final double renderScale;
  bool _isNeeded;
  PdfImageCacheEntry? budgetEntry;

  _PdfSpreadCacheEntry({
    required this.document,
    required this.pages,
    required this.pageImages,
    required this.renderScale,
    required this._isNeeded,
  });

  bool get isNeeded => _isNeeded;

  void setNeeded(bool needed) {
    if (_isNeeded == needed) return;
    _isNeeded = needed;
    budgetEntry?.touch(isNeeded: needed);
  }

  void dispose() {
    budgetEntry?.dispose();
    for (final image in pageImages.values) {
      image.dispose();
    }
    pageImages.clear();
  }
}

class _BookViewViewportMaskPainter extends CustomPainter {
  final Rect spreadViewportRect;
  final Color color;

  const _BookViewViewportMaskPainter(
    this.spreadViewportRect, {
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;

    if (spreadViewportRect.top > 0) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, size.width, spreadViewportRect.top),
        paint,
      );
    }
    if (spreadViewportRect.left > 0) {
      canvas.drawRect(
        Rect.fromLTWH(
          0,
          spreadViewportRect.top,
          spreadViewportRect.left,
          spreadViewportRect.height,
        ),
        paint,
      );
    }
    if (spreadViewportRect.right < size.width) {
      canvas.drawRect(
        Rect.fromLTWH(
          spreadViewportRect.right,
          spreadViewportRect.top,
          size.width - spreadViewportRect.right,
          spreadViewportRect.height,
        ),
        paint,
      );
    }
    if (spreadViewportRect.bottom < size.height) {
      canvas.drawRect(
        Rect.fromLTWH(
          0,
          spreadViewportRect.bottom,
          size.width,
          size.height - spreadViewportRect.bottom,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BookViewViewportMaskPainter oldDelegate) =>
      oldDelegate.spreadViewportRect != spreadViewportRect ||
      oldDelegate.color != color;
}

class _VisibleBookPage {
  final int pageNumber;
  final Rect viewportRect;
  final bool isLeftPage;
  final int outerStackPages;

  const _VisibleBookPage({
    required this.pageNumber,
    required this.viewportRect,
    required this.isLeftPage,
    required this.outerStackPages,
  });

  @override
  bool operator ==(Object other) =>
      other is _VisibleBookPage &&
      other.pageNumber == pageNumber &&
      other.viewportRect == viewportRect &&
      other.isLeftPage == isLeftPage &&
      other.outerStackPages == outerStackPages;

  @override
  int get hashCode =>
      Object.hash(pageNumber, viewportRect, isLeftPage, outerStackPages);
}

class _BookSpreadPainter extends CustomPainter {
  final List<_VisibleBookPage> pages;
  final Color pageEdgeColor;
  final Color stackColor;
  final Color stackShadowColor;
  final Color spineColor;

  const _BookSpreadPainter({
    required this.pages,
    required this.pageEdgeColor,
    required this.stackColor,
    required this.stackShadowColor,
    required this.spineColor,
  });

  static const double _layerOffsetX = 1.4;
  static const double _layerOffsetY = 0.85;
  static const double _pageEdgeInset = 1.0;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);

    for (final page in pages) {
      _paintOuterStack(canvas, page);
    }

    if (pages.length == 2) {
      final spineX =
          (pages[0].viewportRect.right + pages[1].viewportRect.left) / 2;
      final top = min(pages[0].viewportRect.top, pages[1].viewportRect.top);
      final bottom = max(
        pages[0].viewportRect.bottom,
        pages[1].viewportRect.bottom,
      );
      final spinePaint = Paint()
        ..color = spineColor
        ..strokeWidth = 1.2;
      canvas.drawLine(Offset(spineX, top), Offset(spineX, bottom), spinePaint);
    }

    canvas.restore();
  }

  void _paintOuterStack(Canvas canvas, _VisibleBookPage page) {
    final layerCount = _stackLayerCount(page.outerStackPages);
    if (layerCount == 0) return;

    final rect = page.viewportRect;
    final direction = page.isLeftPage ? -1.0 : 1.0;
    final baseShadowPaint = Paint()
      ..color = stackShadowColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    for (var i = layerCount; i >= 1; i--) {
      final offsetX = direction * i * _layerOffsetX;
      final offsetY = i * _layerOffsetY;
      final outerX = page.isLeftPage
          ? rect.left + offsetX
          : rect.right + offsetX;
      final sidePath = Path()
        ..moveTo(
          page.isLeftPage
              ? rect.left + _pageEdgeInset
              : rect.right - _pageEdgeInset,
          rect.top,
        )
        ..lineTo(outerX, rect.top + offsetY)
        ..lineTo(outerX, rect.bottom + offsetY)
        ..lineTo(
          page.isLeftPage
              ? rect.left + _pageEdgeInset
              : rect.right - _pageEdgeInset,
          rect.bottom,
        )
        ..close();

      final alphaFactor = 0.22 + ((layerCount - i) * 0.06);
      final fillPaint = Paint()
        ..color = stackColor.withValues(alpha: alphaFactor.clamp(0.0, 0.55))
        ..style = PaintingStyle.fill;
      canvas.drawPath(sidePath, fillPaint);
      canvas.drawPath(sidePath, baseShadowPaint);
    }

    final edgePaint = Paint()
      ..color = pageEdgeColor.withValues(alpha: 0.38)
      ..strokeWidth = 1.0;
    final edgeX = page.isLeftPage ? rect.left : rect.right;
    canvas.drawLine(
      Offset(edgeX, rect.top),
      Offset(edgeX, rect.bottom),
      edgePaint,
    );
  }

  int _stackLayerCount(int pagesCount) {
    if (pagesCount <= 0) return 0;
    return ((pagesCount / 36).ceil()).clamp(1, 10);
  }

  @override
  bool shouldRepaint(_BookSpreadPainter oldDelegate) =>
      !listEquals(oldDelegate.pages, pages) ||
      oldDelegate.pageEdgeColor != pageEdgeColor ||
      oldDelegate.stackColor != stackColor ||
      oldDelegate.stackShadowColor != stackShadowColor ||
      oldDelegate.spineColor != spineColor;
}

/// Full-viewport background painter for the page-turn animation.
///
/// Draws the pre-animation snapshot over the **entire** viewer area, but
/// punches a transparent hole in the portion of the spread that has already
/// been revealed by the animation — so the new PDF pages show through there
/// while the rest of the viewer still shows the old snapshot.
class _BookPageTurnBackgroundPainter extends CustomPainter {
  final ui.Image snapshot;
  final ui.Image? targetSnapshot;

  /// Position of the spread (book pages) inside the full viewer, in logical
  /// pixels of the viewer's coordinate space.
  final Rect spreadRect;
  final double progress;
  final _BookPageTurnDirection direction;
  final Color shadowColor;
  final Color edgeColor;

  const _BookPageTurnBackgroundPainter({
    required this.snapshot,
    required this.targetSnapshot,
    required this.spreadRect,
    required this.progress,
    required this.direction,
    required this.shadowColor,
    required this.edgeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final destRect = Offset.zero & size;
    final sourceRect = Rect.fromLTWH(
      0,
      0,
      snapshot.width.toDouble(),
      snapshot.height.toDouble(),
    );

    final revealedPath = _computeRevealedPath();
    final revealedEdgeX = _computeRevealedEdgeX();

    if (revealedPath == null) {
      // Nothing revealed yet — draw full snapshot without clipping.
      canvas.drawImageRect(snapshot, sourceRect, destRect, Paint());
      return;
    }

    // Draw snapshot everywhere EXCEPT the revealed portion of the spread.
    // Using an even-odd path (outer rect + hole rect) as a clip means the
    // inner (hole) region is not drawn into — the new PDF shows through there.
    canvas.save();
    final clipPath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(destRect)
      ..addPath(revealedPath, Offset.zero);
    canvas.clipPath(clipPath);
    canvas.drawImageRect(snapshot, sourceRect, destRect, Paint());
    canvas.restore();

    final target = targetSnapshot;
    if (target != null) {
      canvas.save();
      canvas.clipPath(revealedPath);
      canvas.drawImageRect(
        target,
        Rect.fromLTWH(0, 0, target.width.toDouble(), target.height.toDouble()),
        destRect,
        Paint(),
      );
      canvas.restore();
    }

    if (revealedEdgeX != null) {
      _paintRevealedPageEdge(canvas, revealedEdgeX);
    }
  }

  void _paintRevealedPageEdge(Canvas canvas, double edgeX) {
    final fade = pageTurnDecorationFade(progress);
    if (fade <= 0.01) return;

    final isNext = direction == _BookPageTurnDirection.next;
    final shadowWidth = min(spreadRect.width * 0.045, 34.0);
    final shadowRect = isNext
        ? Rect.fromLTWH(
            edgeX - shadowWidth,
            spreadRect.top,
            shadowWidth,
            spreadRect.height,
          )
        : Rect.fromLTWH(edgeX, spreadRect.top, shadowWidth, spreadRect.height);

    canvas.drawRect(
      shadowRect,
      Paint()
        ..shader = LinearGradient(
          begin: isNext ? Alignment.centerRight : Alignment.centerLeft,
          end: isNext ? Alignment.centerLeft : Alignment.centerRight,
          colors: [
            shadowColor.withValues(alpha: 0.16 * fade),
            shadowColor.withValues(alpha: 0.0),
          ],
        ).createShader(shadowRect),
    );

    canvas.drawLine(
      Offset(edgeX, spreadRect.top),
      Offset(edgeX, spreadRect.bottom),
      Paint()
        ..color = edgeColor.withValues(alpha: 0.52 * fade)
        ..strokeWidth = 1,
    );
  }

  /// Returns the portion of the spread rect that the animation has already
  /// swept past (where the new page should be visible).
  Path? _computeRevealedPath() {
    final edgeX = _computeRevealedEdgeX();
    if (edgeX == null) {
      return null;
    }

    final revealedRect = direction == _BookPageTurnDirection.next
        ? Rect.fromLTRB(
            spreadRect.left,
            spreadRect.top,
            edgeX,
            spreadRect.bottom,
          )
        : Rect.fromLTRB(
            edgeX,
            spreadRect.top,
            spreadRect.right,
            spreadRect.bottom,
          );

    if (revealedRect.width <= 0) {
      return null;
    }
    return Path()..addRect(revealedRect);
  }

  /// הקצה האחורי של היריעה המתהפכת — הגבול בין העמוד שנחשף לדף שבאוויר.
  double? _computeRevealedEdgeX() {
    if (progress <= 0.0 || spreadRect.isEmpty) {
      return null;
    }

    final turnLeftPage = direction == _BookPageTurnDirection.next;
    final geometry = PageTurnGeometry.compute(
      spineX: spreadRect.width / 2,
      pageWidth: spreadRect.width / 2,
      height: spreadRect.height,
      progress: progress,
      turnLeftPage: turnLeftPage,
    );

    return (spreadRect.left + geometry.trailingX(turnLeftPage))
        .clamp(spreadRect.left, spreadRect.right)
        .toDouble();
  }

  @override
  bool shouldRepaint(_BookPageTurnBackgroundPainter old) =>
      old.progress != progress ||
      old.snapshot != snapshot ||
      old.targetSnapshot != targetSnapshot ||
      old.spreadRect != spreadRect ||
      old.direction != direction ||
      old.shadowColor != shadowColor ||
      old.edgeColor != edgeColor;
}

class _BookPageTurnPainter extends CustomPainter {
  final ui.Image snapshot;
  final ui.Image? targetSnapshot;
  final Rect snapshotViewportRect;
  final Size viewportLogicalSize;
  final double progress;
  final _BookPageTurnDirection direction;
  final Color pageBackColor;
  final Color shadowColor;
  final Color edgeColor;

  const _BookPageTurnPainter({
    required this.snapshot,
    required this.targetSnapshot,
    required this.snapshotViewportRect,
    required this.viewportLogicalSize,
    required this.progress,
    required this.direction,
    required this.pageBackColor,
    required this.shadowColor,
    required this.edgeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }

    if (progress <= 0.001) {
      return;
    }

    final viewportRect = Offset.zero & size;
    final turnLeftPage = direction == _BookPageTurnDirection.next;
    final geometry = PageTurnGeometry.compute(
      spineX: viewportRect.center.dx,
      pageWidth: viewportRect.width / 2,
      height: viewportRect.height,
      progress: progress,
      turnLeftPage: turnLeftPage,
    );
    final shadeStrength = geometry.shadeStrength;

    _paintSilhouetteShadows(
      canvas: canvas,
      viewportRect: viewportRect,
      geometry: geometry,
      turnLeftPage: turnLeftPage,
    );
    // צל השדרה חייב להיצבע לפני הרצועות — באמצע הדפדוף הדף המתעקל חוצה
    // את השדרה ואמור להסתיר אותו.
    _paintSpineShadow(canvas, viewportRect, shadeStrength);

    final hasTarget = targetSnapshot != null;
    final backImage = targetSnapshot ?? snapshot;
    Rect? backBounds;

    // תחום הצילום בקואורדינטות המקומיות של הכפולה — כשהכפולה גולשת
    // מהתצוגה, רצועות נחתכות אליו יעד-ומקור יחד כדי שלא להימתח.
    final snapshotCoverage = Rect.fromLTWH(
      -snapshotViewportRect.left,
      -snapshotViewportRect.top,
      viewportLogicalSize.width,
      viewportLogicalSize.height,
    );

    // מהשדרה אל הקצה החופשי — כך הרצועות שכבר התקפלו נצבעות מעל אלה שמתחתן.
    for (final strip in geometry.strips) {
      if (strip.width <= 0.01) {
        continue;
      }
      final destinationRect = Rect.fromLTWH(
        strip.left,
        strip.top,
        strip.width + 0.5,
        strip.height,
      );
      final sourceImage = strip.showsFront ? snapshot : backImage;
      final clamped = clampStripToSnapshotCoverage(
        dest: destinationRect,
        source: _turningPageSourceStripRect(
          image: sourceImage,
          viewportRect: viewportRect,
          turnLeftPage: turnLeftPage,
          sampleOppositeHalf: !strip.showsFront && hasTarget,
          u0: strip.u0,
          u1: strip.u1,
        ),
        coverage: snapshotCoverage,
      );
      if (clamped == null) {
        continue;
      }

      final paint = Paint();
      if (!strip.showsFront) {
        canvas.drawRect(clamped.dest, Paint()..color = pageBackColor);
        if (!hasTarget) {
          paint.colorFilter = ColorFilter.mode(
            pageBackColor.withValues(alpha: 0.30),
            BlendMode.srcATop,
          );
        }
        backBounds = backBounds?.expandToInclude(clamped.dest) ?? clamped.dest;
      }
      canvas.drawImageRect(sourceImage, clamped.source, clamped.dest, paint);

      // הצללה לפי ההטיה: כהה יותר ככל שהרצועה קרובה לקו הקיפול.
      final shadeAlpha = strip.showsFront
          ? strip.tilt * (0.08 + 0.30 * strip.distance)
          : strip.tilt * (0.05 + 0.22 * (1 - strip.distance));
      if (shadeAlpha > 0.01) {
        canvas.drawRect(
          clamped.dest,
          Paint()..color = shadowColor.withValues(alpha: shadeAlpha),
        );
      }
    }

    if (backBounds != null && backBounds.width > 24) {
      _paintPaperFibers(canvas, backBounds, shadeStrength);
    }

    _paintFreeEdge(canvas, geometry, shadeStrength);
  }

  /// צללים רכים שהיריעה המורמת מטילה משני צידיה על העמודים השטוחים.
  void _paintSilhouetteShadows({
    required Canvas canvas,
    required Rect viewportRect,
    required PageTurnGeometry geometry,
    required bool turnLeftPage,
  }) {
    if (geometry.shadeStrength <= 0.01) return;

    final shadowWidth =
        viewportRect.width * 0.07 * (0.3 + 0.7 * geometry.shadeStrength);

    void paintEdgeShadow(double edgeX, bool fadeLeft, double baseAlpha) {
      final shadowRect = fadeLeft
          ? Rect.fromLTWH(
              edgeX - shadowWidth,
              0,
              shadowWidth,
              viewportRect.height,
            )
          : Rect.fromLTWH(edgeX, 0, shadowWidth, viewportRect.height);
      if (shadowRect.width <= 0) return;
      canvas.drawRect(
        shadowRect,
        Paint()
          ..shader = LinearGradient(
            begin: fadeLeft ? Alignment.centerRight : Alignment.centerLeft,
            end: fadeLeft ? Alignment.centerLeft : Alignment.centerRight,
            colors: [
              shadowColor.withValues(alpha: baseAlpha * geometry.shadeStrength),
              shadowColor.withValues(alpha: 0.0),
            ],
          ).createShader(shadowRect),
      );
    }

    final trailing = geometry.trailingX(turnLeftPage);
    final leading = geometry.leadingX(turnLeftPage);
    paintEdgeShadow(trailing, turnLeftPage, 0.28);
    if (geometry.hasBackStrips &&
        (leading - viewportRect.center.dx).abs() > 2) {
      paintEdgeShadow(leading, !turnLeftPage, 0.20);
    }
  }

  /// קו הקצה החופשי של הדף, בגובה המוקרן שלו (כולל הגדלת הפרספקטיבה).
  void _paintFreeEdge(
    Canvas canvas,
    PageTurnGeometry geometry,
    double shadeStrength,
  ) {
    canvas.drawLine(
      Offset(geometry.freeEdgeX, geometry.freeEdgeTop),
      Offset(geometry.freeEdgeX, geometry.freeEdgeBottom),
      Paint()
        ..color = edgeColor.withValues(alpha: shadeStrength * 0.80)
        ..strokeWidth = 1.4,
    );
  }

  void _paintPaperFibers(Canvas canvas, Rect bounds, double shadeStrength) {
    final fiberPaint = Paint()
      ..color = edgeColor.withValues(alpha: shadeStrength * 0.12)
      ..strokeWidth = 0.8;
    final step = max(8.0, bounds.height / 42);
    for (var y = bounds.top + step; y < bounds.bottom; y += step) {
      canvas.drawLine(
        Offset(bounds.left + 4, y),
        Offset(bounds.right - 4, y),
        fiberPaint,
      );
    }
  }

  void _paintSpineShadow(
    Canvas canvas,
    Rect viewportRect,
    double shadeStrength,
  ) {
    final spineRect = Rect.fromCenter(
      center: viewportRect.center,
      width: 12,
      height: viewportRect.height,
    );

    canvas.drawRect(
      spineRect,
      Paint()
        ..shader = LinearGradient(
          colors: [
            shadowColor.withValues(alpha: 0.0),
            shadowColor.withValues(alpha: shadeStrength * 0.26),
            shadowColor.withValues(alpha: 0.0),
          ],
        ).createShader(spineRect),
    );
  }

  Rect _turningPageSourceStripRect({
    required ui.Image image,
    required Rect viewportRect,
    required bool turnLeftPage,
    required bool sampleOppositeHalf,
    required double u0,
    required double u1,
  }) {
    final pageWidth = viewportRect.width / 2;
    final effectiveTurnLeftPage = sampleOppositeHalf
        ? !turnLeftPage
        : turnLeftPage;
    final localRect = effectiveTurnLeftPage
        ? Rect.fromLTWH(
            pageWidth - (u1 * pageWidth),
            0,
            (u1 - u0) * pageWidth,
            viewportRect.height,
          )
        : Rect.fromLTWH(
            pageWidth + (u0 * pageWidth),
            0,
            (u1 - u0) * pageWidth,
            viewportRect.height,
          );

    return _sourceRectForLocalRect(image, localRect);
  }

  Rect _sourceRectForLocalRect(ui.Image image, Rect localRect) {
    final pixelRatioX = image.width / viewportLogicalSize.width;
    final pixelRatioY = image.height / viewportLogicalSize.height;

    return Rect.fromLTWH(
      (snapshotViewportRect.left + localRect.left) * pixelRatioX,
      (snapshotViewportRect.top + localRect.top) * pixelRatioY,
      localRect.width * pixelRatioX,
      localRect.height * pixelRatioY,
    );
  }

  @override
  bool shouldRepaint(_BookPageTurnPainter oldDelegate) =>
      oldDelegate.snapshot != snapshot ||
      oldDelegate.targetSnapshot != targetSnapshot ||
      oldDelegate.snapshotViewportRect != snapshotViewportRect ||
      oldDelegate.viewportLogicalSize != viewportLogicalSize ||
      oldDelegate.progress != progress ||
      oldDelegate.direction != direction ||
      oldDelegate.pageBackColor != pageBackColor ||
      oldDelegate.shadowColor != shadowColor ||
      oldDelegate.edgeColor != edgeColor;
}

/// Listener variant that registers with [PointerSignalResolver] only for
/// [PointerScrollEvent] (mouse wheel / Ctrl+scroll).
///
/// [PointerScaleEvent] (trackpad two-finger pinch) deliberately bypasses the
/// resolver so the underlying pdfrx InteractiveViewer can claim it and zoom
/// at the correct focal point (cursor position) instead of the viewport center.
class _PdfScrollOnlyListener extends SingleChildRenderObjectWidget {
  const _PdfScrollOnlyListener({required this.onPointerSignal, super.child});

  final void Function(PointerSignalEvent) onPointerSignal;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPdfScrollOnlyListener(onPointerSignal: onPointerSignal);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPdfScrollOnlyListener renderObject,
  ) {
    renderObject.onPointerSignal = onPointerSignal;
  }
}

class _RenderPdfScrollOnlyListener extends RenderProxyBoxWithHitTestBehavior {
  _RenderPdfScrollOnlyListener({required this._onPointerSignal})
    : super(behavior: HitTestBehavior.translucent);

  void Function(PointerSignalEvent) _onPointerSignal;

  set onPointerSignal(void Function(PointerSignalEvent) value) {
    _onPointerSignal = value;
  }

  @override
  void handleEvent(PointerEvent event, HitTestEntry entry) {
    if (event is PointerScrollEvent) {
      GestureBinding.instance.pointerSignalResolver.register(
        event,
        _onPointerSignal,
      );
    }
    // PointerScaleEvent is not claimed — pdfrx zooms at the correct focal point
  }
}
