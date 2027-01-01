import 'dart:async';
import 'dart:io';
import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:collection/collection.dart' show ListExtensions;
import 'package:flutter/foundation.dart'
    show ValueListenable, visibleForTesting;
import 'package:flutter/cupertino.dart' show InheritedCupertinoTheme;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderIgnorePointer;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/navigation/side_panels/content_covered.dart';
import 'package:otzaria/utils/navigation/book_opening_policy.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/core/windowing/tab_drag_preview.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart' show Screen;
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/services/plugin_text_reader_registry.dart';
import 'package:otzaria/plugins/services/plugin_webview_focus.dart'
    show returnKeyboardFromHiddenPluginWebView;
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/semantic_search/view/semantic_search_results_screen.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/tabs/models/resolving_tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/resolving_tab_screen.dart';
import 'package:otzaria/tools/view/tool_tab_screen.dart';
import 'package:otzaria/tabs/view/active_pane_marker.dart';
import 'package:otzaria/tabs/view/pane_drag_handle.dart';
import 'package:otzaria/tabs/view/pane_drop_geometry.dart';
import 'package:otzaria/navigation/view/tab_context_menu.dart';
import 'package:otzaria/tabs/view/pane_drop_target.dart';
import 'package:otzaria/tabs/view/split_pane_view.dart';
import 'package:otzaria/tabs/view/tab_swipe_detector.dart';
import 'package:otzaria/search/view/tantivy_full_text_search.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/companion/companion_book_sync.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/text_book/view/commentators_tab_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart'
    show isTextInputFocusNode;
import 'package:otzaria/pdf_book/view/pdf_commentators_tab_screen.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tour/tour_target_keys.dart';
import 'package:otzaria/tabs/view/recent_books_empty_state.dart';
import 'package:otzaria/widgets/misc/keep_selection_focus_node.dart';
import 'package:otzaria/widgets/selection/offscreen_selection_toolbar.dart';

typedef _ContentFocus = ({
  WeakReference<FocusNode> target,
  WeakReference<KeepSelectionOnWindowBlurFocusNode>? selectionOwner,
});
typedef _PaneFocus = (WeakReference<OpenedTab>, _ContentFocus);

/// האם [pane] מציג WebView של תוסף: טאב תוסף או ספר בקורא של תוסף.
@visibleForTesting
bool paneShowsPlugin(
  OpenedTab? pane, [
  PluginTextReaderRegistry? textReaders,
]) {
  if (pane is ToolTab) return pane.isPlugin;
  if (pane is! TextBookTab) return false;
  final registry = textReaders ?? PluginTextReaderRegistry.instance;
  return registry.activePlugin != null && registry.usesPlugin(pane);
}

class ReadingScreen extends StatefulWidget {
  const ReadingScreen({super.key});

  /// עקיפה לבדיקות של זיהוי פלטפורמת מגע (physics ו-onPageChanged של מובייל).
  @visibleForTesting
  static bool? debugForceTouchTabs;

  @override
  ReadingScreenState createState() => ReadingScreenState();
}

class ReadingScreenState extends State<ReadingScreen>
    with WidgetsBindingObserver {
  // PageView ולא TabBarView: TabBarView מקבע לילדים מפתח לפי אינדקס, והזזת או
  // סגירת טאב סמוך הורסת את ה-State של ה-PDF (המסמך נטען מחדש).
  PageController? _pageController;
  final _visiblePanes = ValueNotifier<Set<OpenedTab>>(const {});
  OpenedTab? _firstVisibleTab;
  OpenedTab? _lastVisibleTab;
  bool _routeWasCurrent = true;
  OpenedTab? _paneBeforeModal;

  /// לחיצה על לשונית עשויה להסיר פוקוס לפני המעבר; היעד נזכר עד לבחירה אחרת.
  _PaneFocus? _lastContentFocus;
  _PaneFocus? _selectionFocusBeforePageHide;
  bool get hasSelectionBeforePageHide => _selectionFocusBeforePageHide != null;

  /// הפניה חלשה כדי לא להחזיק בעץ של חלונית שנסגרה.
  final _contentFocusOnLeave = Expando<_ContentFocus>();
  ({OpenedTab tab, OpenedTab? pane})? _pendingTabFocus;
  bool _tabFocusScheduled = false;
  bool _viewBlurred = false;

  /// מדכא את [_syncPageController] בזמן החלקה והתיישבות, כדי
  /// ש-jumpToPage של הסנכרון לא יקפיץ את התצוגה באמצע.
  bool _suppressPageSync = false;

  bool get _isTouchPlatform =>
      ReadingScreen.debugForceTouchTabs ??
      (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PluginTextReaderRegistry.instance.addListener(_onTextReaderChanged);
    FocusManager.instance.addListener(_onPrimaryFocusChanged);
  }

  void _onPrimaryFocusChanged() {
    final node = FocusManager.instance.primaryFocus;
    // הסרת הפוקוס משדה מעבירה אותו ל-scope, ואין בה בחירה ברכיב אחר.
    if (node == null || node is FocusScopeNode) return;
    final inputContext = node.context;
    if (inputContext == null ||
        !inputContext.mounted ||
        !identical(AppWindowKeys.of(inputContext), AppWindowKeys.of(context))) {
      return;
    }

    final pane = inputContext.findAncestorWidgetOfExactType<ActivePaneMarker>();
    final selectionOwner = node is KeepSelectionOnWindowBlurFocusNode
        ? node
        : node.ancestors
              .whereType<KeepSelectionOnWindowBlurFocusNode>()
              .firstOrNull;
    _lastContentFocus =
        pane != null && (isTextInputFocusNode(node) || selectionOwner != null)
        ? (
            WeakReference(pane.pane),
            (
              target: WeakReference(node),
              selectionOwner: selectionOwner == null
                  ? null
                  : WeakReference(selectionOwner),
            ),
          )
        : null;
  }

  /// שומר את אזור הבחירה הממוקד לפני שהעמוד מוחרג מעץ הפוקוס; מחזיר אם נשמר.
  bool rememberSelectionBeforePageHide() {
    final focus = _lastContentFocus;
    final owner = focus?.$2.selectionOwner?.target;
    if (owner == null || !owner.hasFocus) return false;
    final previousOwner =
        _selectionFocusBeforePageHide?.$2.selectionOwner?.target;
    if (!identical(previousOwner, owner)) {
      previousOwner?.preserveSelectionWhilePageHidden = false;
    }
    _selectionFocusBeforePageHide = focus;
    owner.preserveSelectionWhilePageHidden = true;
    return true;
  }

  /// מחזיר פוקוס לבחירה כשהעמוד שוב מוצג ומכבד פוקוס שניתן בינתיים.
  bool restoreSelectionAfterPageShow(OpenedTab? pane) {
    final saved = _selectionFocusBeforePageHide;
    if (saved == null) return false;
    if (isRouteCurrent(_routeContext) == false) return true;
    _selectionFocusBeforePageHide = null;
    final (savedPane, focus) = saved;
    final owner = focus.selectionOwner?.target;
    if (owner == null) return false;

    final manager = FocusManager.instance;
    manager.applyFocusChangesIfNeeded();
    final primary = manager.primaryFocus;
    final focusedPane = _paneForFocus(primary);
    final keepCurrentFocus =
        _viewBlurred ||
        !AppWindowKeys.isActiveWindow(context) ||
        isTextInputFocusNode(primary) ||
        (focusedPane != null && !identical(focusedPane, pane));
    final target = focus.target.target;
    if (!keepCurrentFocus &&
        pane != null &&
        identical(savedPane.target, pane) &&
        target != null &&
        target.canRequestFocus &&
        _isShowing(target) &&
        identical(_paneForFocus(target), pane)) {
      target.requestFocus();
      manager.applyFocusChangesIfNeeded();
    }
    owner.preserveSelectionWhilePageHidden = false;
    return keepCurrentFocus || owner.hasFocus;
  }

  OpenedTab? _paneForFocus(FocusNode? node) {
    final focusContext = node?.context;
    return focusContext != null && focusContext.mounted
        ? focusContext.findAncestorWidgetOfExactType<ActivePaneMarker>()?.pane
        : null;
  }

  void _rememberContentFocusOnTabChange(TabsState state) {
    final last = _lastContentFocus ?? _selectionFocusBeforePageHide;
    _lastContentFocus = null;
    if (last == null) return;
    final left = last.$1.target;
    if (left != null &&
        !identical(left, state.activePane) &&
        identical(_paneForFocus(last.$2.target.target), left)) {
      _contentFocusOnLeave[left] = last.$2;
      final current = state.currentTab;
      if (current == null ||
          !leafPanes(current).any((pane) => identical(pane, left))) {
        last.$2.selectionOwner?.target?.preserveSelectionWhileInactive = true;
      }
    }
  }

  void _releaseVisibleSelectionHolds() {
    final current = context.read<TabsBloc>().state.currentTab;
    if (current == null) return;
    for (final pane in leafPanes(current)) {
      final owner = _contentFocusOnLeave[pane]?.selectionOwner?.target;
      owner?.preserveSelectionWhileInactive = false;
    }
  }

  /// חלונית שנסגרה נשארת בעץ, ושדה בתוכה עדיין יכול לקבל פוקוס — אבל היא
  /// מוזזת מחוץ לתצוגה מאחורי IgnorePointer, או מכווצת לרוחב 0.
  static bool _isShowing(FocusNode node) {
    final context = node.context;
    if (node.parent == null || context == null || !context.mounted) {
      return false;
    }
    for (
      RenderObject? o = context.findRenderObject();
      o != null;
      o = o.parent
    ) {
      if (o is RenderIgnorePointer && o.ignoring) return false;
      if (o is RenderBox && o.hasSize && o.size.isEmpty) return false;
    }
    return true;
  }

  /// התצוגה (החלון) שהמסך יושב בה; הנראות של התוספים נשמרת לפיה.
  int? _viewId;
  bool _viewResolved = false;

  /// ההצצה מהחלונית הממוזערת של כרטיסייה ([AppWindowKeys.tabPeek]).
  ValueNotifier<Object?>? _tabPeek;

  /// ה-context שתלוי במצב ה-Route במקום המסך כולו (ראו [RouteStatusScope]).
  final _routeStatusKey = GlobalKey();
  BuildContext get _routeContext => _routeStatusKey.currentContext ?? context;

  void _onRouteStatusChanged(bool routeIsCurrent) {
    final state = context.read<TabsBloc>().state;
    final activePane = state.activePane;
    if (_routeWasCurrent && !routeIsCurrent) {
      _paneBeforeModal = activePane;
    } else if (!_routeWasCurrent && routeIsCurrent) {
      // היעד שהיה ממוקד לפני החלונית עשוי להיסגר או להפוך לטאב רקע.
      _requestTabContentFocus(
        state,
        restore:
            activePane != null &&
            (hasSelectionBeforePageHide ||
                !identical(activePane, _paneBeforeModal) ||
                _contentFocusOnLeave[activePane] != null),
      );
      _paneBeforeModal = null;
    }
    _routeWasCurrent = routeIsCurrent;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabPeek = AppWindowKeys.of(context).tabPeek;
    if (!identical(tabPeek, _tabPeek)) {
      _tabPeek?.removeListener(_syncPageController);
      _tabPeek = tabPeek..addListener(_syncPageController);
    }
    final viewId = View.maybeOf(context)?.viewId;
    if (_viewResolved && viewId == _viewId) return;
    _viewResolved = true;
    _viewId = viewId;
    _viewBlurred = false;
    // זריעה מיידית ולא רק מה-listener: בעלייה עם טאב תוסף משוחזר, קבוצה ריקה
    // הייתה גורמת ל-onForegroundInstanceReady להשהות מיד את התוסף שעל המסך.
    _syncVisiblePluginTabs(context.read<TabsBloc>().state);
  }

  void _requestTabContentFocus(TabsState state, {bool restore = true}) {
    final tab = state.currentTab;
    _pendingTabFocus = tab == null
        ? null
        : (tab: tab, pane: restore ? state.activePane : null);
    _scheduleTabContentFocus();
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (event.viewId != _viewId) return;
    _viewBlurred = event.state == ViewFocusState.unfocused;
    if (!_viewBlurred) _scheduleTabContentFocus();
  }

  void _scheduleTabContentFocus() {
    if (_pendingTabFocus == null || _tabFocusScheduled) return;
    _tabFocusScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tabFocusScheduled = false;
      if (!mounted ||
          isContentCovered(_routeContext) ||
          _viewBlurred ||
          !AppWindowKeys.isActiveWindow(context)) {
        return;
      }
      final request = _pendingTabFocus;
      _pendingTabFocus = null;
      final state = context.read<TabsBloc>().state;
      if (request == null || !identical(state.currentTab, request.tab)) return;

      final manager = FocusManager.instance;
      manager.applyFocusChangesIfNeeded();
      final primary = manager.primaryFocus;
      final pane = identical(state.activePane, request.pane)
          ? request.pane
          // ספר שנטען מתחת לדיאלוג לא מוקד, ואחרי הסגירה הפוקוס אינו בשום
          // מקום: ממקדים אותו כמו בסוף טעינה (#8418).
          : request.pane == null &&
                state.activePane is TextBookTab &&
                (primary == null ||
                    primary is FocusScopeNode && _paneForFocus(primary) == null)
          ? state.activePane
          : null;
      if (pane != null) {
        final screen = context.read<NavigationBloc?>()?.state.currentScreen;
        if (screen == Screen.search) {
          restoreSelectionAfterPageShow(pane);
        } else if ((screen == null || screen == Screen.reading) &&
            !restoreSelectionAfterPageShow(pane)) {
          _restoreTabContentFocus(pane, manager);
        }
      }
      _releaseVisibleSelectionHolds();
      if (pane != null) _contentFocusOnLeave[pane] = null;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _restoreTabContentFocus(OpenedTab pane, FocusManager manager) {
    final remembered = _contentFocusOnLeave[pane];
    final primary = manager.primaryFocus;
    if (remembered?.selectionOwner != null && primary != null) {
      final focusedPane = _paneForFocus(primary);
      if (isTextInputFocusNode(primary) ||
          (focusedPane != null && !identical(focusedPane, pane))) {
        return;
      }
    }
    final target = remembered?.target.target;
    final repository = context.read<FocusRepository>();
    if (target == null || !target.canRequestFocus || !_isShowing(target)) {
      repository.requestTabContentFocus(pane);
      manager.applyFocusChangesIfNeeded();
      return;
    }

    // שדה בדסקטופ בוחר את כל הטקסט עם המיקוד; מחזירים את הסמן בפריים הבא.
    final controller = target.context!
        .findAncestorWidgetOfExactType<EditableText>()
        ?.controller;
    final value = controller?.value;
    repository.cancelPendingTabContentFocus();
    target.requestFocus();
    manager.applyFocusChangesIfNeeded();
    if (controller != null && value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (target.hasPrimaryFocus && controller.text == value.text) {
          controller.selection = value.selection;
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  void _onTextReaderChanged() {
    if (mounted) _syncVisiblePluginTabs(context.read<TabsBloc>().state);
  }

  void _syncVisiblePluginTabs(TabsState state) {
    final registry = PluginTextReaderRegistry.instance;
    PluginRuntimeDispatcher.instance.setVisiblePluginInstances({
      ...ToolTab.visiblePluginInstancesOf(state.currentTab),
      if (registry.activePlugin case final plugin?)
        if (state.currentTab case final currentTab?)
          for (final tab in leafPanes(currentTab).whereType<TextBookTab>())
            if (registry.usesPlugin(tab))
              (
                pluginId: plugin.pluginId,
                instanceId: registry.instanceIdFor(tab),
              ),
    }, viewId: _viewId);
  }

  @override
  void dispose() {
    PluginTextReaderRegistry.instance.removeListener(_onTextReaderChanged);
    FocusManager.instance.removeListener(_onPrimaryFocusChanged);
    _tabPeek?.removeListener(_syncPageController);
    // Check if widget is still mounted before accessing context
    if (mounted) {
      try {
        context.read<TabsBloc>().add(const SaveTabs());
      } catch (e) {
        // Ignore errors during disposal
      }
      try {
        context.read<HistoryBloc>().add(FlushHistory());
      } catch (e) {
        // Ignore errors during disposal
      }
    }
    _pageController?.dispose();
    _visiblePanes.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Handing Flutter the same widget instance skips rebuilding that subtree, so
  /// a tab switch only rebuilds the tabs whose content actually changed.
  final Map<OpenedTab, ({Widget view, String titles})> _tabViewCache =
      Map.identity();
  int? _tabViewCacheCounter;

  static String _paneTitles(OpenedTab tab) =>
      leafPanes(tab).map((pane) => pane.title).join('\n');

  Widget _cachedTabView(OpenedTab tab) => (_tabViewCache[tab] ??= (
    view: _buildTabView(tab),
    titles: _paneTitles(tab),
  )).view;

  void _pruneTabViewCache(TabsState state) {
    // updateCounter marks tabs mutated in place; of those mutations only a
    // rename reaches tab content, so a pin keeps every cached view.
    final mutated = _tabViewCacheCounter != state.updateCounter;
    _tabViewCacheCounter = state.updateCounter;
    final open = Set<OpenedTab>.identity()..addAll(state.tabs);
    _tabViewCache.removeWhere(
      (tab, entry) =>
          !open.contains(tab) || (mutated && entry.titles != _paneTitles(tab)),
    );
  }

  void _ensurePageController(int initialIndex) {
    _pageController ??= PageController(initialPage: initialIndex)
      ..addListener(_updateVisiblePanes);
  }

  // ה-PageView מצייר גם את העמוד הנכנס, לפני ש-TabsBloc בוחר בו.
  void _updateVisiblePanes() {
    final controller = _pageController;
    final tabs = context.read<TabsBloc>().state.tabs;
    final page =
        controller != null &&
            controller.hasClients &&
            controller.position.hasContentDimensions
        ? controller.page
        : null;
    final first = page == null ? null : tabs.elementAtOrNull(page.floor());
    final last = page == null ? null : tabs.elementAtOrNull(page.ceil());
    if (identical(first, _firstVisibleTab) &&
        identical(last, _lastVisibleTab)) {
      return;
    }
    _firstVisibleTab = first;
    _lastVisibleTab = last;
    _visiblePanes.value = Set<OpenedTab>.identity()
      ..addAll([
        if (first != null) ...leafPanes(first),
        if (last != null && !identical(first, last)) ...leafPanes(last),
      ]);
  }

  /// קפיצת סנכרון תוכנתית מתבצעת כעת — הדיווח שלה ב-onPageChanged אינו
  /// בחירת משתמש ואסור להזין אותו חזרה כ-SetCurrentTab.
  bool _inProgrammaticJump = false;

  void _syncPageController() {
    // בפוסט-פריים: ה-listener רץ לפני שה-PageView נבנה מחדש, ו-jumpToPage לטאב
    // חדש על התצוגה הישנה נצמד לאינדקס הקודם ומקפיץ אליו את ההדגשה.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _suppressPageSync) return;
      final controller = _pageController;
      if (controller == null || !controller.hasClients) return;
      final state = context.read<TabsBloc>().state;
      if (!state.hasOpenTabs) return;
      final targetIndex =
          _peekIndex(state) ??
          state.currentTabIndex.clamp(0, state.tabs.length - 1);
      final currentPage = controller.page?.round();
      if (currentPage != null && currentPage != targetIndex) {
        // במסך מנותק (keepAlive מחוץ למסך) הקפיצה מדווחת ל-onPageChanged ערך
        // clamp שגוי, שבמובייל מהפך את הבחירה לטאב הקודם. הדגל חוסם את המשוב.
        _inProgrammaticJump = true;
        try {
          controller.jumpToPage(targetIndex);
        } finally {
          _inProgrammaticJump = false;
        }
      }
    });
  }

  /// הכרטיסייה שמציצים בה מוצגת רק בתצוגה: הכרטיסייה הנוכחית, ההיסטוריה
  /// והשמירה לא משתנים, והיא נשארת "ברקע" (TickerMode כבוי). מציצים רק
  /// בתוכן שכבר צויר — הצצה לא בונה כרטיסייה רדומה — ולא בתוסף, שה-WebView
  /// שלו מושהה ברקע (PluginRuntimeDispatcher).
  int? _peekIndex(TabsState state) {
    final tab = _tabPeek?.value;
    if (tab == null ||
        AppWindowKeys.of(
              context,
            ).tabContentBoundaries.maybeKeyFor(tab)?.currentContext ==
            null) {
      return null;
    }
    final index = state.tabs.indexWhere((t) => identical(t, tab));
    if (index < 0 || leafPanes(state.tabs[index]).any(paneShowsPlugin)) {
      return null;
    }
    return index;
  }

  Widget _wrapWithDesktopTabSwipe(Widget child) {
    if (_isTouchPlatform) return child;
    return TabSwipeDetector(
      controller: _pageController,
      tabContentIsWebView: () =>
          mounted && paneShowsPlugin(context.read<TabsBloc>().state.currentTab),
      onActiveChanged: (active) {
        _suppressPageSync = active;
        // משלים שינוי טאב שקרה באמצע ההחלקה ונבלע בדיכוי.
        if (!active && mounted) _syncPageController();
      },
      child: child,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      context.read<HistoryBloc>().add(FlushHistory());
      context.read<TabsBloc>().add(const SaveTabs());
    }
  }

  @override
  Widget build(BuildContext context) {
    return RouteStatusScope(
      key: _routeStatusKey,
      onChanged: _onRouteStatusChanged,
      child: _buildScreen(),
    );
  }

  Widget _buildScreen() {
    return MultiBlocListener(
      listeners: [
        BlocListener<TabsBloc, TabsState>(
          listenWhen: (previous, current) =>
              !identical(previous.tabs, current.tabs),
          listener: (_, _) => _updateVisiblePanes(),
        ),
        // תוספים שמוצגים בטאב הפעיל ממשיכים לרוץ; השאר מושהים. כולל טאב
        // מפוצל, שבו יכולים להיות כמה תוספים בו-זמנית.
        BlocListener<TabsBloc, TabsState>(
          listenWhen: (previous, current) =>
              !identical(previous.currentTab, current.currentTab) ||
              previous.updateCounter != current.updateCounter,
          listener: (context, state) => _syncVisiblePluginTabs(state),
        ),
        // בטאב מפוצל התוסף נשאר מוצג, אבל המקלדת שייכת לחלונית הספר (#2945).
        BlocListener<TabsBloc, TabsState>(
          listenWhen: (previous, current) =>
              current.activePane != null &&
              paneShowsPlugin(previous.activePane) &&
              !paneShowsPlugin(current.activePane),
          listener: (context, state) => returnKeyboardFromHiddenPluginWebView(
            _viewId ?? PluginRuntimeDispatcher.mainViewId,
          ),
        ),
        BlocListener<TabsBloc, TabsState>(
          listener: (context, state) {
            if (state.hasOpenTabs) {
              context.read<HistoryBloc>().add(
                CaptureStateForHistory(state.currentTab!),
              );
              // בלי SaveTabs: כל פעולה שמשנה את הטאבים כבר שומרת ב-TabsBloc,
              // וקריאה נוספת מקודדת שוב את כל הטאבים בכל מעבר טאב.
              _syncPageController();
            }
          },
          listenWhen: (previous, current) =>
              previous.currentTabIndex != current.currentTabIndex ||
              previous.tabs.length != current.tabs.length,
        ),
        BlocListener<TabsBloc, TabsState>(
          // מעבר לטאב אחר או שינוי המבנה שלו דורש מיקוד מחדש. בסידור
          // הטאבים או בסגירת טאב רקע, השדה בטאב הפעיל נשאר ממוקד.
          listenWhen: (previous, current) =>
              !identical(previous.currentTab, current.currentTab),
          listener: (context, state) {
            _rememberContentFocusOnTabChange(state);
            _requestTabContentFocus(state);
          },
        ),
        BlocListener<TabsBloc, TabsState>(
          listener: (context, state) {
            // בסגירת הטאב האחרון — למסך העיון הריק. ה-PageController משוחרר, כי
            // ב-controller הישן _syncPageController נכשל ב-hasClients.
            if (!state.hasOpenTabs) {
              _pageController?.dispose();
              _pageController = null;
              context.read<NavigationBloc>().add(
                const NavigateToScreen(Screen.reading),
              );
            }
          },
          listenWhen: (previous, current) =>
              previous.hasOpenTabs && !current.hasOpenTabs,
        ),
      ],
      child: BlocBuilder<TabsBloc, TabsState>(
        // סימון החלונית הפעילה אינו משנה את מה שמצויר כאן — הוא מכוון פוקוס
        // והקשר. בלי הסינון כל לחיצה בחלונית בנתה מחדש את כל הטאבים הפתוחים
        // (כולם מותקנים בעץ בגלל KeepAlive).
        buildWhen: TabsState.changedBesidesActivePane,
        builder: (context, state) {
          final validIndex = state.hasOpenTabs
              ? state.currentTabIndex.clamp(0, state.tabs.length - 1)
              : 0;
          if (state.hasOpenTabs) {
            _ensurePageController(validIndex);
          }
          // שינוי כרטיסיות באותו אורך אינו מגיע ל-BlocListener.
          final boundaries = AppWindowKeys.of(context).tabContentBoundaries;
          boundaries.retainOnly(state.tabs);
          _pruneTabViewCache(state);
          // Scaffold יחיד לשני המצבים; גם Scaffold-ים פנימיים מקבלים את רקע הקריאה.
          return LayoutBuilder(
            builder: (context, constraints) {
              // שער הפיצול ב-TabsBloc נבחן מול הרוחב שבאמת נשאר לקריאה.
              reportReadingAreaWidth(
                context.read<TabsBloc>(),
                constraints.maxWidth,
              );
              return ReaderSurfaceScope(
                child: Scaffold(
                  body: !state.hasOpenTabs
                      ? const RecentBooksEmptyState()
                      : KeyedSubtree(
                          key: TourTargetKeys.of(context).readingScreen,
                          child: SizedBox.fromSize(
                            size: MediaQuery.of(context).size,
                            child: _wrapWithDesktopTabSwipe(
                              PageView(
                                key: const ValueKey('normal_tab_view'),
                                controller: _pageController,
                                // בדסקטופ הגלילה מתנגשת בסימון טקסט, ב-PDF
                                // ובגלגלת; החלקה שם: TabSwipeDetector.
                                physics: _isTouchPlatform
                                    ? const PageScrollPhysics()
                                    : const NeverScrollableScrollPhysics(),
                                // בדסקטופ הוא היה יורה רק בקפיצות תוכנתיות (גם
                                // clamp שגוי בפתיחת טאב) ודורס את האינדקס הנכון.
                                onPageChanged: _isTouchPlatform
                                    ? (index) {
                                        if (_inProgrammaticJump) return;
                                        if (index < state.tabs.length) {
                                          context.read<TabsBloc>().add(
                                            SetCurrentTab(index),
                                          );
                                        }
                                      }
                                    : null,
                                children: [
                                  for (var i = 0; i < state.tabs.length; i++)
                                    // מפתח על הילד הישיר שומר State כשהטאבים מחליפים מיקום.
                                    // TickerMode מכבה את האנימציות של טאבי רקע.
                                    // ExcludeFocus: מעבר Tab שנחת בטאב רקע גלל אליו.
                                    ExcludeFocus(
                                      key: ObjectKey(state.tabs[i]),
                                      excluding: i != validIndex,
                                      child: TickerMode(
                                        enabled: i == validIndex,
                                        // המפתח מאפשר לצלם את הכרטיסיה הנגררת,
                                        // גם כשהיא אינה הפעילה.
                                        child: TabContentBoundary(
                                          key: boundaries.keyFor(state.tabs[i]),
                                          child: TourTargetsScope(
                                            enabled:
                                                i == validIndex &&
                                                state.tabs[i] is! CombinedTab,
                                            child: _BackgroundTabMediaQuery(
                                              frozen: i != validIndex,
                                              controller: _pageController!,
                                              index: i,
                                              child:
                                                  OffscreenSelectionToolbarGuard(
                                                    offscreen: i != validIndex,
                                                    child: _cachedTabView(
                                                      state.tabs[i],
                                                    ),
                                                  ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  /// בונה את הטאב דרך עץ החלוניות שלו.
  ///
  /// גם טאב שאינו מפוצל עובר דרך [SplitPaneView], כדי שהמפתח היציב של כל
  /// חלונית יהיה זהה בשני המצבים: כך מיזוג טאבים לתצוגה מפוצלת (ופירוקה
  /// בחזרה) מעביר את החלונית הקיימת במקום לבנות אותה מחדש, ואין רגע שבו
  /// שני מסכים מחוברים לאותו `scrollController`.
  Widget _buildTabView(OpenedTab tab) {
    final isSplit = tab is CombinedTab;
    // רק חלוניות PDF מתחלקות בתקציב מטמון התמונות.
    final pdfPanes = leafPanes(tab).whereType<PdfBookTab>().length;
    return CompanionBookSyncScope(
      tab: tab,
      child: _buildPaneTree(tab, isSplit: isSplit, pdfPanes: pdfPanes),
    );
  }

  Widget _buildPaneTree(
    OpenedTab tab, {
    required bool isSplit,
    required int pdfPanes,
  }) {
    return PaneDropTarget(
      tab: tab,
      onDrop: (dragged, side) {
        // הצד שאליו נגררה הכרטיסייה קובע את סדר החלוניות.
        final incomingFirst = side == PaneDropSide.start;
        context.read<TabsBloc>().add(
          CreateCombinedTab(
            rightTab: incomingFirst ? dragged : tab,
            leftTab: incomingFirst ? tab : dragged,
          ),
        );
      },
      // שחרור באמצע אזור הקריאה פותח את הכרטיסייה בחלון חדש, באותו מסלול
      // של "העבר לחלון חדש" שבתפריט (#7119). רק הקצוות מפצלים.
      canDropToNewWindow: (dragged) => tabDropOpensNewWindow(
        context.read<TabsBloc>().state.tabs,
        dragged,
      ),
      onDropToNewWindow: (dragged) =>
          unawaited(_moveDroppedTabToNewWindow(context, dragged)),
      child: SplitPaneView(
        root: tab,
        onRatioChanged: (ratio) {
          context.read<TabsBloc>().add(UpdateSplitRatio(ratio));
        },
        paneBuilder: (pane) {
          // ה-scope קיים תמיד ורק enabled מתחלף — שינוי צורת העץ בפיצול
          // ובפירוק היה בונה מחדש את הספר.
          final content = PaneDragHandleScope(
            pane: pane,
            enabled: isSplit,
            child: ActivePaneMarker(
              pane: pane,
              enabled: isSplit,
              // bloc הערות פר-חלונית: bloc משותף בין טאבים הציג בחלונית ההערות
              // את הערות הספר שנטען אחרון בטאב אחר (issue #870).
              child: BlocProvider<PersonalNotesBloc>(
                create: (_) => PersonalNotesBloc(),
                child: _buildPaneContent(
                  pane,
                  isInCombinedView: isSplit,
                  // החימום טוען את הספר כולו; בטאב מפוצל שתי החלוניות היו
                  // מחממות ספרים גדולים במקביל ומכפילות את צריכת הזיכרון.
                  allowBackgroundWarming: !isSplit,
                  pdfPaneCount: pdfPanes,
                ),
              ),
            ),
          );

          // רק המסגרת מגיבה לשינוי החלונית הפעילה; התוכן נבנה פעם אחת ונלכד
          // ב-closure, אחרת כל לחיצה בחלונית הייתה בונה מחדש את שני הספרים.
          return BlocSelector<TabsBloc, TabsState, bool>(
            selector: (state) => identical(state.activePane, pane),
            builder: (context, isActive) =>
                PaneCard(isActive: isActive, isSplit: isSplit, child: content),
          );
        },
      ),
    );
  }

  Future<void> _moveDroppedTabToNewWindow(
    BuildContext context,
    OpenedTab dragged,
  ) async {
    // נקודת השחרור על המסך, כמו בשחרור מחוץ לחלון; בלעדיה (לינוקס, macOS)
    // החלון נפתח במיקום הרגיל של "העבר לחלון חדש".
    final cursor = await const RunnerWindowChannel().windowAtCursor();
    if (!context.mounted) return;
    await moveTabsToNewWindow(
      context,
      dragged,
      [dragged],
      origin: cursor == null ? null : (x: cursor.x, y: cursor.y),
    );
  }

  Widget _buildPaneContent(
    OpenedTab tab, {
    required bool isInCombinedView,
    bool allowBackgroundWarming = true,
    int pdfPaneCount = 1,
  }) {
    if (tab is PdfBookTab) {
      return PdfBookScreen(
        key: ValueKey(tab),
        tab: tab,
        isInCombinedView: isInCombinedView,
        pdfPaneCount: pdfPaneCount,
      );
    } else if (tab is TextBookTab) {
      return BlocProvider.value(
        key: ValueKey(tab),
        value: tab.bloc,
        child: _TabVisibilityBridge(
          bloc: tab.bloc,
          allowBackgroundWarming: allowBackgroundWarming,
          child: TextBookViewerBloc(
            openBookCallback: (tab, {int index = 1}) {
              context.read<TabsBloc>().add(
                bookOpeningEvent(
                  OpenOrFocusTab(
                    tab,
                    insertAdjacent: true,
                    navigateToPositionIfReused: true,
                  ),
                ),
              );
            },
            tab: tab,
            isInCombinedView: isInCombinedView,
            visiblePanes: _visiblePanes,
          ),
        ),
      );
    } else if (tab is SemanticSearchTab) {
      return SemanticSearchResultsScreen(key: ValueKey(tab), tab: tab);
    } else if (tab is SearchingTab) {
      return BlocProvider.value(
        key: ValueKey(tab),
        value: tab.searchBloc,
        child: TantivyFullTextSearch(tab: tab),
      );
    } else if (tab is CommentatorsTab) {
      return _TabVisibilityBridge(
        key: ValueKey(tab),
        bloc: tab.bloc,
        allowBackgroundWarming: allowBackgroundWarming,
        child: CommentatorsTabScreen(
          tab: tab,
          openBookCallback: (t, {int index = 1}) {
            context.read<TabsBloc>().add(
              bookOpeningEvent(
                OpenOrFocusTab(
                  t,
                  insertAdjacent: true,
                  navigateToPositionIfReused: true,
                ),
              ),
            );
          },
        ),
      );
    } else if (tab is PdfCommentatorsTab) {
      return PdfCommentatorsTabScreen(key: ValueKey(tab), tab: tab);
    } else if (tab is ResolvingTab) {
      return ResolvingTabScreen(key: ValueKey(tab), tab: tab);
    } else if (tab is ToolTab) {
      return ToolTabScreen(key: ValueKey(tab), tab: tab);
    }
    return const SizedBox.shrink();
  }
}

/// מקפיא את מדדי החלון וערכת הצבע רק בטאבים מוסתרים לגמרי; בזמן החלקה שני
/// הטאבים הנראים חייבים לקבל ערכים עדכניים גם לפני שהטאב הנבחר מתחלף.
class _BackgroundTabMediaQuery extends StatefulWidget {
  final bool frozen;
  final PageController controller;
  final int index;
  final Widget child;

  const _BackgroundTabMediaQuery({
    required this.frozen,
    required this.controller,
    required this.index,
    required this.child,
  });

  @override
  State<_BackgroundTabMediaQuery> createState() =>
      _BackgroundTabMediaQueryState();
}

class _BackgroundTabMediaQueryState extends State<_BackgroundTabMediaQuery> {
  MediaQueryData? _data;
  late Widget Function(Widget child) _theme;

  @override
  Widget build(BuildContext context) {
    final live = MediaQuery.of(context);
    // Theme.of תלוי גם ב-CupertinoTheme, ו-MaterialApp מגדיר גם את צבע הבחירה;
    // בלי להקפיא את שלושתם אנימציית ערכת הצבע בונה את טאבי הרקע בכל פריים.
    final theme = Theme.of(context);
    final cupertino = context
        .dependOnInheritedWidgetOfExactType<InheritedCupertinoTheme>()
        ?.theme;
    final selection = DefaultSelectionStyle.of(context);
    Widget liveTheme(Widget child) {
      child = DefaultSelectionStyle(
        selectionColor: selection.selectionColor,
        cursorColor: selection.cursorColor,
        mouseCursor: selection.mouseCursor,
        child: Theme(data: theme, child: child),
      );
      return cupertino == null
          ? child
          : InheritedCupertinoTheme(theme: cupertino, child: child);
    }

    return AnimatedBuilder(
      animation: widget.controller,
      child: widget.child,
      builder: (context, child) {
        final controller = widget.controller;
        final page =
            controller.hasClients && controller.position.hasContentDimensions
            ? controller.page ?? controller.initialPage.toDouble()
            : controller.initialPage.toDouble();
        if (!widget.frozen ||
            (page - widget.index).abs() < 1 ||
            _data == null) {
          _data = live;
          _theme = liveTheme;
        }
        return MediaQuery(data: _data!, child: _theme(child!));
      },
    );
  }
}

/// מדווח ל-bloc של טאב טקסט על שינויי נראות דרך [TickerMode] (שכבר משקף
/// "האם זה הטאב הפעיל") — טאב רקע משחרר תוכן ומשהה חימום.
class _TabVisibilityBridge extends StatefulWidget {
  final TextBookBloc bloc;
  final Widget child;

  /// מועבר ל-[SetTabVisibility]; מכובה כשהחלונית חולקת טאב עם אחרות.
  final bool allowBackgroundWarming;

  const _TabVisibilityBridge({
    super.key,
    required this.bloc,
    required this.child,
    this.allowBackgroundWarming = true,
  });

  @override
  State<_TabVisibilityBridge> createState() => _TabVisibilityBridgeState();
}

class _TabVisibilityBridgeState extends State<_TabVisibilityBridge> {
  ValueListenable<TickerModeData>? _tickerModeNotifier;
  ({bool visible, bool warming})? _lastReported;

  void _report() {
    final visible = _tickerModeNotifier?.value.enabled ?? true;
    final next = (visible: visible, warming: widget.allowBackgroundWarming);
    if (_lastReported == next || widget.bloc.isClosed) {
      return;
    }
    _lastReported = next;
    widget.bloc.add(
      SetTabVisibility(
        visible,
        allowBackgroundWarming: widget.allowBackgroundWarming,
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final notifier = TickerMode.getValuesNotifier(context);
    if (!identical(notifier, _tickerModeNotifier)) {
      _tickerModeNotifier?.removeListener(_report);
      _tickerModeNotifier = notifier;
      notifier.addListener(_report);
    }
    _report();
  }

  @override
  void didUpdateWidget(_TabVisibilityBridge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bloc, widget.bloc)) {
      _lastReported = null;
    }
    // מדווח גם על שינוי בחימום: פיצול הטאב מכבה אותו וסגירת חלונית מחזירה.
    _report();
  }

  @override
  void dispose() {
    _tickerModeNotifier?.removeListener(_report);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
