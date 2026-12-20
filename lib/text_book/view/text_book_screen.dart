import 'package:otzaria/text_book/utils/view_mode_preferences.dart';
import 'package:otzaria/migration/models/alt_toc_structure.dart';
import 'package:otzaria/widgets/navigation/book_view_fit_action.dart';
import 'package:otzaria/widgets/layout/chrome_auto_hide.dart';
import 'package:otzaria/book_common/utils/reading_font_size.dart';
import 'package:otzaria/text_book/view/reader_export_actions.dart';
import 'package:otzaria/text_book/view/reader_print_actions.dart';
import 'package:otzaria/text_book/view/reader_shamor_zachor_actions.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';

import 'package:otzaria/core/windowing/window_fullscreen_top_bar.dart';
import 'package:otzaria/book_protection/utils/copy_guard.dart';
import 'package:otzaria/bookmarks/view/book_bookmarks_action.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/book_common/view/parallel_editions_action.dart';
import 'package:otzaria/plugins/utils/reader_plugin_toolbar_actions.dart';

import 'dart:math';
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/messages/text_book_messages.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/tour/tour_target_keys.dart';
import 'package:provider/provider.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/bookmarks/utils/section_bookmark.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/settings/settings_exports.dart' hide UpdateFontSize;
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/companion/companion_books.dart';
import 'package:otzaria/text_book/companion/tur_shulchan_aruch.dart';
import 'package:otzaria/widgets/navigation/reader_nav_center.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/utils/book_versions_action.dart';
import 'package:otzaria/text_book/utils/dibburim_structure.dart';
import 'package:otzaria/text_book/utils/per_book_display_settings.dart';
import 'package:otzaria/text_display/view/text_display_bar_button.dart';
import 'package:otzaria/text_book/utils/reader_build_policy.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/widgets/reader_back_button.dart';
import 'package:otzaria/book_common/view/reading_history_tooltip.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/services/parallel_editions_service.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/library/view/book_versions_dialog.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/text_book/view/text_book_scaffold.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_actions.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_index_map.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_toolbar_labels.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';
import 'package:otzaria/text_book/view/toc_navigator_screen.dart';
import 'package:otzaria/text_book/view/widgets/nav_panel_tour_target.dart';
import 'package:otzaria/text_book/view/alt_toc_sidebar_view.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/utils/file/page_converter.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show replaceHolyNames;
import 'package:otzaria/book_common/view/book_source_dialog.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_screen.dart'
    show PageShapeColumnsControl;
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:otzaria/personal_notes/utils/personal_note_source_selection.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/services/marker_actions.dart';
import 'package:otzaria/marker/services/marker_reader_layer.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/view/reader/marker_reader_selection.dart';
import 'package:otzaria/marker/view/reader/marker_toolbar_action.dart';
import 'package:otzaria/text_book/view/selection/keyboard_selection_settings.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/shortcuts/keyboard_shortcuts.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:otzaria/widgets/navigation/book_view_actions.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/services/plugin_text_reader_registry.dart';
import 'package:otzaria/plugins/utils/plugin_toolbar_actions.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/utils/plugin_context_menu_entries.dart';
import 'package:otzaria/plugins/utils/plugin_filter_book_resolver.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/text_book/view/selection/plugin_selection_payload.dart';
import 'package:otzaria/text_book/utils/reader_plugin_menu_entries.dart'
    show withSelectionEventDivineNames;
import 'package:otzaria/core/messages/plugin_messages.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/misc/ctrl_wheel_zoom.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/widgets/misc/touch_pinch_scale_recognizer.dart';
import 'package:otzaria/settings/services/nikud_display_service.dart';
import 'package:otzaria/utils/link_helpers.dart';
import 'package:otzaria/text_book/utils/link_processing.dart'
    show splitContentLines;
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';

/// המקום המינימלי לתוכן הספר כדי שחלונית הניווט תידחק ליד התוכן. מתחת לזה
/// היא נפתחת כ-overlay.
final double _kNavMinMainContentWidth =
    SidePaneSpecs.textReaderNav.minMainContentWidth;

// קבועים למצבי תצוגה (למניעת magic strings)
const String _viewModeSplit = 'split';
const String _viewModeBelow = 'below';
const String _viewModePage = 'page';
const String _viewModeFixed = 'fixed';
// פעולה (לא מצב תצוגה): פתיחת כרטיסיית מפרשים נפרדת
const String _actionOpenCommentatorsTab = 'open_commentators_tab';

/// כרטיסיית מפרשים מוצעת אלא אם הטעינה הסתיימה ולספר אין אף מפרש (#7847).
/// בזמן הטעינה הפריט נשאר, כדי שלא יהבהב בספר שיש בו מפרשים.
bool _offersCommentatorsTab(TextBookLoaded state) =>
    !state.commentatorsLoaded ||
    !state.commentatorsLoadSucceeded ||
    state.availableCommentators.isNotEmpty;

/// האם רענון הספרייה [libState] שינה את תוכן ספר אישי [book] או את כותרותיו.
bool _userBookChangedByLibraryReload(TextBook book, LibraryState libState) {
  if (!book.isUserBook) return false;
  if (libState.userContentChanged) return true;
  final key = BookIdentity.keyOf(book);
  return libState.changedBooksToIndex?.any(
        (changed) => BookIdentity.keyOf(changed) == key,
      ) ??
      false;
}

class TextBookViewerBloc extends StatefulWidget {
  final void Function(OpenedTab) openBookCallback;
  final TextBookTab tab;
  final bool isInCombinedView;

  const TextBookViewerBloc({
    super.key,
    required this.openBookCallback,
    required this.tab,
    this.isInCombinedView = false,
  });

  @override
  State<TextBookViewerBloc> createState() => _TextBookViewerBlocState();
}

class _TextBookViewerBlocState extends State<TextBookViewerBloc>
    with
        TickerProviderStateMixin,
        AutomaticKeepAliveClientMixin,
        ReaderShamorZachorActions<TextBookViewerBloc>,
        ReaderPrintActions<TextBookViewerBloc>,
        ReaderExportActions<TextBookViewerBloc> {
  @override
  bool get wantKeepAlive => true;

  @override
  TextBookTab get readerTab => widget.tab;

  /// האם חיצי הניווט נכנסו לסרגל בפריסה האחרונה. כשלא, הם בראש "עוד".
  final _navPlacement = ReaderNavPlacement();
  final FocusNode textSearchFocusNode = FocusNode();
  final FocusNode navigationSearchFocusNode = FocusNode();
  final FocusNode altTitlesSearchFocusNode = FocusNode();
  final FocusNode _bookContentFocusNode = FocusNode(); // FocusNode לתוכן הספר
  late TabController tabController;

  /// פעולות החיפוש של לשוניות החלונית — מוזנות לסרגל שבסרגל העליון.
  final NavPanelSearchHost _searchHost = NavPanelSearchHost();
  late final ValueNotifier<double> _sidebarWidth;
  late final StreamSubscription<SettingsState> _settingsSub;
  late final StreamSubscription<TextBookState> _textBookSub;
  StreamSubscription<LibraryState>? _libraryReloadSub;
  StreamSubscription<BookmarkState>? _bookmarksSub;
  WorkspaceScope _bookmarkScope = WorkspaceScope.all;
  bool _pendingTextDisplayPolicyReload = false;
  bool _pendingFontFamilyReload = false;
  bool _pendingNikudSettingsReload = false;
  bool _pendingPunctuationSettingsReload = false;
  int? _sidebarTabIndex; // אינדקס הכרטיסייה בסרגל הצדי
  // נפרד מהבחירה הזכורה: סגירה מבטלת בקשה, אך שומרת את הלשונית לפתיחה חוזרת.
  bool _sidebarOpenRequested = false;
  // עוקב אחרי מצב הפאנל הצדדי כדי לבקש פוקוס לשדה החיפוש רק ברגע שהפאנל
  // נפתח (false→true) ולא בכל rebuild - אחרת היה גונב פוקוס מתוכן הספר.
  bool _wasLeftPaneShown = false;

  /// לשונית החיפוש נבחרה בפתיחת הספר (מתוצאת חיפוש) ולא בהקשה של המשתמש.
  bool _searchTabAutoSelected = false;
  FocusRepository? _focusRepository; // שמירת הפניה לשימוש ב-dispose
  String? _selectedTextForSearch;
  int?
  _selectedLineForNote; // שורת המקור של הטקסט המסומן, ליצירת הערה בקיצור מקשים
  int? _selectedColumnForNote; // עמודת הבחירה — לזיהוי המופע הנכון כשהטקסט חוזר בשורה
  Book? _pdfBook; // Companion PDF
  bool _hasResolvedCompanionPdf = false;
  // מהדורות מקבילות ללחצן המובנה: המובנית ראשונה, אחריה היברובוקס מקומיות.
  List<ParallelEdition> _parallelEditions = const [];
  List<TextBook> _turShulchanAruchPairs = const [];
  bool _hasBookVersions = false;
  // מצב חלונית הצד שזוהה לאחרונה, לעיגון-מחדש של הטקסט בעת פתיחה/סגירה.
  bool _lastShowLeftPaneForReanchor = false;
  // האם החלונית דוחקת את התוכן (wide). ב-overlay הרוחב לא משתנה ולכן ה-reanchor
  // מיותר — וה-jumpTo שלו מבטל אנימציית ניווט פעילה מבחירה בסרגל הצד.
  bool _paneUsesPushLayout = false;
  final _navPeek = NavPanelPeekController();

  /// מונה כמה פעמים רץ ה-reanchor בעקבות פתיחה/סגירת החלונית. לבדיקת הרגרסיה:
  /// חייב לרוץ במצב push ולהידכא ב-overlay.
  @visibleForTesting
  int reanchorOnPaneToggleCount = 0;

  // גודל הגופן שזוהה לאחרונה, לעיגון-מחדש של הטקסט בעת שינוי גודל (issue #915).
  double? _lastFontSizeForReanchor;
  int? _lastReportedLinkHighlightLine;

  /// מונה כמה פעמים רץ ה-reanchor בעקבות שינוי גודל גופן. לבדיקת הרגרסיה.
  @visibleForTesting
  int reanchorOnFontSizeCount = 0;

  // details.scale מצטבר מתחילת המחווה, ולכן חובה בסיס קבוע שנלכד בתחילתה —
  // הכפלה ב-state החי מתרכבת בכל rebuild והגופן קופץ לקצה ה-clamp.
  double? _pinchStartFontSize;

  // Key עבור PageShapeScreen
  final GlobalKey _pageShapeKey = GlobalKey();
  final GlobalKey _splitViewKey = GlobalKey();

  // בדיקת הכותרות החלופיות מסתיימת אחרי הבנייה ומשנה את מספר הלשוניות; בלי
  // מפתח גלובלי לשונית החיפוש נבנית מאפס ומה שהוקלד בה עד אז אובד (issue #1263).
  final GlobalKey _searchTabKey = GlobalKey();
  final _searchViewKey = GlobalKey<TextBookSearchViewState>();
  Object? _searchViewInputs;
  TextBookSearchView? _searchView;
  TocViewer? _tocView;

  // בקשה לפתיחת דיאלוג הגדרות צורת הדף מתוך PageShapeScreen (עדכון חי)
  final ValueNotifier<int> _pageShapeOpenSettingsNotifier = ValueNotifier<int>(
    0,
  );

  // RepaintBoundary key עבור הדפסה של "צורת הדף" כפי שמוצג
  final GlobalKey _pageShapePrintBoundaryKey = GlobalKey();

  // בקשות לפתיחת חלונית פנימית ב"צורת הדף": 0=קישורים, 1=הערות
  final ValueNotifier<int?> _pageShapeSidebarTabNotifier = ValueNotifier<int?>(
    null,
  );

  // Cache לרשימת אינדקסי TOC ממוינת - למניעת חישוב מחדש בכל לחיצה
  List<int>? _cachedTocIndices;
  String? _cachedTocBookTitle;
  List<TocEntry>? _cachedToc;

  @override
  Future<Uint8List?> capturePageShapeViewPng() async {
    final boundaryContext = _pageShapePrintBoundaryKey.currentContext;
    if (boundaryContext == null) return null;

    final renderObject = boundaryContext.findRenderObject();
    if (renderObject is! RenderRepaintBoundary) return null;

    final pixelRatio = View.of(boundaryContext).devicePixelRatio;

    // ודא שהמסך צויר לפני צילום
    await WidgetsBinding.instance.endOfFrame;

    if (!mounted) return null;

    final image = await renderObject.toImage(pixelRatio: pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data?.buffer.asUint8List();
  }

  void _handleBookSourcePress(BuildContext context, TextBookLoaded state) {
    context.read<TourCubit>().recordInteraction(
      TourInteraction(type: TourInteractionType.bookSourceViewed),
    );
    showBookDetailsDialog(context, state.book);
  }

  @override
  void initState() {
    super.initState();
    // סימוני המרקר נצבעים בקורא מכאן ואילך; הסימונים נטענים לפי ספר.
    MarkerReaderLayer.ensureRegistered();

    // טעינת נתוני שמור וזכור ברקע כדי שהמצב יהיה נכון בפתיחת ספר
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }

      _resolveBookVersions();

      context.read<ShamorZachorDataProvider>().ensureLoaded().then((_) {
        if (mounted) {
          context.read<ShamorZachorProgressProvider>().ensureLoaded();
        }
      });
    });

    // האזנה לקיצורי הניווט הגלובליים (קטע/דף-פרק קודם והבא).
    widget.tab.navPreviousSegmentNotifier.addListener(_onPreviousSegmentKey);
    widget.tab.navNextSegmentNotifier.addListener(_onNextSegmentKey);
    widget.tab.navPreviousTocNotifier.addListener(_onNavPreviousToc);
    widget.tab.navNextTocNotifier.addListener(_onNavNextToc);
    widget.tab.navPreviousTopTocNotifier.addListener(_onNavPreviousTopToc);
    widget.tab.navNextTopTocNotifier.addListener(_onNavNextTopToc);

    // רישום ה-FocusNode ב-FocusRepository
    _focusRepository = context.read<FocusRepository>();
    _focusRepository!.registerBookContentFocusNode(_bookContentFocusNode);

    // ה-listener מקבל רק שינויים אחרי ההרשמה; כשהמסך נבנה על state שכבר
    // טעון, בלי זריעה כאן שינוי הגופן הראשון היה נחשב "ראשון" ומדלג על העיגון.
    final initialBlocState = context.read<TextBookBloc>().state;
    if (initialBlocState is TextBookLoaded) {
      _lastFontSizeForReanchor = initialBlocState.fontSize;
    }

    // טעינת הגדרות פר-ספר
    _loadPerBookSettings();

    // רענון ספרייה (למשל אחרי התקנת קבצי התלמוד) עשוי להוסיף מהדורות
    // מקבילות — מאתרים מחדש כדי שהכפתור יופיע בלי לפתוח את הטאב מחדש.
    // עץ בלי LibraryBloc (בדיקות widget) פשוט מוותר על הרענון.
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
        if (_userBookChangedByLibraryReload(widget.tab.book, libState)) {
          // טאב חדש טוען מחדש תוכן, כותרות וסימני מקטעים, ושומר את המיקום.
          context.read<TabsBloc>().add(
            ReplaceTab(oldTab: widget.tab, newTab: widget.tab.clone()),
          );
          return;
        }
        _hasResolvedCompanionPdf = false;
        _resolveCompanionPdf();
      });
    } on ProviderNotFoundException {
      // בדיקות widget בונות את המסך בלי LibraryBloc.
    }

    widget.tab.personalNotesPaneRequest.addListener(_schedulePersonalNotesPane);
    _schedulePersonalNotesPane();

    // וודא שהמיקום הנוכחי נשמר בטאב

    // עם searchText מתחילים בלשונית 'חיפוש', ואחרת ב'ניווט'.
    // highlightText לא פותח את חלונית החיפוש
    _watchBookBookmarks();
    _searchTabAutoSelected = widget.tab.searchText.isNotEmpty;
    final initialIndex = _searchTabAutoSelected
        ? _searchTabIndex
        : _navTabIndex;

    // יוצרים את בקר הלשוניות עם האינדקס ההתחלתי שקבענו
    tabController = TabController(
      length: _tabCount,
      vsync: this,
      initialIndex: initialIndex,
      animationDuration: AppMotion.tabSwitch,
    );
    tabController.addListener(_handleTabChange);
    // ה-listener נורה רק על שינוי, ובלי סימון מיידי סרגל החיפוש מושבת
    // (issue #1063). לשונית אוטומטית נסמכת ב-didChangeDependencies, שם ידוע הרוחב.
    if (!_searchTabAutoSelected) _searchHost.activeTab = tabController.index;

    // בדיקה האם יש כותרות חלופיות
    _checkAltTitles();

    _sidebarWidth = ValueNotifier<double>(
      Settings.getValue<double>('key-sidebar-width', defaultValue: 300)!,
    );

    // שמירת הגדרות נוכחיות כדי לזהות שינויים
    final settingsBloc = context.read<SettingsBloc>();
    final textBookBloc = context.read<TextBookBloc>();
    String previousFontFamily = settingsBloc.state.fontFamily;
    SettingsState previousSettingsState = settingsBloc.state;

    _settingsSub = settingsBloc.stream.listen((state) {
      _sidebarWidth.value = state.sidebarWidth;

      if (!mounted) return;
      applyBookFontDefaults(textBookBloc, previousSettingsState, state);

      // משפחת הגופן או כל חריץ בתצוגת הטקסט (גם העתקה וייצוא) — טעינה מחדש
      final isNikudSettingsChange = shouldReloadForNikudSettingsChange(
        previous: previousSettingsState,
        current: state,
      );
      final isPunctuationSettingsChange =
          shouldReloadForPunctuationSettingsChange(
            previous: previousSettingsState,
            current: state,
          );
      final isFontFamilyChange = state.fontFamily != previousFontFamily;
      final isTextDisplayPolicyChange =
          state.textDisplayPolicy != previousSettingsState.textDisplayPolicy;
      if (isFontFamilyChange || isTextDisplayPolicyChange) {
        previousFontFamily = state.fontFamily;
        previousSettingsState = state;

        if (!mounted) return;

        final currentState = textBookBloc.state;
        if (currentState is TextBookLoaded) {
          _reloadTextBookForSettings(
            textBookBloc: textBookBloc,
            currentState: currentState,
            settings: state,
            nikudSettingsChanged: isNikudSettingsChange,
            punctuationSettingsChanged: isPunctuationSettingsChange,
          );
        } else {
          _pendingFontFamilyReload |= isFontFamilyChange;
          _pendingTextDisplayPolicyReload |= isTextDisplayPolicyChange;
          _pendingNikudSettingsReload |= isNikudSettingsChange;
          _pendingPunctuationSettingsReload |= isPunctuationSettingsChange;
        }
      } else {
        previousSettingsState = state;
      }
    });

    _textBookSub = textBookBloc.stream.listen((state) {
      if (!mounted || state is! TextBookLoaded) return;

      final latestSettings = settingsBloc.state;
      final policyIsStale =
          _pendingTextDisplayPolicyReload &&
          state.displayPolicy != latestSettings.textDisplayPolicy;
      if (!_pendingFontFamilyReload && !policyIsStale) {
        _clearPendingTextSettingsReload();
        return;
      }

      final nikudSettingsChanged = _pendingNikudSettingsReload;
      final punctuationSettingsChanged = _pendingPunctuationSettingsReload;
      _clearPendingTextSettingsReload();
      _reloadTextBookForSettings(
        textBookBloc: textBookBloc,
        currentState: state,
        settings: latestSettings,
        nikudSettingsChanged: nikudSettingsChanged,
        punctuationSettingsChanged: punctuationSettingsChanged,
      );
    });
  }

  void _clearPendingTextSettingsReload() {
    _pendingTextDisplayPolicyReload = false;
    _pendingFontFamilyReload = false;
    _pendingNikudSettingsReload = false;
    _pendingPunctuationSettingsReload = false;
  }

  void _reloadTextBookForSettings({
    required TextBookBloc textBookBloc,
    required TextBookLoaded currentState,
    required SettingsState settings,
    required bool nikudSettingsChanged,
    required bool punctuationSettingsChanged,
  }) {
    textBookBloc.add(
      LoadContent(
        fontSize: settings.fontSize,
        showSplitView: currentState.showSplitView,
        removeNikud: settings.defaultRemoveNikud,
        forceCloseLeftPane: widget.isInCombinedView,
        preserveState: true,
        preserveRemoveNikud: !nikudSettingsChanged,
        preserveRemovePunctuation: !punctuationSettingsChanged,
        preserveContinuousReadingMode: true,
        preserveCommentatorsFontSize: true,
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bookmarkScope = WorkspaceScope.of(context, listen: true);
    final bookmarks = context.read<BookmarkBloc?>();
    if (bookmarks != null) _updateBookBookmarks(bookmarks.state);
    _syncSearchHostActiveTab();
  }

  /// מסמן ב-host את הלשונית הנבחרת. לשונית שנבחרה אוטומטית (ספר שנפתח מחיפוש)
  /// מסומנת רק כשהשדה מורם לסרגל — בחלונית הוא ממקד את עצמו ופותח מקלדת.
  void _syncSearchHostActiveTab() {
    if (!NavPanelSearch.shouldMarkActiveTab(
      context,
      autoSelected: _searchTabAutoSelected,
    )) {
      return;
    }
    _searchHost.activeTab = tabController.index;
  }

  /// בודק אם ללשונית 'כותרות' יש תוכן: מבנים חלופיים במסד או דיבורי-מתחיל.
  Future<void> _checkAltTitles() async {
    try {
      final textBookBloc = context.read<TextBookBloc>();
      // טאב משוחזר נבנה לפני שהמסד ומיפוי הספר לספק מוכנים —
      // טעינת התוכן מכינה אותם, ולכן השאילתות רק אחריה.
      final currentState = textBookBloc.state;
      final TextBookLoaded state;
      if (currentState is TextBookLoaded) {
        state = currentState;
      } else {
        state = await textBookBloc.stream
            .where((state) => state is TextBookLoaded)
            .map((state) => state as TextBookLoaded)
            .first;
        if (!mounted) return;
      }
      final structures = await DatabaseLibraryProvider.instance
          .getAlternativeStructuresForBook(widget.tab.book);
      final dibburim = await loadDibburimForBook(widget.tab.book);
      if (!mounted) return;
      final chapters = structures.where((s) => s.key == 'Chapters').firstOrNull;
      if (chapters != null) setState(() => _chapters = chapters);

      final usableDibburim = hasDibburimEntries(state.tableOfContents, dibburim)
          ? dibburim
          : const <int, String>{};

      if (usableDibburim.isNotEmpty) {
        setState(() => _dibburim = usableDibburim);
      }

      final hasAltTitles = structures.isNotEmpty || usableDibburim.isNotEmpty;
      if (hasAltTitles != _hasAltTitles) {
        setState(() {
          final previousSearchIndex = _searchTabIndex;
          _hasAltTitles = hasAltTitles;
          int newIndex = tabController.index;
          // חיפוש וסימניות נשארים באותה לשונית כשהכותרות הנוספות משתנות.
          if (newIndex >= previousSearchIndex) {
            newIndex += hasAltTitles ? 1 : -1;
          }
          _replaceTabController(newIndex);
        });
      }
    } catch (e) {
      debugPrint('Error checking alt titles: $e');
    }
  }

  // הסימניות באינדקס 0 (ימין ב-RTL) כשהן קיימות, ושאר הלשוניות זזות באחד.
  int get _navTabIndex => _hasBookmarks ? 1 : 0;
  int get _searchTabIndex => _navTabIndex + (_hasAltTitles ? 2 : 1);
  int get _tabCount => _searchTabIndex + 1;

  void _replaceTabController(int index) {
    tabController.dispose();
    tabController = TabController(
      length: _tabCount,
      vsync: this,
      initialIndex: index.clamp(0, _tabCount - 1),
      animationDuration: AppMotion.tabSwitch,
    );
    tabController.addListener(_handleTabChange);
    _syncSearchHostActiveTab();
  }

  /// לשונית הסימניות קיימת רק כשיש לספר הזה סימניות.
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
    final index = tabController.index;
    final wasShowing = _hasBookmarks && index == 0;
    setState(() {
      _hasBookmarks = has;
      _replaceTabController(wasShowing ? _navTabIndex : index + (has ? 1 : -1));
    });
    if (wasShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusActiveTabSearchField();
      });
    }
  }

  /// מאזין למעבר בין לשוניות הפאנל הצדדי. מעביר פוקוס לשדה החיפוש של
  /// הלשונית החדשה רק לאחר שהמעבר הושלם (לא במהלך אנימציית המעבר).
  void _handleTabChange() {
    // בחירה של המשתמש — מכאן והלאה השדה רשאי למקד את עצמו.
    _searchTabAutoSelected = false;
    _searchHost.activeTab = tabController.index;
    if (tabController.indexIsChanging) return;
    _focusActiveTabSearchField();
  }

  /// ממקד את שדה החיפוש של הלשונית הפעילה רק כשהחלונית פתוחה.
  void _focusActiveTabSearchField() {
    // במסך צר מיקוד יזום פותח את מקלדת המערכת על ספר שרק רצו לקרוא.
    if (!NavPanelSearch.isWide(context) ||
        !TickerMode.valuesOf(context).enabled ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final activePane = context.read<TabsBloc>().state.activePane;
    if (activePane != null && !identical(activePane, widget.tab)) return;
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded || !state.showLeftPane) return;
    final index = tabController.index;
    if (index == _searchTabIndex) {
      textSearchFocusNode.requestFocus();
    } else {
      _searchHost.openCollapsibleSearch(index);
    }
  }

  /// מאתר את המהדורות המקבילות (לחצן המהדורה המקבילה) פעם אחת, אחרי
  /// שתוכן הספר כבר נטען. `getCompanionBook` דורש את כל קטלוג הספרייה
  /// (~300ms CPU), ולכן הוא נדחה לכאן כדי לא לחנוק את שאילתת תוכן הספר
  /// בעלייה. עד שיתבצע, הלחצן פשוט מוסתר.
  Future<void> _resolveCompanionPdf() async {
    if (_hasResolvedCompanionPdf) return;
    _hasResolvedCompanionPdf = true;
    try {
      final editions = await ParallelEditionsService.find(widget.tab.book);
      final pairs = await findTurShulchanAruchPairs(widget.tab.book);
      if (!mounted) return;
      setState(() {
        _parallelEditions = editions;
        _turShulchanAruchPairs = pairs;
        Book? companion;
        for (final edition in editions) {
          if (edition.isCompanion) {
            companion = edition.book;
            break;
          }
        }
        _pdfBook = companion is PdfBook ? companion : null;
      });
    } catch (e, stackTrace) {
      debugPrint('שגיאה בפתרון מהדורות מקבילות: $e\n$stackTrace');
    }
  }

  /// בודק אם לספר יש נוסחאות (מהדורות) שניתן לפתוח — הבדיקה קובעת אם הפעולה
  /// תופיע בתפריט. נקראת אחרי הפריים הראשון, כדי שהשאילתה לא תתחרה עם טעינת
  /// תוכן הספר בעלייה.
  Future<void> _resolveBookVersions() async {
    try {
      final hasVersions = await hasBookVersionsToOpen(widget.tab.book);
      if (!mounted || !hasVersions) return;
      setState(() => _hasBookVersions = true);
    } catch (e) {
      debugPrint('שגיאה בבדיקת נוסחאות הספר: $e');
    }
  }

  Future<void> _loadPerBookSettings() async {
    final settingsBloc = context.read<SettingsBloc>();

    if (!settingsBloc.state.enablePerBookSettings) {
      return;
    }

    final settings = await TextBookPerBookSettings.load(widget.tab.book);

    if (settings == null) {
      return;
    }

    if (!mounted) {
      return;
    }

    final textBookBloc = context.read<TextBookBloc>();

    // המתן עד שה-TextBookBloc יהיה במצב TextBookLoaded
    await for (final state in textBookBloc.stream) {
      if (state is TextBookLoaded) {
        // החלת ההגדרות
        if (settings.fontSize != null) {
          textBookBloc.add(UpdateFontSize(settings.fontSize!));
        }
        // ניקוד/פיסוק/טעמים ומצב רציף נטענים בתוך LoadContent, לפני הבנייה.
        break;
      }
    }
  }

  /// איפוס הגדרות פר-ספר
  Future<void> _resetPerBookSettings() async {
    await TextBookPerBookSettings.delete(widget.tab.book);

    // טעינה מחדש של ההגדרות הכלליות
    if (!mounted) return;
    final settingsBloc = context.read<SettingsBloc>();
    final textBookBloc = context.read<TextBookBloc>();

    textBookBloc.add(
      LoadContent(
        fontSize: settingsBloc.state.fontSize,
        showSplitView: ViewModePreferences.splitViewOf(widget.tab.book),
        removeNikud: settingsBloc.state.defaultRemoveNikud,
        preserveState: true,
        // בתצוגה משולבת, חלונית הצד תמיד סגורה
        forceCloseLeftPane: widget.isInCombinedView,
      ),
    );

    if (mounted) {
      UiSnack.show(TextBookMessages.perBookSettingsReset);
    }
  }

  bool _hasAltTitles = true; // נניח שיש בהתחלה, נעדכן אחרי בדיקה
  bool _hasBookmarks = false;

  /// מבנה הפרקים של המסכת (alt-TOC); בלעדיו אין ניווט בין פרקים.
  AltTocStructure? _chapters;
  Future<List<int>>? _chapterLines;
  Map<int, String> _dibburim = const {};

  @override
  void dispose() {
    _navPeek.dispose();
    // ביטול רישום ה-FocusNode מ-FocusRepository (שימוש בהפניה שנשמרה)
    _focusRepository?.unregisterBookContentFocusNode(_bookContentFocusNode);

    widget.tab.navPreviousSegmentNotifier.removeListener(_onPreviousSegmentKey);
    widget.tab.navNextSegmentNotifier.removeListener(_onNextSegmentKey);
    widget.tab.navPreviousTocNotifier.removeListener(_onNavPreviousToc);
    widget.tab.navNextTocNotifier.removeListener(_onNavNextToc);
    widget.tab.navPreviousTopTocNotifier.removeListener(_onNavPreviousTopToc);
    widget.tab.navNextTopTocNotifier.removeListener(_onNavNextTopToc);
    widget.tab.personalNotesPaneRequest.removeListener(
      _schedulePersonalNotesPane,
    );

    tabController.dispose();
    _searchHost.dispose();
    textSearchFocusNode.dispose();
    navigationSearchFocusNode.dispose();
    altTitlesSearchFocusNode.dispose();
    _bookContentFocusNode.dispose();
    _sidebarWidth.dispose();
    _pageShapeSidebarTabNotifier.dispose();
    _pageShapeOpenSettingsNotifier.dispose();
    _settingsSub.cancel();
    _textBookSub.cancel();
    _libraryReloadSub?.cancel();
    _bookmarksSub?.cancel();
    super.dispose();
  }

  void _schedulePersonalNotesPane() {
    if (!widget.tab.personalNotesPaneRequest.value) return;
    // ממתינים לתצוגה המעודכנת, למשל כשהבקשה מגיעה תוך כדי מעבר לצורת הדף.
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = context.read<TextBookBloc>().state;
      if (state is TextBookLoaded &&
          widget.tab.takePersonalNotesPaneRequest()) {
        _openPersonalNotesForCurrentView(state);
      }
    });
    binding.ensureVisualUpdate();
  }

  void _openPersonalNotesForCurrentView(TextBookLoaded state) {
    if (state.showFixedPageView) {
      _pageShapeSidebarTabNotifier.value = null;
      _pageShapeSidebarTabNotifier.value = kNotesTabIndex;
      return;
    }
    if (state.showPageShapeView) {
      _pageShapeSidebarTabNotifier.value = kNotesTabIndex;
      return;
    }

    setState(() {
      _sidebarTabIndex = kNotesTabIndex;
      _sidebarOpenRequested = true;
    });
    // Fire the notifier directly so SplitedViewScreen always opens the panel,
    // even when showSplitView is already true and the bloc won't emit a new state
    // (TextBookLoaded uses Equatable, so a no-op ToggleSplitView is swallowed).
    widget.tab.openNotesTabNotifier.value++;
    context.read<TextBookBloc>().add(
      const ToggleSplitView(true, remember: false),
    );
  }

  bool _isPersonalNotesPanelOpen(TextBookLoaded state) {
    if (state.showFixedPageView) {
      return DafReaderCommands.forTab(widget.tab)?.sidebarTab == kNotesTabIndex;
    }
    final Object? paneState =
        (state.showPageShapeView ? _pageShapeKey : _splitViewKey).currentState;
    return paneState is PersonalNotesPanelVisibility &&
        paneState.isPersonalNotesPanelOpen;
  }

  void _openLeftPaneTab(int index, {String? searchText}) {
    context.read<TextBookBloc>().add(const ToggleLeftPane(true));

    // טיפול מיוחד לאינדקס 1 - אם זה אמור להיות חיפוש
    // צריך לבדוק אם יש כותרות חלופיות
    int targetIndex = _navTabIndex + index;
    if (index == 1) {
      // אם מבקשים אינדקס 1, זה יכול להיות חיפוש או כותרות
      // נבדוק אם יש כותרות חלופיות - אם כן, חיפוש הוא באינדקס 2
      targetIndex = _searchTabIndex;

      // טקסט מסומן הוא חיפוש חדש: מתחיל מברירות המחדל השמורות.
      if (searchText != null && searchText.trim().isNotEmpty) {
        final query = searchText.trim();
        final defaults = InBookSearchSettings.savedDefaults().forQuery(
          searchableInBookQuery(query) ?? query,
        );
        final parameters = defaults.activeParameters;
        context.read<TextBookBloc>().add(
          UpdateSearchText(
            query,
            searchOptions: parameters.searchOptions,
            alternativeWords: parameters.alternativeWords,
            spacingValues: parameters.customSpacing,
            searchMode: defaults.searchMode,
            searchOrigin: InBookSearchOrigin.inBook,
            searchTemplate: defaults.template,
            searchDistance: defaults.distance,
            matchPolicy: defaults.matchPolicy,
          ),
        );
      }
    }

    // וידוא שהאינדקס תקף לפני הגדרה
    final validIndex = targetIndex.clamp(0, tabController.length - 1);
    tabController.index = validIndex;

    // אם זה חיפוש, נתן פוקוס לשדה החיפוש
    if (targetIndex == _searchTabIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          textSearchFocusNode.requestFocus();
        }
      });
      // addPostFrameCallback אינו מזמין פריים: כשהחלונית כבר פתוחה על החיפוש
      // אין שינוי שיצייר, והפוקוס היה ממתין לריחוף עכבר מעל החלונית.
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  void _onSelectedTextChanged(
    String? selectedText,
    int? lineIndex, [
    int? column,
  ]) {
    _selectedTextForSearch = selectedText;
    _selectedLineForNote = lineIndex;
    _selectedColumnForNote = column;
    final selectedLines = selectedText?.split('\n');
    final isSingleSectionSelection = selectedLines?.length == 1;
    context.read<TextBookBloc>().add(
      UpdateSelectedTextForNote(
        text: selectedText,
        sectionIndex: lineIndex,
        start: isSingleSectionSelection ? column : null,
        end: isSingleSectionSelection && column != null && selectedText != null
            ? column + selectedText.length
            : null,
      ),
    );
    if (selectedText == null || selectedText.trim().isEmpty) {
      return;
    }

    final tourCubit = context.read<TourCubit>();
    final currentState = context.read<TextBookBloc>().state;
    if (currentState is TextBookLoaded &&
        currentState.availableCommentators.isNotEmpty &&
        !tourCubit.hasRegisteredCommentaryOpportunity) {
      tourCubit.recordInteraction(
        TourInteraction(
          type: TourInteractionType.commentaryAvailable,
          primaryValue: widget.tab.title,
        ),
      );
    }
    tourCubit.recordInteraction(
      TourInteraction(
        type: TourInteractionType.textSelected,
        primaryValue: widget.tab.title,
      ),
    );
  }

  void _openSearchFromToolbar() {
    _openLeftPaneTab(1, searchText: _selectedTextForSearch);
  }

  void _openSearchWithText(String? selectedText) {
    _openLeftPaneTab(
      1,
      searchText: selectedText?.trim().isNotEmpty == true
          ? selectedText
          : _selectedTextForSearch,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return LineScrollScope(
      controller: widget.tab.lines,
      child: _buildReader(context),
    );
  }

  Widget _buildReader(BuildContext context) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      builder: (context, settingsState) {
        return BlocConsumer<TextBookBloc, TextBookState>(
          bloc: context.read<TextBookBloc>(),
          // ה-listener ממשיך לרוץ על כל מצב; רק הבנייה מדלגת.
          buildWhen: shouldRebuildReader,
          listener: (context, state) {
            if (state is TextBookLoaded) {
              // הדגשה מקישור נשארת עד Esc; הסיור מציג על כך טיפ פעם אחת.
              final linkHighlightLine = state.permanentHighlightLine;
              if (linkHighlightLine != _lastReportedLinkHighlightLine) {
                _lastReportedLinkHighlightLine = linkHighlightLine;
                if (linkHighlightLine != null) {
                  context.read<TourCubit>().recordInteraction(
                    TourInteraction(
                      type: TourInteractionType.linkHighlightShown,
                    ),
                  );
                }
              }
              // איתור ה-PDF המלווה נדחה עד שהתוכן נטען, כדי שלא יחנוק את
              // שאילתת התוכן בעלייה (ראו _resolveCompanionPdf).
              _resolveCompanionPdf();
              // פתיחת/סגירת חלונית הצד משנה את רוחב הטקסט; מעגנים מחדש
              // לפריט העליון הנראה כדי שהתצוגה לא תקפוץ בזרימה-מחדש.
              if (state.showLeftPane != _lastShowLeftPaneForReanchor) {
                _lastShowLeftPaneForReanchor = state.showLeftPane;
                if (_paneUsesPushLayout) {
                  reanchorOnPaneToggleCount++;
                  widget.tab.lines.keepViewAcrossRelayout();
                }
              }
              // שינוי גודל גופן משנה את גובה כל הפריטים; בלי עיגון-מחדש
              // ההיסט בפיקסלים נוחת על מקום אחר (issue #915).
              if (state.fontSize != _lastFontSizeForReanchor) {
                final isFirstLoadedState = _lastFontSizeForReanchor == null;
                _lastFontSizeForReanchor = state.fontSize;
                if (!isFirstLoadedState) {
                  reanchorOnFontSizeCount++;
                  widget.tab.lines.keepViewAcrossRelayout();
                }
              }
              if (!state.showSplitView && _sidebarTabIndex != null) {
                setState(() {
                  _sidebarTabIndex = null;
                  _sidebarOpenRequested = false;
                });
              }
              _schedulePersonalNotesPane();
            }
          },
          builder: (context, state) {
            if (state is TextBookInitial) {
              if (_sidebarTabIndex != null) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  setState(() {
                    _sidebarTabIndex = null;
                    _sidebarOpenRequested = false;
                  });
                });
              }

              context.read<TextBookBloc>().add(
                LoadContent(
                  startIndex: widget.tab.index,
                  fontSize: settingsState.fontSize,
                  showSplitView: state.splitedView,
                  removeNikud: settingsState.defaultRemoveNikud,
                  // בתצוגה משולבת, חלונית הצד תמיד סגורה
                  forceCloseLeftPane: widget.isInCombinedView,
                ),
              );
            }

            if (state is TextBookInitial || state is TextBookLoading) {
              return Scaffold(
                body: Column(
                  children: [
                    AppTopBar(
                      leadingItems: [
                        AppTopBarItem(
                          widget: NavPanelToggleButton(
                            isOpen: false,
                            onToggle: () {},
                          ),
                        ),
                      ],
                      center: AppTopBarTitle(
                        child: Text(
                          widget.tab.book.title,
                          style: AppTopBar.titleStyle(context),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    Expanded(
                      child: LoadingIndicator(
                        strokeWidth: 3,
                        icon: OtzariaIcons.book_open_medium_24_regular,
                        message: context.settingsText('טוען את הספר'),
                      ),
                    ),
                  ],
                ),
              );
            }

            if (state is TextBookError) {
              return OtzariaErrorState(
                title: CommonMessages.loadFailed,
                details: state.message,
                icon: OtzariaIcons.book_exclamation_24_regular,
              );
            }

            if (state is TextBookLoaded) {
              // בקשת focus אוטומטית כשהספר נטען
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) {
                  return;
                }

                // hasPrimaryFocus ולא hasFocus: ה-Focus הזה עוטף
                // את כל גוף המסך (כולל פאנל החיפוש), ו-hasFocus מחזיר true
                // גם כשצאצא (שדה החיפוש) ממוקד. unfocus כזה היה מסיר פוקוס
                // מכל התת-עץ ומבריח את הסמן משדה החיפוש בכל הקלדה. כאן
                // משחררים פוקוס רק אם ה-node הזה עצמו מחזיק בפוקוס.
                if (state.showPageShapeView &&
                    _bookContentFocusNode.hasPrimaryFocus) {
                  _bookContentFocusNode.unfocus();
                  return;
                }

                // ה-callback הזה נרשם בכל build — כולל כשפתיחת מקלדת
                // וירטואלית משנה את ה-viewport וגורמת rebuild. אסור לחטוף
                // פוקוס כשהמשתמש נמצא בדיאלוג מעל המסך (חיפוש/איתור) או
                // בשדה קלט כלשהו — חטיפה כזו סוגרת את המקלדת מיד אחרי
                // שנפתחה (ראה תקדים דומה ב-resolveLeftPaneSearchFocus).
                if (!(ModalRoute.of(context)?.isCurrent ?? true)) {
                  return;
                }
                if (isTextInputFocusNode(FocusManager.instance.primaryFocus)) {
                  return;
                }
                // בטאב מפוצל רק החלונית הפעילה תופסת פוקוס: rebuild של
                // חלונית אחרת (טעינת טווח תוכן) היה חוטף אותו באמצע גלילה.
                final activePane = context.read<TabsBloc>().state.activePane;
                if (activePane != null && !identical(activePane, widget.tab)) {
                  return;
                }
                // כשהמקלדת עוברת ל-WebView, הפוקוס של Flutter חונה בשורש
                // העץ. בקשה ממסך הספר במצב הזה תחזיר את המקלדת ל-Flutter.
                if (PluginTextReaderRegistry.instance.usesPlugin(widget.tab) &&
                    _bookContentFocusNode.nearestScope?.hasFocus != true) {
                  return;
                }

                if (!_bookContentFocusNode.hasFocus &&
                    !textSearchFocusNode.hasFocus &&
                    !navigationSearchFocusNode.hasFocus &&
                    !altTitlesSearchFocusNode.hasFocus) {
                  // ממקד את אזור הגלילה (ProgressiveScroll) דרך ה-requester
                  // שרשם CombinedView; הוא צאצא של ה-Focus הזה,
                  // לכן Ctrl+P/Home וכו' ממשיכים לעבוד. fallback ל-node הזה
                  // אם אין requester. בצורת הדף ה-requester של SimpleTextViewer
                  // ממקד את התוכן; בלעדיו הפוקוס נשאר חונה בשורש אחרי
                  // שהתצוגה איבדה פוקוס (טאב תוסף ב-Windows), ו-Flutter לא
                  // מבקש מהמערכת להחזיר את פוקוס החלון (issue #7323).
                  final didFocus =
                      _focusRepository?.requestTabContentFocus(widget.tab) ??
                      false;
                  if (!didFocus && !state.showPageShapeView) {
                    _bookContentFocusNode.requestFocus();
                  }
                }
              });

              return Focus(
                focusNode: _bookContentFocusNode,
                onKeyEvent: (_, event) {
                  final handled = _handleGlobalKeyEvent(
                    event,
                    context,
                    state,
                    widget.tab,
                    openSearchFromToolbar: _openSearchFromToolbar,
                    moveBetweenSearchResults: (offset) =>
                        _searchViewKey.currentState?.moveBetweenResults(offset),
                    onPrint: () => _printForView(state),
                    openNotesForCurrentView: () =>
                        _openPersonalNotesForCurrentView(state),
                    isNotesPanelOpen: _isPersonalNotesPanelOpen(state),
                    selectedText: () => (
                      _selectedTextForSearch,
                      _selectedLineForNote,
                      _selectedColumnForNote,
                    ),
                  );
                  // מקש שהספר טיפל בו לא ממשיך לקיצורים הקבועים.
                  return handled
                      ? KeyEventResult.handled
                      : KeyEventResult.ignored;
                },
                child: Scaffold(
                  body: AppTopBarLayout(
                    children: [
                      // בטלפון הסרגל נעלם בגלילה למטה וחוזר בגלילה למעלה
                      // או בהקשה (ChromeAutoHideScope בחלון הראשי).
                      ChromeAutoHide(child: _buildAppBar(context, state)),
                      Expanded(
                        child: ChromeAutoHideScrollListener(
                          child: _buildBody(context, state),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }

            // Fallback
            return const OtzariaErrorState(
              title: CommonMessages.unexpectedState,
            );
          },
        );
      },
    );
  }

  Widget _buildAppBar(BuildContext context, TextBookLoaded state) =>
      ListenableBuilder(
        // ההיסטוריה: שורת "חזרה" ב"עוד ⋮" פעילה רק כשיש לאן לחזור.
        listenable: Listenable.merge([
          PluginTextReaderRegistry.instance,
          widget.tab.lines.history,
          TalmudDafAvailability.changes,
        ]),
        builder: (context, _) => _buildReaderAppBar(context, state),
      );

  /// תיאור "קדימה" (גם כפתור וגם שורה ב"עוד"), או null כשאין לאן להתקדם.
  String? _forwardTooltip(BuildContext context, TextBookLoaded state) {
    final forward = widget.tab.lines.history.value.forward;
    if (forward == null) return null;
    return historyTooltip(
      context,
      widget.tab.describeReadingAnchor(state, forward),
      'מעבר קדימה',
      'מעבר קדימה אל {place}',
    );
  }

  Widget _buildReaderAppBar(BuildContext context, TextBookLoaded state) {
    return AppTopBar(
      minCenterWidth: ReaderNavCenter.minTitleWidth,
      // פעולות ההתחלה שמקופלות ב"עוד ⋮" נכנסות לתפריט פעולות הקורא (כפתור ⋮
      // אחד), ולא לכפתור ⋮ שני לידו.
      mergeFoldedIntoTrailingMenu: true,
      leadingItems: [
        AppTopBarItem(widget: _buildMenuButton(context, state)),
        AppTopBarItem(
          priority: AppTopBarPriority.normal,
          menuAction: AppTopBarMenuAction(
            label: context.settingsText('חזרה למיקום הקודם'),
            icon: FluentIcons.bookmark_24_regular,
            onPressed: widget.tab.lines.history.value.back == null
                ? null
                : () => unawaited(widget.tab.lines.goBack()),
          ),
          widget: ReaderBackButton(
            lines: widget.tab.lines,
            describe: (anchor) =>
                widget.tab.describeReadingAnchor(state, anchor),
            compact: AppDensity.of(context).isCompact,
          ),
        ),
        // "קדימה" צמוד ל"חזרה", כמו בדפדפן, ומופיע רק כשיש לאן להתקדם.
        if (_forwardTooltip(context, state) case final forwardTooltip?)
          AppTopBarItem(
            priority: AppTopBarPriority.normal,
            // ב"עוד" — אותה שורה כמו כשהכפתור היה בסרגל הפעולות.
            menuAction: AppTopBarMenuAction(
              label: forwardTooltip,
              icon: FluentIcons.arrow_right_24_regular,
              onPressed: () => unawaited(widget.tab.lines.goForward()),
            ),
            widget: BarButton.icon(
              key: const ValueKey('reader-forward-location'),
              icon: FluentIcons.arrow_right_24_regular,
              tooltip: forwardTooltip,
              onPressed: () => unawaited(widget.tab.lines.goForward()),
              compact: AppDensity.of(context).isCompact,
            ),
          ),
        if (state.showPageShapeView)
          AppTopBarItem(
            // בחלונית צרה מאוד זה הראשון שעובר ל"עוד ⋮": הניווט והנעיצה קודמים.
            priority: AppTopBarPriority.low,
            menuAction: AppTopBarMenuAction(
              label: context.settingsText('הגדרות תצוגת טורים'),
              icon: FluentIcons.settings_24_regular,
              onPressed: () => _pageShapeOpenSettingsNotifier.value++,
            ),
            widget: _buildPageShapeSettingsButton(context, state),
          ),
      ],
      center: widget.isInCombinedView
          ? _buildTitle(state, textAlign: TextAlign.center)
          : ReaderNavCenter(
              placement: _navPlacement,
              title: _buildTitle(state, textAlign: TextAlign.center),
              prevMajorTooltip: state.showFixedPageView
                  ? 'הדף הקודם'
                  : 'הדף/פרק הקודם',
              prevMinorTooltip: state.showFixedPageView
                  ? context.settingsText('העמוד הקודם')
                  : 'הקטע הקודם',
              nextMinorTooltip: state.showFixedPageView
                  ? context.settingsText('העמוד הבא')
                  : 'הקטע הבא',
              nextMajorTooltip: state.showFixedPageView
                  ? 'הדף הבא'
                  : 'הדף/פרק הבא',
              onPrevMajor: _onNavPreviousToc,
              onPrevMinor: _onNavPreviousSegment,
              onNextMinor: _onNavNextSegment,
              onNextMajor: _onNavNextToc,
            ),
      trailingItems: [
        AppTopBarItem(flexible: true, widget: _buildActions(context, state)),
      ],
    );
  }

  /// כפתור הגדרות צורת הדף.
  /// הדיאלוג נפתח ע"י PageShapeScreen עצמו (דרך ה-notifier), כדי שכל שינוי
  /// בדיאלוג יוחל על המסך בעדכון חי בלי להמתין לסגירתו.
  Widget _buildPageShapeSettingsButton(
    BuildContext context,
    TextBookLoaded state,
  ) {
    final isCompact = AppDensity.of(context).isCompact;
    return BarButton.icon(
      key: const ValueKey('reader-page-shape-settings'),
      tooltip: context.settingsText('הגדרות תצוגת טורים'),
      icon: FluentIcons.settings_24_regular,
      compact: isCompact,
      onPressed: () => _pageShapeOpenSettingsNotifier.value++,
    );
  }

  /// כותרת הסרגל. גובה הסרגל קבוע, ולכן היא גדלה עם הגדלת הטקסט רק עד
  /// [AppTopBar.maxTextScale].
  Widget _buildTitle(
    TextBookLoaded state, {
    TextAlign textAlign = TextAlign.end,
  }) => AppTopBarTitle(child: _buildTitleContent(state, textAlign: textAlign));

  Widget _buildTitleContent(
    TextBookLoaded state, {
    required TextAlign textAlign,
  }) {
    final currentTitle = state.currentTitle;
    if (currentTitle == null) return const SizedBox.shrink();

    final firstVisible = state.visibleIndices.firstOrNull;
    final headings = firstVisible == null
        ? const <String>[]
        : headingPathFromTocList(firstVisible, state.tableOfContents);
    final displayHeadings = headings.join(', ') == currentTitle
        ? deduplicateDisplayHeadings(headings)
        : null;
    final displayReference = displayHeadings?.join(', ') ?? currentTitle;

    final holyNameStyle = state.bodyDisplayProfile.holyName.style;
    String hideHolyNames(String text) => holyNameStyle == null
        ? text
        : replaceHolyNames(text, style: holyNameStyle);

    final fullTitle = addBookTitleToRef(displayReference, state.book.title);
    final displayText = hideHolyNames(fullTitle);

    // בכרטיסייה של נוסח חלופי הכותרת זהה לזו של הנוסח הראשי; שם המהדורה הוא מה
    // שמבחין ביניהן, ולכן הוא מוצג במקום שם המחבר.
    final versionTitle = state.book.versionDisplayTitle;
    final subtitle = versionTitle == null
        ? state.book.author
        : 'נוסח: $versionTitle';

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // line-height מרוסן כדי ששתי השורות ייכנסו בגובה הסרגל הקומפקטי
        // (פונטים עבריים בעלי מטריקות גבוהות גרמו לחריגת RenderFlex).
        final titleStyle = AppTopBar.titleStyle(context).copyWith(height: 1.1);
        final authorStyle = AppTopBar.subtitleStyle(context)
            .copyWith(height: 1.1);
        final painter = TextPainter(
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        );
        void measure(String text) => painter
          ..text = TextSpan(text: text, style: titleStyle)
          ..layout(maxWidth: constraints.maxWidth);

        final namePrefix = hideHolyNames('${state.book.title}, ');
        final location = displayText.startsWith(namePrefix)
            ? displayText.substring(namePrefix.length)
            : null;
        final hasSubtitle = subtitle != null && subtitle.isNotEmpty;
        var subtitleFits = true;
        final bool titleOverflows;
        var hasSeparateLocation = false;
        String? elided;
        try {
          measure(displayText);
          titleOverflows = painter.didExceedMaxLines;
          // מפצלים את שם הספר רק כשנשאר מקום למיקום ולאליפסה (#891).
          if (location != null) {
            measure(location);
            final locationWidth = painter.width;
            measure('…');
            hasSeparateLocation =
                locationWidth + painter.width <= constraints.maxWidth;
          }
          if (!hasSeparateLocation &&
              titleOverflows &&
              displayHeadings != null) {
            final titleHeadings = [
              if (fullTitle != displayReference) state.book.title,
              ...displayHeadings,
            ].map(hideHolyNames).toList();
            if (titleHeadings.join(', ') == displayText) {
              elided = startTruncatedTitle(titleHeadings, (text) {
                measure(text);
                return !painter.didExceedMaxLines;
              });
            }
          }
          // המחבר נשאר מתחת לכותרת רק כששתי השורות נכנסות בגובה שהסרגל נותן
          // (הוא קבוע, והגדלת הטקסט מגדילה את השורות). בלי מקום הוא נשאר ב-tooltip.
          if (hasSubtitle && constraints.hasBoundedHeight) {
            measure(displayText);
            final titleHeight = painter.height;
            painter
              ..text = TextSpan(text: subtitle, style: authorStyle)
              ..layout(maxWidth: constraints.maxWidth);
            subtitleFits =
                titleHeight + painter.height <= constraints.maxHeight;
          }
        } finally {
          painter.dispose();
        }
        final rowAlignment = switch (textAlign) {
          TextAlign.center => MainAxisAlignment.center,
          TextAlign.start => MainAxisAlignment.start,
          _ => MainAxisAlignment.end,
        };

        final title = hasSeparateLocation
            ? Row(
                mainAxisAlignment: rowAlignment,
                children: [
                  Flexible(
                    child: Text(
                      namePrefix,
                      style: titleStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(location!, style: titleStyle, maxLines: 1),
                ],
              )
            : Text(
                elided ?? displayText,
                semanticsLabel: elided == null ? null : displayText,
                style: titleStyle,
                textAlign: textAlign,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              );
        // אם יש מחבר (או שם מהדורה), מציגים אותו מתחת לכותרת
        final child = hasSubtitle && subtitleFits
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  title,
                  Text(
                    subtitle,
                    style: authorStyle,
                    textAlign: textAlign,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              )
            : title;

        if (titleOverflows || (hasSubtitle && !subtitleFits)) {
          return Tooltip(
            message: subtitle != null ? '$displayText\n$subtitle' : displayText,
            child: child,
          );
        }

        return child;
      },
    );
  }

  Widget _buildMenuButton(BuildContext context, TextBookLoaded state) {
    // Builder: רק הכפתור תלוי ביעד הסיור, לא כל הסרגל העליון.
    return Builder(
      builder: (context) => NavPanelToggleButton(
        key: TourTargetsScope.enabledOf(context)
            ? TourTargetKeys.of(context).textBookNavigation
            : null,
        isOpen: state.showLeftPane,
        peek: _navPeek,
        onToggle: () => context.read<TextBookBloc>().add(
          ToggleLeftPane(!state.showLeftPane),
        ),
      ),
    );
  }

  Widget _buildActions(BuildContext context, TextBookLoaded state) {
    return ListenableBuilder(
      listenable: DafReaderCommands.registry,
      builder: (context, _) => _buildReaderActions(context, state),
    );
  }

  Widget _buildReaderActions(BuildContext context, TextBookLoaded state) {
    final tourKeys = TourTargetKeys.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        readerPluginToolbarListenable(context),
        ?DafReaderCommands.forTab(widget.tab),
        MarkerSettings.instance,
        markerToolbarListenable(state.book.title),
      ]),
      builder: (context, _) => Consumer<ShamorZachorDataProvider>(
        builder: (context, _, _) => ResponsiveActionBar(
          key: const ValueKey('responsive_actions'),
          absorbTopBarFolds: true,
          overflowMenuOffset: const Offset(0, 8),
          overflowButtonKey: TourTargetsScope.enabledOf(context)
              ? tourKeys.textBookOverflow
              : null,
          menuItemKeysByTooltip: TourTargetsScope.enabledOf(context)
              ? {
                  _getViewModeTooltip(state):
                      tourKeys.textBookOverflowCommentators,
                  'סימניות בספר זה': tourKeys.textBookOverflowBookmark,
                  'חיפוש': tourKeys.textBookOverflowSearch,
                  'הדפסה': tourKeys.textBookOverflowPrint,
                }
              : null,
          actions: [
            ..._buildDisplayOrderActions(context, state),
            ...buildReaderPluginActions(
              context,
              tab: widget.tab,
              pluginContext: 'reader-text',
            ),
          ],
          alwaysInMenu: mergeOrderedMenuActions(
            _buildAlwaysInMenuActions(context, state),
            buildReaderPluginOverflowActions(
              context,
              tab: widget.tab,
              pluginContext: 'reader-text',
            ),
          ),
          // בתצוגה משולבת תמיד; אחרת רק כשארבעת החיצים לא נכנסו לסרגל.
          menuHeaderActions: _buildNavigationActions(),
          menuHeaderActionsVisible: widget.isInCombinedView
              ? null
              : () => !_navPlacement.arrowsInBar,
        ),
      ),
    );
  }

  /// בניית רשימת כפתורים בסדר ההצגה (מימין לשמאל ב-RTL)
  /// הכפתורים יוסתרו מהסוף לתחילה, כך שהכפתור הימני ביותר (ראשון ברשימה) יעלם אחרון
  List<ActionButtonData> _buildDisplayOrderActions(
    BuildContext context,
    TextBookLoaded state,
  ) {
    return [
      // 1) מהדורה מקבילה (ראשון מימין - יעלם אחרון!) — המובנית כפעולה
      // ראשית, ומהדורות נוספות (היברובוקס מקומיות) בחץ שלצידה.
      if (_parallelEditions.isNotEmpty)
        _buildParallelEditionsAction(context, state),

      // 1b) The companion book beside this one (Biur Halacha for Mishnah
      // Berurah). Hidden while this book shares its tab with another book.
      ?_buildCompanionBookAction(context, state),

      // 1c) The Tur and the Shulchan Arukh open each other at the same siman.
      if (_turShulchanAruchPairs.isNotEmpty)
        _buildTurShulchanAruchAction(context, state),

      // 2) View Mode Dropdown (מאחד את Split View ו-Page Shape View)
      ActionButtonData(
        widget: KeyedSubtree(
          key: TourTargetsScope.enabledOf(context)
              ? TourTargetKeys.of(context).textBookCommentators
              : null,
          child: _buildViewModeDropdown(context, state),
        ),
        icon: _getViewModeIcon(state),
        tooltip: _getViewModeTooltip(state),
        actionId: ToolbarActionId.viewMode,
        // ב-overflow הכפתור עצמו לא בנוי בעץ, לכן המצבים מוצגים כתת-תפריט
        submenuItems: [
          ActionButtonData(
            widget: const SizedBox.shrink(),
            icon: FluentIcons.panel_right_24_regular,
            tooltip: 'מפרשים בצד',
            onPressed: () =>
                _onViewModeSelected(context, state, _viewModeSplit),
          ),
          ActionButtonData(
            widget: const SizedBox.shrink(),
            icon: FluentIcons.panel_bottom_20_regular,
            tooltip: 'מפרשים מתחת',
            onPressed: () =>
                _onViewModeSelected(context, state, _viewModeBelow),
          ),
          ActionButtonData(
            widget: const SizedBox.shrink(),
            icon: FluentIcons.column_24_regular,
            tooltip: context.settingsText('תצוגת טורים'),
            onPressed: () => _onViewModeSelected(context, state, _viewModePage),
          ),
          if (TalmudDafAvailability.supports(state.book))
            ActionButtonData(
              widget: const SizedBox.shrink(),
              icon: OtzariaIcons.book_open_tzurat_hadaf_24_regular,
              tooltip: context.settingsText('צורת הדף'),
              onPressed: () =>
                  _onViewModeSelected(context, state, _viewModeFixed),
            ),
          if (_offersCommentatorsTab(state))
            ActionButtonData(
              widget: const SizedBox.shrink(),
              icon: FluentIcons.open_24_regular,
              tooltip: 'פתח כרטיסיית מפרשים',
              onPressed: () => _onViewModeSelected(
                context,
                state,
                _actionOpenCommentatorsTab,
              ),
            ),
        ],
      ),

      // 3) תצוגת הטקסט: לחיצה מחליפה ניקוד, החץ פותח את כל הפרופיל.
      // מוצג רק בספר שיש בו ניקוד; בעמוד קבוע — לפי העמודים הגלויים.
      if (state.showFixedPageView
          ? DafReaderCommands.forTab(widget.tab)?.visibleNikud ?? false
          : state.contentHasNikud)
        ActionButtonData(
          widget: TextBookDisplayBarButton(
            state: state,
            compact: AppDensity.of(context).isCompact,
          ),
          icon: textDisplayBarIcon(state.removeNikud),
          tooltip: textDisplayBarTooltip(state.removeNikud),
          actionId: ToolbarActionId.textDisplay,
          toolbarWidth: BarSplitButton.toolbarWidth(
            AppDensity.of(context).isCompact,
          ),
          onPressed: () => toggleTextBookNikud(context, state, TextTarget.body),
        ),

      // 3c) Continuous Reading Mode Button - רק לספרים שתומכים (תנ"ך/תלמוד)
      if (!state.showFixedPageView && state.supportsContinuousReadingMode)
        ActionButtonData(
          widget: _buildContinuousReadingButton(context, state),
          icon: state.continuousReadingMode
              ? OtzariaIcons.list_24_regular
              : FluentIcons.text_align_justify_24_regular,
          tooltip: state.continuousReadingMode
              ? 'הצג כשורות בודדות'
              : 'הצג כטקסט רציף',
          actionId: ToolbarActionId.continuousReading,
          onPressed: () => _toggleAndSaveContinuousReading(context, state),
        ),

      // 4) Search Button
      ActionButtonData(
        widget: _buildSearchButton(
          context,
          state,
          key: TourTargetsScope.enabledOf(context)
              ? TourTargetKeys.of(context).textBookSearch
              : null,
        ),
        icon: FluentIcons.search_24_regular,
        tooltip: 'חיפוש',
        onPressed: _openSearchFromToolbar,
        actionId: ToolbarActionId.search,
      ),

      ?buildMarkerToolbarAction(
        bookTitle: state.book.title,
        bookUid: markerBookUidOf(state.book),
        compact: AppDensity.of(context).isCompact,
      ),

      // 5) Zoom In Button
      ActionButtonData(
        widget: _buildZoomInButton(context, state),
        icon: FluentIcons.zoom_in_24_regular,
        tooltip: state.showFixedPageView
            ? context.settingsText('הגדלה')
            : 'הגדל את גודל הטקסט',
        actionId: ToolbarActionId.zoomIn,
        onPressed: () =>
            _stepFontSize(context, state, readerTab: widget.tab, larger: true),
      ),

      // 6) Zoom Out Button
      ActionButtonData(
        widget: _buildZoomOutButton(context, state),
        icon: FluentIcons.zoom_out_24_regular,
        tooltip: state.showFixedPageView
            ? context.settingsText('הקטנה')
            : 'הקטן את גודל הטקסט',
        actionId: ToolbarActionId.zoomOut,
        onPressed: () =>
            _stepFontSize(context, state, readerTab: widget.tab, larger: false),
      ),

      if (state.showFixedPageView) ..._buildFixedPageActions(context),

      // 7) מסך מלא — בטלפון בלבד. גם בכרטיסייה מפוצלת: לכל חלונית סרגל
      // משלה, ואין סרגל משותף שיציע אותה במקומן.
      ?buildMobileFullscreenAction(
        context,
        compact: AppDensity.of(context).isCompact,
      ),
    ];
  }

  /// כפתורים שתמיד יהיו בתפריט "..." (בסדר הרצוי)
  /// פריטי תפריט "עוד פעולות" עם משקל מיון קבוע לכל פריט, כדי שפריטי
  /// תוספים עם `order` ישתבצו ביניהם באופן יציב (הדפסה = 60 בכל המסכים).
  List<(int, ActionButtonData)> _buildAlwaysInMenuActions(
    BuildContext context,
    TextBookLoaded state,
  ) {
    return [
      if (PluginTextReaderRegistry.instance.usesPlugin(widget.tab)) ...[
        (
          5,
          ActionButtonData(
            widget: const SizedBox.shrink(),
            icon: FluentIcons.settings_24_regular,
            tooltip: PluginMessages.textReaderSettings,
            onPressed: () => PluginTextReaderRegistry.instance.command(
              widget.tab,
              'settings',
            ),
          ),
        ),
        (
          6,
          ActionButtonData(
            widget: const SizedBox.shrink(),
            icon: OtzariaIcons.otzaria_icon_2_page_24_regular,
            tooltip: PluginMessages.nativeTextReader,
            onPressed: () =>
                PluginTextReaderRegistry.instance.useNative(widget.tab),
          ),
        ),
      ],
      if (state.showFixedPageView) (9, _buildFixedPageBookNavigation()),
      // הצגת סימניות הספר הנוכחי (הוספת סימניה עברה לתפריט ההקשר בטקסט)
      (
        10,
        buildBookBookmarksAction(
          context,
          book: state.book,
          compact: AppDensity.of(context).isCompact,
          tourKey: TourTargetsScope.enabledOf(context)
              ? TourTargetKeys.of(context).textBookBookmark
              : null,
        ),
      ),

      // 2) הצג הערות אישיות
      (
        20,
        ActionButtonData(
          widget: BarButton.icon(
            tooltip: state.showFixedPageView
                ? context.settingsText('הערות אישיות בתצוגת טקסט')
                : 'הצג הערות אישיות',
            icon: FluentIcons.note_24_regular,
            compact: AppDensity.of(context).isCompact,
            onPressed: () => _openPersonalNotesForCurrentView(state),
          ),
          icon: FluentIcons.note_24_regular,
          tooltip: state.showFixedPageView
              ? context.settingsText('הערות אישיות בתצוגת טקסט')
              : 'הצג הערות אישיות',
          onPressed: () => _openPersonalNotesForCurrentView(state),
        ),
      ),

      // 3) שמור וזכור - סמן כנלמד או הוסף למעקב
      (
        30,
        ActionButtonData(
          widget: _buildShamorZachorButton(context, state),
          icon: isBookTrackedInShamorZachor(state.book)
              ? FluentIcons.checkmark_circle_24_regular
              : FluentIcons.add_circle_24_regular,
          tooltip: isBookTrackedInShamorZachor(state.book)
              ? 'סמן קטע פתוח כנלמד בשמור וזכור'
              : 'הוסף למעקב לימוד בשמור וזכור',
          onPressed: () {
            if (isBookTrackedInShamorZachor(state.book)) {
              markShamorZachorProgress(state.book.title);
            } else {
              addBookToShamorZachorTracking(state.book);
            }
          },
        ),
      ),

      // 4) נוסחאות (מהדורות) הספר
      if (_hasBookVersions)
        (
          35,
          ActionButtonData(
            widget: const SizedBox.shrink(),
            icon: FluentIcons.stack_24_regular,
            tooltip: 'הצג נוסחאות נוספות',
            onPressed: () => _showBookVersions(context, state),
          ),
        ),

      // 5) איפוס הגדרות פר-ספר (מוצג רק כשההגדרה מופעלת) - לא בתצוגה משולבת
      if (!widget.isInCombinedView &&
          context.read<SettingsBloc>().state.enablePerBookSettings)
        (
          40,
          ActionButtonData.simple(
            icon: FluentIcons.arrow_reset_24_regular,
            tooltip: 'אפס הגדרות ספר זה',
            onPressed: _resetPerBookSettings,
            compact: false,
            visual: ActionButtonVisual.iconButton,
          ),
        ),

      // העתק קישור ישיר לספר זה (קישור למקטע/הדגשה זמין בתפריט הלחיצה הימנית)
      (
        45,
        ActionButtonData(
          widget: const SizedBox.shrink(),
          icon: OtzariaIcons.book_link_24_regular,
          tooltip: state.book.id != null
              ? 'העתק קישור ישיר לספר זה'
              : 'העתק קישור ישיר (לא זמין לספר זה)',
          onPressed: state.book.id != null
              ? () => copyLinkToClipboard(
                  buildBookLink(state.book.id!, source: state.book.source),
                )
              : null,
        ),
      ),

      // ייצוא הספר המלא - Word מעוצב או טקסט פשוט
      if (!widget.isInCombinedView && state.protection.allowsEditableExport)
        (
          50,
          ActionButtonData(
            widget: const SizedBox.shrink(),
            icon: OtzariaIcons.book_download_24_regular,
            tooltip: 'ייצוא הספר',
            onPressed: () => exportWholeBook(state),
          ),
        ),

      // 6) הדפסה - לא בתצוגה משולבת
      if (!widget.isInCombinedView)
        (
          60,
          ActionButtonData(
            widget: _buildPrintButton(
              context,
              state,
              key: TourTargetsScope.enabledOf(context)
                  ? TourTargetKeys.of(context).textBookPrint
                  : null,
            ),
            icon: FluentIcons.print_24_regular,
            tooltip: 'הדפסה',
            onPressed: () => _printForView(state),
            submenuItems: state.showFixedPageView
                ? _fixedPagePrintActions(context)
                : null,
          ),
        ),

      // 7) אודות הספר - לא בתצוגה משולבת
      if (!widget.isInCombinedView)
        (
          70,
          ActionButtonData(
            widget: BarButton.icon(
              icon: OtzariaIcons.book_information_24_regular,
              tooltip: 'אודות הספר',
              compact: AppDensity.of(context).isCompact,
              onPressed: () => _handleBookSourcePress(context, state),
            ),
            icon: OtzariaIcons.book_information_24_regular,
            tooltip: 'אודות הספר',
            onPressed: () => _handleBookSourcePress(context, state),
          ),
        ),

      // תת-תפריט "פעולות נוספות" - רק בתצוגה משולבת
      if (widget.isInCombinedView)
        (
          80,
          ActionButtonData(
            widget: const SizedBox.shrink(), // לא נראה כי זה בתפריט
            icon: FluentIcons.more_horizontal_24_regular,
            tooltip: 'פעולות נוספות',
            onPressed: null, // לא ניתן ללחיצה - זה submenu
            submenuItems: [
              // איפוס הגדרות פר-ספר (מוצג רק כשההגדרה מופעלת)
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
                tooltip: 'הדפסה',
                onPressed: () => _printForView(state),
                submenuItems: state.showFixedPageView
                    ? _fixedPagePrintActions(context)
                    : null,
              ),
              if (state.protection.allowsEditableExport)
                ActionButtonData(
                  widget: const SizedBox.shrink(),
                  icon: OtzariaIcons.document_download_24_regular,
                  tooltip: 'ייצוא הספר',
                  onPressed: () => exportWholeBook(state),
                ),
              ActionButtonData(
                widget: const SizedBox.shrink(),
                icon: OtzariaIcons.book_information_24_regular,
                tooltip: 'אודות הספר',
                onPressed: () => _handleBookSourcePress(context, state),
              ),
            ],
          ),
        ),
    ];
  }

  /// פעולות הניווט קוראות מצב עדכני כי התפריט נשאר פתוח בין לחיצות.
  /// אלה החיצים של הסרגל, כשאינם נכנסים בו.
  List<ActionButtonData> _buildNavigationActions() {
    final state = context.read<TextBookBloc>().state;
    final fixed = state is TextBookLoaded && state.showFixedPageView;
    return buildBookViewNavigationActions(
      firstAction: buildBookViewPreviousTocNavigationAction(
        widget: const SizedBox.shrink(),
        tooltip: fixed ? 'הדף הקודם' : 'הדף/פרק הקודם',
        onPressed: _onNavPreviousToc,
      ),
      previousAction: buildBookViewPreviousNavigationAction(
        widget: const SizedBox.shrink(),
        tooltip: fixed ? context.settingsText('העמוד הקודם') : 'הקטע הקודם',
        onPressed: _onNavPreviousSegment,
      ),
      nextAction: buildBookViewNextNavigationAction(
        widget: const SizedBox.shrink(),
        tooltip: fixed ? context.settingsText('העמוד הבא') : 'הקטע הבא',
        onPressed: _onNavNextSegment,
      ),
      lastAction: buildBookViewNextTocNavigationAction(
        widget: const SizedBox.shrink(),
        tooltip: fixed ? 'הדף הבא' : 'הדף/פרק הבא',
        onPressed: _onNavNextToc,
      ),
    );
  }

  /// בצורת הדף: מעבר לתחילת הספר, לפרק הקודם או הבא ולסוף הספר.
  ActionButtonData _buildFixedPageBookNavigation() {
    return ActionButtonData(
      widget: const SizedBox.shrink(),
      icon: FluentIcons.text_bullet_list_tree_24_regular,
      tooltip: 'ניווט בספר',
      submenuItems: [
        buildBookViewFirstNavigationAction(
          widget: const SizedBox.shrink(),
          tooltip: 'תחילת הספר',
          onPressed: () => DafReaderCommands.forTab(widget.tab)?.firstPage(),
        ),
        if (_chapters != null) ...[
          ActionButtonData(
            widget: const SizedBox.shrink(),
            icon: FluentIcons.arrow_up_24_regular,
            tooltip: 'הפרק הקודם',
            onPressed: () => _onNavChapter(forward: false),
          ),
          ActionButtonData(
            widget: const SizedBox.shrink(),
            icon: FluentIcons.arrow_down_24_regular,
            tooltip: 'הפרק הבא',
            onPressed: () => _onNavChapter(forward: true),
          ),
        ],
        buildBookViewLastNavigationAction(
          widget: const SizedBox.shrink(),
          tooltip: 'סוף הספר',
          onPressed: () => DafReaderCommands.forTab(widget.tab)?.lastPage(),
        ),
      ],
    );
  }

  /// קבלת האייקון המתאים למצב התצוגה הנוכחי
  IconData _getViewModeIcon(TextBookLoaded state) {
    if (state.showFixedPageView) {
      return OtzariaIcons.book_open_tzurat_hadaf_24_regular;
    }
    if (state.showPageShapeView) {
      return FluentIcons.column_24_filled;
    }
    if (state.showSplitView) return FluentIcons.panel_right_24_regular;
    return FluentIcons.panel_bottom_20_regular;
  }

  String _getViewModeTooltip(TextBookLoaded state) {
    final label = state.showFixedPageView
        ? 'צורת הדף'
        : state.showPageShapeView
        ? 'תצוגת טורים'
        : state.showSplitView
        ? 'מפרשים בצד'
        : 'מפרשים מתחת';
    return context.settingsText(label);
  }

  Future<void> _onViewModeSelected(
    BuildContext context,
    TextBookLoaded state,
    String value,
  ) async {
    if (value == _actionOpenCommentatorsTab) {
      context.read<TabsBloc>().add(
        AddTab(CommentatorsTab(sourceTab: widget.tab), insertAdjacent: true),
      );
      return;
    }
    final isFixed = value == _viewModeFixed;
    if (isFixed && !TalmudDafAvailability.supports(state.book)) return;
    final isPage = value == _viewModePage;
    final isSplit = value == _viewModeSplit;
    final bloc = context.read<TextBookBloc>();
    final tourCubit = context.read<TourCubit>();

    if (isPage && state.showPageShapeView) {
      if (_pageShapeKey.currentState case final PageShapeColumnsControl page) {
        page.showHiddenColumns();
      }
    }
    if (isFixed == state.showFixedPageView &&
        !isFixed &&
        !isPage &&
        state.showPageShapeView) {
      final selected = state.selectedIndex;
      if (selected != null) widget.tab.lines.scrollToLineOnNextAttach(selected);
    }
    final lines = widget.tab.lines;
    final anchor = lines.captureAnchor();
    final fallbackLine =
        state.visibleIndices.firstOrNull ??
        state.selectedIndex ??
        widget.tab.index;
    if (isFixed != state.showFixedPageView ||
        (!isFixed && isPage != state.showPageShapeView)) {
      // הבחירה של התצוגה הקודמת כבר אינה על המסך; הקיצורים לא יפעלו עליה.
      _selectedTextForSearch = null;
      _selectedLineForNote = null;
      _selectedColumnForNote = null;
    }
    widget.tab.switchFixedPageView(
      state,
      fixed: isFixed,
      pageShape: isPage,
      anchorLine: anchor?.line ?? fallbackLine,
      intraLineFraction: anchor?.intraLineFraction ?? 0,
      viewHint:
          anchor?.viewHint ??
          (isFixed && lines.position.value?.isTarget != true
              ? widget.tab.lastFixedPage?.viewHint
              : null),
    );
    if (!isFixed && !isPage) {
      bloc.add(ToggleSplitView(isSplit));
      await clearPerBookCommentaryPosition(state.book);
    }
    if (isFixed || isPage || isSplit) {
      tourCubit.recordInteraction(
        TourInteraction(
          type: TourInteractionType.commentaryUsed,
          primaryValue: widget.tab.title,
        ),
      );
    }
  }

  Widget _buildViewModeDropdown(BuildContext context, TextBookLoaded state) {
    final isFixed = state.showFixedPageView;
    final isPage = state.showPageShapeView;
    final isSplit = !state.isPagedView && state.showSplitView;
    final isBelow = !state.isPagedView && !state.showSplitView;
    return AppPopupMenuButton<String>(
      tooltip: context.settingsText('בחר תצוגה'),
      iconData: _getViewModeIcon(state),
      icon: RtlIcon(_getViewModeIcon(state)),
      initialValue: isFixed
          ? _viewModeFixed
          : isPage
          ? _viewModePage
          : state.showSplitView
          ? _viewModeSplit
          : _viewModeBelow,
      onSelected: (value) => _onViewModeSelected(context, state, value),
      entries: [
        AppMenuEntry(
          value: _viewModeSplit,
          label: context.settingsText('מפרשים בצד'),
          icon: isSplit
              ? FluentIcons.panel_right_24_filled
              : FluentIcons.panel_right_24_regular,
        ),
        AppMenuEntry(
          value: _viewModeBelow,
          label: context.settingsText('מפרשים מתחת'),
          icon: isBelow
              ? FluentIcons.panel_bottom_20_filled
              : FluentIcons.panel_bottom_20_regular,
        ),
        AppMenuEntry(
          value: _viewModePage,
          label: context.settingsText('תצוגת טורים'),
          icon: isPage
              ? FluentIcons.column_24_filled
              : FluentIcons.column_24_regular,
        ),
        if (TalmudDafAvailability.supports(state.book))
          AppMenuEntry(
            value: _viewModeFixed,
            label: context.settingsText('צורת הדף'),
            icon: isFixed
                ? OtzariaIcons.book_open_tzurat_hadaf_24_filled
                : OtzariaIcons.book_open_tzurat_hadaf_24_regular,
          ),
        if (_offersCommentatorsTab(state))
          const AppMenuEntry(
            value: _actionOpenCommentatorsTab,
            label: 'פתח כרטיסיית מפרשים',
            icon: FluentIcons.open_24_regular,
          ),
      ],
    );
  }

  List<ActionButtonData> _buildFixedPageActions(BuildContext context) {
    final commands = DafReaderCommands.forTab(widget.tab);
    final ready = commands?.ready == true;
    final spreads = commands?.spreadsAllowed ?? true;
    final compact = AppDensity.of(context).isCompact;
    String t(String hebrew) => context.settingsText(hebrew);
    return [
      ActionButtonData.simple(
        icon: FluentIcons.panel_right_24_regular,
        tooltip: t(DafToolbarLabels.commentaryPane),
        compact: compact,
        actionId: ToolbarActionId.commentaryPane,
        onPressed: () => widget.tab.toggleCommentatorsPaneNotifier.value++,
      ),
      buildBookViewFitAction(
        nextIsPage: commands?.nextFitIsPage ?? false,
        onPressed: ready ? commands!.toggleFit : null,
        compact: compact,
        translate: context.settingsText,
      ),
      ActionButtonData.split(
        icon: FluentIcons.book_open_24_regular,
        // בחלון צר הכפולות מבוטלות; התיאור מסביר למה במקום שינוי שקט.
        tooltip: spreads
            ? t(DafToolbarLabels.bookView)
            : t(DafToolbarLabels.spreadsNeedWiderWindow),
        onPressed: ready && spreads ? commands!.toggleBook : null,
        compact: compact,
        selected: commands != null && commands.layout != DafBookLayout.single,
        actionId: ToolbarActionId.bookLayout,
        menuItems: [
          for (final layout in DafBookLayout.values)
            ActionButtonData.simple(
              icon: commands?.layout == layout
                  ? FluentIcons.checkmark_24_regular
                  : DafToolbarLabels.layoutIcon(layout),
              tooltip: layout == DafBookLayout.single || spreads
                  ? t(DafToolbarLabels.layout(layout))
                  : '${t(DafToolbarLabels.layout(layout))} — '
                        '${t(DafToolbarLabels.spreadsNeedWiderWindow)}',
              onPressed: ready && (layout == DafBookLayout.single || spreads)
                  ? () => commands!.setLayout(layout)
                  : null,
              compact: compact,
            ),
        ],
      ),
    ];
  }

  List<ActionButtonData> _fixedPagePrintActions(BuildContext context) {
    final commands = DafReaderCommands.forTab(widget.tab);
    return [
      for (final kind in DafPrintKind.values)
        ActionButtonData.simple(
          icon: DafToolbarLabels.printIcon(kind),
          tooltip: context.settingsText(DafToolbarLabels.printKind(kind)),
          compact: AppDensity.of(context).isCompact,
          onPressed: commands?.ready == true
              ? () => commands!.print(kind)
              : null,
        ),
    ];
  }

  Future<void> _printForView(TextBookLoaded state) async {
    if (!state.showFixedPageView) return handlePrintPress(state);
    await DafReaderCommands.forTab(widget.tab)?.printCurrent();
  }

  Future<void> _toggleAndSaveContinuousReading(
    BuildContext context,
    TextBookLoaded state,
  ) async {
    final newValue = !state.continuousReadingMode;
    context.read<TextBookBloc>().add(ToggleContinuousReadingMode(newValue));
    await savePerBookDisplaySettings(
      context,
      state,
      continuousReadingMode: newValue,
    );
  }

  Widget _buildContinuousReadingButton(
    BuildContext context,
    TextBookLoaded state,
  ) {
    final isCompact = AppDensity.of(context).isCompact;
    return BarButton.icon(
      tooltip: state.continuousReadingMode
          ? 'הצג כשורות בודדות'
          : 'הצג כטקסט רציף',
      icon: state.continuousReadingMode
          ? OtzariaIcons.list_24_regular
          : FluentIcons.text_align_justify_24_regular,
      compact: isCompact,
      onPressed: () => _toggleAndSaveContinuousReading(context, state),
    );
  }

  Widget _buildSearchButton(
    BuildContext context,
    TextBookLoaded state, {
    Key? key,
  }) {
    final shortcut =
        ShortcutValidator.getShortcutValue(
          ShortcutValidator.currentWindowSearchKey,
        ) ??
        '';
    final isCompact = AppDensity.of(context).isCompact;
    return BarButton.icon(
      key: key,
      tooltip: shortcut.isEmpty
          ? 'חיפוש'
          : 'חיפוש (${ShortcutHelper.formatShortcutForDisplay(shortcut)})',
      icon: FluentIcons.search_24_regular,
      compact: isCompact,
      onPressed: _openSearchFromToolbar,
    );
  }

  Widget _buildZoomInButton(BuildContext context, TextBookLoaded state) {
    final isCompact = AppDensity.of(context).isCompact;
    return BarButton.icon(
      tooltip: _withShortcut(
        state.showFixedPageView
            ? context.settingsText('הגדלה')
            : 'הגדל את גודל הטקסט',
        ShortcutValidator.zoomInKey,
      ),
      icon: FluentIcons.zoom_in_24_regular,
      compact: isCompact,
      onPressed: () =>
          _stepFontSize(context, state, readerTab: widget.tab, larger: true),
    );
  }

  Widget _buildZoomOutButton(BuildContext context, TextBookLoaded state) {
    final isCompact = AppDensity.of(context).isCompact;
    return BarButton.icon(
      tooltip: _withShortcut(
        state.showFixedPageView
            ? context.settingsText('הקטנה')
            : 'הקטן את גודל הטקסט',
        ShortcutValidator.zoomOutKey,
      ),
      icon: FluentIcons.zoom_out_24_regular,
      compact: isCompact,
      onPressed: () =>
          _stepFontSize(context, state, readerTab: widget.tab, larger: false),
    );
  }

  /// מריץ פעולת ניווט מקיצור מקלדת מול ה-state הנוכחי, אם הספר כבר נטען.
  void _runNavigation(void Function(TextBookLoaded) action) {
    if (!mounted) return;
    final state = context.read<TextBookBloc>().state;
    if (state is TextBookLoaded) action(state);
  }

  void _onPreviousSegmentKey() => _onNavPreviousSegment(selectFirst: true);
  void _onNextSegmentKey() => _onNavNextSegment(selectFirst: true);

  void _onNavPreviousSegment({bool selectFirst = false}) => _runNavigation(
    (state) => state.showFixedPageView
        ? DafReaderCommands.forTab(widget.tab)?.previousPage()
        : _scrollByLines(state, -1, selectFirst: selectFirst),
  );
  void _onNavNextSegment({bool selectFirst = false}) => _runNavigation(
    (state) => state.showFixedPageView
        ? DafReaderCommands.forTab(widget.tab)?.nextPage()
        : _scrollByLines(state, 1, selectFirst: selectFirst),
  );
  Future<void> _onNavChapter({required bool forward}) async {
    final chapters = _chapters;
    if (chapters == null) return;
    final commands = DafReaderCommands.forTab(widget.tab);
    if (commands == null) return;
    final page = commands.pageLines;
    final epoch = widget.tab.lines.navigationEpoch.value;
    final pending = _chapterLines ??= DatabaseLibraryProvider.instance
        .getAltTocEntriesWithLineIndex(chapters.id, source: chapters.source)
        .then((rows) => [for (final row in rows) ?row.lineIndex]);
    final List<int> lines;
    try {
      lines = await pending;
    } catch (error) {
      if (identical(_chapterLines, pending)) _chapterLines = null;
      debugPrint('Failed to load chapter navigation: $error');
      return;
    }
    if (!mounted ||
        !identical(commands, DafReaderCommands.forTab(widget.tab)) ||
        !listEquals(page, commands.pageLines) ||
        epoch != widget.tab.lines.navigationEpoch.value) {
      return;
    }
    _runNavigation((state) {
      if (!state.showFixedPageView) return;
      _scrollToTocLine(
        talmudChapterLine(
          lines,
          first: page.firstOrNull ?? widget.tab.index,
          last: page.lastOrNull ?? widget.tab.index,
          forward: forward,
        ),
      );
    });
  }

  void _onNavPreviousToc() => _runNavigation(
    (state) => state.showFixedPageView
        ? DafReaderCommands.forTab(widget.tab)?.previousDaf()
        : _navigateToPreviousToc(state),
  );
  void _onNavNextToc() => _runNavigation(
    (state) => state.showFixedPageView
        ? DafReaderCommands.forTab(widget.tab)?.nextDaf()
        : _navigateToNextToc(state),
  );
  void _onNavPreviousTopToc() => _runNavigation(
    (state) => _scrollToTocLine(
      _findPreviousTocIndex(_topLevelTocIndices(state), widget.tab.index),
    ),
  );
  void _onNavNextTopToc() => _runNavigation(
    (state) => _scrollToTocLine(
      _findNextTocIndex(_topLevelTocIndices(state), widget.tab.index),
    ),
  );

  /// מתקדמים מהבחירה הגלויה או ממיקום הקריאה. כש-[selectFirst] פעיל ואין
  /// בחירה גלויה, החץ הראשון בוחר את הקטע שבמיקום הקריאה בלי לגלול.
  void _scrollByLines(
    TextBookLoaded state,
    int delta, {
    bool selectFirst = false,
  }) {
    if (PluginTextReaderRegistry.instance.usesPlugin(widget.tab)) {
      PluginTextReaderRegistry.instance.command(
        widget.tab,
        'advance',
        direction: delta,
      );
      return;
    }
    if (state.content.isEmpty) return;
    final selected = state.selectedIndex;
    final visible = widget.tab.lines.position.value?.visibleLines;
    final onSelected =
        selected != null && (visible?.contains(selected) ?? false);
    final current = onSelected ? selected : widget.tab.index;
    final selectCurrent = selectFirst && !onSelected;
    final target = (current + (selectCurrent ? 0 : delta)).clamp(
      0,
      state.content.length - 1,
    );
    if (!selectCurrent && target == current) return;
    context.read<TextBookBloc>().add(UpdateSelectedIndex(target));
    if (selectCurrent) return;
    unawaited(
      widget.tab.lines.scrollToLine(
        target,
        alignment: 0,
        duration: const Duration(milliseconds: 300),
      ),
    );
  }

  /// מחזיר רשימה ממוינת של כל אינדקסי ה-TOC (עם cache)
  List<int> _getSortedTocIndices(List<TocEntry> entries, String bookTitle) {
    // אם יש cache תקף, נשתמש בו (בודקים גם את זהות רשימת ה-TOC)
    if (_cachedTocIndices != null &&
        _cachedTocBookTitle == bookTitle &&
        identical(_cachedToc, entries)) {
      return _cachedTocIndices!;
    }

    // יוצרים רשימה שטוחה של כל האינדקסים
    final allIndices = <int>[];

    void collectIndices(List<TocEntry> toc) {
      for (final entry in toc) {
        allIndices.add(entry.index);
        collectIndices(entry.children);
      }
    }

    collectIndices(entries);
    allIndices.sort();

    // שומרים ב-cache
    _cachedTocIndices = allIndices;
    _cachedTocBookTitle = bookTitle;
    _cachedToc = entries;

    return allIndices;
  }

  /// אינדקסי הכותרות ברמה העליונה, ממוינים (issue #5990): ילדי שורש שם
  /// הספר כשהוא השורש היחיד, ואחרת השורשים עצמם (ספר בלי שורש שם).
  static List<int> _topLevelTocIndices(TextBookLoaded state) {
    final roots = state.tableOfContents;
    final root = roots.singleOrNull;
    final book = state.book;
    // במסדים ישנים גם שורש ברמה 1 עשוי לשאת שם שונה משם הספר.
    final hasTitleRoot =
        root != null &&
        isBookTitleRoot(root) &&
        (root.level == 0 ||
            (root.index == 0 &&
                (root.text == book.title ||
                    (book.id != null && (book.filePath?.isEmpty ?? true)))));
    final top = hasTitleRoot ? root.children : roots;
    return [for (final entry in top) entry.index]..sort();
  }

  /// הכותרת הראשונה ב-[allIndices] (ממוינים) שאחרי [currentIndex], או null
  static int? _findNextTocIndex(List<int> allIndices, int currentIndex) {
    // חיפוש בינארי יעיל יותר
    int low = 0;
    int high = allIndices.length - 1;

    while (low <= high) {
      final mid = (low + high) ~/ 2;
      if (allIndices[mid] <= currentIndex) {
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }

    return low < allIndices.length ? allIndices[low] : null;
  }

  /// הכותרת האחרונה ב-[allIndices] (ממוינים) שלפני [currentIndex], או null
  static int? _findPreviousTocIndex(List<int> allIndices, int currentIndex) {
    // חיפוש בינארי יעיל יותר
    int low = 0;
    int high = allIndices.length - 1;

    while (low <= high) {
      final mid = (low + high) ~/ 2;
      if (allIndices[mid] < currentIndex) {
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }

    return high >= 0 ? allIndices[high] : null;
  }

  /// ניווט לכותרת הקודמת ב-TOC
  void _navigateToPreviousToc(TextBookLoaded state) {
    final currentIndex = widget.tab.index;
    _scrollToTocLine(
      _findPreviousTocIndex(
        _getSortedTocIndices(state.tableOfContents, state.book.title),
        currentIndex,
      ),
    );
  }

  /// ניווט לכותרת הבאה ב-TOC
  void _navigateToNextToc(TextBookLoaded state) {
    final currentIndex = widget.tab.index;
    _scrollToTocLine(
      _findNextTocIndex(
        _getSortedTocIndices(state.tableOfContents, state.book.title),
        currentIndex,
      ),
    );
  }

  void _scrollToTocLine(int? line) {
    if (line == null) return;
    unawaited(
      widget.tab.lines.scrollToLine(
        line,
        duration: const Duration(milliseconds: 300),
      ),
    );
  }

  Widget _buildPrintButton(
    BuildContext context,
    TextBookLoaded state, {
    Key? key,
  }) {
    final shortcut =
        ShortcutValidator.getShortcutValue(ShortcutValidator.printKey) ?? '';
    return BarButton.icon(
      key: key,
      icon: FluentIcons.print_24_regular,
      tooltip: 'הדפסה (${ShortcutHelper.formatShortcutForDisplay(shortcut)})',
      compact: AppDensity.of(context).isCompact,
      onPressed: () => _printForView(state),
    );
  }

  Widget _buildShamorZachorButton(BuildContext context, TextBookLoaded state) {
    final isTracked = isBookTrackedInShamorZachor(state.book);
    final isCompact = AppDensity.of(context).isCompact;
    return BarButton.icon(
      tooltip: isTracked
          ? 'סמן קטע פתוח כנלמד בשמור וזכור'
          : 'הוסף למעקב לימוד בשמור וזכור',
      icon: isTracked
          ? OtzariaIcons.shamor_vezachor_24_filled
          : FluentIcons.add_circle_24_regular,
      compact: isCompact,
      onPressed: () {
        if (isTracked) {
          markShamorZachorProgress(state.book.title);
        } else {
          addBookToShamorZachorTracking(state.book);
        }
      },
    );
  }

  /// לחצן המהדורה המקבילה: הפעולה הראשית היא המהדורה הראשונה (המובנית
  /// כשקיימת), וחץ עם רשימת כל המהדורות מוצג רק כשיש יותר מאחת.
  ActionButtonData? _buildCompanionBookAction(
    BuildContext context,
    TextBookLoaded state,
  ) {
    final title = partnerTitleOf(state.book);
    if (title == null) return null;
    final open = context.select<TabsBloc, TextBookTab?>(
      (bloc) => openCompanionPane(bloc.state.tabs, widget.tab),
    );
    final isOwnTab = context.select<TabsBloc, bool>(
      (bloc) => bloc.state.tabs.any((tab) => identical(tab, widget.tab)),
    );
    if (open == null && !isOwnTab) return null;

    final tooltip = open != null ? 'הסתר את $title' : 'הצג את $title לצד הספר';
    void toggle() => unawaited(_toggleCompanionBook(open));
    final label = companionLabelOf(title);
    final compact = AppDensity.of(context).isCompact;
    return ActionButtonData(
      widget: BarButton.icon(
        tooltip: tooltip,
        icon: FluentIcons.split_vertical_24_regular,
        label: label,
        selected: open != null,
        compact: compact,
        onPressed: toggle,
      ),
      icon: FluentIcons.split_vertical_24_regular,
      tooltip: tooltip,
      actionId: ToolbarActionId.companionBook,
      // התווית (מודגשת כשבן הזוג פתוח) רחבה מכפתור אייקון (#7967).
      toolbarWidth: BarButton.labeledToolbarWidth(
        context,
        label,
        compact: compact,
        selected: open != null,
      ),
      onPressed: toggle,
    );
  }

  /// Opens or closes the companion pane. From a primary book, keeps the
  /// choice for the next time it is opened.
  Future<void> _toggleCompanionBook(TextBookTab? open) async {
    final tabsBloc = context.read<TabsBloc>();
    final tab = widget.tab;
    final remember = companionTitleOf(tab.book) != null;
    if (open != null) {
      tabsBloc.add(ClosePane(open));
      if (remember) await setShowCompanionBookByDefault(false);
      return;
    }
    final companion = await createCompanionTab(tab);
    if (companion == null) return;
    if (!mounted ||
        tabsBloc.isClosed ||
        !identical(tabsBloc.state.currentTab, tab)) {
      companion.dispose();
      return;
    }
    tabsBloc.add(
      OpenTabInSidePane(companion, fromTab: tab, splitRatio: kPrimaryPaneShare),
    );
    if (remember) await setShowCompanionBookByDefault(true);
  }

  ActionButtonData _buildTurShulchanAruchAction(
    BuildContext context,
    TextBookLoaded state,
  ) {
    final label = state.book.title == 'טור' ? 'שולחן ערוך' : 'טור';
    final tooltip = 'פתח את $label באותו סימן';
    void open() => unawaited(_openTurShulchanAruchPair());
    final compact = AppDensity.of(context).isCompact;
    return ActionButtonData(
      widget: BarButton.icon(
        tooltip: tooltip,
        icon: FluentIcons.book_open_24_regular,
        label: label,
        compact: compact,
        onPressed: open,
      ),
      icon: FluentIcons.book_open_24_regular,
      tooltip: tooltip,
      // Neither book has a companion pane, so they share its slot.
      actionId: ToolbarActionId.companionBook,
      toolbarWidth: BarButton.labeledToolbarWidth(
        context,
        label,
        compact: compact,
      ),
      onPressed: open,
    );
  }

  Future<void> _openTurShulchanAruchPair() async {
    final tab = widget.tab;
    final anchor = tab.readingAnchor;
    final target = await resolveTurShulchanAruchTarget(
      tab.book,
      tab.index,
      _turShulchanAruchPairs,
      lineContent: (line) => switch (tab.blocState) {
        final TextBookLoaded s
            when line < s.content.length && s.isContentLineLoaded(line) =>
          s.content[line],
        _ => null,
      },
      anchor: anchor,
      anchorTolerance: tab.lines.anchorFractionTolerance(anchor.line),
    );
    if (!mounted || !identical(widget.tab, tab)) return;
    if (target == null) {
      UiSnack.showWarning(TextBookMessages.pairedBookLocationNotFound);
      return;
    }
    openBook(
      context,
      target.book,
      target.index,
      '',
      ignoreHistory: true,
      requiresStableLayout: true,
      insertAdjacent: true,
      navigateToPositionIfReused: true,
      markerReference: target.markerReference,
    );
  }

  ActionButtonData _buildParallelEditionsAction(
    BuildContext context,
    TextBookLoaded state,
  ) => buildParallelEditionsAction(
    editions: _parallelEditions,
    compact: AppDensity.of(context).isCompact,
    companionIcon: FluentIcons.document_pdf_24_regular,
    companionTooltip: 'פתח בתצוגת PDF',
    companionMenuSuffix: 'מהדורה מודפסת (אוצריא)',
    onOpen: (edition) => _openParallelEdition(context, state, edition),
  );

  void _openParallelEdition(
    BuildContext context,
    TextBookLoaded state,
    ParallelEdition edition,
  ) {
    // המהדורה המובנית עוברת המרת עמוד (שורת טקסט → עמוד PDF); מהדורת
    // היברובוקס נפתחת מתחילת הספר — אין לה מיפוי עמודים.
    if (edition.isCompanion && edition.book is PdfBook) {
      _handlePdfButtonPress(context, state);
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

  /// פונקציות עזר לטיפול בלחיצות על כפתורים בתפריט הנפתח
  void _handlePdfButtonPress(BuildContext context, TextBookLoaded state) async {
    if (_pdfBook == null) {
      UiSnack.showError(TextBookMessages.pdfNotFoundForBook(state.book.title));
      return;
    }

    final currentIndex = widget.tab.index;

    final index = await textToPdfPage(
      state.book,
      currentIndex,
      pdfBook: _pdfBook is PdfBook ? _pdfBook as PdfBook : null,
    );
    if (!context.mounted) return;

    if (index == null) {
      UiSnack.show(TextBookMessages.pdfLocationNotFound);
    }
    openBook(
      context,
      _pdfBook!,
      index,
      '',
      ignoreHistory: true,
      requiresStableLayout: true,
      insertAdjacent: true,
      navigateToPositionIfReused: true,
    );
  }

  /// פותח את רשימת הנוסחאות של הספר; הנוסח שייבחר נפתח בכרטיסייה חדשה סמוכה,
  /// בשורה שמוצגת כרגע.
  void _showBookVersions(BuildContext context, TextBookLoaded state) {
    // גרסה אישית היא קובץ אחר, שמספור השורות בו אינו תואם.
    if (state.book.isUserBook) {
      showBookVersionsDialog(
        context,
        state.book,
        title: 'נוסחאות נוספות — ${state.book.title}',
        hint: 'הגרסה שתיבחר תיפתח בכרטיסייה חדשה.',
        onVersionSelected: (target, _) =>
            openBook(context, target, 0, '', insertAdjacent: true),
      );
      return;
    }
    final lineIndex = widget.tab.index;
    showBookVersionsDialog(
      context,
      state.book,
      title: 'נוסחאות נוספות — ${state.book.title}',
      hint: 'הנוסח שייבחר ייפתח בכרטיסייה חדשה, באותו מיקום.',
      onVersionSelected: (target, version) => target.source != state.book.source
          ? openBook(context, target, 0, '', insertAdjacent: true)
          : openBook(
              context,
              target,
              // מחוץ לטווח נוסח המהדורה אין בה טקסט — נפתחים בתחילתו.
              version.lineToOpenAt(lineIndex),
              '',
              // המיקום נלקח מהשורה הנראית ולא מהיסטוריית הקריאה של אותו נוסח, וכרטיסייה
              // פתוחה שלו נגללת אליו במקום רק לקבל מיקוד.
              ignoreHistory: true,
              insertAdjacent: true,
              navigateToPositionIfReused: true,
            ),
    );
  }

  Widget _buildBody(BuildContext context, TextBookLoaded state) {
    return NavSidePanel(
      isOpen: state.showLeftPane,
      peek: _navPeek,
      alignment: AlignmentDirectional.centerEnd,
      paneWidth: _sidebarWidth.value,
      minMainContentWidth: _kNavMinMainContentWidth,
      onClose: () =>
          context.read<TextBookBloc>().add(const ToggleLeftPane(false)),
      paneContent: NavPanelSearchScope(
        host: _searchHost,
        child: _NavPanelTourTargetBuilder(child: _buildLeftPaneContent(state)),
      ),
      mainContent: CtrlWheelZoom(
        onZoom: _zoomFromWheel,
        child: TrackpadPinchListener(
          onStart: _onPinchStart,
          onUpdate: _onPinchScale,
          onEnd: _onPinchEnd,
          child: _buildHTMLViewer(state),
        ),
      ),
      isResizable: true,
      minPaneWidth: SidePaneSpecs.textReaderNav.minPaneWidth,
      maxPaneWidth: SidePaneSpecs.textReaderNav.maxPaneWidth,
      onPaneWidthChanged: (nextWidth) {
        _sidebarWidth.value = nextWidth;
      },
      onPaneResizeEnd: () {
        widget.tab.lines.keepViewAcrossRelayout();
        context.read<SettingsBloc>().add(
          UpdateSidebarWidth(_sidebarWidth.value),
        );
      },
      onLayoutModeChanged: (usesPushLayout) {
        _paneUsesPushLayout = usesPushLayout;
      },
      autoHandleResponsiveVisibility: false,
    );
  }

  void _zoomFromWheel(bool zoomIn) {
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded) return;
    unawaited(
      _stepFontSize(context, state, readerTab: widget.tab, larger: zoomIn),
    );
  }

  void _onPinchStart() {
    final currentState = context.read<TextBookBloc>().state;
    _pinchStartFontSize =
        currentState is TextBookLoaded && !currentState.showFixedPageView
        ? currentState.fontSize
        : null;
  }

  void _onPinchScale(double scale) {
    final baseFontSize = _pinchStartFontSize;
    if (baseFontSize == null) return;
    context.read<TextBookBloc>().add(
      UpdateFontSize((baseFontSize * scale).clamp(15, 60)),
    );
  }

  void _onPinchEnd() {
    final currentState = context.read<TextBookBloc>().state;
    if (currentState is TextBookLoaded) {
      savePerBookDisplaySettings(
        context,
        currentState,
        fontSize: currentState.fontSize,
      );
    }
  }

  Widget _buildHTMLViewer(TextBookLoaded state) {
    return Padding(
      // ללא שוליים אופקיים: רוחב הטקסט נקבע ב-textMaxWidth, ושוליים כאן הרחיקו
      // את פס הגלילה מדופן החלון בשונה משאר החלוניות.
      padding: const EdgeInsets.only(bottom: 5),
      child: RawGestureDetector(
        gestures: {
          TouchPinchScaleRecognizer:
              GestureRecognizerFactoryWithHandlers<TouchPinchScaleRecognizer>(
                () => TouchPinchScaleRecognizer(debugOwner: this),
                (recognizer) => recognizer
                  // היחס נמדד מרגע הנחת האצבעות, לא מרגע זיהוי הצביטה.
                  ..dragStartBehavior = DragStartBehavior.down
                  ..onStart = ((_) => _onPinchStart())
                  ..onUpdate = ((details) => _onPinchScale(details.scale))
                  ..onEnd = ((_) => _onPinchEnd()),
              ),
        },
        child: CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            LogicalKeySet(LogicalKeyboardKey.control, LogicalKeyboardKey.keyF):
                _openSearchFromToolbar,
            // Mac: Cmd+F
            LogicalKeySet(LogicalKeyboardKey.meta, LogicalKeyboardKey.keyF):
                _openSearchFromToolbar,
          },
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: passSegmentArrowsToGlobalShortcuts,
            child: TextBookScaffold(
              content: state.content,
              openBookCallback: widget.openBookCallback,
              openLeftPaneTab: _openLeftPaneTab,
              onSelectedTextChanged: _onSelectedTextChanged,
              searchTextController: TextEditingValue(text: state.searchText),
              tab: widget.tab,
              initialSidebarTabIndex: _sidebarTabIndex,
              openInitialSidebarTab: _sidebarOpenRequested,
              onSidebarPaneClosed: () {
                if (_sidebarOpenRequested) {
                  setState(() => _sidebarOpenRequested = false);
                }
              },
              onSidebarTabChanged: (index) {
                if (_sidebarTabIndex != index) {
                  setState(() {
                    _sidebarTabIndex = index;
                  });
                }
              },
              pageShapeKey: _pageShapeKey,
              splitViewKey: _splitViewKey,
              pageShapePrintBoundaryKey: _pageShapePrintBoundaryKey,
              pageShapeSidebarTabNotifier: _pageShapeSidebarTabNotifier,
              pageShapeOpenSettingsNotifier: _pageShapeOpenSettingsNotifier,
              openSearch: _openSearchWithText,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLeftPaneContent(TextBookLoaded state) {
    // מיקוד רק בפתיחה: בנייה בעקבות גלילה אינה לוקחת פוקוס מתוכן הספר.
    final focusDecision = resolveLeftPaneSearchFocus(
      showLeftPane: state.showLeftPane,
      wasShown: _wasLeftPaneShown,
    );
    _wasLeftPaneShown = focusDecision.wasShownNext;
    if (focusDecision.shouldFocus) {
      // microtask: אזור הקריאה מבקש פוקוס ראשוני ב-post-frame של אותו פריים,
      // ובקשה שקודמת לו נדרסת.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        scheduleMicrotask(() {
          if (mounted) _focusActiveTabSearchField();
        });
      });
    }
    return Column(
      children: [
        NavPanelTabHeader(
          controller: tabController,
          tabs: [
            (
              icon: OtzariaIcons.list_24_regular,
              iconFilled: OtzariaIcons.list_24_filled,
              label: 'ניווט',
            ),
            if (_hasAltTitles)
              (
                icon: OtzariaIcons.text_bullet_list_24_regular,
                iconFilled: OtzariaIcons.text_bullet_list_24_filled,
                label: 'כותרות',
              ),
            (
              icon: FluentIcons.search_24_regular,
              iconFilled: FluentIcons.search_24_filled,
              label: 'חיפוש',
            ),
          ],
          leadingTab: _hasBookmarks
              ? (
                  icon: FluentIcons.bookmark_multiple_24_regular,
                  iconFilled: null,
                  label: context.settingsText('סימניות בספר זה'),
                )
              : null,
        ),
        Expanded(
          child: TabBarView(
            controller: tabController,
            children: [
              if (_hasBookmarks)
                NavPanelSearchSlot(
                  key: const ValueKey('bookmarks-navigation'),
                  index: 0,
                  child: BookmarkView(
                    bookFilter: widget.tab.book,
                    onOpened: _closeLeftPaneIfCovering,
                    useNavigationSearch: true,
                  ),
                ),
              // מפתחות: הוספת הסימניות בראש לא תעביר מצב בין הלשוניות.
              NavPanelSearchSlot(
                key: const ValueKey('toc-navigation'),
                index: _navTabIndex,
                child: _buildTocViewer(),
              ),
              if (_hasAltTitles)
                NavPanelSearchSlot(
                  key: const ValueKey('alt-titles-navigation'),
                  index: _navTabIndex + 1,
                  child: AltTocSidebarView(
                    book: widget.tab.book,
                    dibburim: _dibburim,
                    tableOfContents: state.tableOfContents,
                    focusNode: altTitlesSearchFocusNode,
                    closeLeftPaneCallback: _closeLeftPaneIfCovering,
                    lines: widget.tab.lines,
                  ),
                ),
              Builder(
                key: _searchTabKey,
                builder: (context) {
                  void openSearch() {
                    context.read<TextBookBloc>().add(
                      const ToggleLeftPane(true),
                    );
                    tabController.index = _searchTabIndex;
                    textSearchFocusNode.requestFocus();
                  }

                  return NavPanelSearchSlot(
                    index: _searchTabIndex,
                    child: CallbackShortcuts(
                      bindings: <ShortcutActivator, VoidCallback>{
                        LogicalKeySet(
                          LogicalKeyboardKey.control,
                          LogicalKeyboardKey.keyF,
                        ): openSearch,
                        // Mac: Cmd+F
                        LogicalKeySet(
                          LogicalKeyboardKey.meta,
                          LogicalKeyboardKey.keyF,
                        ): openSearch,
                      },
                      child: _buildSearchView(state),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSearchView(TextBookLoaded state) {
    final bloc = context.read<TextBookBloc>();
    final repository = bloc.repository;
    final book = state.book;
    final inputs = (
      book,
      repository,
      widget.tab.lines,
      state.searchText,
      state.searchTextSource,
      state.searchOptions,
      state.alternativeWords,
      state.spacingValues,
      state.searchMode,
      state.searchDistance,
      state.matchPolicy,
      state.searchOrigin,
      state.searchTemplate,
    );
    // אירועי בחירה והדגשה ממשיכים לבנות את הקורא, אך אינם משנים את החיפוש.
    if (_searchViewInputs == inputs) return _searchView!;
    _searchViewInputs = inputs;
    return _searchView = TextBookSearchView(
      key: _searchViewKey,
      focusNode: textSearchFocusNode,
      contentLoader: () => bloc.loadSearchContent(book),
      lines: widget.tab.lines,
      // הוא מעביר את טקסט החיפוש מה-state הנוכחי אל תוך רכיב החיפוש
      initialQuery: state.searchText,
      initialQuerySource: state.searchTextSource,
      initialSearchOptions: state.searchOptions,
      initialAlternativeWords: state.alternativeWords,
      initialSpacingValues: state.spacingValues,
      initialSearchMode: state.searchMode,
      initialSearchDistance: state.searchDistance,
      initialMatchPolicy: state.matchPolicy,
      initialSearchOrigin: state.searchOrigin,
      initialSearchTemplate: state.searchTemplate,
      closeLeftPaneCallback: _closeLeftPaneIfCovering,
    );
  }

  TocViewer _buildTocViewer() {
    final lines = widget.tab.lines;
    // בחירת שורה בונה את הקורא; עץ הכותרות מאזין לבחירה בעצמו.
    final view = _tocView;
    if (view != null && identical(view.lines, lines)) return view;
    return _tocView = TocViewer(
      lines: lines,
      focusNode: navigationSearchFocusNode,
      closeLeftPaneCallback: _closeLeftPaneIfCovering,
    );
  }

  /// אחרי מעבר מחלונית הניווט: סוגרים רק חלונית שמכסה את התוכן (overlay);
  /// חלונית שדוחקת את התוכן, או פתוחה בריחוף, נשארת.
  void _closeLeftPaneIfCovering() {
    if (!mounted || _paneUsesPushLayout) return;
    context.read<TextBookBloc>().add(const ToggleLeftPane(false));
  }
}

/// מבקשת מיקוד רק במעבר מסגור לפתוח; בנייה בעקבות גלילה אינה ממקדת מחדש.
({bool shouldFocus, bool wasShownNext}) resolveLeftPaneSearchFocus({
  required bool showLeftPane,
  required bool wasShown,
}) {
  if (!showLeftPane) return (shouldFocus: false, wasShownNext: false);
  if (wasShown) return (shouldFocus: false, wasShownNext: true);
  return (shouldFocus: true, wasShownNext: true);
}

/// אזורי הבחירה בולעים את Alt+חיצים כפעולת בחירה ריקה, ואז קיצור הניווט לא
/// מגיע ל-late handler הגלובלי. בשדה טקסט המקשים נשארים להזזת הסמן.
@visibleForTesting
KeyEventResult passSegmentArrowsToGlobalShortcuts(FocusNode _, KeyEvent event) {
  final keyboard = HardwareKeyboard.instance;
  final isSegmentArrow =
      const SingleActivator(
        LogicalKeyboardKey.arrowUp,
        alt: true,
      ).accepts(event, keyboard) ||
      const SingleActivator(
        LogicalKeyboardKey.arrowDown,
        alt: true,
      ).accepts(event, keyboard);
  if (!isSegmentArrow ||
      isTextInputFocusNode(FocusManager.instance.primaryFocus)) {
    return KeyEventResult.ignored;
  }
  return KeyEventResult.skipRemainingHandlers;
}

/// [label] followed by the shortcut the user set for [settingKey], or the
/// label alone when the shortcut is cleared.
String _withShortcut(String label, String settingKey) {
  final shortcut = ShortcutValidator.getShortcutValue(settingKey);
  if (shortcut == null || shortcut.isEmpty) return label;
  return '$label (${ShortcutHelper.formatShortcutForDisplay(shortcut)})';
}

/// Steps the text size by 3 within 15 to 50 and saves it for the book.
Future<void> _stepFontSize(
  BuildContext context,
  TextBookLoaded state, {
  required bool larger,
  required Object readerTab,
}) {
  if (state.showFixedPageView) {
    final commands = DafReaderCommands.forTab(readerTab);
    if (larger) {
      commands?.zoomIn();
    } else {
      commands?.zoomOut();
    }
    return Future.value();
  }
  return _setFontSize(
    context,
    state,
    stepReadingFontSize(
      state.fontSize,
      larger ? readingFontSizeStep : -readingFontSizeStep,
      min: 15,
      max: 50,
    ),
  );
}

Future<void> _setFontSize(
  BuildContext context,
  TextBookLoaded state,
  double size,
) {
  return setBookFontSize(context, context.read<TextBookBloc>(), state, size);
}

/// מחכה לסריקה של ההקשה הזו: סריקה אחרת שרצה במקביל מסתיימת בנפרד.
Future<void> _rescanPersonalBook(
  CustomFoldersBloc bloc,
  TextBook book,
  AppWindowKeys window,
) async {
  final requestId = CustomFoldersBloc.nextUiScanRequestId();
  final done = bloc.stream.cast<CustomFoldersState?>().firstWhere(
    (state) => state?.completedScan?.requestId == requestId,
    orElse: () => null,
  );
  bloc.add(
    RescanCustomFolders(folderOfFile: book.filePath, requestId: requestId),
  );
  final result = await done;
  if (result == null || bloc.isClosed) return;
  final scan = result.completedScan!;
  if (!scan.isSuccess) {
    UiSnack.showError(SettingsMessages.customFolderSyncFailed, window: window);
  } else if (scan.errors.isNotEmpty) {
    UiSnack.showError(
      SettingsMessages.customFolderScanErrors(scan.errors),
      window: window,
    );
  } else if (result.message != null) {
    UiSnack.show(result.message!, window: window);
  }
}

bool _handleGlobalKeyEvent(
  KeyEvent event,
  BuildContext context,
  TextBookLoaded state,
  TextBookTab tab, {
  required VoidCallback openSearchFromToolbar,
  required void Function(int offset) moveBetweenSearchResults,
  required VoidCallback onPrint,
  required VoidCallback openNotesForCurrentView,
  required bool isNotesPanelOpen,
  required (String?, int?, int?) Function() selectedText,
}) {
  if (event is! KeyDownEvent) return false;
  void withSelection(void Function(String?, int?, int?) action) {
    void run() {
      if (!context.mounted) return;
      final (text, line, column) = selectedText();
      action(text, line, column);
    }

    final flush = state.showFixedPageView
        ? DafReaderCommands.forTab(tab)?.flushSelection
        : null;
    if (flush == null) {
      run();
    } else {
      final tabs = context.read<TabsBloc>();
      final pane = tabs.state.activePane;
      unawaited(
        flush().then((valid) {
          final current = tab.blocState;
          if (valid &&
              identical(pane, tabs.state.activePane) &&
              current is TextBookLoaded &&
              current.showFixedPageView &&
              identical(current.content, state.content)) {
            run();
          }
        }),
      );
    }
  }

  final keyboard = HardwareKeyboard.instance;
  if (ShortcutHelper.shouldIgnoreWhileEditing(
    event,
    preserveModifiedText:
        keyboard.isControlPressed || ShortcutHelper.isAltModifierPressed,
  )) {
    return false;
  }
  // קריאת קיצורים מההגדרות
  final searchInBookShortcut =
      ShortcutValidator.getShortcutValue(
        ShortcutValidator.currentWindowSearchKey,
      ) ??
      '';
  final findNextShortcut =
      ShortcutValidator.getShortcutValue(ShortcutValidator.findNextKey) ?? '';
  final findPreviousShortcut =
      ShortcutValidator.getShortcutValue(ShortcutValidator.findPreviousKey) ??
      '';
  final printShortcut =
      ShortcutValidator.getShortcutValue(ShortcutValidator.printKey) ?? '';
  final addBookmarkShortcut =
      ShortcutValidator.getShortcutValue(ShortcutValidator.addBookmarkKey) ??
      '';
  final addNoteShortcut =
      ShortcutValidator.getShortcutValue(ShortcutValidator.addNoteKey) ?? '';
  final reportErrorShortcut =
      ShortcutValidator.getShortcutValue(ShortcutValidator.reportErrorKey) ??
      '';
  final togglePdfShortcut =
      ShortcutValidator.getShortcutValue(ShortcutValidator.togglePdfViewKey) ??
      '';
  final refreshBookShortcut =
      ShortcutValidator.getShortcutValue(ShortcutValidator.refreshBookKey) ??
      '';
  final copyBookLinkShortcut =
      ShortcutValidator.getShortcutValue(ShortcutValidator.copyBookLinkKey) ??
      '';
  final copySectionLinkShortcut =
      ShortcutValidator.getShortcutValue(
        ShortcutValidator.copySectionLinkKey,
      ) ??
      '';
  final copySectionMarkLinkShortcut =
      ShortcutValidator.getShortcutValue(
        ShortcutValidator.copySectionMarkLinkKey,
      ) ??
      '';
  final copyTextMarkLinkShortcut =
      ShortcutValidator.getShortcutValue(
        ShortcutValidator.copyTextMarkLinkKey,
      ) ??
      '';

  // חיפוש בספר
  if (ShortcutHelper.matchesShortcut(event, searchInBookShortcut)) {
    withSelection((_, _, _) => openSearchFromToolbar());
    return true;
  }

  final searchResultStep =
      ShortcutHelper.matchesShortcut(event, findNextShortcut)
      ? 1
      : ShortcutHelper.matchesShortcut(event, findPreviousShortcut)
      ? -1
      : 0;
  if (searchResultStep != 0 &&
      AppWindowKeys.isActiveWindow(context) &&
      identical(context.read<TabsBloc>().state.activePane, tab)) {
    moveBetweenSearchResults(searchResultStep);
    return true;
  }

  // הדפסה
  if (ShortcutHelper.matchesShortcut(event, printShortcut)) {
    // דרך מדיניות ההדפסה של צורת הדף, כמו "הדפסה" בתפריט.
    onPrint();
    return true;
  }

  // הוספת סימניה
  if (ShortcutHelper.matchesShortcut(event, addBookmarkShortcut)) {
    _addBookmarkFromKeyboard(context, state, tab);
    return true;
  }

  // הוספת הערה
  if (ShortcutHelper.matchesShortcut(event, addNoteShortcut)) {
    // בצורת הדף, כשהבחירה במפרש, חלונית המפרש כבר פתחה הערה תחת ספר המפרש.
    // האירוע ממשיך להתבעבע לכאן, ולכן נמנעים מפתיחת הערה כפולה על גוף הספר.
    if (SimpleTextViewer.commentaryNoteHandledRecently) {
      return true;
    }
    withSelection(
      (text, line, column) => _addNoteFromKeyboard(
        context,
        state,
        currentLine: tab.index,
        openNotesForCurrentView: openNotesForCurrentView,
        isNotesPanelOpen: isNotesPanelOpen,
        selectedText: text,
        selectedLineIndex: line,
        selectionColumn: column,
      ),
    );
    return true;
  }

  final markerShortcut =
      ShortcutValidator.getShortcutValue(
        ShortcutValidator.markerHighlightKey,
      ) ??
      '';
  if (markerShortcut.isNotEmpty &&
      ShortcutHelper.matchesShortcut(event, markerShortcut)) {
    if (state.showPageShapeView) {
      // צורת הדף מדווחת את הבחירה רק ל-BLoC, לא לשדות של המסך.
      unawaited(
        markReaderSelection(
          context: context,
          state: state,
          selectedText: state.selectedTextForNote,
          lineIndex: state.selectedTextSectionIndex,
          column: state.selectedTextStart,
        ),
      );
    } else {
      withSelection((text, line, column) {
        // בצורת הדף הקבועה מסמנים רק בחירה שמופתה בדיוק לטקסט הספר.
        if (state.showFixedPageView &&
            column == null &&
            text?.trim().isNotEmpty == true) {
          unawaited(
            MarkerActions.instance.mark(
              null,
              MarkerSettings.instance.palette.defaultColor,
            ),
          );
          return;
        }
        unawaited(
          markReaderSelection(
            context: context,
            state: state,
            selectedText: text,
            lineIndex: line,
            column: column,
          ),
        );
      });
    }
    return true;
  }

  // דיווח על טעות בספר — רק כשיש טקסט מסומן או קטע נבחר, בדיוק כמו הפריט
  // בתפריט ההקשר (שאינו מוצג בספרי המשתמש).
  if (reportErrorShortcut.isNotEmpty &&
      state.book.isOfficialLibraryBook &&
      ShortcutHelper.matchesShortcut(event, reportErrorShortcut)) {
    // בצורת הדף, כשהבחירה במפרש, חלונית המפרש כבר פתחה דיווח על ספר המפרש.
    if (SimpleTextViewer.commentaryReportHandledRecently) {
      return true;
    }
    withSelection((text, line, _) {
      final reportLineIndex = line ?? state.selectedIndex;
      final reportText = text ?? '';
      if (reportText.trim().isEmpty && reportLineIndex == null) {
        UiSnack.show(ReportMessages.selectTextToReport);
        return;
      }
      ErrorReportHelper.showErrorReportDialog(
        context: context,
        selectedText: reportText,
        state: state,
        fontSize: state.fontSize,
        bookTitle: state.book.title,
        savedSelectedIndex: reportLineIndex,
      );
    });
    return true;
  }

  // רענון ספר אישי: הסריקה מעדכנת אותו, ו-_libraryReloadSub טוען את הטאב מחדש.
  // משתמש שכבר הקצה F5 לפעולה אחרת שומר על הקיצור הקיים שלו.
  if (refreshBookShortcut.isNotEmpty &&
      state.book.isUserBook &&
      ShortcutHelper.matchesShortcut(event, refreshBookShortcut) &&
      !ShortcutValidator.hasConflict(ShortcutValidator.refreshBookKey)) {
    unawaited(
      _rescanPersonalBook(
        context.read<CustomFoldersBloc>(),
        state.book,
        AppWindowKeys.of(context),
      ),
    );
    return true;
  }

  // מעבר ל-PDF
  if (ShortcutHelper.matchesShortcut(event, togglePdfShortcut)) {
    _togglePdfView(context, state, tab);
    return true;
  }

  // העתקת קישורים — קיצורים אופציונליים. האינדקס נלקח מהטקסט המסומן או מהמקטע
  // המודגש (כמו בתפריט ההקשר), ואם אין — מהמקטע הראשון הנראה.
  if (copyBookLinkShortcut.isNotEmpty ||
      copySectionLinkShortcut.isNotEmpty ||
      copySectionMarkLinkShortcut.isNotEmpty ||
      copyTextMarkLinkShortcut.isNotEmpty) {
    final bookId = state.book.id;
    int linkIndex(int? line) => line ?? state.selectedIndex ?? tab.index;

    if (ShortcutHelper.matchesShortcut(event, copyBookLinkShortcut)) {
      if (bookId == null) {
        UiSnack.showError(TextBookMessages.directLinkUnavailable);
      } else {
        copyLinkToClipboard(buildBookLink(bookId, source: state.book.source));
      }
      return true;
    }
    if (ShortcutHelper.matchesShortcut(event, copySectionLinkShortcut)) {
      withSelection((_, line, _) {
        if (bookId == null) {
          UiSnack.showError(TextBookMessages.directLinkUnavailable);
        } else {
          copyLinkToClipboard(
            buildSectionLink(
              bookId,
              linkIndex(line),
              source: state.book.source,
            ),
          );
        }
      });
      return true;
    }
    if (ShortcutHelper.matchesShortcut(event, copySectionMarkLinkShortcut)) {
      withSelection((_, line, _) {
        if (bookId == null) {
          UiSnack.showError(TextBookMessages.directLinkUnavailable);
        } else {
          copyLinkToClipboard(
            buildSectionMarkLink(
              bookId,
              linkIndex(line),
              source: state.book.source,
            ),
          );
        }
      });
      return true;
    }
    if (ShortcutHelper.matchesShortcut(event, copyTextMarkLinkShortcut)) {
      withSelection((text, line, column) {
        if (bookId == null) {
          UiSnack.showError(TextBookMessages.directLinkUnavailable);
          return;
        }
        final index = linkIndex(line);
        final link = buildTextMarkLink(
          bookId,
          index,
          limitTextToCopySegments(
            state.protection,
            state.showFixedPageView && column == null ? '' : text ?? '',
          ),
          source: state.book.source,
        );
        if (link == null) {
          UiSnack.showError(TextBookMessages.selectTextForMarkLink);
        } else {
          copyLinkToClipboard(
            link,
            sectionMarkAlternative: buildSectionMarkLink(
              bookId,
              index,
              source: state.book.source,
            ),
          );
        }
      });
      return true;
    }
  }

  // קיצורי מקלדת שתוספים הצהירו עליהם (מניפסט / app.registerShortcut) —
  // פקודות שלהם או פעולות תפריט הלחיצה הימנית על טקסט.
  if (ShortcutValidator.declaredPluginShortcutKeys.isNotEmpty) {
    for (final entry in ShortcutValidator.pluginShortcuts.entries) {
      final shortcut = ShortcutValidator.getShortcutValue(entry.key) ?? '';
      if (shortcut.isNotEmpty &&
          ShortcutHelper.matchesShortcut(event, shortcut)) {
        void dispatch(String? text, int? line, int? column) => unawaited(
          _dispatchPluginShortcut(
            context: context,
            state: state,
            target: entry.value,
            selectedText: text,
            selectedLineIndex: line,
            selectedColumn: column,
          ),
        );
        if (entry.value.contextMenuItemId == null) {
          dispatch(null, null, null);
        } else {
          withSelection(dispatch);
        }
        return true;
      }
    }
  }

  // גודל הגופן — קיצורים הניתנים להתאמה אישית (ברירת מחדל Ctrl+= / Ctrl+- / Ctrl+0).
  final zoomInShortcut = ShortcutValidator.getShortcutValue(
    ShortcutValidator.zoomInKey,
  );
  if (zoomInShortcut != null &&
      ShortcutHelper.matchesShortcut(event, zoomInShortcut)) {
    _stepFontSize(context, state, readerTab: tab, larger: true);
    return true;
  }

  final zoomOutShortcut = ShortcutValidator.getShortcutValue(
    ShortcutValidator.zoomOutKey,
  );
  if (zoomOutShortcut != null &&
      ShortcutHelper.matchesShortcut(event, zoomOutShortcut)) {
    _stepFontSize(context, state, readerTab: tab, larger: false);
    return true;
  }

  final zoomResetShortcut = ShortcutValidator.getShortcutValue(
    ShortcutValidator.zoomResetKey,
  );
  if (zoomResetShortcut != null &&
      ShortcutHelper.matchesShortcut(event, zoomResetShortcut)) {
    if (state.showFixedPageView) {
      DafReaderCommands.forTab(tab)?.fitWidth();
    } else {
      _setFontSize(context, state, AppFonts.defaultReadingSize);
    }
    return true;
  }

  if (state.showFixedPageView &&
      !isTextInputFocusNode(FocusManager.instance.primaryFocus) &&
      bookViewMatchesFitShortcut(event)) {
    DafReaderCommands.forTab(tab)?.toggleFit();
    return true;
  }

  // קיצורים קבועים (לא ניתנים להתאמה אישית).
  // ב-Mac מקבלים גם את Cmd (Meta) כי זו המוסכמה בפלטפורמה.
  final isCtrlOrCmd = ShortcutHelper.isPlainCtrlOrCmdPressed;

  // Home/End, לבד או עם Ctrl - קצות הספר. ה-listener עוטף גם את שדות הקלט
  // של החלונית, ושם המקשים מזיזים את הסמן בלבד.
  final isBareKey =
      !keyboard.isShiftPressed &&
      !keyboard.isControlPressed &&
      !keyboard.isMetaPressed &&
      !ShortcutHelper.isAltModifierPressed;
  if ((isCtrlOrCmd || isBareKey) &&
      !isTextInputFocusNode(FocusManager.instance.primaryFocus)) {
    switch (event.logicalKey) {
      // Home - תחילת הספר
      case LogicalKeyboardKey.home:
        unawaited(
          tab.lines.scrollToLine(
            0,
            alignment: 0,
            duration: const Duration(milliseconds: 300),
          ),
        );
        return true;

      // End - סוף הספר
      case LogicalKeyboardKey.end:
        if (state.content.isNotEmpty) {
          unawaited(
            tab.lines.scrollToLine(
              state.content.length - 1,
              alignment: 0,
              duration: const Duration(milliseconds: 300),
            ),
          );
        }
        return true;
    }
  }

  // קיצור מוגדר קודם לניקוי ההדגשה, שקודם ליציאה ממסך מלא.
  if (!isCtrlOrCmd && event.logicalKey == LogicalKeyboardKey.escape) {
    final bookBloc = context.read<TextBookBloc>();
    // לחיצה נוספת יכולה להגיע אחרי עדכון הבלוק ולפני הבנייה מחדש.
    final current = bookBloc.state;
    if (current is! TextBookLoaded ||
        (current.searchText.isEmpty &&
            current.permanentHighlightLine == null)) {
      return false;
    }
    if (KeyboardShortcuts.handleConfiguredShortcut(context, event)) {
      return true;
    }
    if (current.searchText.isNotEmpty) {
      bookBloc.add(
        const UpdateSearchText('', searchOrigin: InBookSearchOrigin.inBook),
      );
    } else {
      bookBloc.add(const ApplyMarkHighlight());
      context.read<TourCubit>().recordInteraction(
        TourInteraction(type: TourInteractionType.linkHighlightCleared),
      );
    }
    return true;
  }

  return false;
}

/// מפעיל קיצור מקלדת שתוסף הצהיר עליו. קיצור שקשור לפעולת תפריט ההקשר
/// (contextMenuItemId) מפעיל אותה בדיוק כמו לחיצה ימנית על הפריט; קיצור
/// עם פקודה חופשית (command) שולח לתוסף אירוע `app.command`.
Future<void> _dispatchPluginShortcut({
  required BuildContext context,
  required TextBookLoaded state,
  required PluginShortcutTarget target,
  required String? selectedText,
  required int? selectedLineIndex,
  required int? selectedColumn,
}) async {
  if (target.contextMenuItemId != null) {
    await _dispatchContextMenuShortcut(
      context: context,
      state: state,
      target: target,
      selectedText: selectedText,
      selectedLineIndex: selectedLineIndex,
      selectedColumn: selectedColumn,
    );
    return;
  }
  if (target.command == null) return;
  await PluginRuntimeDispatcher.instance.dispatchEventToPlugin(
    target.pluginId,
    'app.command',
    {'command': target.command, 'shortcutId': target.shortcutId},
    preferBackground: true,
    viewId: View.of(context).viewId,
    windowKeys: AppWindowKeys.of(context),
  );
}

/// מפעיל פעולת תפריט הקשר של תוסף דרך קיצור מקלדת, בדיוק כמו לחיצה ימנית
/// על הפריט. הפעולה דורשת טקסט מסומן בספר הפתוח.
Future<void> _dispatchContextMenuShortcut({
  required BuildContext context,
  required TextBookLoaded state,
  required PluginShortcutTarget target,
  required String? selectedText,
  required int? selectedLineIndex,
  required int? selectedColumn,
}) async {
  final window = AppWindowKeys.of(context);
  final viewId = View.of(context).viewId;
  final registry = ContextMenuRegistry.instance;
  final itemId = target.contextMenuItemId ?? '';
  final resolved = registry.findVisibleItem(target.pluginId, itemId);
  if (resolved == null && registry.findItem(target.pluginId, itemId) == null) {
    return;
  }

  // נקרא לפני ה-await כדי לא להחזיק BuildContext מעבר לגבול אסינכרוני.
  final textBookBloc = context.read<TextBookBloc>();
  final settingsState = context.read<SettingsBloc>().state;
  final selectionActionDispatcher = pluginSelectionActionDispatcherOf(context);

  // כמו בתפריט: תוסף מקבל מספר מוגן רק את מה שמותר להעתיק.
  final text = limitTextToCopySegments(state.protection, selectedText ?? '');
  final sectionIndex =
      selectedLineIndex ??
      (state.showFixedPageView ? state.visibleIndices.firstOrNull : null);
  if (text.trim().isEmpty || sectionIndex == null || sectionIndex < 0) {
    UiSnack.showError(PluginMessages.selectTextForContextMenuAction);
    return;
  }

  final contextName = state.showPageShapeView
      ? 'reader-page-shape-selection'
      : 'reader-selection';
  if (resolved == null ||
      !resolved.item.contexts.contains(contextName) ||
      !resolved.root.bookFilter.allows(pluginFilterBookOf(state.book))) {
    UiSnack.showError(PluginMessages.contextMenuActionUnavailableHere);
    return;
  }
  final item = resolved.item;

  Future<void> dispatch(Map<String, dynamic> selection) async {
    final renderedSelectedText =
        (selection['renderedSelectedText'] ?? selection['text'] ?? '')
            .toString();
    if (!item.isVisibleForSelection(renderedSelectedText)) {
      UiSnack.showError(
        PluginMessages.contextMenuActionUnavailableForSelection,
      );
      return;
    }

    await dispatchPluginContextMenuItemClick(
      dispatcher: PluginRuntimeDispatcher.instance,
      viewId: viewId,
      windowKeys: window,
      pluginId: target.pluginId,
      item: item,
      selection: selection,
      selectionActionDispatcher: selectionActionDispatcher,
    );
  }

  if (state.showFixedPageView && selectedColumn == null) {
    await dispatch(
      withSelectionEventDivineNames(
        buildPageShapePluginSelectionPayload(
          selectedText: text,
          bookTitle: state.book.title,
          sectionIndex: sectionIndex,
          currentRef: state.currentTitle,
          bookDbId: state.book.id,
          bookType: PluginBookIdentity.typeOf(state.book),
          bookSource: PluginBookIdentity.sourceOf(state.book),
        ),
        state: state,
        lines: state.content,
        paragraphIndex: sectionIndex,
        anchor: null,
        settings: RenderSettings.fromProfile(state.bodyDisplayProfile),
      ),
    );
    return;
  }

  final selectedLineCount = text.split('\n').length;
  List<String>? fullContentLines;
  if (selectedLineCount > 1) {
    final fullContent = await textBookBloc.repository.getBookContent(
      state.book,
    );
    fullContentLines = await splitContentLines(fullContent);
  }

  // השורה המסומנת נטענה בהכרח, אבל ברשימה חלקית (חימום/שחרור) עשויים
  // להיות placeholders ריקים — נופלים אז לקריאת התוכן המלא מה-repository.
  var rawText = sectionIndex < state.content.length
      ? state.content[sectionIndex]
      : '';
  if (rawText.isEmpty) {
    fullContentLines ??= await splitContentLines(
      await textBookBloc.repository.getBookContent(state.book),
    );
    if (sectionIndex < fullContentLines.length) {
      rawText = fullContentLines[sectionIndex];
    }
  }
  if (rawText.isEmpty) {
    UiSnack.showError(PluginMessages.contextMenuActionUnavailableHere);
    return;
  }

  final renderSettings = keyboardSelectionRenderSettings(state, settingsState);

  final Map<String, dynamic> selection;
  if (selectedLineCount > 1 && fullContentLines != null) {
    final endIndex = min(
      sectionIndex + selectedLineCount,
      fullContentLines.length,
    );
    selection = buildPluginMultiSectionSelectionPayload(
      state: state,
      rawTexts: fullContentLines.sublist(sectionIndex, endIndex),
      selectedText: text,
      firstSectionIndex: sectionIndex,
      startHint: selectedColumn,
      settings: renderSettings,
    );
  } else {
    selection = buildPluginSelectionPayload(
      state: state,
      rawText: rawText,
      selectedText: text,
      sectionIndex: sectionIndex,
      startHint: selectedColumn,
      settings: renderSettings,
    );
  }

  await dispatch(selection);
}

/// Helper function to add bookmark from keyboard shortcut
void _addBookmarkFromKeyboard(
  BuildContext context,
  TextBookLoaded state,
  TextBookTab tab,
) async {
  final anchor = tab.lines.captureAnchor();
  await addTextSectionBookmark(
    context,
    state,
    anchor?.line ?? tab.index,
    readingAnchor: anchor,
  );
}

/// Helper function to add note from keyboard shortcut
Future<void> _addNoteFromKeyboard(
  BuildContext context,
  TextBookLoaded state, {
  required int currentLine,
  required VoidCallback openNotesForCurrentView,
  required bool isNotesPanelOpen,
  String? selectedText,
  int? selectedLineIndex,
  int? selectionColumn,
}) async {
  // אם יש טקסט מסומן — מתנהגים בדיוק כמו תפריט הקליק-ימני: ההערה חלה על
  // השורה שממנה הודגש הטקסט, והטקסט המסומן עצמו משמש ככותרת ההערה.
  // אחרת — ההערה חלה על השורה הנבחרת/הראשונה הנראית, וכותרתה היא טקסט הזיהוי.
  final trimmedSelection = selectedText?.trim();
  final hasSelection = trimmedSelection != null && trimmedSelection.isNotEmpty;

  final currentIndex =
      (hasSelection ? selectedLineIndex : null) ??
      state.selectedIndex ??
      currentLine;

  // קבלת הטקסט המזהה של השורה (כמו שיוצג ככותרת ההערה), או הטקסט המסומן
  final referenceText = hasSelection
      ? removeHebrewDiacritics(trimmedSelection)
      : extractDisplayTextFromLines(
          state.content,
          currentIndex + 1,
          excludeBookTitle: state.book.title,
        );
  final sourceSelection = hasSelection
      ? mapPersonalNoteSourceSelection(
          bookId: personalNotesBookKey(state.book),
          lineIndex: currentIndex,
          rawLine: state.content[currentIndex],
          settings: RenderSettings.fromProfile(state.bodyDisplayProfile),
          selectedText: trimmedSelection,
          startHint: selectionColumn,
        )
      : null;

  await createPersonalNote(
    context,
    isNotesPanelOpen: isNotesPanelOpen,
    bookId: personalNotesBookKey(state.book),
    categoryId: state.book.categoryId,
    lineNumber: currentIndex + 1,
    referenceText: referenceText,
    selectedText: hasSelection ? trimmedSelection : null,
    selectionColumn: hasSelection ? selectionColumn : null,
    sourceSelectedText: sourceSelection?.text,
    sourceSelectionOffset: sourceSelection?.offset,
    punctuationHidden: state.removePunctuation,
    openNotesPanel: openNotesForCurrentView,
  );
}

void _togglePdfView(
  BuildContext context,
  TextBookLoaded state,
  TextBookTab tab,
) async {
  final currentIndex = tab.index;

  final library = await DataRepository.instance.library;
  if (!context.mounted) return;

  final book = library.getCompanionBook(state.book, PdfBook);
  if (book == null) {
    UiSnack.showError(TextBookMessages.pdfNotFoundForBook(state.book.title));
    return;
  }

  // אותו מופע שנפתח הוא זה שלפיו מחושב המיפוי — אחרת שני PDF באותה כותרת
  // היו נותנים מיפוי של האחד ופתיחה של האחר.
  final index = await textToPdfPage(
    state.book,
    currentIndex,
    pdfBook: book is PdfBook ? book : null,
  );

  if (!context.mounted) return;

  if (index == null) {
    UiSnack.show(TextBookMessages.pdfLocationNotFound);
  }
  openBook(
    context,
    book,
    index,
    '',
    ignoreHistory: true,
    requiresStableLayout: true,
    insertAdjacent: true,
    navigateToPositionIfReused: true,
  );
}

/// קורא את [TourTargetsScope] בהקשר משלו, כדי שמעבר טאב יבנה רק את העטיפה.
class _NavPanelTourTargetBuilder extends StatelessWidget {
  final Widget child;

  const _NavPanelTourTargetBuilder({required this.child});

  @override
  Widget build(BuildContext context) => TextBookNavPanelTourTarget(
    isActiveTab: TourTargetsScope.enabledOf(context),
    child: child,
  );
}

/// מקצרת כותרת לפי [headings] (שם הספר והכותרות, מהעליונה לעמוקה) מתחילתה:
/// "…, " ואחריו הסיפא הארוכה ביותר של כותרות שלמות שנכנסת לפי [fits]. כשאין
/// מקום אף ל"…, " ולכותרת העמוקה מוצגת הכותרת העמוקה לבדה (ותיחתך מסופה אם
/// צריך). פחות משתי כותרות — null.
@visibleForTesting
String? startTruncatedTitle(
  List<String> headings,
  bool Function(String text) fits,
) {
  if (headings.length < 2) return null;
  final last = headings.length - 1;
  if (!fits('…, ${headings[last]}')) return headings[last];
  var first = last;
  while (first > 1 && fits('…, ${headings.sublist(first - 1).join(', ')}')) {
    first--;
  }
  return '…, ${headings.sublist(first).join(', ')}';
}
