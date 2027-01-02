import 'package:collection/collection.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/utils/leave_settings.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/settings/panels/tools_management_panel.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/settings/search/settings_search_field.dart';
import 'package:otzaria/settings/search/settings_search_index.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/search/settings_search_registry.dart';
import 'package:otzaria/settings/search/settings_search_results_view.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/tabs/settings_tabs_exports.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:otzaria/settings/shortcuts/shortcut_key_handlers.dart';
import 'package:otzaria/settings/shortcuts/shortcut_search_results.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/navigation/keyboard_navigator.dart';
import 'package:otzaria/settings/widgets/back_to_reading_item.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/tour/tour_target_keys.dart';
import 'package:otzaria/widgets/misc/page_keys.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/widgets/navigation/sidebar_nav_item.dart';
import 'package:otzaria/widgets/feedback/app_scrollbar.dart';
import 'package:otzaria/settings/widgets/settings_scrollbar.dart';

/// מייצג את לשוניות מסך ההגדרות שניתן לנווט אליהן בקוד.
enum SettingsTab { design, text, library, tools, shortcuts, system, about }

/// בקר פשוט לפתיחת לשונית מסוימת במסך ההגדרות.
class SettingsScreenController extends ChangeNotifier {
  ({SettingsTab tab, String? cardId})? _requestedTarget;

  SettingsTab? get requestedTab => _requestedTarget?.tab;

  void openTab(SettingsTab tab, {String? cardId}) {
    _requestedTarget = (tab: tab, cardId: cardId);
    notifyListeners();
  }

  ({SettingsTab tab, String? cardId})? takeRequestedTarget() {
    final target = _requestedTarget;
    _requestedTarget = null;
    return target;
  }

  SettingsTab? takeRequestedTab() => takeRequestedTarget()?.tab;
}

class MySettingsScreen extends StatefulWidget {
  const MySettingsScreen({super.key, this.controller});

  final SettingsScreenController? controller;

  @override
  State<MySettingsScreen> createState() => _MySettingsScreenState();
}

class _MySettingsScreenState extends State<MySettingsScreen> {
  /// מאגר הפוקוס של החלון; נשמר כאן כי ב-dispose אסור לחפש ב-context.
  late final FocusRepository _focus;
  late final _registry = SettingsSearchRegistry.of(context);

  int _selectedIndex = 0;
  bool _showMobileMenu = true;

  // ── ניווט מקלדת + גלילה ───────────────────────────────────────────────────
  final _contentFocusNode = FocusNode();
  final _contentScrollController = ScrollController();

  // ── חיפוש בהגדרות ─────────────────────────────────────────────────────────
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  String _searchQuery = '';
  List<SettingsSearchEntry> _searchResults = const [];
  SettingsSearchNavigationRequest? _activeSearchNavigationRequest;

  @override
  void initState() {
    super.initState();
    _focus = FocusRepository.of(context);
    widget.controller?.addListener(_handleRequestedTab);
    _applyRequestedTarget(widget.controller?.takeRequestedTarget());
    _focus.registerSettingsFocusRequester(_requestSettingsFocus);
    _registry.addListener(_handleSearchNavigation);
    _handleSearchNavigation(); // handle a request set before this screen mounted
  }

  @override
  void dispose() {
    _activeSearchNavigationRequest = null;
    _focus.unregisterSettingsFocusRequester(_requestSettingsFocus);
    _registry.removeListener(_handleSearchNavigation);
    widget.controller?.removeListener(_handleRequestedTab);
    _contentFocusNode.dispose();
    _contentScrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  // ── חיפוש: עדכון השאילתה ─────────────────────────────────────────────────
  void _onSearchChanged(String query) {
    _activeSearchNavigationRequest = null;
    // ה-State יושב מעל ה-SettingsTextScope, ולכן השפה נלקחת מה-bloc.
    final results = SettingsSearchIndex.search(
      query,
      language: resolveSettingsLanguage(
        context.read<SettingsBloc>().state.settingsLanguageCode,
      ),
      extraEntries: _toolSearchEntries(),
    );
    if (query == _searchQuery && listEquals(results, _searchResults)) return;
    setState(() {
      _searchQuery = query;
      _searchResults = results;
    });
  }

  List<SettingsSearchEntry> _toolSearchEntries() {
    // מסך ההגדרות עולה גם בלי מערכת התוספים (למשל בבדיקות).
    final pluginState = context.read<PluginSystemBloc?>()?.state;
    return ToolsManagementPanel.toolSearchEntries(
      pluginState is PluginSystemLoaded ? pluginState.plugins : const [],
    );
  }

  // ── חיפוש: איפוס שדה החיפוש, השאילתה והתוצאות ────────────────────────────
  void _clearSearch() {
    _searchController.clear();
    _searchQuery = '';
    _searchResults = const [];
  }

  // ── מובייל: כפתור "חזור" — סוגר קודם את החיפוש הפעיל, אחרת חוזר לתפריט ────
  void _handleMobileBack() {
    _activeSearchNavigationRequest = null;
    setState(() {
      if (_searchQuery.trim().isNotEmpty) {
        _clearSearch();
      } else {
        _showMobileMenu = true;
      }
    });
  }

  void _handleDesktopEscape() {
    _activeSearchNavigationRequest = null;
    if (_searchQuery.trim().isEmpty) return;
    setState(_clearSearch);
    // התוצאה שהייתה בפוקוס נעלמת; בלי זה הוא חוזר לשדה החיפוש.
    if (!_searchFocusNode.hasFocus &&
        _contentFocusNode.enclosingScope != null) {
      _contentFocusNode.requestFocus();
    }
  }

  // ── חיפוש: לחיצה על תוצאה — נווט לטאב + גלול והבזק ───────────────────────
  void _onSearchResultTap(SettingsSearchEntry entry) {
    _registry.navigateToEntry(entry);
    setState(_clearSearch);
  }

  static bool get _isMobilePlatform =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  bool _isTabAvailable(int index) =>
      !_tabsData[index].desktopOnly || !_isMobilePlatform;

  List<int> get _availableTabIndexes => [
    for (var index = 0; index < _tabsData.length; index++)
      if (_isTabAvailable(index)) index,
  ];

  List<SettingsSearchEntry> get _availableSearchResults => _searchResults
      .where(
        (entry) =>
            _isTabAvailable(_tabToIndex(entry.tab)) &&
            (entry.isShown?.call(context) ?? true),
      )
      .toList();

  static int _tabToIndex(SettingsTab tab) => switch (tab) {
    SettingsTab.design => 0,
    SettingsTab.text => 1,
    SettingsTab.library => 2,
    SettingsTab.tools => 3,
    SettingsTab.shortcuts => 4,
    SettingsTab.system => 5,
    SettingsTab.about => 6,
  };

  /// מדווח ל-TourCubit על כניסה לטאב קיצורים/מערכת — פותר טיפי "הידעת".
  void _recordTabTourInteraction(int index) {
    final type = switch (index) {
      4 => TourInteractionType.shortcutsSettingsOpened,
      5 => TourInteractionType.systemSettingsOpened,
      _ => null,
    };
    if (type == null || !mounted) return;
    context.read<TourCubit>().recordInteraction(TourInteraction(type: type));
  }

  // ── חיפוש: עיבוד בקשת ניווט מה-registry ──────────────────────────────────
  void _handleSearchNavigation() {
    final request = _registry.pendingRequest;
    if (request == null) return;
    _registry.consumePendingRequest();
    _showSearchNavigationRequest(request);
  }

  void _showSearchNavigationRequest(
    SettingsSearchNavigationRequest request, {
    BuildContext? within,
  }) {
    if (!mounted) return;

    final tabIndex = _tabToIndex(request.tab);
    if (!_isTabAvailable(tabIndex)) {
      _activeSearchNavigationRequest = null;
      return;
    }

    setState(() {
      _activeSearchNavigationRequest = request;
      if (within != null) _clearSearch();
      _selectedIndex = tabIndex;
      _showMobileMenu = false;
    });
    _recordTabTourInteraction(tabIndex);

    // לאחר טעינת הטאב — גלילה והבזק על הכרטיס.
    if (request.cardId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await Future.delayed(const Duration(milliseconds: 80));
        if (!_isCurrentSearchNavigationRequest(request)) return;
        if (within != null && !within.mounted) return;
        await _registry.scrollAndHighlight(
          request.cardId!,
          section: request.expandSection,
          within: within,
          isCurrent: () => _isCurrentSearchNavigationRequest(request),
        );
      });
    }
  }

  bool _isCurrentSearchNavigationRequest(
    SettingsSearchNavigationRequest request,
  ) =>
      mounted &&
      identical(_activeSearchNavigationRequest, request) &&
      _selectedIndex == _tabToIndex(request.tab) &&
      !_showMobileMenu &&
      context.read<NavigationBloc>().state.currentScreen == Screen.settings;

  @override
  void didUpdateWidget(covariant MySettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _activeSearchNavigationRequest = null;
      oldWidget.controller?.removeListener(_handleRequestedTab);
      widget.controller?.addListener(_handleRequestedTab);
      _applyRequestedTarget(widget.controller?.takeRequestedTarget());
    }
  }

  void _changeTab(int index) {
    if (!_isTabAvailable(index)) return;
    _activeSearchNavigationRequest = null;
    setState(() {
      _selectedIndex = index;
      _clearSearch();
    });
    _recordTabTourInteraction(index);
    // בטוח רק בdesktop layout — במוד mobile ה-node לא מחובר לעץ הפוקוס
    if (_contentFocusNode.enclosingScope != null) {
      _contentFocusNode.requestFocus();
    }
  }

  void _requestSettingsFocus() {
    if (!mounted) return;
    // מעדכן את ה-screen restorer עם canRestore תלוי-layout —
    // במוד mobile ה-contentFocusNode לא מחובר לעץ הפוקוס ולכן canRestore=false.
    _focus.setScreenRestorer(
      restore: () {
        if (mounted && _contentFocusNode.enclosingScope != null) {
          _contentFocusNode.requestFocus();
        }
      },
      canRestore: () => mounted && _contentFocusNode.enclosingScope != null,
    );
    if (_contentFocusNode.enclosingScope != null) {
      _contentFocusNode.requestFocus();
    }
  }

  void _handleRequestedTab() {
    _applyRequestedTarget(widget.controller?.takeRequestedTarget());
  }

  void _applyRequestedTarget(({SettingsTab tab, String? cardId})? target) {
    if (target == null) return;
    if (target.cardId == null) {
      _applyRequestedTab(target.tab);
      return;
    }
    _showSearchNavigationRequest(
      SettingsSearchNavigationRequest(
        tab: target.tab,
        cardId: target.cardId,
        expandSection: null,
        entryId: target.cardId!,
      ),
      within: context,
    );
  }

  void _applyRequestedTab(SettingsTab? tab) {
    if (tab == null) return;

    final tabIndex = _tabToIndex(tab);
    if (!_isTabAvailable(tabIndex)) return;
    _activeSearchNavigationRequest = null;

    if (!mounted) {
      _selectedIndex = tabIndex;
      _showMobileMenu = false;
      return;
    }

    setState(() {
      _selectedIndex = tabIndex;
      _showMobileMenu = false;
      _clearSearch();
    });
    _recordTabTourInteraction(tabIndex);
    // בטוח רק בdesktop layout — במוד mobile ה-node לא מחובר לעץ הפוקוס
    if (_contentFocusNode.enclosingScope != null) {
      _contentFocusNode.requestFocus();
    }
  }

  // ── הגדרת רשימת הטאבים ────────────────────────────────────────────────────
  late final List<
    ({
      String label,
      IconData icon,
      IconData iconFilled,
      Widget Function() pageBuilder,
      bool desktopOnly,
    })
  >
  _tabsData = [
    (
      label: 'מראה',
      icon: FluentIcons.paint_brush_24_regular,
      iconFilled: FluentIcons.paint_brush_24_filled,
      pageBuilder: () => const DesignSettingsTab(),
      desktopOnly: false,
    ),
    (
      label: 'כתב',
      icon: OtzariaIcons.text_font_hebrew_24_regular,
      iconFilled: OtzariaIcons.text_font_hebrew_24_filled,
      pageBuilder: () => const TextSettingsTab(),
      desktopOnly: false,
    ),
    (
      label: 'ספרייה',
      icon: OtzariaIcons.library_settings_24_regular,
      iconFilled: OtzariaIcons.library_settings_24_filled,
      pageBuilder: () => const LibrarySettingsTab(),
      desktopOnly: false,
    ),
    (
      label: 'כלים',
      icon: FluentIcons.apps_24_regular,
      iconFilled: FluentIcons.apps_24_filled,
      pageBuilder: () => ToolsSettingsTab(
        calendarCubit: context.read<CalendarCubit>(),
      ),
      desktopOnly: false,
    ),
    (
      label: 'קיצורי מקשים',
      icon: FluentIcons.keyboard_24_regular,
      iconFilled: FluentIcons.keyboard_24_filled,
      pageBuilder: () => const ShortcutsSettingsTab(),
      desktopOnly: true,
    ),
    (
      label: 'מערכת',
      icon: FluentIcons.settings_24_regular,
      iconFilled: FluentIcons.settings_24_filled,
      pageBuilder: () => const SystemSettingsTab(),
      desktopOnly: false,
    ),
    (
      label: 'אודות',
      icon: OtzariaIcons.book_information_24_regular,
      iconFilled: OtzariaIcons.book_information_24_filled,
      pageBuilder: () => const AboutSettingsTab(),
      desktopOnly: false,
    ),
  ];

  // ── קבוצות למובייל ────────────────────────────────────────────────────────
  // כל קבוצה: (כותרת, רשימת אינדקסים מ-_tabsData)
  static const _mobileGroups = [
    (label: 'תצוגה ותוכן', indices: <int>[0, 1, 2]),
    (label: 'כלים', indices: <int>[3, 4]),
    (label: 'מערכת', indices: <int>[5, 6]),
  ];

  @override
  Widget build(BuildContext context) {
    // הכיווניות והשפה חלות על תת-העץ של ההגדרות בלבד; שאר האפליקציה
    // נשארת RTL כי ה-locale הגלובלי אינו משתנה.
    final content = BlocListener<NavigationBloc, NavigationState>(
      listenWhen: (previous, current) =>
          previous.currentScreen == Screen.settings &&
          current.currentScreen != Screen.settings,
      listener: (context, state) => _activeSearchNavigationRequest = null,
      child: BlocSelector<SettingsBloc, SettingsState, String>(
        selector: (state) => state.settingsLanguageCode,
        builder: (context, languageCode) {
          final language = resolveSettingsLanguage(languageCode);
          return Directionality(
            textDirection: language.textDirection,
            // פסי הגלילה בהגדרות בקצה ה-end, ולא בימין הקבוע (חריג מתועד).
            child: Builder(
              builder: (context) => SettingsScrollbar.scope(
                context,
                child: SettingsTextScope(
                  language: language,
                  child: Builder(builder: _buildContent),
                ),
              ),
            ),
          );
        },
      ),
    );
    final plugins = context.read<PluginSystemBloc?>();
    if (plugins == null) return content;
    return BlocListener<PluginSystemBloc, PluginSystemState>(
      bloc: plugins,
      listenWhen: (previous, current) =>
          _searchQuery.trim().isNotEmpty &&
          (previous is PluginSystemLoaded || current is PluginSystemLoaded),
      listener: (context, state) => _onSearchChanged(_searchQuery),
      child: content,
    );
  }

  /// תפריט הלשוניות במובייל, בקבוצות.
  Widget _buildMobileMenu(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (final group in _mobileGroups) ...[
          SettingsCard(
            title: context.settingsText(group.label),
            children: [
              for (final idx in group.indices)
                if (_isTabAvailable(idx))
                  ListTile(
                    key: TourTargetKeys.of(context).settingsTabs[idx],
                    leading: RtlIcon(
                      _tabsData[idx].icon,
                      color: colorScheme.primary,
                    ),
                    title: Text(context.settingsText(_tabsData[idx].label)),
                    trailing: const Icon(FluentIcons.chevron_right_24_regular),
                    onTap: () {
                      _activeSearchNavigationRequest = null;
                      setState(() {
                        _selectedIndex = idx;
                        _showMobileMenu = false;
                      });
                      _recordTabTourInteraction(idx);
                    },
                  ),
            ],
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  bool get _isShortcutsTab =>
      _selectedIndex == _tabToIndex(SettingsTab.shortcuts);

  /// בלשונית הקיצורים אפשר גם להקיש בשדה צירוף, במקום לכתוב אותו.
  Widget _buildSearchField({required bool inShortcutsTab}) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _onSearchFieldKey,
    child: ShortcutKeySearch(
      enabled: inShortcutsTab,
      onKeys: (query) {
        _searchController.value = TextEditingValue(
          text: query,
          selection: TextSelection(baseOffset: 0, extentOffset: query.length),
        );
        _onSearchChanged(query);
      },
      child: SettingsSearchField(
        controller: _searchController,
        focusNode: _searchFocusNode,
        onChanged: _onSearchChanged,
      ),
    ),
  );

  /// משדה החיפוש: חץ למטה נכנס לתוצאה הראשונה, ו-PageUp/PageDown גוללים את
  /// התוכן, שאינו מעל השדה בעץ.
  KeyEventResult _onSearchFieldKey(FocusNode _, KeyEvent event) {
    if (event is! KeyUpEvent &&
        event.logicalKey == LogicalKeyboardKey.arrowDown &&
        ShortcutHelper.hasNoModifiers &&
        _searchFocusNode.hasPrimaryFocus) {
      // בדסקטופ אזור התוכן עצמו מקבל פוקוס, ומעבר לפי כיוון היה נעצר עליו.
      final first = minBy(
        _contentFocusNode.traversalDescendants,
        (node) => node.rect.top,
      );
      first == null
          ? _searchFocusNode.focusInDirection(TraversalDirection.down)
          : FocusTraversalPolicy.defaultTraversalRequestFocusCallback(first);
      return KeyEventResult.handled;
    }
    return _contentScrollController.hasClients
        ? handlePageKeysOf(_contentScrollController, event)
        : handlePageKeys(context, event);
  }

  /// בלשונית הקיצורים התוצאות הן שורות הפעולות עצמן, שאפשר לשנות במקום.
  Widget _buildSearchResults({required bool inShortcutsTab}) => inShortcutsTab
      ? ShortcutSearchResults(
          query: _searchQuery,
          settingsResults: _availableSearchResults,
          onResultTap: _onSearchResultTap,
        )
      : SettingsSearchResultsView(
          query: _searchQuery,
          results: _availableSearchResults,
          onResultTap: _onSearchResultTap,
        );

  Widget _buildContent(BuildContext context) {
    // panelBackground מוגדר ב-AppSurfaces ומשמש גם ספריה, כלים, והגדרות
    final bgColor = AppSurfaces.panelBackground(context);
    // במצב חיפוש מציגים תוצאות חוצות-קטגוריות, ולכן הכותרת אינה שם
    // הלשונית האחרונה ואף לשונית בצד אינה "פעילה".
    final isSearching = _searchQuery.trim().isNotEmpty;

    return SaferModeGuard(
      onUnlocked: _requestSettingsFocus,
      child: ShortcutUndoKeys(
        isEnabled: () =>
            _isShortcutsTab &&
            context.read<NavigationBloc>().state.currentScreen ==
                Screen.settings,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isMobile = constraints.maxWidth < LayoutBreakpoints.compact;
            final availableTabIndexes = _availableTabIndexes;
            final currentTabPosition = availableTabIndexes.indexOf(
              _selectedIndex,
            );

            // ── מצב מובייל: תפריט הלשוניות או לשונית אחת, ובראשם שדה החיפוש ──
            if (isMobile) {
              // בתפריט ללא חיפוש רק החץ יוצא מההגדרות, ולא Esc או Backspace; בכל
              // מצב אחר "חזור" סוגר את החיפוש, ואם אין חיפוש — חוזר לתפריט.
              final onBack = _showMobileMenu && !isSearching
                  ? null
                  : _handleMobileBack;
              return KeyboardNavigator(
                currentTabIndex: currentTabPosition,
                totalTabs: availableTabIndexes.length,
                onTabChange: (i) => _changeTab(availableTabIndexes[i]),
                onBack: onBack,
                child: Scaffold(
                  backgroundColor: bgColor,
                  body: Column(
                    children: [
                      AppTopBar(
                        leadingItems: [
                          AppTopBarItem(
                            widget: BarButton.icon(
                              tooltip: context.settingsText(
                                onBack == null ? 'חזרה לקריאה' : 'חזור (Esc)',
                              ),
                              icon: FluentIcons.arrow_left_24_regular,
                              onPressed: onBack ?? () => leaveSettings(context),
                            ),
                          ),
                        ],
                        center: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: AppTopBarTitle(
                            child: Text(
                              context.settingsText(
                                isSearching
                                    ? 'תוצאות חיפוש'
                                    : _showMobileMenu
                                    ? 'הגדרות'
                                    : _tabsData[_selectedIndex].label,
                              ),
                              style: AppTopBar.titleStyle(context),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        child: _buildSearchField(
                          inShortcutsTab: !_showMobileMenu && _isShortcutsTab,
                        ),
                      ),
                      Expanded(
                        child: isSearching
                            ? _buildSearchResults(
                                inShortcutsTab:
                                    !_showMobileMenu && _isShortcutsTab,
                              )
                            : _showMobileMenu
                            ? _buildMobileMenu(context)
                            : _tabsData[_selectedIndex].pageBuilder(),
                      ),
                    ],
                  ),
                ),
              );
            }

            // ── מצב דסקטופ: KeyboardNavigator + sidebar + תוכן ──────────
            final desktopLayout = KeyboardNavigator(
              currentTabIndex: currentTabPosition,
              totalTabs: availableTabIndexes.length,
              onTabChange: (i) => _changeTab(availableTabIndexes[i]),
              onBack: null,
              child: Scaffold(
                backgroundColor: bgColor,
                body: Listener(
                  // גלגלת מכל מקום במסך (כולל ה-sidebar) גוללת את התוכן.
                  // הרישום ב-resolver מוותר לגליל שמתחת לסמן, אם יש כזה —
                  // בלעדיו שניהם היו גוללים ובמהירות כפולה.
                  onPointerSignal: (event) {
                    if (event is! PointerScrollEvent) return;
                    if (!_contentScrollController.hasClients) return;
                    GestureBinding.instance.pointerSignalResolver.register(
                      event,
                      (_) => _contentScrollController.position.pointerScroll(
                        event.scrollDelta.dy,
                      ),
                    );
                  },
                  child: Column(
                    children: [
                      // מקשי הגלילה גוללים את התוכן גם כשהפוקוס בשדה החיפוש.
                      PrimaryScrollController(
                        controller: _contentScrollController,
                        child: _DesktopHeader(
                          label: context.settingsText(
                            isSearching
                                ? 'תוצאות חיפוש'
                                : _tabsData[_selectedIndex].label,
                          ),
                          searchField: _buildSearchField(
                            inShortcutsTab: _isShortcutsTab,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Row(
                          children: [
                            // ── Sidebar ──────────────────────────────────────
                            SizedBox(
                              width: _sidebarWidth,
                              child: Container(
                                color: bgColor,
                                padding: const EdgeInsetsDirectional.only(
                                  start: AppTokens.spaceSM,
                                  end: AppTokens.spaceSM,
                                  bottom: AppTokens.spaceSM,
                                ),
                                child: ListView.builder(
                                  itemCount: availableTabIndexes.length,
                                  itemBuilder: (context, visibleIndex) {
                                    final index =
                                        availableTabIndexes[visibleIndex];
                                    return SidebarNavItem(
                                      key: TourTargetKeys.of(
                                        context,
                                      ).settingsTabs[index],
                                      icon: _tabsData[index].icon,
                                      iconFilled: _tabsData[index].iconFilled,
                                      label: context.settingsText(
                                        _tabsData[index].label,
                                      ),
                                      isSelected:
                                          _selectedIndex == index &&
                                          (!isSearching || _isShortcutsTab),
                                      onTap: () => _changeTab(index),
                                    );
                                  },
                                ),
                              ),
                            ),

                            // ── אזור תוכן ────────────────────────────────────
                            Expanded(
                              // מעל ה-Focus של התוכן: ממנו מקשי הגלילה מחפשים בקר.
                              child: PrimaryScrollController(
                                controller: _contentScrollController,
                                child: _SettingsContentPane(
                                  key: ValueKey(_selectedIndex),
                                  bgColor: bgColor,
                                  focusNode: _contentFocusNode,
                                  scrollController: _contentScrollController,
                                  overrideContent: isSearching
                                      ? _buildSearchResults(
                                          inShortcutsTab: _isShortcutsTab,
                                        )
                                      : null,
                                  child: _tabsData[_selectedIndex]
                                      .pageBuilder(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
            // ESC בלבד: onBack של KeyboardNavigator היה מפעיל גם Backspace.
            return CallbackShortcuts(
              bindings: {
                if (isSearching)
                  const SingleActivator(LogicalKeyboardKey.escape):
                      _handleDesktopEscape,
              },
              child: desktopLayout,
            );
          },
        ),
      ),
    );
  }
}

// ── _DesktopHeader ─────────────────────────────────────────────────────────────

const double _sidebarWidth = 210;

/// "חזרה לקריאה" מעל הלשוניות, ובאותה שורה כותרת העמוד ושדה החיפוש.
class _DesktopHeader extends StatelessWidget {
  final String label;
  final Widget searchField;

  const _DesktopHeader({required this.label, required this.searchField});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(
        top: AppTokens.spaceLG,
        bottom: AppTokens.spaceXS,
      ),
      child: Row(
        children: [
          const SizedBox(
            width: _sidebarWidth,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: AppTokens.spaceSM),
              child: BackToReadingItem(),
            ),
          ),
          Expanded(
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: LayoutConstraints.panelContentMaxWidth,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppTokens.spaceMD,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          style: Theme.of(context).textTheme.headlineMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                      ),
                      SizedBox(width: 260, child: searchField),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── _SettingsContentPane ───────────────────────────────────────────────────────
// [שינוי] StatefulWidget — בקשת focus בכניסה לטאב חדש
class _SettingsContentPane extends StatefulWidget {
  final Widget child;
  final Color bgColor;
  final FocusNode focusNode;
  final ScrollController scrollController;
  final Widget? overrideContent;

  const _SettingsContentPane({
    required this.child,
    required this.bgColor,
    required this.focusNode,
    required this.scrollController,
    this.overrideContent,
    super.key,
  });

  @override
  State<_SettingsContentPane> createState() => _SettingsContentPaneState();
}

class _SettingsContentPaneState extends State<_SettingsContentPane> {
  @override
  void initState() {
    super.initState();
    // בקשת focus כדי שניווט מקלדת יעבוד מיד
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.focusNode.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      onKeyEvent: handleScreenScrollKeys,
      child: ColoredBox(
        color: widget.bgColor,
        child: ScrollbarTheme(
          data: ScrollbarTheme.of(context).copyWith(
            crossAxisMargin: 6,
            mainAxisMargin: 0,
          ),
          // התוכן בריווח 16 משלו (SettingsTabScrollView), והפס יושב בתוכו.
          child: AppScrollbar(
            controller: widget.scrollController,
            side: SettingsScrollbar.sideOf(context),
            thumbVisibility: true,
            interactive: true,
            contentInset: AppTokens.spaceMD,
            child: widget.overrideContent ?? widget.child,
          ),
        ),
      ),
    );
  }
}
